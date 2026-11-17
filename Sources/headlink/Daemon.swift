import Foundation
import HeadLinkCore

/// Root LaunchDaemon: runs the engine and obeys the menu bar app over `ControlServer`.
/// Keeps the last profile in /Library/Application Support/HeadLink so it starts with it at boot.
final class Daemon {
    private struct SavedState: Codable {
        var profile: String?
        var json: String
    }

    static let stateDirectory = URL(fileURLWithPath: "/Library/Application Support/HeadLink")
    private var stateFile: URL { Self.stateDirectory.appendingPathComponent("current.json") }

    private var engine: Engine?
    private var settings = Settings()
    private var profile: String?
    private var lastError: String?
    private var retry: DispatchWorkItem?
    private var server: ControlServer?

    /// Trace recording (engine queue writes, main opens/closes).
    static let traceFile = URL(fileURLWithPath: ProcessInfo.processInfo.environment["HEADLINK_TRACE_FILE"]
                                    ?? "/Library/Logs/HeadLink-trace.txt")
    private let traceLock = NSLock()
    private var traceHandle: FileHandle?
    private var recordingUntil: Date?
    /// Testing without root: no mouse output, nothing saved.
    private let dryRun: Bool

    init(dryRun: Bool = false) {
        self.dryRun = dryRun
    }

    func run() -> Never {
        if !dryRun, let data = try? Data(contentsOf: stateFile),
           let saved = try? JSONDecoder().decode(SavedState.self, from: data),
           let loaded = try? JSONDecoder().decode(Settings.self, from: Data(saved.json.utf8)) {
            settings = loaded
            profile = saved.profile
            log("loaded saved profile \(saved.profile ?? "?")")
        }
        startEngine()

        do {
            let server = try ControlServer(queue: .main) { [weak self] command in
                self?.handle(command) ?? ControlStatus()
            }
            server.start { [weak self] in self?.log($0) }
            self.server = server
        } catch {
            log("control server failed: \(error)")
        }
        dispatchMain()
    }

    // MARK: - Engine lifecycle (main queue)

    private func startEngine() {
        retry?.cancel()
        engine?.stop()
        engine = nil

        let engine = Engine(settings: settings, dryRun: dryRun)
        engine.checksFrontmost = false
        engine.periodicLog = false
        engine.log = { [weak self] message in
            guard let self else { return }
            if message.hasPrefix("trace ") || message.hasPrefix("out ") {
                self.writeTrace(message)
            } else {
                self.log(message)
            }
        }
        engine.trace = traceHandle != nil
        do {
            try engine.start()
            self.engine = engine
            lastError = nil
            log("engine started (profile \(profile ?? "default"), port \(settings.port))")
        } catch {
            // Usually the Karabiner daemon is not up yet (boot) or not installed.
            lastError = "\(error.localizedDescription)"
            log("engine start failed: \(lastError ?? "") — retrying in 5 s")
            let work = DispatchWorkItem { [weak self] in self?.startEngine() }
            retry = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
        }
    }

    // MARK: - Commands (main queue)

    private func handle(_ command: ControlCommand) -> ControlStatus {
        switch command {
        case .status:
            break
        case .recenter:
            engine?.recenter()
        case .pause(let on):
            if let engine {
                engine.setPaused(on ?? !engine.status().paused)
            }
        case .precise(let on):
            engine?.setPrecise(on)
        case .active(let on):
            engine?.setActive(on)
        case .snap(let dx, let dy):
            engine?.snap(dx: dx, dy: dy)
        case .record(let seconds):
            startRecording(seconds: min(max(seconds, 1), 120))
        case .load(let name, let json):
            do {
                settings = try JSONDecoder().decode(Settings.self, from: Data(json.utf8))
                profile = name
                save(SavedState(profile: name, json: json))
                // Give the old UDP listener a moment to release the port.
                engine?.stop()
                engine = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.startEngine() }
                lastError = nil
                log("profile \(name) loaded")
            } catch {
                lastError = "profile \(name): \(error)"
                log(lastError ?? "")
            }
        }
        return status()
    }

    private func status() -> ControlStatus {
        var s = ControlStatus()
        s.profile = profile
        s.recording = recordingUntil.map { $0 > Date() } ?? false
        s.error = lastError
        if let engine {
            let e = engine.status()
            s.engineRunning = true
            s.paused = e.paused
            s.precise = e.precise
            s.active = e.active
            s.receiving = e.receiving
            s.sender = e.sender
            s.eyeYaw = e.eyeYaw
            s.eyePitch = e.eyePitch
            s.headYaw = e.headYaw
            s.headPitch = e.headPitch
        }
        return s
    }

    // MARK: - Trace recording (main queue, except writeTrace)

    private func startRecording(seconds: Double) {
        FileManager.default.createFile(atPath: Self.traceFile.path, contents: nil,
                                       attributes: [.posixPermissions: 0o644])
        guard let handle = try? FileHandle(forWritingTo: Self.traceFile) else {
            lastError = "cannot write \(Self.traceFile.path)"
            return
        }
        traceLock.lock()
        try? traceHandle?.close()
        traceHandle = handle
        traceLock.unlock()
        engine?.setTrace(true)
        recordingUntil = Date().addingTimeInterval(seconds)
        log("recording trace for \(Int(seconds)) s")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in self?.stopRecording() }
    }

    private func stopRecording() {
        guard let until = recordingUntil, until <= Date().addingTimeInterval(0.05) else { return }
        engine?.setTrace(false)
        traceLock.lock()
        try? traceHandle?.close()
        traceHandle = nil
        traceLock.unlock()
        recordingUntil = nil
        log("trace saved to \(Self.traceFile.path)")
    }

    /// Engine queue.
    private func writeTrace(_ line: String) {
        traceLock.lock()
        defer { traceLock.unlock() }
        traceHandle?.write(Data((line + "\n").utf8))
    }

    private func save(_ state: SavedState) {
        guard !dryRun else { return }
        do {
            try FileManager.default.createDirectory(at: Self.stateDirectory, withIntermediateDirectories: true)
            try JSONEncoder().encode(state).write(to: stateFile, options: .atomic)
        } catch {
            log("could not save state: \(error)")
        }
    }

    private func log(_ message: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        print("\(stamp) \(message)")
    }
}
