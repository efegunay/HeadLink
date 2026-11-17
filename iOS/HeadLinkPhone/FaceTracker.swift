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
    @Published var host: String {
        didSet { UserDefaults.standard.set(host, forKey: "host") }
    }

    static var isSupported: Bool { ARFaceTrackingConfiguration.isSupported }
    let port: UInt16 = 4242

    // MARK: - Internals

    private let session = ARSession()
    private let arQueue = DispatchQueue(label: "headlink.ar")
    private let sendQueue = DispatchQueue(label: "headlink.udp")
    private var connection: NWConnection?

    // Touched only on arQueue.
    private var yawReference: Double?
    private var lastUIUpdate: TimeInterval = 0
    private var packetCount = 0
    private var rateWindowStart: TimeInterval = 0

    override init() {
        host = UserDefaults.standard.string(forKey: "host") ?? ""
        super.init()
        session.delegate = self
        session.delegateQueue = arQueue
    }

    func start() {
        let trimmed = host.trimmingCharacters(in: .whitespaces)
        guard Self.isSupported, !trimmed.isEmpty, let nwPort = NWEndpoint.Port(rawValue: port) else { return }

        // Voice-class QoS (DSCP EF -> Wi-Fi WMM voice queue): the lowest-latency queue,
        // so the radio is less likely to batch our packets (measured bursts up to 100 ms).
        let params = NWParameters.udp
        params.serviceClass = .interactiveVoice
        let connection = NWConnection(host: NWEndpoint.Host(trimmed), port: nwPort, using: params)
        connection.start(queue: sendQueue)
        self.connection = connection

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
        connection?.cancel()
        connection = nil
        UIApplication.shared.isIdleTimerDisabled = false
        isRunning = false
        faceVisible = false
        packetsPerSecond = 0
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

        let position = m.columns.3 // meters
        // 7th double = capture time (s, device uptime). The Mac uses it to undo Wi-Fi
        // timing jitter; plain opentrack receivers just read the first 6.
        send([Double(position.x) * 100, Double(position.y) * 100, Double(position.z) * 100, yaw, pitch, roll,
              frame.timestamp])
        packetCount += 1
        publish(now: now, visible: true, yaw: yaw, pitch: pitch, roll: roll)
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        DispatchQueue.main.async { self.stop() }
    }

    // MARK: - Helpers

    private func send(_ values: [Double]) {
        var data = Data(capacity: 56)
        for value in values {
            var le = value.bitPattern.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        connection?.send(content: data, completion: .idempotent)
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
