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

extension Settings.ButtonBinding {
    public func matches(device: String, button: Int) -> Bool {
        guard button == self.button else { return false }
        guard let wanted = self.device, !wanted.isEmpty else { return true }
        return device.localizedCaseInsensitiveContains(wanted)
    }
}
