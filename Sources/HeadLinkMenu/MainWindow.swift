import AppKit
import Combine
import SwiftUI
import HeadLinkCore

/// The HeadLink window (menu: "Open HeadLink…"), laid out like System Settings:
/// a sidebar of panes and grouped forms. The menu bar menu stays as the quick way in.
@MainActor
final class MainWindowController {
    private var window: NSWindow?

    func show(model: AppModel) {
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 540),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.title = "HeadLink"
            window.titlebarAppearsTransparent = true
            window.toolbarStyle = .unified
            window.minSize = NSSize(width: 680, height: 460)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: MainView(model: model))
            window.center()
            window.setFrameAutosaveName("HeadLinkMain")
            self.window = window
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

enum MainTab: String, CaseIterable, Identifiable {
    case status, tuning, controls, iPhone, developer
    var id: Self { self }

    var title: String {
        switch self {
        case .status: "Overview"
        case .tuning: "Tuning"
        case .controls: "Controls"
        case .iPhone: "iPhone"
        case .developer: "Developer"
        }
    }

    var icon: String {
        switch self {
        case .status: "gauge.with.dots.needle.67percent"
        case .tuning: "slider.horizontal.3"
        case .controls: "gamecontroller"
        case .iPhone: "iphone"
        case .developer: "hammer"
        }
    }

    var tint: Color {
        switch self {
        case .status: .blue
        case .tuning: .orange
        case .controls: .purple
        case .iPhone: .green
        case .developer: .gray
        }
    }
}

struct MainView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        NavigationSplitView {
            List(selection: Binding<MainTab?>(get: { model.mainTab },
                                              set: { if let tab = $0 { model.mainTab = tab } })) {
                ForEach(MainTab.allCases) { tab in
                    Label {
                        Text(tab.title)
                    } icon: {
                        SettingsIcon(symbol: tab.icon, tint: tab.tint)
                    }
                    .tag(tab)
                }
            }
            .navigationSplitViewColumnWidth(190)
        } detail: {
            detail
                .navigationTitle(model.mainTab.title)
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch model.mainTab {
        case .status:
            OverviewPane(model: model)
        case .tuning:
            TuningView(model: model, tuning: model.tuning, joystick: model.joystickTuning)
                // New sliders for another profile or the other source's settings.
                .id("\(model.selectedProfile ?? "")|\(model.poseSource.rawValue)")
                .onAppear { model.beginTuning() }
        case .controls:
            ControlsPane(model: model)
                .onDisappear { model.cancelBinding() }
        case .iPhone:
            PairingView(model: model)
        case .developer:
            DeveloperPane(model: model)
        }
    }
}

/// White symbol on a tinted rounded square, as in System Settings' sidebar.
struct SettingsIcon: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 20
    /// Set when the icon carries meaning of its own; next to text it is decorative.
    var accessibilityLabel: String? = nil

    var body: some View {
        if let accessibilityLabel {
            icon.accessibilityLabel(Text(accessibilityLabel))
        } else {
            icon.accessibilityHidden(true)
        }
    }

    private var icon: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.55, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(tint.gradient, in: RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
    }
}

/// Written state and its tint, shared by Overview and the menu bar panel. The title next to
/// the icon always says the same thing, so color is never the only cue.
@MainActor
enum StatusStyle {
    static func tint(for model: AppModel) -> Color {
        guard let status = model.status, status.engineRunning, status.error == nil else { return .red }
        if model.isPaused || status.suspended || !status.active { return .orange }
        return status.receiving ? .green : .gray
    }
}

/// Warning line shared by Overview and the menu bar panel.
struct NoticeRow: View {
    let text: String
    var font: Font = .body

    var body: some View {
        Label {
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                .symbolRenderingMode(.multicolor)
                .accessibilityHidden(true)
        }
        .font(font)
    }
}

struct OverviewPane: View {
    @ObservedObject var model: AppModel
    @State private var showingNewProfile = false
    @State private var confirmingDelete = false
    /// Running apps cached until the pane appears, the profile changes or an app launches:
    /// recomputing the list on every 0.5 s status update closes an open "Game app" menu.
    @State private var runningApps: [AppModel.AppChoice] = []
    /// The profile's game app, cached so a name lookup does not run on every update.
    @State private var targetApp: AppModel.AppChoice?

    /// Cached running apps, plus the profile's current game when it is not running.
    private var appChoices: [AppModel.AppChoice] {
        var apps = runningApps
        if let target = model.targetBundleID, !apps.contains(where: { $0.bundleID == target }) {
            apps.insert(targetApp ?? .init(name: target, bundleID: target), at: 0)
        }
        return apps
    }

    var body: some View {
        Form {
            Section {
                // Actions on their own line: beside the status text they truncate in a narrow window.
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 14) {
                        SettingsIcon(symbol: model.iconName, tint: StatusStyle.tint(for: model), size: 44,
                                     accessibilityLabel: "Status")
                        VStack(alignment: .leading, spacing: 3) {
                            Text(model.title).font(.title3.weight(.semibold))
                            Text(subtitle)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    HStack(spacing: 8) {
                        Button {
                            model.recenter()
                        } label: {
                            Label("Recenter", systemImage: "scope")
                        }
                        Button {
                            model.setPaused(!model.isPaused)
                        } label: {
                            Label(model.isPaused ? "Resume" : "Pause",
                                  systemImage: model.isPaused ? "play.fill" : "pause.fill")
                        }
                        .disabled(model.status?.engineRunning != true)
                    }
                    .controlSize(.large)
                    Text("Look straight at the screen first when you recenter · ⌃⌥C / ⌃⌥P")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                ForEach(notices, id: \.self) { NoticeRow(text: $0) }
                if let update = model.availableUpdate {
                    LabeledContent {
                        Button("Download") { model.openUpdate() }
                    } label: {
                        Label("HeadLink \(update.version) is available", systemImage: "arrow.down.circle.fill")
                        Text("You have \(AppModel.appVersion)")
                    }
                }
            }

            Section {
                Picker(selection: Binding(get: { model.poseSource }, set: { model.setPoseSource($0) })) {
                    Text("iPhone").tag(AppModel.PoseSource.iPhone)
                    Text("Mac Camera (Experimental)").tag(AppModel.PoseSource.camera)
                    if AppModel.airpodsSupported {
                        Text("AirPods (Experimental)").tag(AppModel.PoseSource.airpods)
                    }
                } label: {
                    Text("Source")
                }
                // Own row: a wrapping subtitle inside the picker label makes the grouped
                // Form clip the row's top (macOS 26).
                Text(sourceDetail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if model.poseSource == .camera {
                    Picker("Camera", selection: Binding(get: { model.cameraID ?? model.cameras.first?.id ?? "" },
                                                        set: { model.setCamera($0) })) {
                        ForEach(model.cameras) { Text($0.name).tag($0.id) }
                    }
                    .onAppear { model.refreshCameras() }
                    if let error = model.cameraError {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .symbolRenderingMode(.multicolor)
                    } else {
                        LabeledContent("Face", value: model.cameraPaused ? "Paused (camera off)"
                                       : model.cameraFaceVisible ? "Visible" : "Not found")
                        if let fps = model.cameraFPS, !model.cameraPaused {
                            LabeledContent("Frame rate", value: "\(fps) fps")
                        }
                    }
                }
                if model.poseSource == .airpods {
                    if let error = model.airpodsError {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .symbolRenderingMode(.multicolor)
                    } else {
                        LabeledContent("Headphones", value: model.airpodsConnected ? "Connected" : "Not connected")
                        if model.airpodsConnected, let rate = model.airpodsRate {
                            LabeledContent("Update rate", value: "\(rate) Hz")
                        }
                        if !model.airpodsConnected {
                            Text("Connect AirPods Pro, AirPods (3rd generation or later), AirPods Max or Beats with head tracking, wear them, and make them the Mac's sound output: they only send motion while they play audio for this Mac.")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
                if let zoomOn = model.isZoomOn {
                    Toggle("Head zoom", isOn: Binding(get: { model.isZoomOn ?? zoomOn },
                                                      set: { model.setZoom($0) }))
                }
            } header: {
                Text("Head Tracking")
            }

            Section {
                if model.profiles.isEmpty {
                    LabeledContent("Game profile", value: "None found")
                } else {
                    Picker("Game profile", selection: Binding(get: { model.selectedProfile ?? "" },
                                                              set: { model.select($0) })) {
                        ForEach(model.profiles, id: \.self) { Text($0).tag($0) }
                    }
                }
                if model.selectedProfile != nil {
                    Picker(selection: Binding(get: { model.targetBundleID ?? "" },
                                              set: { model.setTargetApp($0.isEmpty ? nil : $0) })) {
                        Text("Any app").tag("")
                        Divider()
                        ForEach(appChoices, id: \.bundleID) { Text($0.name).tag($0.bundleID) }
                    } label: {
                        Text("Game app")
                        Text("Tracking runs only while this app is in front")
                    }
                }
                LabeledContent {
                    Menu {
                        Button("New Profile…") { showingNewProfile = true }
                        Button("Delete…") { confirmingDelete = true }
                            .disabled(model.selectedProfile == nil)
                        Divider()
                        Button("Reload") {
                            model.refreshProfiles()
                            model.loadSelectedProfile()
                        }
                        Button("Show in Finder") { model.openProfilesFolder() }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel("Profile actions")
                } label: {
                    Text("Profiles")
                    Text("One per game; new ones start as a copy. Files are JSON you can edit by hand.")
                }
            } header: {
                Text("Profile")
            }

            Section {
                Toggle("Open at login", isOn: Binding(get: { model.isLaunchAtLoginOn },
                                                      set: { model.setLaunchAtLogin($0) }))
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showingNewProfile) {
            NewProfileSheet(model: model, apps: AppModel.runningApps()) { showingNewProfile = false }
        }
        .confirmationDialog("Delete the \(model.selectedProfile ?? "") profile?", isPresented: $confirmingDelete) {
            Button("Move to Trash", role: .destructive) { model.deleteSelectedProfile() }
        } message: {
            Text("You can restore it from the Trash.")
        }
        .onAppear { refreshApps() }
        .onChange(of: model.selectedProfile) { _ in refreshApps() }
        .onChange(of: model.targetBundleID) { _ in refreshApps() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)
            .receive(on: DispatchQueue.main)) { _ in
            refreshApps()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)
            .receive(on: DispatchQueue.main)) { _ in
            refreshApps()
        }
    }

    private func refreshApps() {
        runningApps = AppModel.runningApps()
        targetApp = model.targetBundleID.map {
            .init(name: AppModel.appName(for: $0), bundleID: $0)
        }
    }

    private var sourceDetail: String {
        switch model.poseSource {
        case .iPhone: return "Face ID camera, most precise"
        case .camera: return "Experimental: not yet tested in games. iPhone gives smoother, faster tracking."
        case .airpods: return "Experimental: not yet tested in games. Head turn and tilt only, no lean or zoom."
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if let sender = model.status?.sender {
            // Camera and AirPods send from this Mac: the address says nothing.
            parts.append(model.poseSource == .iPhone ? "iPhone \(sender)" : model.poseSourceName)
        }
        parts.append(model.networkSummary)
        return parts.joined(separator: " · ")
    }

    private var notices: [String] {
        [model.message, model.mouseWatchProblem, model.airpodsCallWarning,
         model.status?.receiving != true ? model.status?.rejected.map { "Ignored: \($0)" } : nil]
            .compactMap { $0 }
    }
}

/// Joystick / HOTAS buttons for recenter, pause and precision: press to bind, saved in the profile.
struct ControlsPane: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section {
                ForEach(AppModel.ButtonAction.allCases) { action in
                    LabeledContent {
                        HStack {
                            if model.bindingAction == action {
                                Text("Press a button…").foregroundStyle(.tint)
                                Button("Cancel") { model.cancelBinding() }
                            } else {
                                Text(describe(model.binding(for: action))).foregroundStyle(.secondary)
                                Button("Set…") { model.startBinding(action) }
                                Button("Clear") { model.clearBinding(action) }
                                    .disabled(model.binding(for: action) == nil)
                            }
                        }
                    } label: {
                        Text(title(action))
                        Text(detail(action))
                    }
                }
            } header: {
                Text("Joystick buttons")
            } footer: {
                Text(footer)
            }

            Section("Keyboard") {
                LabeledContent("Recenter", value: "⌃⌥C")
                LabeledContent("Pause", value: "⌃⌥P")
                LabeledContent("Faster / slower", value: "⌃⌥↑ / ⌃⌥↓")
            }
        }
        .formStyle(.grouped)
        .disabled(model.selectedProfile == nil)
    }

    private var footer: String {
        let found = model.controllers.isEmpty
            ? "No joystick, HOTAS or gamepad found yet. Connect one and press a button."
            : "Found: " + model.controllers.joined(separator: ", ") + "."
        let profile = model.selectedProfile.map { "Saved in the \($0) profile. " } ?? ""
        return "\(found) \(profile)The game sees these buttons too, so pick ones that do nothing in the game."
    }

    private func title(_ action: AppModel.ButtonAction) -> String {
        switch action {
        case .recenter: "Recenter"
        case .pause: "Pause"
        case .precision: "Precision"
        }
    }

    private func detail(_ action: AppModel.ButtonAction) -> String {
        switch action {
        case .recenter: "Press to look straight ahead again"
        case .pause: "Press to stop or resume head tracking"
        case .precision: "Hold for finer head control while aiming"
        }
    }

    private func describe(_ binding: HeadLinkCore.Settings.ButtonBinding?) -> String {
        guard let binding else { return "Not set" }
        let device = binding.device.flatMap { $0.isEmpty ? nil : $0 } ?? "Any controller"
        return "\(device), button \(binding.button)"
    }
}

struct DeveloperPane: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section {
                row("Pointing test", detail: "Target practice to compare settings", button: "Open…") {
                    model.openPointingTest()
                }
                row("Trace", detail: "Records 10 s of packets after a 5 s countdown, for latency analysis",
                    button: "Record") { model.record() }
                    .disabled(model.status?.recording == true || model.countdown != nil)
            } footer: {
                Text("Tools for tuning and measuring HeadLink itself. Not needed for playing.")
            }
            Section {
                row("Gaze test", detail: "Eye tracking calibration", button: "Open…") { model.openGazeTest() }
            } header: {
                Text("Experimental")
            }
        }
        .formStyle(.grouped)
        .disabled(model.status?.engineRunning != true)
    }

    private func row(_ title: String, detail: String, button: String,
                     action: @escaping () -> Void) -> some View {
        LabeledContent {
            Button(button, action: action)
        } label: {
            Text(title)
            Text(detail)
        }
    }
}

/// "New Profile…": name, starting point and game app.
struct NewProfileSheet: View {
    @ObservedObject var model: AppModel
    let apps: [AppModel.AppChoice]
    let close: () -> Void
    @State private var name = ""
    @State private var base: String = ""
    @State private var bundleID: String = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                Section {
                    TextField("Name", text: $name, prompt: Text("e.g. il2"))
                    Picker("Start from", selection: $base) {
                        Text("Default settings").tag("")
                        Divider()
                        ForEach(model.profiles, id: \.self) { Text($0).tag($0) }
                    }
                    Picker(selection: $bundleID) {
                        Text("Any app").tag("")
                        Divider()
                        ForEach(apps, id: \.bundleID) { Text($0.name).tag($0.bundleID) }
                    } label: {
                        Text("Game app")
                        Text("Open the game (or GeForce NOW) first to see it here")
                    }
                } header: {
                    Text("New Profile")
                } footer: {
                    if let error { Text(error).foregroundStyle(.red) }
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel", action: close)
                    .keyboardShortcut(.cancelAction)
                Button("Create") {
                    error = model.createProfile(name: name, basedOn: base.isEmpty ? nil : base,
                                                bundleID: bundleID.isEmpty ? nil : bundleID)
                    if error == nil { close() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 440)
        .onAppear {
            base = model.selectedProfile ?? ""
            bundleID = model.targetBundleID ?? ""
        }
    }
}
