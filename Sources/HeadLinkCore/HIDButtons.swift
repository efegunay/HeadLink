import Foundation
import IOKit.hid

/// Reads buttons of joysticks / HOTAS / gamepads via IOHIDManager.
/// Non-exclusive: GFN still receives the same device, so the chosen button
/// should be unbound in the game.
public final class HIDButtonMonitor {
    /// Called on the main run loop: (device product name, HID button number, pressed).
    public var onButton: ((String, Int, Bool) -> Void)?
    /// Called when a matching device appears.
    public var onDevice: ((String) -> Void)?

    private let manager: IOHIDManager

    public init() {
        manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let usages = [kHIDUsage_GD_Joystick, kHIDUsage_GD_GamePad, kHIDUsage_GD_MultiAxisController]
        let matches = usages.map {
            [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey: $0] as [String: Any]
        }
        IOHIDManagerSetDeviceMatchingMultiple(manager, matches as CFArray)
    }

    public func start() {
        let context = Unmanaged.passUnretained(self).toOpaque()

        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            guard let context else { return }
            let me = Unmanaged<HIDButtonMonitor>.fromOpaque(context).takeUnretainedValue()
            me.onDevice?(HIDButtonMonitor.name(of: device))
        }, context)

        IOHIDManagerRegisterInputValueCallback(manager, { context, _, _, value in
            guard let context else { return }
            let element = IOHIDValueGetElement(value)
            guard IOHIDElementGetUsagePage(element) == UInt32(kHIDPage_Button) else { return }
            let me = Unmanaged<HIDButtonMonitor>.fromOpaque(context).takeUnretainedValue()
            let device = IOHIDElementGetDevice(element)
            me.onButton?(HIDButtonMonitor.name(of: device),
                         Int(IOHIDElementGetUsage(element)),
                         IOHIDValueGetIntegerValue(value) != 0)
        }, context)

        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    private static func name(of device: IOHIDDevice) -> String {
        (IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String) ?? "unknown device"
    }

    deinit {
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    }
}

/// Tells when a *physical* mouse or trackpad is used (moved, clicked, scrolled).
/// Our own output arrives through Karabiner's virtual pointing device and is ignored.
public final class MouseActivityMonitor {
    /// Called on the main run loop with the device name, at most every `interval` seconds.
    public var onActivity: ((String) -> Void)?
    public var interval = 0.1

    private let manager: IOHIDManager
    private var lastFire = 0.0
    /// Device -> name, or nil for virtual devices (property lookups are too slow per event).
    private var names: [IOHIDDevice: String?] = [:]

    public init() {
        manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matches = [kHIDUsage_GD_Mouse, kHIDUsage_GD_Pointer].map {
            [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey: $0] as [String: Any]
        }
        IOHIDManagerSetDeviceMatchingMultiple(manager, matches as CFArray)
    }

    /// - Returns: false if no physical pointing device can be read.
    @discardableResult
    public func start() -> Bool {
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterInputValueCallback(manager, { context, _, _, value in
            guard let context else { return }
            let me = Unmanaged<MouseActivityMonitor>.fromOpaque(context).takeUnretainedValue()
            let now = ProcessInfo.processInfo.systemUptime
            guard now - me.lastFire >= me.interval else { return }
            let element = IOHIDValueGetElement(value)
            // Motion, wheel and buttons only: some mice also expose keyboard/vendor collections.
            let page = IOHIDElementGetUsagePage(element)
            guard page == UInt32(kHIDPage_GenericDesktop) || page == UInt32(kHIDPage_Button) else { return }
            // Relative axes report 0 when idle; a button release still counts as use.
            guard page == UInt32(kHIDPage_Button) || IOHIDValueGetIntegerValue(value) != 0 else { return }
            guard let name = me.name(of: IOHIDElementGetDevice(element)) else { return }
            me.lastFire = now
            me.onActivity?(name)
        }, context)
        // Common modes: keep watching while a menu is open.
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        // The result covers all matched devices at once and fails if any single one is seized
        // (e.g. a keyboard Karabiner grabbed), so ask per device instead: see `devices()`.
        IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        return devices().contains { $0.usable }
    }

    /// Physical pointing devices and whether we can read them (false: seized by another
    /// program, or Input Monitoring not granted). For diagnostics.
    public func devices() -> [(name: String, usable: Bool)] {
        let all = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? []
        return all.compactMap { device in
            guard let name = name(of: device) else { return nil }
            return (name, IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess)
        }.sorted { $0.name < $1.name }
    }

    /// nil for virtual devices (Karabiner re-emits our own output there).
    private func name(of device: IOHIDDevice) -> String? {
        if let known = names[device] { return known }
        let name = (IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String) ?? "unknown device"
        let result: String? = name.localizedCaseInsensitiveContains("Karabiner") ? nil : name
        names[device] = result
        return result
    }

    deinit {
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    }
}

extension Settings.ButtonBinding {
    public func matches(device: String, button: Int) -> Bool {
        guard button == self.button else { return false }
        guard let wanted = self.device, !wanted.isEmpty else { return true }
        return device.localizedCaseInsensitiveContains(wanted)
    }
}
