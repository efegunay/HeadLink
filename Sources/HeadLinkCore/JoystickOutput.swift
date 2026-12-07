import Foundation
import IOKit.hid

/// Absolute joystick axes through the HeadLink Pico (firmware/pico-joystick), which
/// enumerates as an allowlisted Thrustmaster stick so GeForce NOW forwards it.
///
/// The Pico runs in HID-only mode: we write axis frames into the stick's own HID
/// output report (Warthog 044f:0402: report 1, 11 bytes) or feature report
/// (T.Flight Hotas One 044f:b68d: report 0xF2, 63 bytes). Frame: 'a', int16 x LE,
/// int16 y LE. The Pico smooths to 250 Hz and glides to center after 0.5 s of silence.
///
/// The device is opened non-exclusively so GeForce NOW keeps reading it. A real
/// Thrustmaster stick with the same VID:PID is skipped: the Pico's serial number is
/// its 16-hex-digit board id.
///
/// `submit` returns at once: IOHIDDeviceSetReport is a synchronous USB transfer, so the
/// writes run on their own queue and a stalled Pico cannot hold up the engine (poses,
/// recenter, mouse output). Only the newest frame is written; older ones are dropped.
public final class JoystickOutput: @unchecked Sendable {
    public static let vendorID = 0x044F
    public static let warthogPID = 0x0402
    public static let tflightPID = 0xB68D

    public var log: ((String) -> Void)?

    /// Guards `connectedNameValue`, `pending` and `writing` (the rest belongs to `writeQueue`).
    private let lock = NSLock()
    private var connectedNameValue: String?
    private var pending: (x: Int16, y: Int16, now: Double)?
    private var writing = false
    private let writeQueue = DispatchQueue(label: "headlink.joystick", qos: .userInteractive)

    /// Name of the connected Pico; nil while none is found. Safe from any thread.
    public var connectedName: String? {
        lock.lock(); defer { lock.unlock() }
        return connectedNameValue
    }

    private var manager: IOHIDManager?
    private var device: IOHIDDevice?
    private var pid = 0
    private var lastSearch = -Double.infinity
    /// How often to look for the Pico while it is missing (s).
    static let searchInterval = 1.0

    public init() {}

    deinit { close() }

    /// Queues one axis frame (values -32767...32767) and returns at once. If a write is still
    /// in progress the frame replaces any older queued one.
    public func submit(x: Int16, y: Int16, now: Double = ProcessInfo.processInfo.systemUptime) {
        lock.lock()
        pending = (x, y, now)
        let start = !writing
        writing = true
        lock.unlock()
        guard start else { return }
        writeQueue.async { [self] in
            while true {
                lock.lock()
                guard let frame = pending else {
                    writing = false
                    lock.unlock()
                    return
                }
                pending = nil
                lock.unlock()
                send(x: frame.x, y: frame.y, now: frame.now)
            }
        }
    }

    /// Sends one axis frame (values -32767...32767). Finds / re-finds the Pico as needed.
    /// Blocks for the USB transfer; call on `writeQueue` (or in tools / tests).
    /// - Returns: false when no Pico is connected (or the write failed).
    @discardableResult
    func send(x: Int16, y: Int16, now: Double = ProcessInfo.processInfo.systemUptime) -> Bool {
        if device == nil {
            guard now - lastSearch >= Self.searchInterval else { return false }
            lastSearch = now
            connect()
            guard device != nil else { return false }
        }
        guard let device else { return false }
        let frame = Self.frame(x: x, y: y, pid: pid)
        let rc = frame.report.withUnsafeBufferPointer { buf in
            IOHIDDeviceSetReport(device, frame.type, CFIndex(frame.report[0]), buf.baseAddress!, buf.count)
        }
        if rc != kIOReturnSuccess {
            log?(String(format: "joystick lost (0x%08x)", UInt32(bitPattern: rc)))
            close()
            return false
        }
        return true
    }

    /// HID report carrying one axis frame; byte 0 is the report ID.
    static func frame(x: Int16, y: Int16, pid: Int) -> (type: IOHIDReportType, report: [UInt8]) {
        let ux = UInt16(bitPattern: x), uy = UInt16(bitPattern: y)
        let payload: [UInt8] = [UInt8(ascii: "a"), UInt8(ux & 0xFF), UInt8(ux >> 8), UInt8(uy & 0xFF), UInt8(uy >> 8)]
        if pid == tflightPID {
            return (kIOHIDReportTypeFeature, [0xF2] + payload + [UInt8](repeating: 0, count: 63 - payload.count))
        }
        return (kIOHIDReportTypeOutput, [0x01] + payload + [UInt8](repeating: 0, count: 11 - payload.count))
    }

    static func isPicoSerial(_ serial: String?) -> Bool {
        guard let serial, serial.count == 16 else { return false }
        return serial.allSatisfy(\.isHexDigit)
    }

    private func connect() {
        // Fresh manager each search: without a run loop an old one never sees new devices.
        manager = nil
        if manager == nil {
            let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
            IOHIDManagerSetDeviceMatching(m, [kIOHIDVendorIDKey: Self.vendorID] as CFDictionary)
            manager = m
        }
        guard let manager, let set = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else { return }
        let candidates = set.filter { dev in
            let pid = Self.intProperty(dev, kIOHIDProductIDKey)
            return (pid == Self.warthogPID || pid == Self.tflightPID)
                && Self.isPicoSerial(Self.stringProperty(dev, kIOHIDSerialNumberKey))
        }
        // Prefer the Warthog identity: it never clashes with a real T.Flight.
        guard let dev = candidates.min(by: { Self.intProperty($0, kIOHIDProductIDKey) < Self.intProperty($1, kIOHIDProductIDKey) }) else {
            return
        }
        let rc = IOHIDDeviceOpen(dev, IOOptionBits(kIOHIDOptionsTypeNone))
        guard rc == kIOReturnSuccess else {
            log?(String(format: "joystick open failed (0x%08x)", UInt32(bitPattern: rc)))
            return
        }
        device = dev
        pid = Self.intProperty(dev, kIOHIDProductIDKey)
        let name = Self.stringProperty(dev, kIOHIDProductKey) ?? "?"
        let connected = String(format: "%@ 044f:%04x", name, pid)
        lock.lock(); connectedNameValue = connected; lock.unlock()
        log?("joystick connected: \(connected)")
    }

    public func close() {
        if let device { IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone)) }
        device = nil
        lock.lock(); connectedNameValue = nil; lock.unlock()
    }

    private static func intProperty(_ dev: IOHIDDevice, _ key: String) -> Int {
        (IOHIDDeviceGetProperty(dev, key as CFString) as? NSNumber)?.intValue ?? 0
    }

    private static func stringProperty(_ dev: IOHIDDevice, _ key: String) -> String? {
        IOHIDDeviceGetProperty(dev, key as CFString) as? String
    }
}

/// Turns the engine's relative camera motion (mouse counts) back into an absolute
/// camera offset and scales it to joystick axis values.
///
/// Whenever the mapping changes under the view (recenter, engine restart), the axes
/// cross-fade from where they were to the new mapping with an ease-in / ease-out.
public struct JoystickAxes {
    public var settings: Settings.Joystick

    /// Camera offset in counts, as the mouse would have moved it.
    private(set) var sumX = 0.0
    private(set) var sumY = 0.0
    private var baseX = 0.0
    private var baseY = 0.0
    /// Axis values the current blend starts from.
    private var fromX = 0.0
    private var fromY = 0.0
    private var glideStart: Double?
    /// Showing `from` until `release` (a restarted engine without a live pose yet).
    private(set) var isHolding = false

    public init(settings: Settings.Joystick) {
        self.settings = settings
    }

    public mutating func add(dx: Int, dy: Int) {
        sumX += Double(dx)
        sumY += Double(dy)
    }

    /// The mapping restarts at 0.
    /// - Parameter targetX, targetY: total counts the head mapping has produced so far. Some of
    ///   them may still be in the jitter buffer / interpolator; they belong to the old center
    ///   and must not stay behind as an offset.
    public mutating func recenter(targetX: Int, targetY: Int, now: Double) {
        let current = values(now: now)
        baseX = Double(targetX)
        baseY = Double(targetY)
        isHolding = false
        glide(fromX: current.x, y: current.y, now: now)
    }

    /// Keep showing these axis values until `release`.
    public mutating func hold(x: Int16, y: Int16) {
        fromX = Double(x)
        fromY = Double(y)
        glideStart = nil
        isHolding = true
    }

    /// Blend from the held values to the live mapping.
    public mutating func release(now: Double) {
        guard isHolding else { return }
        isHolding = false
        glideStart = now
    }

    private mutating func glide(fromX x: Int16, y: Int16, now: Double) {
        fromX = Double(x)
        fromY = Double(y)
        glideStart = now
    }

    /// Axis values: offset / fullScale, clamped. Screen y (+down) maps to +y unless inverted.
    public mutating func values(now: Double) -> (x: Int16, y: Int16) {
        if isHolding { return (Int16(fromX), Int16(fromY)) }
        let x = Self.scale(sumX - baseX, full: settings.fullScaleX ?? 0, invert: settings.invertX)
        let y = Self.scale(sumY - baseY, full: settings.fullScaleY ?? 0, invert: settings.invertY)
        guard let start = glideStart else { return (x, y) }
        let t = settings.recenterTime > 0 ? max(0, (now - start) / settings.recenterTime) : 1
        if t >= 1 {
            glideStart = nil
            return (x, y)
        }
        let k = t * t * (3 - 2 * t) // smoothstep: zero speed at both ends
        func blend(_ from: Double, _ to: Int16) -> Int16 { Int16((from + (Double(to) - from) * k).rounded()) }
        return (blend(fromX, x), blend(fromY, y))
    }

    static func scale(_ counts: Double, full: Double, invert: Bool) -> Int16 {
        guard full > 0, counts.isFinite else { return 0 }
        var v = counts / full
        if invert { v = -v }
        v = min(max(v, -1), 1)
        return Int16((v * 32767).rounded())
    }
}
