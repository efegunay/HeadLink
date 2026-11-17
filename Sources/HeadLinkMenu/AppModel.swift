import AppKit
import Carbon.HIToolbox
import HeadLinkCore
import ServiceManagement

/// Everything that must run in the user's session: talks to the root daemon,
/// owns hotkeys, HOTAS buttons, profile files and the frontmost-app check.
@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var status: ControlStatus?
    @Published private(set) var profiles: [String] = []
    @Published private(set) var selectedProfile: String?
    @Published private(set) var message: String?
    /// Seconds left before a trace recording starts (shown in the menu bar).
    @Published private(set) var countdown: Int?
    @Published private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled

    static let profilesDirectory = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("HeadLink/profiles", isDirectory: true)

    private let client = ControlClient()
    private let hotkeys = Hotkeys()
    private let buttons = HIDButtonMonitor()
    private var settings = Settings()
    private let pointingTest = PointingTestController()
    /// True while the pointing test window is open: tracking must run regardless of
    /// the profile's targetBundleID (the test window, not the game, is frontmost).
    private var testing = false
    /// Precision button currently held (from HOTAS events), recorded per test trial.
    private var preciseHeld = false

    static let testsDirectory = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("HeadLink/tests", isDirectory: true)
    private var pollTimer: Timer?
    /// The daemon may restart (reinstall, crash): resend the profile when it comes back.
    private var wasReachable = false

    init() {
        selectedProfile = UserDefaults.standard.string(forKey: "profile")
        refreshProfiles()

        hotkeys.register(keyCode: kVK_ANSI_C, modifiers: controlKey | optionKey) { [weak self] in
            Task { @MainActor in self?.recenter() }
        }
        hotkeys.register(keyCode: kVK_ANSI_P, modifiers: controlKey | optionKey) { [weak self] in
            Task { @MainActor in self?.togglePause() }
        }

        buttons.onButton = { [weak self] device, button, pressed in
            Task { @MainActor in self?.handleButton(device: device, button: button, pressed: pressed) }
        }
        buttons.start()

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.updateActive() }
        }

        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        poll()
    }

    // MARK: - Status text

    var title: String {
        if let countdown { return "Recording in \(countdown)…" }
        guard let status else { return "Service not running" }
        if let error = status.error { return "Error: \(error)" }
        if !status.engineRunning { return "Starting…" }
        if status.recording { return "Recording trace…" }
        if status.paused { return "Paused" }
        if !status.active { return "Waiting for game" }
        if status.precise { return "Precision mode" }
        return status.receiving ? "Tracking" : "No data from iPhone"
    }

    var iconName: String {
        guard let status, status.engineRunning, status.error == nil else { return "exclamationmark.triangle" }
        if status.paused { return "pause.circle" }
        if status.precise { return "scope" }
        return status.receiving ? "eye" : "eye.slash"
    }

    // MARK: - Actions

    func recenter() { send(.recenter) }

    func openPointingTest() {
        testing = true
        send(.active(true))
        pointingTest.onClose = { [weak self] in
            self?.testing = false
            self?.updateActive()
        }
        let profile = selectedProfile ?? "default"
        pointingTest.show(isPrecise: { [weak self] in self?.preciseHeld ?? false }) { data, fine in
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            try? FileManager.default.createDirectory(at: Self.testsDirectory, withIntermediateDirectories: true)
            let kind = fine ? "fine" : "standard"
            let url = Self.testsDirectory.appendingPathComponent("\(formatter.string(from: Date()))-\(profile)-\(kind).json")
            return (try? data.write(to: url)) != nil ? url.path : nil
        }
    }
    /// 5 s countdown, then a 10 s trace. Sounds mark each second, the start and the end,
    /// because the game is usually fullscreen and the menu bar is hidden.
    func record() {
        guard countdown == nil else { return }
        Task { @MainActor in
            for n in stride(from: 5, through: 1, by: -1) {
                countdown = n
                NSSound(named: "Tink")?.play()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            countdown = nil
            NSSound(named: "Hero")?.play()
            send(.record(seconds: 10))
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            NSSound(named: "Glass")?.play()
        }
    }
    func togglePause() { send(.pause(nil)) }

    func select(_ profile: String) {
        selectedProfile = profile
        UserDefaults.standard.set(profile, forKey: "profile")
        loadSelectedProfile()
    }

    func loadSelectedProfile() {
        guard let name = selectedProfile ?? profiles.first else {
            message = "No profiles in \(Self.profilesDirectory.path)"
            return
        }
        let url = Self.profilesDirectory.appendingPathComponent("\(name).json")
        do {
            let json = try String(contentsOf: url, encoding: .utf8)
            settings = try JSONDecoder().decode(Settings.self, from: Data(json.utf8))
            selectedProfile = name
            message = nil
            send(.load(profile: name, json: json))
            updateActive()
        } catch {
            message = "\(name).json: \(error.localizedDescription)"
        }
    }

    func refreshProfiles() {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.profilesDirectory,
                                                                  includingPropertiesForKeys: nil)) ?? []
        profiles = files.filter { $0.pathExtension == "json" }
            .map { $0.deletingPathExtension().lastPathComponent }
            .sorted()
    }

    func openProfilesFolder() {
        try? FileManager.default.createDirectory(at: Self.profilesDirectory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(Self.profilesDirectory)
    }

    func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            message = "Launch at login: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: - Internals

    private func handleButton(device: String, button: Int, pressed: Bool) {
        if settings.precisionButton?.matches(device: device, button: button) == true {
            preciseHeld = pressed
            send(.precise(pressed))
        }
        if pressed, settings.recenterButton?.matches(device: device, button: button) == true {
            recenter()
        }
        if pressed, settings.pauseButton?.matches(device: device, button: button) == true {
            togglePause()
        }
    }

    /// Only move the camera while the game client is frontmost (if the profile names one).
    private func updateActive() {
        if testing { send(.active(true)); return }
        guard let target = settings.targetBundleID else {
            send(.active(true))
            return
        }
        send(.active(NSWorkspace.shared.frontmostApplication?.bundleIdentifier == target))
    }

    private func poll() {
        client.send(.status) { [weak self] status in
            Task { @MainActor in
                guard let self else { return }
                let reachable = status != nil
                if reachable && !self.wasReachable { self.loadSelectedProfile() }
                self.wasReachable = reachable
                self.status = status
            }
        }
    }

    private func send(_ command: ControlCommand) {
        client.send(command) { [weak self] status in
            Task { @MainActor in
                if let status { self?.status = status }
            }
        }
    }
}
