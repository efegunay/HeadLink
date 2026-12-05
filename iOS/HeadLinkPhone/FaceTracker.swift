import ARKit
import Network

/// Tracks the face with ARKit (TrueDepth) and streams the head pose to the Mac
/// in opentrack UDP format: 6 little-endian doubles (x, y, z cm; yaw, pitch, roll degrees),
/// plus a 7th double with the camera capture time (HeadLink extension, 56 bytes).
final class FaceTracker: NSObject, ObservableObject, ARSessionDelegate {
    // MARK: - UI state (main thread)

    @Published var isRunning = false
    @Published var faceVisible = false
    @Published var yaw = 0.0
    @Published var pitch = 0.0
    @Published var roll = 0.0
    @Published var packetsPerSecond = 0
    /// Optional fixed Mac address; empty = find the Mac over Bonjour.
    @Published var host: String {
        didSet { UserDefaults.standard.set(host, forKey: "host") }
    }
    /// Key shared with the Mac (QR code); packets are signed with it. nil = unsigned.
    @Published private(set) var pairing: PhonePairing? = PhonePairing.load()
    /// "Searching for Mac…", "Sending to …".
    @Published var linkStatus = ""

    static var isSupported: Bool { ARFaceTrackingConfiguration.isSupported }
    let port: UInt16 = 4242

    // MARK: - Internals

    private let session = ARSession()
    private let arQueue = DispatchQueue(label: "headlink.ar")
    private let sendQueue = DispatchQueue(label: "headlink.udp")
    private var connection: NWConnection? // sendQueue
    private var browser: NWBrowser?

    // Touched only on arQueue.
    private var yawReference: Double?
    private var lastUIUpdate: TimeInterval = 0
    private var packetCount = 0
    private var rateWindowStart: TimeInterval = 0
    private var signer: PhonePairing?
    private var lastSequence: UInt64 = 0

    override init() {
        host = UserDefaults.standard.string(forKey: "host") ?? ""
        super.init()
        session.delegate = self
        session.delegateQueue = arQueue
    }

    func pair(with payload: String) -> Bool {
        guard let new = PhonePairing(payload: payload) else { return false }
        PhonePairing.save(new)
        pairing = new
        return true
    }

    func unpair() {
        PhonePairing.save(nil)
        pairing = nil
    }

    func start() {
        let trimmed = host.trimmingCharacters(in: .whitespaces)
        guard Self.isSupported, let nwPort = NWEndpoint.Port(rawValue: port) else { return }
        let pairing = self.pairing
        arQueue.async { self.signer = pairing }

        if trimmed.isEmpty {
            browse(for: pairing?.fingerprint)
        } else {
            connect(to: .hostPort(host: NWEndpoint.Host(trimmed), port: nwPort), name: trimmed)
        }

        let config = ARFaceTrackingConfiguration()
        // Gravity alignment: yaw is around the real vertical axis, so it does not
        // depend on whether the phone stands in portrait or landscape.
        config.worldAlignment = .gravity
        config.isLightEstimationEnabled = false
        if let fastest = ARFaceTrackingConfiguration.supportedVideoFormats.max(by: { $0.framesPerSecond < $1.framesPerSecond }) {
            config.videoFormat = fastest
        }

        arQueue.async { self.yawReference = nil }
        session.run(config, options: [.resetTracking, .removeExistingAnchors])
        UIApplication.shared.isIdleTimerDisabled = true // keep screen on while tracking
        isRunning = true
    }

    func stop() {
        session.pause()
        browser?.cancel()
        browser = nil
        sendQueue.async {
            self.connection?.cancel()
            self.connection = nil
        }
        linkStatus = ""
        UIApplication.shared.isIdleTimerDisabled = false
        isRunning = false
        faceVisible = false
        packetsPerSecond = 0
    }

    // MARK: - Network

    /// Voice-class QoS (DSCP EF -> Wi-Fi WMM voice queue): the lowest-latency queue,
    /// so the radio is less likely to batch our packets (measured bursts up to 100 ms).
    private func connect(to endpoint: NWEndpoint, name: String) {
        let params = NWParameters.udp
        params.serviceClass = .interactiveVoice
        let connection = NWConnection(to: endpoint, using: params)
        sendQueue.async {
            self.connection?.cancel()
            self.connection = connection
            connection.start(queue: self.sendQueue)
        }
        DispatchQueue.main.async { self.linkStatus = "Sending to \(name)" }
    }

    /// Finds the Mac over Bonjour: the one whose TXT "id" matches our key, or any Mac
    /// when not paired. Keeps browsing, so a Mac that starts later is still found.
    private func browse(for fingerprint: String?) {
        linkStatus = "Searching for Mac…"
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: PhonePairing.serviceType, domain: nil), using: .udp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            let match = results.first { result in
                guard let fingerprint else { return true }
                if case let .bonjour(txt) = result.metadata { return txt["id"] == fingerprint }
                return false
            }
            guard let match else { return }
            var name = "Mac"
            if case let .service(serviceName, _, _, _) = match.endpoint { name = serviceName }
            self.connect(to: match.endpoint, name: name)
            browser.cancel()
            DispatchQueue.main.async { if self.browser === browser { self.browser = nil } }
        }
        browser.stateUpdateHandler = { [weak self] state in
            if case let .failed(error) = state {
                DispatchQueue.main.async { self?.linkStatus = "Mac search failed: \(error)" }
            }
        }
        browser.start(queue: sendQueue)
        self.browser = browser
    }

    // MARK: - ARSessionDelegate (arQueue)

    // Frame callback (not anchor callback) so we know the camera capture time.
    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard let face = frame.anchors.lazy.compactMap({ $0 as? ARFaceAnchor }).first else { return }
        let now = ProcessInfo.processInfo.systemUptime

        // Face lost: send nothing, the Mac keeps the last camera position.
        guard face.isTracked else {
            publish(now: now, visible: false, yaw: 0, pitch: 0, roll: 0)
            return
        }

        let m = face.transform
        let forward = simd_make_float3(m.columns.2) // points out of the face
        let side = simd_make_float3(m.columns.0)

        let rawYaw = Double(atan2(forward.x, forward.z)) * 180 / .pi
        let pitch = Double(asin(max(-1, min(1, forward.y)))) * 180 / .pi
        let roll = Double(asin(max(-1, min(1, side.y)))) * 180 / .pi

        // Yaw relative to the first frame, wrapped to ±180, so a start pose near
        // the atan2 seam cannot produce a 360° jump.
        if yawReference == nil { yawReference = rawYaw }
        let yaw = Self.wrap(rawYaw - (yawReference ?? 0))

        // Eye gaze relative to the head (degrees), from ARKit's estimated look-at point in
        // face space (+z out of the face). Coarse; used for the gaze accuracy experiment.
        let look = face.lookAtPoint
        let eyeYaw = Double(atan2(look.x, look.z)) * 180 / .pi
        let eyePitch = Double(atan2(look.y, look.z)) * 180 / .pi

        let position = m.columns.3 // meters
        // HeadLink extension after the 6 opentrack doubles: 7 = capture time (s, device
        // uptime, undoes Wi-Fi jitter), 8-9 = eye yaw/pitch. Plain opentrack receivers read 6.
        send([Double(position.x) * 100, Double(position.y) * 100, Double(position.z) * 100, yaw, pitch, roll,
              frame.timestamp, eyeYaw, eyePitch])
        packetCount += 1
        publish(now: now, visible: true, yaw: yaw, pitch: pitch, roll: roll)
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        DispatchQueue.main.async { self.stop() }
    }

    // MARK: - Helpers

    private func send(_ values: [Double]) {
        var data = Data(capacity: 96)
        for value in values {
            var le = value.bitPattern.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        if let signer {
            // Strictly increasing, and close to the Mac's wall clock (it rejects stale packets).
            lastSequence = max(lastSequence + 1, UInt64(Date().timeIntervalSince1970 * 1_000_000))
            data = signer.sign(data, sequence: lastSequence)
        }
        sendQueue.async { self.connection?.send(content: data, completion: .idempotent) }
    }

    /// Updates the UI at most 10 times per second.
    private func publish(now: TimeInterval, visible: Bool, yaw: Double, pitch: Double, roll: Double) {
        guard now - lastUIUpdate > 0.1 else { return }
        lastUIUpdate = now

        var rate: Int?
        if now - rateWindowStart >= 1 {
            rate = Int(Double(packetCount) / (now - rateWindowStart))
            packetCount = 0
            rateWindowStart = now
        }

        DispatchQueue.main.async {
            self.faceVisible = visible
            if visible {
                self.yaw = yaw
                self.pitch = pitch
                self.roll = roll
            }
            if let rate { self.packetsPerSecond = rate }
        }
    }

    private static func wrap(_ degrees: Double) -> Double {
        var d = degrees.truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d < -180 { d += 360 }
        return d
    }
}
