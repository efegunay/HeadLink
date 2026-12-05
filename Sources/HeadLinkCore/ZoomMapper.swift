import Foundation

/// Head distance -> mouse wheel zoom. Leaning toward the phone (screen) zooms in, leaning
/// back zooms out. Like `Mapper`, the head position maps to an absolute wheel position and
/// only the difference from what was already sent goes out, so zoom never drifts.
public struct ZoomMapper {
    public let settings: Settings.Zoom
    private var filter = OneEuroFilter(minCutoff: 1.0, beta: 0.1)
    /// Filtered head distance (cm) at recenter; nil until the first pose.
    private var center: Double?
    private var lastDistance: Double?
    /// Unfiltered last sample: recenter uses it, so filter lag (leaning back and pressing
    /// at once) cannot leave the zero point a few cm off and zoom again afterwards.
    private var lastRawDistance: Double?
    /// Wheel position the head asks for (steps, + = zoom in).
    public private(set) var target = 0
    /// Total steps already sent.
    public private(set) var sent = 0
    private var lastStepTime = -Double.infinity
    /// No wheel output before this time: the game's own zoom reset (recenter keys) runs then.
    private var holdUntil = -Double.infinity

    public init(settings: Settings.Zoom) {
        self.settings = settings
    }

    /// Distance from the phone (cm) from an opentrack position. nil when the sender has
    /// no position (plain opentrack senders may send zeros).
    public static func distance(x: Double, y: Double, z: Double) -> Double? {
        let d = (x * x + y * y + z * z).squareRoot()
        return d.isFinite && d > 1 ? d : nil
    }

    /// New head distance sample (cm). Updates `target`; output happens in `step`.
    public mutating func update(distance: Double, time: Double) {
        lastRawDistance = distance
        let d = filter.filter(distance, time: time)
        lastDistance = d
        guard let center else {
            self.center = d
            return
        }
        // Closer to the screen = smaller distance = positive offset = zoom in.
        var offset = center - d
        if settings.invert { offset = -offset }
        let magnitude = max(0, abs(offset) - settings.deadzone)
        var raw = (offset < 0 ? -magnitude : magnitude) * settings.gain
        if let limit = settings.limit, limit > 0 { raw = min(max(raw, -limit), limit) }
        // Half-step hysteresis: noise around a step boundary must not wiggle the wheel.
        if abs(raw - Double(target)) >= 0.75 {
            target = Int(raw.rounded())
        }
    }

    /// Steps to send now (rate-limited to `maxStepsPerSecond`). With `emit` false nothing
    /// is sent and nothing is forgotten: the wheel catches up once output resumes.
    public mutating func step(now: Double, emit: Bool) -> Int {
        guard emit, sent != target, now >= holdUntil else { return 0 }
        let remaining = target - sent
        if settings.maxStepsPerSecond <= 0 {
            sent = target
            return remaining
        }
        guard now - lastStepTime >= 1 / settings.maxStepsPerSecond else { return 0 }
        lastStepTime = now
        let s = remaining > 0 ? 1 : -1
        sent += s
        return s
    }

    /// Current distance becomes the zero point. Like `Mapper.recenter`, nothing is sent:
    /// the game's own reset (DCS "Zoom normal", bound to the same button) resets its zoom.
    /// - Parameter now: start of a `settle` window without wheel output, so no step lands
    ///   while the game runs its own zoom reset.
    public mutating func recenter(now: Double = -Double.infinity, settle: Double = 0.4) {
        holdUntil = now + settle
        if let raw = lastRawDistance {
            filter.reset() // restart from the current distance, no lag
            center = raw
            lastDistance = raw
        }
        target = 0
        sent = 0
    }

    /// Tracking gap: restart smoothing so a jump is not smeared.
    public mutating func resetFilter() {
        filter.reset()
    }
}
