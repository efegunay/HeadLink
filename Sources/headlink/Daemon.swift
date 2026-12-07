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
    /// Paired phone key (root-only file, so it survives reboots before the app runs).
    private var keyFile: URL { Self.stateDirectory.appendingPathComponent("pairing-key") }
    private var pairing: Pairing?

    private var engine: Engine?
    private var settings = Settings()
    /// Joystick view and center handed to the next engine when the same profile is reloaded.
    private var carry: Engine.Carryover?
    private var profile: String?
    private var lastError: String?
    private var retry: DispatchWorkItem?
    private var server: ControlServer?

    /// Wanted state, kept here because engines come and go (profile load, Karabiner retry):
    /// every new engine starts with it instead of its own defaults.
    private var paused = false
    private var active = true
    private var zoomOn = true
    /// The app decides `active` and polls twice a second. If it goes silent (quit, crash),
    /// nobody is watching the frontmost app any more, so output must stop.
    private var lastCommand = Date.distantPast
    private var watchdog: DispatchSourceTimer?
    private static let appTimeout = 2.0
    /// Profiles that are only safe with the app alive: output limited to one app, or a held button.
    private var needsApp: Bool { settings.targetBundleID != nil || settings.holdMouseButton != nil }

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

    /// `run()` never returns, so the optimizer may release the daemon after its last direct
    /// use; every callback captures it weakly and would then silently do nothing.
    private static var running: Daemon?

    func run() -> Never {
        Self.running = self
        if !dryRun, let data = try? Data(contentsOf: stateFile),
           let saved = try? JSONDecoder().decode(SavedState.self, from: data),
           let loaded = try? JSONDecoder().decode(Settings.self, from: Data(saved.json.utf8)) {
            settings = loaded
            profile = saved.profile
            log("loaded saved profile \(saved.profile ?? "?")")
        }
        if !dryRun, let text = try? String(contentsOf: keyFile, encoding: .utf8) {
            pairing = Pairing(base64: text.trimmingCharacters(in: .whitespacesAndNewlines))
            if pairing != nil { log("paired phone key loaded (\(pairing!.fingerprint))") }
        }
        // Until the app says the target is frontmost, assume it is not.
        active = !needsApp
        startEngine()

        let watchdog = DispatchSource.makeTimerSource(queue: .main)
        watchdog.schedule(deadline: .now() + 0.5, repeating: 0.5)
        watchdog.setEventHandler { [weak self] in self?.checkApp() }
        watchdog.resume()
        self.watchdog = watchdog

        do {
            let server = try ControlServer(queue: .main, isAuthorized: { [weak self] in
                self?.isAuthorized($0) ?? false
            }) { [weak self] command in
                self?.handle(command) ?? ControlStatus()
            }
            server.start { [weak self] in self?.log($0) }
            self.server = server
        } catch {
            log("control server failed: \(error)")
        }
        dispatchMain()
    }

    // MARK: - Control token (main queue)

    private var controlToken = ControlAuth.readToken()
    private var lastTokenReload = Date.distantPast
    private var lastRefusalLog = Date.distantPast

    /// A wrong token re-reads the file (at most once a second): a reinstall may have replaced it.
    /// No token file: refuse everything, except in dry-run (tests without install.sh).
    private func isAuthorized(_ token: String) -> Bool {
        if let expected = controlToken, ControlAuth.matches(token, expected) { return true }
        if Date().timeIntervalSince(lastTokenReload) > 1 {
            lastTokenReload = Date()
            controlToken = ControlAuth.readToken()
            if let expected = controlToken, ControlAuth.matches(token, expected) { return true }
        }
        if controlToken == nil && dryRun { return true }
        guard Date().timeIntervalSince(lastRefusalLog) > 30 else { return false }
        lastRefusalLog = Date()
        log(controlToken == nil ? "control command refused: no token file at \(ControlAuth.tokenFile.path)"
                                : "control command refused: wrong token")
        return false
    }

    // MARK: - Engine lifecycle (main queue)

    private func startEngine() {
        retry?.cancel()
        engine?.stop()
        engine = nil

        let engine = Engine(settings: settings, dryRun: dryRun, pairing: pairing)
        engine.checksFrontmost = false
        engine.periodicLog = false
        engine.log = { [weak self] message in
            guard let self else { return }
            if message.hasPrefix("trace ") || message.hasPrefix("out ") || message.hasPrefix("joy ") {
                self.writeTrace(message)
            } else {
                self.log(message)
            }
        }
        engine.trace = traceHandle != nil
        engine.setActive(active)
        engine.setPaused(paused)
        engine.setZoomEnabled(zoomOn)
        if let carry { engine.resume(carry) }
        do {
            try engine.start()
            self.engine = engine
            carry = nil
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

    /// Watchdog tick: the app has to say `active` again when it comes back.
    private func checkApp() {
        guard active, needsApp, Date().timeIntervalSince(lastCommand) > Self.appTimeout else { return }
        active = false
        engine?.setActive(false)
        log("menu app silent for \(Self.appTimeout) s: output stopped")
    }

    // MARK: - Commands (main queue)

    private func handle(_ command: ControlCommand) -> ControlStatus {
        lastCommand = Date()
        switch command {
        case .status:
            break
        case .recenter:
            engine?.recenter()
        case .pause(let on):
            paused = on ?? !paused
            engine?.setPaused(paused)
        case .precise(let on):
            engine?.setPrecise(on)
        case .active(let on):
            active = on
            engine?.setActive(on)
        case .zoom(let on):
            zoomOn = on ?? !zoomOn
            engine?.setZoomEnabled(zoomOn)
        case .mouseActivity:
            engine?.mouseActivity()
        case .snap(let dx, let dy):
            engine?.snap(dx: dx, dy: dy)
        case .pair(let key):
            let new = key.flatMap { Pairing(base64: $0) }
            guard new != pairing else { break }
            pairing = new
            savePairing()
            log(new.map { "paired with key \($0.fingerprint)" } ?? "unpaired: unsigned packets accepted")
            // The receiver takes the key at start: restart it (port released first).
            engine?.stop()
            engine = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.startEngine() }
        case .record(let seconds):
            startRecording(seconds: min(max(seconds, 1), 120))
        case .load(let name, let json):
            do {
                settings = try JSONDecoder().decode(Settings.self, from: Data(json.utf8))
                carry = name == profile ? engine?.carryover() ?? carry : nil
                profile = name
                // The app sends `active` for the new profile right after; until then stay safe.
                active = !needsApp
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
        s.paused = paused
        s.active = active
        s.paired = pairing != nil
        s.pairingID = pairing?.fingerprint
        if let engine {
            let e = engine.status()
            s.engineRunning = true
            s.paused = e.paused
            s.precise = e.precise
            s.active = e.active
            s.suspended = e.suspended
            s.receiving = e.receiving
            s.sender = e.sender
            s.eyeYaw = e.eyeYaw
            s.eyePitch = e.eyePitch
            s.headYaw = e.headYaw
            s.headPitch = e.headPitch
            s.zoomOn = e.zoomOn.map { _ in zoomOn }
            s.rejected = e.rejected
            s.playoutDelay = e.playoutDelay
            s.networkJitter = e.networkJitter
            s.joystick = e.joystick
            s.autoPlayout = engine.settings.autoPlayout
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

    private func savePairing() {
        guard !dryRun else { return }
        do {
            try FileManager.default.createDirectory(at: Self.stateDirectory, withIntermediateDirectories: true)
            if let pairing {
                // Created owner-only from the start: the key must never be world-readable.
                guard FileManager.default.createFile(atPath: keyFile.path, contents: Data(pairing.base64.utf8),
                                                     attributes: [.posixPermissions: 0o600]) else {
                    throw CocoaError(.fileWriteUnknown)
                }
            } else if FileManager.default.fileExists(atPath: keyFile.path) {
                try FileManager.default.removeItem(at: keyFile)
            }
        } catch {
            log("could not save pairing key: \(error)")
        }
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
