import Foundation
import Network

/// Head pose in opentrack convention: position in cm, angles in degrees.
public struct Pose: Sendable {
    public var x, y, z, yaw, pitch, roll: Double
    /// Camera capture time on the sender's clock (s). Only HeadLinkPhone sends it
    /// (as a 7th double); plain opentrack senders (SmoothTrack) leave it nil.
    public var captureTime: Double?
    /// Eye gaze relative to the head (degrees), HeadLinkPhone only (doubles 8-9).
    public var eyeYaw: Double?
    public var eyePitch: Double?

    /// Plausibility limits for incoming values (degrees, cm).
    static let maxAngle = 360.0
    static let maxPosition = 1000.0

    /// Parses the opentrack UDP format: 6 little-endian doubles (48 bytes), optionally
    /// followed by a capture timestamp (56 bytes) and eye yaw/pitch (72 bytes).
    public init?(opentrack data: Data) {
        guard data.count >= 48 else { return nil }
        let count = data.count >= 72 ? 9 : (data.count >= 56 ? 7 : 6)
        let v: [Double] = data.withUnsafeBytes { raw in
            (0..<count).map { i in
                Double(bitPattern: UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: i * 8, as: UInt64.self)))
            }
        }
        // Reject garbage (a NaN or a huge angle would reach Int conversion and the HID
        // report loop): finite values, angles within a turn, positions within 10 m.
        guard v[0..<6].allSatisfy(\.isFinite),
              v[3...5].allSatisfy({ abs($0) <= Self.maxAngle }),
              v[0...2].allSatisfy({ abs($0) <= Self.maxPosition }) else { return nil }
        (x, y, z, yaw, pitch, roll) = (v[0], v[1], v[2], v[3], v[4], v[5])
        captureTime = count >= 7 && v[6].isFinite && v[6] > 0 ? v[6] : nil
        if count >= 9, v[7].isFinite, v[8].isFinite, abs(v[7]) <= Self.maxAngle, abs(v[8]) <= Self.maxAngle {
            eyeYaw = v[7]
            eyePitch = v[8]
        }
    }
}

/// Listens for opentrack UDP packets (SmoothTrack, or our own ARKit app later).
public final class UDPReceiver {
    private let listener: NWListener
    private let queue: DispatchQueue
    private let onPose: (Pose, String) -> Void
    private let allowedSender: String?
    private var connections: [NWConnection] = []
    /// Sender currently feeding us, and when its last valid pose arrived (queue).
    private var activeHost: String?
    private var lastPoseTime = -Double.infinity
    private var lastRejectLog = -Double.infinity
    /// While the active sender is live, other hosts are refused for this long after its last pose,
    /// so a stray or hostile packet cannot take over (or cut off) a running session.
    static let senderLock = 3.0
    public var onState: ((String) -> Void)?

    /// Paired phone key: when set, only correctly signed, fresh packets are accepted.
    private let pairing: Pairing?
    private var lastSequence: UInt64 = 0
    /// Last refused packet or sender (queue), for the menu: why "No data from iPhone".
    public private(set) var lastRejection: (time: Double, reason: String)?

    /// - Parameter allowedSender: if set, packets from any other IP are dropped
    ///   (otherwise anyone on the Wi-Fi could move the mouse).
    /// - Parameter pairing: if set, unsigned or forged packets are dropped (see `Pairing`).
    /// - Parameter advertise: announce the port over Bonjour (`Pairing.serviceType`) so the
    ///   phone finds this Mac without an IP address.
    public init(port: UInt16, queue: DispatchQueue, allowedSender: String? = nil,
                pairing: Pairing? = nil, advertise: Bool = false,
                onPose: @escaping (Pose, String) -> Void) throws {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw NSError(domain: "HeadLink", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid port \(port)"])
        }
        listener = try NWListener(using: .udp, on: nwPort)
        if advertise {
            // TXT "id" = key fingerprint: the phone picks the Mac it is paired with.
            let txt = NWTXTRecord(["v": "1", "id": pairing?.fingerprint ?? ""])
            listener.service = NWListener.Service(name: nil, type: Pairing.serviceType, domain: nil, txtRecord: txt)
        }
        self.queue = queue
        self.allowedSender = allowedSender
        self.pairing = pairing
        self.onPose = onPose
    }

    public func start() {
        listener.stateUpdateHandler = { [weak self] state in
            self?.onState?("listener: \(state)")
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            let host = Self.host(of: connection.endpoint)
            // Loopback is this Mac (the menu app's camera source), always allowed.
            if let allowed = self.allowedSender, !allowed.isEmpty, host != allowed, !Self.isLoopback(host) {
                self.reject(connection, "rejected sender \(host) (allowedSender is \(allowed))")
                return
            }
            if self.allowedSender?.isEmpty ?? true, !Self.isLocalNetwork(host) {
                self.reject(connection, "rejected sender \(host) (not a local network address)")
                return
            }
            let now = ProcessInfo.processInfo.systemUptime
            if let active = self.activeHost, host != active, now - self.lastPoseTime < Self.senderLock {
                self.reject(connection, "rejected sender \(host) (\(active) is tracking)")
                return
            }
            self.activeHost = host
            self.onState?("sender connected: \(connection.endpoint)")
            // The phone uses a new source port on each Start; drop older flows so their
            // file descriptors do not pile up in a long-running daemon.
            self.connections.forEach { $0.cancel() }
            self.connections = [connection]
            connection.start(queue: self.queue)
            self.receive(on: connection, host: host)
        }
        listener.start(queue: queue)
    }

    public func stop() {
        listener.cancel()
        connections.forEach { $0.cancel() }
        connections.removeAll()
    }

    /// Cancels a refused flow; logs at most every 5 s (a flood of flows must not flood the log).
    private func reject(_ connection: NWConnection, _ message: String) {
        connection.cancel()
        noteRejection(message)
    }

    private func noteRejection(_ message: String) {
        let now = ProcessInfo.processInfo.systemUptime
        lastRejection = (now, message)
        guard now - lastRejectLog >= 5 else { return }
        lastRejectLog = now
        onState?(message)
    }

    static func isLoopback(_ host: String) -> Bool {
        let h = host.lowercased()
        return h == "::1" || h.hasPrefix("127.") || h.hasPrefix("::ffff:127.")
    }

    /// Loopback, private (RFC 1918), link-local and IPv6 unique-local addresses: the phone is
    /// on the same LAN. Anything else (a routed or public address) is refused.
    static func isLocalNetwork(_ host: String) -> Bool {
        var h = host.lowercased()
        if let percent = h.firstIndex(of: "%") { h = String(h[..<percent]) } // IPv6 scope id
        if h.hasPrefix("::ffff:") { h = String(h.dropFirst(7)) }           // IPv4-mapped
        let parts = h.split(separator: ".").compactMap { Int($0) }
        if parts.count == 4 {
            switch (parts[0], parts[1]) {
            case (10, _), (127, _), (192, 168), (169, 254): return true
            case (172, let b): return (16...31).contains(b)
            default: return false
            }
        }
        return h == "::1" || h.hasPrefix("fe80:") || h.hasPrefix("fc") || h.hasPrefix("fd")
    }

    private static func host(of endpoint: NWEndpoint) -> String {
        if case let .hostPort(host, _) = endpoint {
            switch host {
            case let .ipv4(address): return "\(address)"
            case let .ipv6(address): return "\(address)"
            case let .name(name, _): return name
            @unknown default: return "\(host)"
            }
        }
        return "\(endpoint)"
    }

    /// True if the packet may be used: always when not paired, else only if correctly signed.
    private func authenticate(_ data: Data, host: String) -> Bool {
        guard let pairing else { return true }
        switch pairing.verify(data, lastSequence: lastSequence, now: Date().timeIntervalSince1970) {
        case .success(let sequence):
            lastSequence = sequence
            return true
        case .failure(let reason):
            let text: String
            switch reason {
            case .unsigned: text = "unsigned packet (iPhone not paired?)"
            case .forged: text = "wrong signature (paired with another key?)"
            case .replayed: text = "replayed packet"
            case .stale: text = "packet time off by more than \(Int(Pairing.maxClockSkew)) s (check clocks)"
            }
            noteRejection("rejected \(host): \(text)")
            return false
        }
    }

    private func receive(on connection: NWConnection, host: String) {
        connection.receiveMessage { [weak self] data, _, _, error in
            guard let self else { return }
            if let data, self.authenticate(data, host: host), let pose = Pose(opentrack: data) {
                if host == self.activeHost { self.lastPoseTime = ProcessInfo.processInfo.systemUptime }
                self.onPose(pose, host)
            }
            if error == nil {
                self.receive(on: connection, host: host)
            } else {
                self.onState?("sender lost: \(String(describing: error))")
            }
        }
    }
}
