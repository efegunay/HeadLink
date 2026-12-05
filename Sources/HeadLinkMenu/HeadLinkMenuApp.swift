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

/// Quick menu under the menu bar icon; the full controls are in the HeadLink window.
struct MenuContent: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Text(model.title)
        if model.status?.receiving == true {
            Text(model.networkSummary)
        }
        if let source = model.sourceSummary {
            Text(source)
        }
        if let message = model.message {
            Text(message)
        }
        // Short lines: a menu is as wide as its longest item. Details are in the HeadLink window.
        if model.mouseWatchProblem != nil {
            Text("Mouse pause off: needs Input Monitoring")
        }
        if model.airpodsCallWarning != nil {
            Text("AirPods in call mode: tracking is choppy")
        }
        if model.status?.receiving != true, let rejected = model.status?.rejected {
            Text("Ignored: \(rejected)")
        }

        Divider()

        Button("Recenter (⌃⌥C)") { model.recenter() }
        Button(model.status?.paused == true ? "Resume (⌃⌥P)" : "Pause (⌃⌥P)") { model.togglePause() }
            .disabled(model.status?.engineRunning != true)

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

        Divider()

        if let update = model.availableUpdate {
            Button("Update Available: \(update.version)…") { model.openUpdate() }
        }
        Button("Open HeadLink…") { model.openMainWindow() }
        Button("Quit HeadLink") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }
}
