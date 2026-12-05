import AppKit
import IOKit.hid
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
    private let mouse = MouseActivityMonitor()
    /// False when macOS refuses to let us read the mice (Input Monitoring not granted).
    private var mouseWatching = false
    private var askedForMouseAccess = false
    private var settings = Settings()
    private let pointingTest = PointingTestController()
    private let pairingWindow = PairingController()

    /// Phone pairing key (see `Pairing`); nil = pairing off. The app owns it and keeps the
    /// daemon in sync (the daemon also stores a root-only copy for boot).
    @Published private(set) var pairing: Pairing? = AppModel.loadPairing()
    static let pairingKeyFile = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("HeadLink/pairing-key")
    private let gazeTest = GazeTestController()
    /// True while the pointing test window is open: tracking must run regardless of
    /// the profile's targetBundleID (the test window, not the game, is frontmost).
    private var testing = false
    /// Precision button currently held (from HOTAS events), recorded per test trial.
    private var preciseHeld = false

    static let calibrationFile = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("HeadLink/gaze-calibration.json")
    /// Eye → screen model from the last detailed Gaze Test (nil = gaze snap unavailable).
    private var gazeCalibration: GazeCalibration? = AppModel.loadCalibration()

    static func loadCalibration() -> GazeCalibration? {
        guard let data = try? Data(contentsOf: calibrationFile) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(GazeCalibration.self, from: data)
    }

    static let testsDirectory = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("HeadLink/tests", isDirectory: true)
    private var pollTimer: Timer?
    /// The daemon may restart (reinstall, crash): resend the profile when it comes back.
    private var wasReachable = false
    /// SwiftUI rebuilds the menu whenever `status` changes, which closes an open submenu.
    /// Polling goes on while the menu is open (the daemon's watchdog needs it), so hold the
    /// updates back until the menu closes.
    private var openMenus = 0
    private var heldStatus: ControlStatus??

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

        // Physical mouse in use -> the daemon holds output for `mouseSuspend` seconds.
        // Not during the pointing test: its cursor is driven by the head.
        mouse.onActivity = { [weak self] _ in
            Task { @MainActor in
                guard let self, self.settings.mouseSuspend > 0, !self.testing else { return }
                self.send(.mouseActivity)
            }
        }
        mouseWatching = mouse.start()

        // React to app switches at once; the poll below only repeats the state every 0.5 s.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.updateActive() }
        }

        // Count open menus (submenus may post their own begin/end) to hold status updates.
        let center = NotificationCenter.default
        center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.openMenus += 1 }
        }
        center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.menuClosed() }
        }

        // Common modes: keep polling while the menu is open, or the daemon's watchdog
        // would take the silence for a dead app and stop output.
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
        poll()
    }

    // MARK: - Pairing

    static func loadPairing() -> Pairing? {
        (try? String(contentsOf: pairingKeyFile, encoding: .utf8))
            .flatMap { Pairing(base64: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    var pairingPayload: String? {
        pairing?.payload(macName: Host.current().localizedName ?? "Mac")
    }

    var pairingSummary: String {
        guard let pairing else { return "Pairing off" }
        let inUse = status?.pairingID == pairing.fingerprint
        return "Key \(pairing.fingerprint) · " + (inUse ? "active in HeadLink service" : "waiting for HeadLink service")
    }

    func openPairing() { pairingWindow.show(model: self) }

    func newPairingKey() { setPairing(Pairing.generate()) }

    func unpair() { setPairing(nil) }

    private func setPairing(_ new: Pairing?) {
        do {
            let fm = FileManager.default
            try fm.createDirectory(at: Self.pairingKeyFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let new {
                guard fm.createFile(atPath: Self.pairingKeyFile.path, contents: Data(new.base64.utf8),
                                    attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
            } else if fm.fileExists(atPath: Self.pairingKeyFile.path) {
                try fm.removeItem(at: Self.pairingKeyFile)
            }
        } catch {
            message = "Pairing key: \(error.localizedDescription)"
            return
        }
        pairing = new
        send(.pair(key: new?.base64))
    }

    /// The daemon restarted, or its key differs (e.g. after a reinstall): hand it ours.
    private func syncPairing(_ status: ControlStatus) {
        guard status.pairingID != pairing?.fingerprint else { return }
        send(.pair(key: pairing?.base64))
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
        if status.suspended { return "Mouse in use" }
        if status.precise { return "Precision mode" }
        return status.receiving ? "Tracking" : "No data from iPhone"
    }

    /// Shown in the menu while a profile wants `mouseSuspend` but the mice cannot be read.
    var mouseWatchProblem: String? {
        guard settings.mouseSuspend > 0, !mouseWatching else { return nil }
        return "Mouse pause is off: allow HeadLink in Privacy & Security › Input Monitoring, then relaunch"
    }

    var iconName: String {
        guard let status, status.engineRunning, status.error == nil else { return "exclamationmark.triangle" }
        if status.paused { return "pause.circle" }
        if status.precise { return "scope" }
        if status.suspended { return "cursorarrow" }
        return status.receiving ? "eye" : "eye.slash"
    }

    // MARK: - Actions

    /// Gaze drift correction (screen fractions), measured at every recenter: the user looks
    /// at the screen center then, so whatever the model predicts there is bias.
    private var gazeBias = (x: 0.0, y: 0.0)
    private var gazeBiasSet = false

    /// Per-session offset + scale from the quick adjustment (Gaze Test → Q).
    static let adjustFile = calibrationFile.deletingLastPathComponent().appendingPathComponent("gaze-adjust.json")
    private var gazeAdjust: GazeAdjust = {
        (try? Data(contentsOf: AppModel.adjustFile)).flatMap { try? JSONDecoder().decode(GazeAdjust.self, from: $0) } ?? GazeAdjust()
    }()

    /// Model output for the current eyes + head, before drift correction (screen fractions).
    /// `headOverride` lets recenter evaluate it at head (0, 0).
    private func rawGaze(_ status: ControlStatus, model: GazeCalibration, headOverride: (Double, Double)? = nil) -> (x: Double, y: Double)? {
        guard let yaw = status.eyeYaw, let pitch = status.eyePitch else { return nil }
        let (headYaw, headPitch) = headOverride ?? (status.headYaw ?? 0, status.headPitch ?? 0)
        var e = model.predict(eyeYaw: yaw, eyePitch: pitch, headYaw: headYaw, headPitch: headPitch)
        if !model.usesHead {
            // Eye-only model: add the head rotation assuming the screen's visual size.
            let visualHeight = settings.screenVisualWidth * model.screenHeight / model.screenWidth
            e.x += headYaw / settings.screenVisualWidth
            e.y -= headPitch / visualHeight
        }
        return gazeAdjust.apply(e)
    }

    private func fetchStatus() async -> ControlStatus? {
        await withCheckedContinuation { continuation in
            client.send(.status) { continuation.resume(returning: $0) }
        }
    }

    func recenter() {
        // Read the eyes before the daemon recenters; after recenter this pose is head (0, 0)
        // and the user is looking at the screen center. Only for profiles that use gaze snap.
        if settings.gazeButton != nil, let model = gazeCalibration {
            client.send(.status) { [weak self] status in
                Task { @MainActor in
                    guard let self, let status, let g = self.rawGaze(status, model: model, headOverride: (0, 0)) else { return }
                    let bias = (x: g.x - 0.5, y: g.y - 0.5)
                    // Blink guard: a closed or half-closed eye gives a wild reading; keep the old bias.
                    let jump = self.gazeBiasSet ? max(abs(bias.x - self.gazeBias.x), abs(bias.y - self.gazeBias.y))
                                                : max(abs(bias.x), abs(bias.y))
                    if jump > 0.2 {
                        self.message = String(format: "Recenter: gaze reading ignored (jump %.2f, blink?)", jump)
                        return
                    }
                    self.gazeBias = bias
                    self.gazeBiasSet = true
                }
            }
        }
        send(.recenter)
    }

    /// Gaze accuracy experiment: pauses mouse output, records a trace with eye data and
    /// saves the dot schedule; analysis happens offline.
    func openGazeTest() {
        let wasPaused = status?.paused ?? false
        send(.pause(true))
        gazeTest.onClose = { [weak self] in
            if !wasPaused { self?.send(.pause(false)) }
        }
        gazeTest.show(startRecording: { [weak self] seconds in
            self?.send(.record(seconds: seconds))
        }, save: { [weak self] data in
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            try? FileManager.default.createDirectory(at: Self.testsDirectory, withIntermediateDirectories: true)
            let url = Self.testsDirectory.appendingPathComponent("\(formatter.string(from: Date()))-gaze.json")
            guard (try? data.write(to: url)) != nil else { return nil }
            // The daemon closes the trace ~1.5 s after the last dot; calibrate after that.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { self?.calibrateGaze(schedule: data) }
            return url.path
        }, saveAim: { data in
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let url = Self.testsDirectory.appendingPathComponent("\(formatter.string(from: Date()))-gazeaim.json")
            return (try? data.write(to: url)) != nil ? url.path : nil
        }, rawGaze: { [weak self] in
            // Quick adjustment samples the uncorrected model (no previous adjust, no bias).
            guard let self, let model = self.gazeCalibration, let status = await self.fetchStatus() else { return nil }
            let saved = self.gazeAdjust
            self.gazeAdjust = GazeAdjust()
            defer { self.gazeAdjust = saved }
            return self.rawGaze(status, model: model)
        }, applyAdjust: { [weak self] adjust in
            guard let self else { return }
            self.gazeAdjust = adjust
            self.gazeBias = (0, 0)       // the adjustment absorbs the offset; next recenter re-measures
            self.gazeBiasSet = false
            try? JSONEncoder().encode(adjust).write(to: Self.adjustFile)
            self.message = String(format: "Gaze adjusted: scale x %.2f y %.2f", adjust.scaleX, adjust.scaleY)
        })
    }

    /// Fits the gaze model from a *detailed* Gaze Test (one with validation dots).
    private func calibrateGaze(schedule: Data) {
        guard let trace = try? String(contentsOfFile: "/Library/Logs/HeadLink-trace.txt", encoding: .utf8),
              let parsed = GazeCalibration.dots(trace: trace, schedule: schedule),
              parsed.dots.contains(where: \.isValidation) else { return } // quick test: no calibration
        guard let model = GazeCalibration.fit(dots: parsed.dots, screenWidth: parsed.width, screenHeight: parsed.height) else {
            message = "Gaze calibration failed (too few dots tracked)"
            return
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(model).write(to: Self.calibrationFile)
        gazeCalibration = model
        let ex = (model.validationErrorX ?? 0) * 100, ey = (model.validationErrorY ?? 0) * 100
        message = String(format: "Gaze calibrated: error %.1f%% width, %.1f%% height", ex, ey)
    }

    /// Gaze snap: turn the camera so the point the eyes look at comes to the screen center.
    func gazeSnap() {
        guard let model = gazeCalibration else {
            message = "Gaze snap needs a calibration: Gaze Test… → D"
            NSSound(named: "Funk")?.play()
            return
        }
        client.send(.status) { [weak self] status in
            Task { @MainActor in
                guard let self else { return }
                // ARKit eye angles are relative to the head; the calibration was taken facing the
                // screen center, so the head's rotation from the recenter pose is added (see rawGaze).
                guard let status, let yaw = status.eyeYaw, let pitch = status.eyePitch,
                      let e = self.rawGaze(status, model: model) else {
                    self.message = "Gaze snap: no eye data (update the iPhone app?)"
                    return
                }
                let headYaw = status.headYaw ?? 0, headPitch = status.headPitch ?? 0
                let x = min(max(e.x - self.gazeBias.x, 0), 1)
                let y = min(max(e.y - self.gazeBias.y, 0), 1)
                if self.gazeTest.isAiming {
                    // Aim test: measure only, never move the camera.
                    self.gazeTest.session?.aimSample(predicted: CGPoint(x: x, y: y), eyeYaw: yaw, eyePitch: pitch,
                                                     headYaw: headYaw, headPitch: headPitch, bias: self.gazeBias)
                    return
                }
                let dx: Double, dy: Double
                if self.testing, let cursor = self.pointingTest.cursor {
                    // Pointing test: 1 count = 1 point; jump from the test cursor to the gaze point.
                    dx = x * model.screenWidth - cursor.x
                    dy = y * model.screenHeight - cursor.y
                    let point = CGPoint(x: x * model.screenWidth, y: y * model.screenHeight)
                    self.pointingTest.showGaze(point)
                    self.pointingTest.recordGaze(predicted: point, eyeYaw: yaw, eyePitch: pitch,
                                                 headYaw: headYaw, headPitch: headPitch)
                } else {
                    // Game: the crosshair is the screen center.
                    let perWidth = self.settings.gazeCountsPerScreen
                    dx = (x - 0.5) * perWidth
                    dy = (y - 0.5) * perWidth * model.screenHeight / model.screenWidth
                }
                self.message = String(format: "Gaze → (%.2f, %.2f)  eye %+.1f %+.1f  head %+.1f %+.1f  bias %+.2f %+.2f",
                                      x, y, yaw, pitch, headYaw, headPitch,
                                      self.gazeBias.x, self.gazeBias.y)
                self.send(.snap(dx: dx, dy: dy))
            }
        }
    }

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
        gazeCalibration = Self.loadCalibration()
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
            if settings.mouseSuspend > 0, !mouseWatching, !askedForMouseAccess {
                // Reading mice that also expose keys needs Input Monitoring; this shows the system prompt once.
                askedForMouseAccess = true
                IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
            }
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
        if settings.recenterButton?.matches(device: device, button: button) == true {
            recenterButtonChanged(pressed: pressed)
        }
        if pressed, settings.pauseButton?.matches(device: device, button: button) == true {
            togglePause()
        }
        if pressed, settings.gazeButton?.matches(device: device, button: button) == true {
            gazeSnap()
        }
    }

    /// Recenter button: short press (released within `longPress`) recenters on release;
    /// held that long it toggles head zoom instead (profiles with zoom only).
    private var recenterPress: UUID?
    private let longPress: TimeInterval = 0.5

    private func recenterButtonChanged(pressed: Bool) {
        guard settings.zoom?.enabled == true else {
            if pressed { recenter() }
            return
        }
        if pressed {
            let id = UUID()
            recenterPress = id
            DispatchQueue.main.asyncAfter(deadline: .now() + longPress) { [weak self] in
                guard let self, self.recenterPress == id else { return }
                self.recenterPress = nil
                self.toggleZoom()
            }
        } else if recenterPress != nil {
            recenterPress = nil
            recenter()
        }
    }

    func toggleZoom() {
        client.send(.zoom(nil)) { [weak self] status in
            Task { @MainActor in
                guard let self, let status else { return }
                self.publish(status)
                // Quiet cue: brighter for on, softer for off.
                let sound = NSSound(named: status.zoomOn == true ? "Tink" : "Pop")
                sound?.volume = 0.3
                sound?.play()
            }
        }
    }

    /// Only move the camera while the game client is frontmost (if the profile names one).
    private var wantsActive: Bool {
        if testing { return true }
        guard let target = settings.targetBundleID else { return true }
        return NSWorkspace.shared.frontmostApplication?.bundleIdentifier == target
    }

    private func updateActive() {
        send(.active(wantsActive))
    }

    /// Doubles as the heartbeat for the daemon's watchdog, and repeats `active` so a lost
    /// or reordered datagram heals within one poll. Plain status until the daemon has our profile.
    private func poll() {
        client.send(wasReachable ? .active(wantsActive) : .status) { [weak self] status in
            Task { @MainActor in
                guard let self else { return }
                let reachable = status != nil
                if reachable && !self.wasReachable { self.loadSelectedProfile() }
                self.wasReachable = reachable
                self.publish(status)
                if let status { self.syncPairing(status) }
            }
        }
    }

    private func publish(_ new: ControlStatus?) {
        if openMenus > 0 { heldStatus = .some(new) } else { status = new }
    }

    private func menuClosed() {
        openMenus = max(0, openMenus - 1)
        guard openMenus == 0, let held = heldStatus else { return }
        heldStatus = nil
        status = held
    }

    private func send(_ command: ControlCommand) {
        client.send(command) { [weak self] status in
            Task { @MainActor in
                if let status { self?.publish(status) }
            }
        }
    }
}
