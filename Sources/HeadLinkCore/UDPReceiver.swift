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
        (x, y, z, yaw, pitch, roll) = (v[0], v[1], v[2], v[3], v[4], v[5])
        captureTime = count >= 7 && v[6].isFinite && v[6] > 0 ? v[6] : nil
        if count >= 9, v[7].isFinite, v[8].isFinite {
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
    public var onState: ((String) -> Void)?

    /// - Parameter allowedSender: if set, packets from any other IP are dropped
    ///   (otherwise anyone on the Wi-Fi could move the mouse).
    public init(port: UInt16, queue: DispatchQueue, allowedSender: String? = nil,
                onPose: @escaping (Pose, String) -> Void) throws {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw NSError(domain: "HeadLink", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid port \(port)"])
        }
        listener = try NWListener(using: .udp, on: nwPort)
        self.queue = queue
        self.allowedSender = allowedSender
        self.onPose = onPose
    }

    public func start() {
        listener.stateUpdateHandler = { [weak self] state in
            self?.onState?("listener: \(state)")
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            let host = Self.host(of: connection.endpoint)
            if let allowed = self.allowedSender, !allowed.isEmpty, host != allowed {
                self.onState?("rejected sender \(host) (allowedSender is \(allowed))")
                connection.cancel()
                return
            }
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

    private func receive(on connection: NWConnection, host: String) {
        connection.receiveMessage { [weak self] data, _, _, error in
            guard let self else { return }
            if let data, let pose = Pose(opentrack: data) {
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
