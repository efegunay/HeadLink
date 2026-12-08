import Foundation
import Network

/// Local control channel between the menu bar app (user) and the daemon (root).
/// JSON over UDP on 127.0.0.1 only: one command datagram in, one status datagram back.
public enum Control {
    /// HEADLINK_CONTROL_PORT overrides it (tests next to an installed daemon).
    public static let port: UInt16 = ProcessInfo.processInfo.environment["HEADLINK_CONTROL_PORT"]
        .flatMap { UInt16($0) } ?? 4244
}

/// Shared secret for the control channel. `install.sh` creates it readable only by the
/// installing user (and root), so other local users and processes running as someone else
/// cannot drive the root daemon (load profiles, tap keys through the virtual keyboard).
public enum ControlAuth {
    /// HEADLINK_CONTROL_TOKEN_FILE overrides it (tests next to an installed daemon).
    public static let tokenFile = URL(fileURLWithPath: ProcessInfo.processInfo.environment["HEADLINK_CONTROL_TOKEN_FILE"]
                                          ?? "/Library/Application Support/HeadLink/control-token")

    /// The token, or nil if the file is missing, unreadable or empty.
    public static func readToken() -> String? {
        guard let text = try? String(contentsOf: tokenFile, encoding: .utf8) else { return nil }
        let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return token.isEmpty ? nil : token
    }

    /// Constant-time comparison (no timing hint about how much of a guess was right).
    public static func matches(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        var diff: UInt8 = 0
        for i in x.indices { diff |= x[i] ^ y[i] }
        return diff == 0
    }

    public static let unauthorizedError = "not authorized: run ./install.sh again (control token missing or changed)"
}

/// One datagram from the app: the command plus the control token.
public struct ControlRequest: Codable, Sendable {
    public var token: String
    public var command: ControlCommand

    public init(token: String, command: ControlCommand) {
        self.token = token
        self.command = command
    }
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
    /// Head-distance zoom on/off; nil = toggle.
    case zoom(Bool?)
    /// The physical mouse was just used (sent at most ~10 times a second while it is).
    case mouseActivity
    /// Phone pairing key (base64, see `Pairing`); nil = unpaired (accept unsigned packets).
    case pair(key: String?)
}

public struct ControlStatus: Codable, Sendable {
    public var engineRunning = false
    public var paused = false
    public var precise = false
    public var active = true
    /// Output held because the physical mouse is in use (`Settings.mouseSuspend`).
    public var suspended = false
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
    /// Head-distance zoom state; nil when the profile has no zoom.
    public var zoomOn: Bool?
    /// Pose packets are only accepted when signed with the paired key.
    public var paired: Bool?
    /// Key fingerprint the daemon uses (the app checks it matches its own key).
    public var pairingID: String?
    /// Why the last packet or sender was refused (last 10 s), e.g. an unpaired phone.
    public var rejected: String?
    /// Jitter buffer delay in use (s) and measured network lateness (s, 95th percentile).
    public var playoutDelay: Double?
    public var networkJitter: Double?
    /// The profile sizes the buffer automatically (`Settings.autoPlayout`).
    public var autoPlayout: Bool?
    /// Joystick output: the connected Pico's name, "" while none is found; nil in mouse output.
    public var joystick: String?

    public init() {}
}

/// Daemon side. Handler runs on `queue` and returns the status to send back.
public final class ControlServer {
    private let listener: NWListener
    private let queue: DispatchQueue
    private let handler: (ControlCommand) -> ControlStatus
    private let isAuthorized: (String) -> Bool

    /// - Parameter isAuthorized: checks a request's token (see `ControlAuth`).
    public init(queue: DispatchQueue, isAuthorized: @escaping (String) -> Bool,
                handler: @escaping (ControlCommand) -> ControlStatus) throws {
        let params = NWParameters.udp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: Control.port)!)
        listener = try NWListener(using: params)
        self.queue = queue
        self.isAuthorized = isAuthorized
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
                  let request = try? JSONDecoder().decode(ControlRequest.self, from: data) else {
                connection.cancel()
                return
            }
            let status: ControlStatus
            if self.isAuthorized(request.token) {
                status = self.handler(request.command)
            } else {
                var refused = ControlStatus()
                refused.error = ControlAuth.unauthorizedError
                status = refused
            }
            let reply = (try? JSONEncoder().encode(status)) ?? Data()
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
        // Read each time: cheap, and picks up a token that `install.sh` replaced.
        let request = ControlRequest(token: ControlAuth.readToken() ?? "", command: command)
        guard let data = try? JSONEncoder().encode(request) else { completion(nil); return }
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
