import Combine
import SwiftUI

@main
struct HeadLinkMenuApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        // A scene is required; the app's UI is the status item and `MainWindowController`.
        // Not `Settings { EmptyView() }`: SwiftUI opens that as an empty "HeadLink Settings"
        // window at launch. A menu bar extra that is never inserted shows nothing.
        MenuBarExtra("HeadLink", systemImage: "eye", isInserted: .constant(false)) { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {}
                CommandGroup(replacing: .saveItem) {
                    Button("Close Window") { NSApp.keyWindow?.performClose(nil) }
                        .keyboardShortcut("w")
                }
            }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel?
    private var statusItem: StatusItemController?
    private var labelUpdates: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory) // as LSUIElement, also when run unbundled
        let model = AppModel()
        let statusItem = StatusItemController { close in
            AnyView(MenuPanel(model: model, close: close))
        }
        self.model = model
        self.statusItem = statusItem
        updateLabel()
        // `objectWillChange` fires before the change: read the new values on the next turn.
        labelUpdates = model.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.updateLabel() }
            }
    }

    private func updateLabel() {
        guard let model else { return }
        statusItem?.setLabel(symbol: model.iconName, text: model.countdown.map(String.init))
    }
}
