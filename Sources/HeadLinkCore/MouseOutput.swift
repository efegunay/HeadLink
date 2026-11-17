import Foundation
import VirtualHIDBridge

/// Relative mouse motion through Karabiner's virtual HID pointing device.
/// GFN ignores synthetic CGEvents but accepts this (verified 2026-11-16).
/// Requires root and Karabiner-DriverKit-VirtualHIDDevice (installed with Karabiner-Elements).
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

    public func move(dx: Int, dy: Int) {
        guard dx != 0 || dy != 0 else { return }
        vhid_move(Int32(clamping: dx), Int32(clamping: dy))
    }

    /// Mouse buttons reported as held (bit 0 = left, 1 = right, 2 = middle); 0 releases.
    public func setButtons(_ mask: UInt32) {
        vhid_set_buttons(mask)
    }

    public func stop() {
        vhid_stop()
    }
}
