import SwiftUI

@main
struct HeadLinkMenuApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            if let countdown = model.countdown {
                Text("\(countdown)")
            } else {
                Image(systemName: model.iconName)
            }
        }
    }
}

struct MenuContent: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Text(model.title)
        if let sender = model.status?.sender {
            Text("iPhone: \(sender)")
        }
        if let message = model.message {
            Text(message)
        }
        if let problem = model.mouseWatchProblem {
            Text(problem)
        }
        if model.status?.receiving != true, let rejected = model.status?.rejected {
            Text("Ignored: \(rejected)")
        }

        Divider()

        Button("Recenter (⌃⌥C)") { model.recenter() }
        Button(model.status?.paused == true ? "Resume (⌃⌥P)" : "Pause (⌃⌥P)") { model.togglePause() }
            .disabled(model.status?.engineRunning != true)
        if let zoomOn = model.status?.zoomOn {
            Button(zoomOn ? "Head Zoom: On (hold recenter button)" : "Head Zoom: Off (hold recenter button)") { model.toggleZoom() }
        }

        Divider()

        Menu("Profile: \(model.selectedProfile ?? "none")") {
            ForEach(model.profiles, id: \.self) { name in
                Button {
                    model.select(name)
                } label: {
                    if name == model.selectedProfile {
                        Label(name, systemImage: "checkmark")
                    } else {
                        Text(name)
                    }
                }
            }
            if model.profiles.isEmpty {
                Text("No profiles found")
            }
        }
        Button("Reload Profile") {
            model.refreshProfiles()
            model.loadSelectedProfile()
        }
        Button("Open Profiles Folder") { model.openProfilesFolder() }
        Button(model.pairing == nil ? "Pair iPhone… (off)" : "Pair iPhone… (on)") { model.openPairing() }
        Button("Pointing Test…") { model.openPointingTest() }
            .disabled(model.status?.engineRunning != true)
        Button("Gaze Test…") { model.openGazeTest() }
            .disabled(model.status?.engineRunning != true)
        Button("Record 10 s Trace (5 s countdown)") { model.record() }
            .disabled(model.status?.engineRunning != true || model.status?.recording == true || model.countdown != nil)

        Divider()

        Button(model.launchAtLogin ? "✓ Launch at Login" : "Launch at Login") { model.toggleLaunchAtLogin() }
        Button("Quit HeadLink") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }
}
