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
    /// Shows the switch position until the system (or a failed command) answers.
    @Published private var optimisticLaunchAtLogin: Bool?
    private var optimisticLaunchAtLoginTask: Task<Void, Never>?
    /// Newer release on GitHub than this app (checked at launch and once a day), or nil.
    @Published private(set) var availableUpdate: UpdateCheck.Release?

    /// Where head poses come from: the iPhone app (default), a Mac camera or AirPods.
    typealias PoseSource = PoseSourceKind
    @Published private(set) var poseSource = AppModel.savedPoseSource()
    @Published private(set) var cameraID = UserDefaults.standard.string(forKey: "cameraID")
    @Published private(set) var cameras: [CameraSource.Camera] = []
    /// Camera source state: face seen in the last frames, measured frame rate, start error.
    @Published private(set) var cameraFaceVisible = false
    @Published private(set) var cameraFPS: Int?
    @Published private(set) var cameraError: String?
    /// Camera off while tracking is paused (no green light while it is not needed).
    @Published private(set) var cameraPaused = false
    private let camera = CameraSource()
    /// AirPods source state: headphones connected, samples per second, start/permission error.
    @Published private(set) var airpodsConnected = false
    @Published private(set) var airpodsRate: Int?
    @Published private(set) var airpodsError: String?
    /// `AirPodsSource` (macOS 14+), created on first use.
    private var airpods: AnyObject?

    /// Headphone motion needs macOS 14.
    static var airpodsSupported: Bool {
        if #available(macOS 14.0, *) { return true }
        return false
    }

    private static func savedPoseSource() -> PoseSource {
        let saved = PoseSource(rawValue: UserDefaults.standard.string(forKey: "poseSource") ?? "") ?? .iPhone
        return saved == .airpods && !airpodsSupported ? .iPhone : saved
    }
    private var updateTask: Task<Void, Never>?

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
    private let mainWindow = MainWindowController()
    @Published var mainTab: MainTab = .status
    /// Slider values when the tuning window opened ("Undo Changes").
    private(set) var tuningAtOpen = Tuning(settings: Settings())
    private(set) var joystickAtOpen = JoystickTuning(settings: Settings())
    private var joystickTask: Task<Void, Never>?
    private var tuningTask: Task<Void, Never>?
    /// Immediate switch positions while a command is in flight: the 0.5 s poll would otherwise
    /// put the old value back for a moment. Cleared after a timeout, so a failed command reverts.
    @Published private var optimisticPaused: Bool?
    @Published private var optimisticZoom: Bool?
    private var optimisticPausedTask: Task<Void, Never>?
    private var optimisticZoomTask: Task<Void, Never>?
    /// Latest user choice while a pause/zoom command is in flight. One command per request
    /// (a new UDP socket each time), so replies can overtake each other; the last choice wins.
    private var desiredPaused: Bool?
    private var pauseInFlight = false
    private var desiredZoom: Bool?
    private var zoomInFlight = false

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
    /// SwiftUI rebuilds the panel and the window whenever `status` changes, which closes an
    /// open picker menu. Polling goes on while a menu is open (the daemon's watchdog needs
    /// it), so hold the updates back until every menu closes.
    private var openMenus = 0
    private var heldStatus: ControlStatus??
    /// Source status changes (camera fps, AirPods rate) held back the same way.
    private var heldSourceUpdates: [() -> Void] = []

    /// Runs `update` now, or when the menu closes if one is open.
    private func whenMenuClosed(_ update: @escaping () -> Void) {
        if openMenus > 0 { heldSourceUpdates.append(update) } else { update() }
    }

    init() {
        selectedProfile = UserDefaults.standard.string(forKey: "profile")
        Self.installDefaultProfiles()
        refreshProfiles()

        hotkeys.register(keyCode: kVK_ANSI_C, modifiers: controlKey | optionKey) { [weak self] in
            Task { @MainActor in self?.recenter() }
        }
        hotkeys.register(keyCode: kVK_ANSI_P, modifiers: controlKey | optionKey) { [weak self] in
            Task { @MainActor in self?.togglePause() }
        }
        // Speed up / down while playing (the game is frontmost, so the window's sliders are out of reach).
        hotkeys.register(keyCode: kVK_UpArrow, modifiers: controlKey | optionKey) { [weak self] in
            Task { @MainActor in self?.changeSpeed(faster: true) }
        }
        hotkeys.register(keyCode: kVK_DownArrow, modifiers: controlKey | optionKey) { [weak self] in
            Task { @MainActor in self?.changeSpeed(faster: false) }
        }

        buttons.onButton = { [weak self] device, button, pressed in
            Task { @MainActor in self?.handleButton(device: device, button: button, pressed: pressed) }
        }
        buttons.onDevice = { [weak self] name in
            Task { @MainActor in
                guard let self, !self.controllers.contains(name) else { return }
                self.controllers.append(name)
            }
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

        camera.onStatus = { [weak self] visible, fps in
            self?.whenMenuClosed {
                self?.cameraFaceVisible = visible
                if let fps { self?.cameraFPS = fps }
            }
        }
        if poseSource == .camera { startCamera() } // stops again at the first poll if paused
        if poseSource == .airpods { startAirPods() }

        updateTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.checkForUpdate()
                try? await Task.sleep(nanoseconds: 24 * 3600 * 1_000_000_000)
            }
        }
    }

    // MARK: - Pose source

    /// Stops the capture session while tracking is paused, restarts it on resume.
    private func updateCameraRunning(paused: Bool) {
        guard poseSource == .camera, paused != cameraPaused else { return }
        cameraPaused = paused
        if paused { stopCamera(keepPaused: true) } else { startCamera() }
    }

    func setPoseSource(_ source: PoseSource) {
        guard source != poseSource else { return }
        poseSource = source
        UserDefaults.standard.set(source.rawValue, forKey: "poseSource")
        cameraPaused = false
        loadSelectedProfile() // the profile's settings for this source
        if source == .camera {
            if status?.paused == true { cameraPaused = true } else { startCamera() }
        } else {
            stopCamera()
        }
        if source == .airpods { startAirPods() } else { stopAirPods() }
    }

    /// Keeps running while paused: no indicator light to switch off, and a restart would
    /// reset the headphones' heading reference.
    private func startAirPods() {
        guard #available(macOS 14.0, *) else { return }
        let source = airpods as? AirPodsSource ?? AirPodsSource()
        if airpods == nil {
            source.onStatus = { [weak self] connected, rate, error in
                self?.whenMenuClosed {
                    guard let self, self.poseSource == .airpods else { return }
                    self.airpodsConnected = connected
                    if let rate { self.airpodsRate = rate }
                    self.airpodsError = error
                }
            }
            airpods = source
        }
        airpodsConnected = false
        airpodsRate = nil
        airpodsError = source.start(pairing: pairing)
    }

    private func stopAirPods() {
        if #available(macOS 14.0, *) { (airpods as? AirPodsSource)?.stop() }
        airpodsConnected = false
        airpodsRate = nil
        airpodsError = nil
    }

    func setCamera(_ id: String) {
        cameraID = id
        UserDefaults.standard.set(id, forKey: "cameraID")
        if poseSource == .camera, !cameraPaused { startCamera() }
    }

    func refreshCameras() {
        cameras = CameraSource.cameras()
    }

    private func startCamera() {
        refreshCameras()
        cameraError = nil
        cameraFPS = nil
        let id = cameraID, key = pairing
        Task {
            let error = await camera.start(cameraID: id, pairing: key)
            self.cameraError = error
        }
    }

    private func stopCamera(keepPaused: Bool = false) {
        if !keepPaused { cameraPaused = false }
        camera.stop()
        cameraFaceVisible = false
        cameraFPS = nil
        cameraError = nil
    }

    var poseSourceName: String {
        switch poseSource {
        case .iPhone: return "iPhone"
        case .camera: return "Mac Camera"
        case .airpods: return "AirPods"
        }
    }

    /// Menu line, e.g. "Mac camera · face visible · 30 fps".
    var sourceSummary: String? {
        if poseSource == .airpods {
            if let airpodsError { return "AirPods: \(airpodsError)" }
            guard airpodsConnected else { return "AirPods · not connected" }
            return "AirPods · connected" + (airpodsRate.map { " · \($0) Hz" } ?? "")
        }
        guard poseSource == .camera else { return nil }
        if cameraPaused { return "Mac camera · off while paused" }
        if let cameraError { return "Mac camera: \(cameraError)" }
        let face = cameraFaceVisible ? "face visible" : "face not found"
        return "Mac camera · \(face)" + (cameraFPS.map { " · \($0) fps" } ?? "")
    }

    // MARK: - Updates

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// Asks GitHub for the latest release; any failure (offline, no release yet) is silent.
    func checkForUpdate() async {
        let repo = Bundle.main.object(forInfoDictionaryKey: "HeadLinkUpdateRepo") as? String
            ?? UpdateCheck.defaultRepository
        guard let release = await UpdateCheck.latestRelease(repository: repo) else { return }
        availableUpdate = UpdateCheck.isNewer(release.version, than: Self.appVersion) ? release : nil
    }

    func openUpdate() {
        if let page = availableUpdate?.page { NSWorkspace.shared.open(page) }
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

    func openMainWindow(tab: MainTab? = nil) {
        if let tab { mainTab = tab }
        mainWindow.show(model: self)
    }

    func openPairing() { openMainWindow(tab: .iPhone) }

    // MARK: - Tuning

    var tuning: Tuning { Tuning(settings: settings) }

    func openTuning() { openMainWindow(tab: .tuning) }

    /// Tuning tab shown: remember the values for "Undo Changes".
    func beginTuning() {
        tuningAtOpen = tuning
        joystickAtOpen = joystickTuning
    }

    // MARK: - Joystick output

    var joystickTuning: JoystickTuning { JoystickTuning(settings: settings) }

    /// Control moved: save shortly after it stops (as `scheduleTuning`).
    func scheduleJoystick(_ new: JoystickTuning) {
        joystickTask?.cancel()
        joystickTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            self?.applyJoystick(new)
        }
    }

    private func applyJoystick(_ new: JoystickTuning) {
        guard selectedProfile != nil, new != joystickTuning else { return }
        editSelectedProfile { JoystickTuning.apply(new, to: &$0) }
    }

    /// Slider moved: save shortly after it stops, so dragging does not rewrite the file 60 times a second.
    func scheduleTuning(_ new: Tuning) {
        tuningTask?.cancel()
        tuningTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            self?.applyTuning(new)
        }
    }

    private func applyTuning(_ new: Tuning) {
        guard let name = selectedProfile, new != tuning else { return }
        let url = Self.profilesDirectory.appendingPathComponent("\(name).json")
        do {
            let data = try Tuning.apply(new, to: Data(contentsOf: url), fallback: settings, source: poseSource)
            try data.write(to: url, options: .atomic)
            loadSelectedProfile()
        } catch {
            message = "\(name).json: \(error.localizedDescription)"
        }
    }

    /// Allowed speed (gain) range, same as the Tuning sliders.
    static let speedRange = 5.0...80.0

    /// ⌃⌥↑ / ⌃⌥↓: both speeds 15% up or down, saved in the profile right away. A sound confirms;
    /// "Funk" means the limit was reached.
    func changeSpeed(faster: Bool) {
        guard selectedProfile != nil else { return }
        if settings.isJoystickOutput {
            // Joystick: the look range is the "speed" (less head turn for the same view).
            let new = joystickTuning.stepped(faster: faster)
            guard new != joystickTuning else {
                NSSound(named: "Funk")?.play()
                return
            }
            joystickTask?.cancel()
            applyJoystick(new)
            NSSound(named: faster ? "Tink" : "Pop")?.play()
            return
        }
        let factor = faster ? 1.15 : 1 / 1.15
        var new = tuning
        func step(_ gain: Double) -> Double {
            (min(max(gain * factor, Self.speedRange.lowerBound), Self.speedRange.upperBound) * 2).rounded() / 2
        }
        new.yawGain = step(new.yawGain)
        new.pitchGain = step(new.pitchGain)
        guard new != tuning else {
            NSSound(named: "Funk")?.play()
            return
        }
        tuningTask?.cancel()
        applyTuning(new)
        NSSound(named: faster ? "Tink" : "Pop")?.play()
    }

    /// Jitter buffer line for the menu and the tuning window.
    var networkSummary: String {
        guard let status, status.receiving else { return "Network: no data" }
        guard let delay = status.playoutDelay else { return "Network buffer: off" }
        let mode = status.autoPlayout == true ? "auto" : "fixed"
        if let jitter = status.networkJitter {
            return String(format: "Network: jitter %.0f ms, buffer %.0f ms (%@)", jitter * 1000, delay * 1000, mode)
        }
        return String(format: "Network: buffer %.0f ms (%@, measuring…)", delay * 1000, mode)
    }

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
        if poseSource == .camera, !cameraPaused { startCamera() } // sign with the new key
        if poseSource == .airpods { startAirPods() }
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
        if isPaused { return "Paused" }
        if !status.active { return "Waiting for game" }
        if status.suspended { return "Mouse in use" }
        if status.precise { return "Precision mode" }
        if status.receiving { return "Tracking" }
        switch poseSource {
        case .iPhone: return "No data from iPhone"
        case .camera: return "No data from camera"
        case .airpods: return "No data from AirPods"
        }
    }

    /// AirPods used by a call (FaceTime, Discord…) switch Bluetooth to call mode (24 kHz mono),
    /// even when the call takes the Mac's microphone: motion then arrives in ~300 ms bursts
    /// (measured 2026-12-05), far beyond the buffer.
    var airpodsCallWarning: String? {
        guard poseSource == .airpods, let status, status.receiving,
              let jitter = status.networkJitter, jitter > 0.15 else { return nil }
        return "AirPods motion is arriving in bursts, likely because a call (FaceTime, voice chat) has put them in call mode. Tracking is smooth again after the call."
    }

    /// Shown in the menu while a profile wants `mouseSuspend` but the mice cannot be read.
    var mouseWatchProblem: String? {
        guard settings.mouseSuspend > 0, !mouseWatching else { return nil }
        return "Mouse pause is off: allow HeadLink in Privacy & Security › Input Monitoring, then relaunch"
    }

    var iconName: String {
        guard let status, status.engineRunning, status.error == nil else { return "exclamationmark.triangle" }
        if isPaused { return "pause.circle" }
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
    /// Pause switch: the UI follows `isPaused` at once; the daemon's answer (or a timeout)
    /// settles it, so a failed command falls back to the real state.
    var isPaused: Bool { optimisticPaused ?? (status?.paused == true) }

    func setPaused(_ paused: Bool) {
        optimisticPaused = paused
        optimisticPausedTask?.cancel()
        optimisticPausedTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            self?.optimisticPaused = nil
        }
        desiredPaused = paused
        sendPauseIfIdle()
    }

    /// One pause command at a time: if the user toggles while a request is in flight, send the
    /// latest choice after it, so an older reply/reorder cannot win.
    private func sendPauseIfIdle() {
        guard !pauseInFlight, let paused = desiredPaused else { return }
        desiredPaused = nil
        pauseInFlight = true
        client.send(.pause(paused)) { [weak self] status in
            Task { @MainActor in
                guard let self else { return }
                self.pauseInFlight = false
                if let status { self.publish(status) }
                self.sendPauseIfIdle()
            }
        }
    }

    func togglePause() { setPaused(!isPaused) }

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
            let file = try Data(contentsOf: url)
            let json = String(decoding: try SourceProfile.effective(file, source: poseSource), as: UTF8.self)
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

    // MARK: - Profile management

    /// A running app the user can pick as a profile's game (`targetBundleID`).
    struct AppChoice: Hashable {
        var name: String
        var bundleID: String
    }

    /// Regular (Dock) apps running now, for the "Game app" picker.
    static func runningApps() -> [AppChoice] {
        let own = Bundle.main.bundleIdentifier
        let apps = NSWorkspace.shared.runningApplications.compactMap { app -> AppChoice? in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier, id != own else { return nil }
            return AppChoice(name: app.localizedName ?? id, bundleID: id)
        }
        return Array(Set(apps)).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Display name for a bundle ID (running or installed app), falling back to the ID.
    static func appName(for bundleID: String) -> String {
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
           let name = app.localizedName { return name }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return bundleID
    }

    var targetBundleID: String? { settings.targetBundleID }

    /// Creates a profile from an existing one (or the defaults) and selects it.
    /// Returns an error message, or nil on success.
    func createProfile(name rawName: String, basedOn base: String?, bundleID: String?) -> String? {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        guard !name.isEmpty, !name.hasPrefix(".") else { return "Enter a name." }
        guard !profiles.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else {
            return "A profile named \(name) already exists."
        }
        let url = Self.profilesDirectory.appendingPathComponent("\(name).json")
        do {
            try FileManager.default.createDirectory(at: Self.profilesDirectory, withIntermediateDirectories: true)
            var root: [String: Any]
            if let base {
                let data = try Data(contentsOf: Self.profilesDirectory.appendingPathComponent("\(base).json"))
                root = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
            } else {
                root = try JSONSerialization.jsonObject(with: Data(HeadLinkCore.Settings().jsonString().utf8)) as? [String: Any] ?? [:]
            }
            root["targetBundleID"] = bundleID
            let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: url, options: .withoutOverwriting)
        } catch {
            return error.localizedDescription
        }
        refreshProfiles()
        select(name)
        return nil
    }

    /// Sets which app the current profile tracks in (nil = any app).
    func setTargetApp(_ bundleID: String?) {
        editSelectedProfile { $0["targetBundleID"] = bundleID }
    }

    /// Moves the current profile to the Trash and selects another one.
    func deleteSelectedProfile() {
        guard let name = selectedProfile else { return }
        let url = Self.profilesDirectory.appendingPathComponent("\(name).json")
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        } catch {
            message = "\(name).json: \(error.localizedDescription)"
            return
        }
        refreshProfiles()
        selectedProfile = nil
        if let first = profiles.first { select(first) } else { UserDefaults.standard.removeObject(forKey: "profile") }
    }

    /// Changes keys of the current profile's JSON, keeping the rest, then reloads it.
    private func editSelectedProfile(_ change: (inout [String: Any]) -> Void) {
        guard let name = selectedProfile else { return }
        let url = Self.profilesDirectory.appendingPathComponent("\(name).json")
        do {
            var root = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] ?? [:]
            change(&root)
            let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: url, options: .atomic)
            loadSelectedProfile()
        } catch {
            message = "\(name).json: \(error.localizedDescription)"
        }
    }

    /// First launch (e.g. after the installer package): copy the bundled profiles into the user's
    /// profiles folder. Only when that folder does not exist yet, so deleted profiles stay deleted.
    static func installDefaultProfiles() {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: profilesDirectory.path),
              let bundled = Bundle.main.url(forResource: "profiles", withExtension: nil),
              let files = try? fm.contentsOfDirectory(at: bundled, includingPropertiesForKeys: nil)
        else { return }
        try? fm.createDirectory(at: profilesDirectory, withIntermediateDirectories: true)
        for file in files where file.pathExtension == "json" {
            try? fm.copyItem(at: file, to: profilesDirectory.appendingPathComponent(file.lastPathComponent))
        }
    }

    func openProfilesFolder() {
        try? FileManager.default.createDirectory(at: Self.profilesDirectory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(Self.profilesDirectory)
    }

    var isLaunchAtLoginOn: Bool { optimisticLaunchAtLogin ?? launchAtLogin }

    func setLaunchAtLogin(_ on: Bool) {
        optimisticLaunchAtLogin = on
        optimisticLaunchAtLoginTask?.cancel()
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            message = "Launch at login: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
        if launchAtLogin == on {
            optimisticLaunchAtLogin = nil
        } else {
            // The system did not take it (or needs approval): fall back to the real state.
            optimisticLaunchAtLoginTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled else { return }
                self?.optimisticLaunchAtLogin = nil
            }
        }
    }

    // MARK: - Joystick button bindings (Controls pane)

    /// Joystick / HOTAS / gamepad names seen since launch.
    @Published private(set) var controllers: [String] = []
    /// Action waiting for a button press in the Controls pane, or nil.
    @Published private(set) var bindingAction: ButtonAction?
    private var bindingTimeout: Task<Void, Never>?
    /// The release of the button just bound, so it does not also trigger its new action.
    private var swallowRelease: (String, Int)?

    enum ButtonAction: String, CaseIterable, Identifiable {
        case recenter, pause, precision
        var id: String { rawValue }
        /// Profile JSON key.
        var key: String { rawValue + "Button" }
    }

    func binding(for action: ButtonAction) -> Settings.ButtonBinding? {
        switch action {
        case .recenter: settings.recenterButton
        case .pause: settings.pauseButton
        case .precision: settings.precisionButton
        }
    }

    /// Waits for the next joystick button press (up to 15 s) and saves it for `action`.
    func startBinding(_ action: ButtonAction) {
        bindingAction = action
        bindingTimeout?.cancel()
        bindingTimeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard !Task.isCancelled else { return }
            self?.bindingAction = nil
        }
    }

    func cancelBinding() {
        bindingTimeout?.cancel()
        bindingAction = nil
    }

    func clearBinding(_ action: ButtonAction) {
        editSelectedProfile { $0[action.key] = nil }
    }

    private func bind(_ action: ButtonAction, device: String, button: Int) {
        cancelBinding()
        swallowRelease = (device, button)
        NSSound(named: "Tink")?.play()
        editSelectedProfile { root in
            // One button, one action: take it away from any other action.
            for other in ButtonAction.allCases where other != action {
                if let b = root[other.key] as? [String: Any], b["button"] as? Int == button,
                   (b["device"] as? String).map({ $0.isEmpty || device.localizedCaseInsensitiveContains($0) }) ?? true {
                    root[other.key] = nil
                }
            }
            root[action.key] = ["device": device, "button": button]
        }
    }

    // MARK: - Internals

    private func handleButton(device: String, button: Int, pressed: Bool) {
        if let action = bindingAction {
            // Binding mode: the press is the answer, not a command.
            if pressed { bind(action, device: device, button: button) }
            return
        }
        if let swallow = swallowRelease, swallow == (device, button), !pressed {
            swallowRelease = nil
            return
        }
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

    /// Head zoom switch, optimistic like `isPaused` (the poll would flash the old value).
    var isZoomOn: Bool? {
        guard let current = status?.zoomOn else { return optimisticZoom }
        return optimisticZoom ?? current
    }

    func setZoom(_ on: Bool) {
        optimisticZoom = on
        optimisticZoomTask?.cancel()
        optimisticZoomTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            self?.optimisticZoom = nil
        }
        desiredZoom = on
        sendZoomIfIdle()
    }

    /// One zoom command at a time, like `sendPauseIfIdle`: the last choice is sent last.
    private func sendZoomIfIdle() {
        guard !zoomInFlight, let on = desiredZoom else { return }
        desiredZoom = nil
        zoomInFlight = true
        client.send(.zoom(on)) { [weak self] status in
            Task { @MainActor in
                guard let self else { return }
                self.zoomInFlight = false
                if let status {
                    self.publish(status)
                    // Quiet cue: brighter for on, softer for off.
                    let sound = NSSound(named: on ? "Tink" : "Pop")
                    sound?.volume = 0.3
                    sound?.play()
                }
                self.sendZoomIfIdle()
            }
        }
    }

    func toggleZoom() { setZoom(!(isZoomOn ?? true)) }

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
                self.updateCameraRunning(paused: status?.paused == true)
            }
        }
    }

    private func publish(_ new: ControlStatus?) {
        if openMenus > 0 { heldStatus = .some(new) } else { status = new }
    }

    private func menuClosed() {
        openMenus = max(0, openMenus - 1)
        guard openMenus == 0 else { return }
        let updates = heldSourceUpdates
        heldSourceUpdates.removeAll()
        updates.forEach { $0() }
        guard let held = heldStatus else { return }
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
