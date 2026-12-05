import Foundation
import VirtualHIDBridge

/// Relative mouse motion through Karabiner's virtual HID pointing device.
/// GFN ignores synthetic CGEvents but accepts this (verified 2026-11-16).
/// Requires root and Karabiner-DriverKit-VirtualHIDDevice (install.sh installs it, or Karabiner-Elements provides it).
public final class MouseOutput {
    public init() {}

    public static var isRoot: Bool { geteuid() == 0 }

    /// Status from the bridge, or the reason of the last failed `start()`.
    public var status: String { lastFailure ?? String(cString: vhid_status()) }
    private var lastFailure: String?
    public var isReady: Bool { vhid_pointing_ready() }

    /// Connects and waits until the virtual pointing device is ready.
    /// - Returns: false on timeout (see `status` for the reason).
    public func start(timeout: TimeInterval = 5) -> Bool {
        vhid_start()
        let deadline = Date().addingTimeInterval(timeout)
        while !vhid_pointing_ready() && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if vhid_pointing_ready() { return true }
        // Tear down now: leaving the C++ dispatcher alive crashes on exit().
        let reason = status
        vhid_stop()
        lastFailure = reason
        return false
    }

    /// Largest motion sent in one call (counts per axis): each 127 counts is one HID report,
    /// so an absurd delta must not turn into thousands of reports.
    public static let maxStep = 4000

    public func move(dx: Int, dy: Int) {
        guard dx != 0 || dy != 0 else { return }
        let cap = Self.maxStep
        vhid_move(Int32(min(max(dx, -cap), cap)), Int32(min(max(dy, -cap), cap)))
    }

    /// Vertical wheel steps (positive = wheel up).
    public func scroll(_ steps: Int) {
        guard steps != 0 else { return }
        vhid_scroll(Int32(min(max(steps, -127), 127)))
    }

    /// Starts the virtual keyboard (for `tapKeys`). Waits until it is ready.
    /// - Returns: false on timeout.
    @discardableResult
    public func enableKeyboard(timeout: TimeInterval = 3) -> Bool {
        vhid_keyboard_enable()
        let deadline = Date().addingTimeInterval(timeout)
        while !vhid_keyboard_ready() && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        return vhid_keyboard_ready()
    }

    private let keyQueue = DispatchQueue(label: "headlink.keys")

    /// Taps each key in turn (down ~60 ms, up, short gap; streamed games sample input, so a
    /// very short tap can be missed) on a background queue.
    /// Usages are HID keyboard page codes, see `KeyNames`.
    public func tapKeys(_ usages: [UInt16]) {
        keyQueue.async {
            for usage in usages {
                var u = usage
                vhid_set_keys(&u, 1)
                Thread.sleep(forTimeInterval: 0.06)
                vhid_set_keys(nil, 0)
                Thread.sleep(forTimeInterval: 0.06)
            }
        }
    }

    /// Mouse buttons reported as held (bit 0 = left, 1 = right, 2 = middle); 0 releases.
    public func setButtons(_ mask: UInt32) {
        vhid_set_buttons(mask)
    }

    public func stop() {
        vhid_stop()
    }
}

/// Readable key names -> HID keyboard page (0x07) usages, for `Settings.recenterKeys`.
public enum KeyNames {
    public static let table: [String: UInt16] = {
        var t: [String: UInt16] = [
            "return": 0x28, "escape": 0x29, "tab": 0x2B, "spacebar": 0x2C,
            "keypad_slash": 0x54, "keypad_asterisk": 0x55, "keypad_hyphen": 0x56,
            "keypad_plus": 0x57, "keypad_enter": 0x58, "keypad_0": 0x62, "keypad_period": 0x63,
            "home": 0x4A, "page_up": 0x4B, "end": 0x4D, "page_down": 0x4E,
        ]
        for (i, c) in "abcdefghijklmnopqrstuvwxyz".enumerated() { t[String(c)] = 0x04 + UInt16(i) }
        for i in 1...9 {
            t[String(i)] = 0x1E + UInt16(i - 1)
            t["keypad_\(i)"] = 0x59 + UInt16(i - 1)
        }
        t["0"] = 0x27
        for i in 1...12 { t["f\(i)"] = 0x3A + UInt16(i - 1) }
        return t
    }()

    /// Usage for a name (case-insensitive), nil if unknown.
    public static func usage(_ name: String) -> UInt16? {
        table[name.lowercased()]
    }
}
