import AppKit
import SwiftUI

/// Menu bar item with a Control Center-style drop-down.
///
/// Not `MenuBarExtra(.window)`: that panel can make HeadLink the active app, and output follows
/// the frontmost app (`targetBundleID`). A non-activating panel takes the keyboard while it is
/// open but leaves the game (or HeadLink's own window) active, like a menu.
@MainActor
final class StatusItemController: NSObject, NSWindowDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    /// Builds the panel's content; `close` dismisses it like choosing a menu item.
    private let content: (_ close: @escaping () -> Void) -> AnyView
    private(set) var panel: NSPanel?
    private var clickMonitor: Any?
    /// The popup menu last opened from the panel (the profile picker).
    private weak var menu: NSMenu?
    /// HeadLink's key window before the panel opened (nil while another app is active).
    private weak var previousKeyWindow: NSWindow?
    /// Top-left corner of the open panel: it grows and shrinks downwards.
    private var anchor = NSPoint.zero

    init(content: @escaping (_ close: @escaping () -> Void) -> AnyView) {
        self.content = content
        super.init()
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        NotificationCenter.default.addObserver(self, selector: #selector(menuBeganTracking),
                                               name: NSMenu.didBeginTrackingNotification, object: nil)
    }

    /// Icon, or the trace countdown as text.
    func setLabel(symbol: String, text: String?) {
        guard let button = item.button else { return }
        let image = text == nil ? NSImage(systemSymbolName: symbol, accessibilityDescription: "HeadLink") : nil
        image?.isTemplate = true
        button.image = image
        button.title = text ?? ""
    }

    @objc func toggle() {
        if panel == nil { open() } else { close() }
    }

    private func open() {
        guard let button = item.button, let buttonRect, let screen = button.window?.screen ?? NSScreen.main
        else { return }
        previousKeyWindow = NSApp.isActive ? NSApp.keyWindow : nil

        let panel = DropDownPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
        panel.level = .statusBar // above full-screen games and the floating test windows
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false // HeadLink is normally not the active app
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.close() }

        let hosting = NSHostingView(rootView: content({ [weak self] in self?.close() })
            .fixedSize()
            .background(GeometryReader { [weak self] proxy in
                Color.clear.onChange(of: proxy.size) { size in self?.resize(to: size) }
            })
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top))
        let size = NSHostingView(rootView: content({}).fixedSize()).fittingSize
        hosting.sizingOptions = [] // `resize` sizes the window, keeping its top edge

        let background = NSVisualEffectView()
        background.material = .popover
        background.state = .active
        background.maskImage = Self.roundedMask(radius: 12)
        hosting.frame = background.bounds
        hosting.autoresizingMask = [.width, .height]
        background.addSubview(hosting)
        panel.contentView = background

        let visible = screen.visibleFrame
        anchor = NSPoint(x: max(visible.minX + 8, min(buttonRect.minX, visible.maxX - size.width - 8)),
                         y: buttonRect.minY - 5)
        self.panel = panel
        resize(to: size)
        panel.makeKeyAndOrderFront(nil)

        // Clicks in other apps (a click on the icon itself is left to `toggle`).
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                if self?.mouseIsOnButton == false { self?.close() }
            }
        }
        DispatchQueue.main.async { button.highlight(true) } // after the click's own highlighting
    }

    func close() {
        guard let panel else { return }
        self.panel = nil
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        item.button?.highlight(false)
        // An open picker menu would outlive the panel (and hold back status updates).
        menu?.cancelTracking()
        let wasKey = panel.isKeyWindow
        panel.orderOut(nil)
        // Opened over HeadLink's own window or a test: give that one the keyboard back. Another
        // app never lost its active state, so there is nothing to restore for it.
        if wasKey, NSApp.isActive, let previous = previousKeyWindow, previous.isVisible {
            previous.makeKey()
        }
    }

    @objc private func menuBeganTracking(_ note: Notification) {
        if panel != nil { menu = note.object as? NSMenu }
    }

    /// The user moved on to another window (click, ⌘Tab).
    func windowDidResignKey(_ notification: Notification) {
        if !mouseIsOnButton { close() }
    }

    private func resize(to size: CGSize) {
        panel?.setFrame(NSRect(x: anchor.x, y: anchor.y - size.height, width: size.width, height: size.height),
                        display: true)
    }

    private var buttonRect: NSRect? {
        guard let button = item.button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    private var mouseIsOnButton: Bool {
        buttonRect?.insetBy(dx: 0, dy: -1).contains(NSEvent.mouseLocation) == true
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// Borderless panel that can take the keyboard (Escape, ⌘Q) without activating the app.
private final class DropDownPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}
