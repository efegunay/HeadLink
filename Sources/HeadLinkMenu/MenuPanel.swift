import AppKit
import SwiftUI

/// Control Center-style panel under the menu bar icon (hosted by `StatusItemController`).
/// The full controls stay in the HeadLink window; this is the quick way in.
struct MenuPanel: View {
    @ObservedObject var model: AppModel
    /// Dismisses the panel, like choosing a menu item.
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            status
            if !notices.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(notices, id: \.self) { NoticeRow(text: $0, font: .caption) }
                }
            }
            actions
            profilePicker
            Divider()
            footer
        }
        .padding(14)
        .frame(width: 300)
    }

    private var status: some View {
        HStack(alignment: .top, spacing: 11) {
            SettingsIcon(symbol: model.iconName, tint: StatusStyle.tint(for: model), size: 34,
                         accessibilityLabel: "Status")
            VStack(alignment: .leading, spacing: 2) {
                Text(model.title)
                    .font(.headline)
                if model.status?.receiving == true {
                    Text(model.networkSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let source = model.sourceSummary {
                    Text(source)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    /// Same warnings as Overview, in short lines (the full advice is there).
    private var notices: [String] {
        var lines: [String] = []
        if let message = model.message { lines.append(message) }
        if model.mouseWatchProblem != nil { lines.append("Mouse pause off: needs Input Monitoring") }
        if model.airpodsCallWarning != nil { lines.append("AirPods in call mode: tracking is choppy") }
        if model.status?.receiving != true, let rejected = model.status?.rejected {
            lines.append("Ignored: \(rejected)")
        }
        return lines
    }

    private var actions: some View {
        HStack(spacing: 8) {
            PanelActionButton(title: "Recenter", symbol: "scope", hint: "⌃⌥C") {
                // Close first: the game's recenter keys must reach the game, not this panel.
                close()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { model.recenter() }
            }
            PanelActionButton(title: model.isPaused ? "Resume" : "Pause",
                              symbol: model.isPaused ? "play.fill" : "pause.fill",
                              hint: "⌃⌥P") {
                model.setPaused(!model.isPaused)
                close()
            }
            .disabled(model.status?.engineRunning != true)
        }
    }

    private var profilePicker: some View {
        HStack(spacing: 8) {
            Text("Profile")
                .font(.callout)
            Spacer(minLength: 8)
            if model.profiles.isEmpty {
                Text("None found")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                Picker("Profile", selection: Binding(
                    get: { model.selectedProfile ?? model.profiles.first ?? "" },
                    set: { model.select($0) }
                )) {
                    ForEach(model.profiles, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .frame(maxWidth: 190)
                .accessibilityLabel("Profile")
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 1) {
            if let update = model.availableUpdate {
                PanelRowButton(title: "Update Available: \(update.version)…",
                               symbol: "arrow.down.circle.fill", tint: .blue) {
                    close()
                    model.openUpdate()
                }
            }
            PanelRowButton(title: "Open HeadLink…", symbol: "macwindow") {
                close()
                model.openMainWindow()
            }
            PanelRowButton(title: "Quit HeadLink", symbol: "power", hint: "⌘Q",
                           shortcut: KeyboardShortcut(KeyEquivalent("q"), modifiers: .command)) {
                NSApplication.shared.terminate(nil)
            }
        }
    }
}

/// Large Control Center-style button: symbol, title and its keyboard shortcut.
private struct PanelActionButton: View {
    let title: String
    let symbol: String
    let hint: String
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .medium))
                    .accessibilityHidden(true)
                Text(title)
                    .font(.callout.weight(.medium))
                Text(hint)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(fill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .foregroundStyle(isEnabled ? Color.primary : Color.secondary)
        .opacity(isEnabled ? 1 : 0.55)
        .onHover { hovering = $0 }
        .accessibilityLabel(Text("\(title) (\(hint))"))
    }

    private var fill: Color {
        hovering && isEnabled ? Color.primary.opacity(0.12) : Color.primary.opacity(0.06)
    }
}

/// A menu-row style button with an optional shortcut hint, as in Control Center.
private struct PanelRowButton: View {
    let title: String
    let symbol: String
    var tint: Color = .primary
    var hint: String?
    var shortcut: KeyboardShortcut?
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Group {
            if let shortcut {
                button.keyboardShortcut(shortcut)
            } else {
                button
            }
        }
    }

    private var button: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(tint)
                    .frame(width: 18)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.callout)
                Spacer(minLength: 0)
                if let hint {
                    Text(hint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(hovering ? Color.primary.opacity(0.08) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(Text(hint.map { "\(title) (\($0))" } ?? title))
    }
}
