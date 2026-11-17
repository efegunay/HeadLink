import Foundation
import Network

/// Local control channel between the menu bar app (user) and the daemon (root).
/// JSON over UDP on 127.0.0.1 only: one command datagram in, one status datagram back.
public enum Control {
    /// HEADLINK_CONTROL_PORT overrides it (tests next to an installed daemon).
    public static let port: UInt16 = ProcessInfo.processInfo.environment["HEADLINK_CONTROL_PORT"]
        .flatMap { UInt16($0) } ?? 4244
}

public enum ControlCommand: Codable, Sendable {
    case status
    case recenter
    /// nil = toggle.
    case pause(Bool?)
    case precise(Bool)
    /// False while the target game is not frontmost (decided by the app).
    case active(Bool)
    /// Profile JSON is sent as text: the root daemon cannot read files in ~/Documents (TCC).
    case load(profile: String, json: String)
    /// Write a raw trace (poses incl. capture times + output steps) for tuning.
    case record(seconds: Double)
    /// Gaze snap: shift the camera by these counts (smoothly) on top of the head mapping.
    case snap(dx: Double, dy: Double)
}

public struct ControlStatus: Codable, Sendable {
    public var engineRunning = false
    public var paused = false
    public var precise = false
    public var active = true
    /// A pose packet arrived in the last 0.5 s (the phone sends nothing while the face is lost).
    public var receiving = false
    public var sender: String?
    public var profile: String?
    public var error: String?
    public var recording = false
    /// Median ARKit eye angles over the last ~0.3 s (HeadLinkPhone only).
    public var eyeYaw: Double?
    public var eyePitch: Double?
    /// Head angle (degrees) relative to the recenter pose.
    public var headYaw: Double?
    public var headPitch: Double?

    public init() {}
}

/// Daemon side. Handler runs on `queue` and returns the status to send back.
public final class ControlServer {
    private let listener: NWListener
    private let queue: DispatchQueue
    private let handler: (ControlCommand) -> ControlStatus

    public init(queue: DispatchQueue, handler: @escaping (ControlCommand) -> ControlStatus) throws {
        let params = NWParameters.udp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: Control.port)!)
        listener = try NWListener(using: params)
        self.queue = queue
        self.handler = handler
    }

    public func start(onState: ((String) -> Void)? = nil) {
        listener.stateUpdateHandler = { onState?("control: \($0)") }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: self.queue)
            self.receive(on: connection)
        }
        listener.start(queue: queue)
    }

    private func receive(on connection: NWConnection) {
        connection.receiveMessage { [weak self] data, _, _, error in
            guard let self else { return }
            // One request per flow (the client uses a fresh socket each time). Each accepted
            // UDP flow holds a file descriptor, so close it after replying; leaving them open
            // exhausted the daemon's 256-fd limit and it stopped answering.
            guard let data, error == nil,
                  let command = try? JSONDecoder().decode(ControlCommand.self, from: data) else {
                connection.cancel()
                return
            }
            let reply = (try? JSONEncoder().encode(self.handler(command))) ?? Data()
            connection.send(content: reply, completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}

/// App side. Each request uses a short-lived UDP connection; nil status = daemon not reachable.
public final class ControlClient {
    private let queue = DispatchQueue(label: "headlink.control.client")

    public init() {}

    public func send(_ command: ControlCommand, timeout: TimeInterval = 0.5,
                     completion: @escaping (ControlStatus?) -> Void) {
        guard let data = try? JSONEncoder().encode(command) else { completion(nil); return }
        let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: Control.port)!, using: .udp)
        var finished = false
        let finish: (ControlStatus?) -> Void = { status in
            guard !finished else { return }
            finished = true
            connection.cancel()
            DispatchQueue.main.async { completion(status) }
        }
        connection.start(queue: queue)
        connection.send(content: data, completion: .contentProcessed { error in
            if error != nil { finish(nil) }
        })
        connection.receiveMessage { data, _, _, _ in
            finish(data.flatMap { try? JSONDecoder().decode(ControlStatus.self, from: $0) })
        }
        queue.asyncAfter(deadline: .now() + timeout) { finish(nil) }
    }
}
