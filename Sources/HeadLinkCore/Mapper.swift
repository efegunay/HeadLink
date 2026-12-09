import Foundation

/// Position mode: head angle (relative to center) maps to an absolute camera offset
/// in mouse counts; we emit only the difference from what was already sent.
///
/// No drift from rounding: we round the *target* and diff against the integer total
/// already sent, so fractional parts never accumulate error.
public struct Mapper {
    public var yawAxis: Settings.Axis
    public var pitchAxis: Settings.Axis
    public var releaseDecay: Double

    private var centerYaw = 0.0
    private var centerPitch = 0.0
    private var lastYaw = 0.0
    private var lastPitch = 0.0
    private var outX = AxisOutput()
    private var outY = AxisOutput()
    private var hasCenter = false

    /// Precision mode: head motion scaled by `precisionFactor` around the pose where
    /// it was enabled (anchor), so small targets can be held with the head.
    public var precisionFactor: Double
    public private(set) var isPrecise = false
    private var anchorX = 0.0
    private var anchorY = 0.0
    private var lastFullX = 0.0
    private var lastFullY = 0.0

    /// Velocity precision mode (see `Settings.precisionMode`): while precise, the head's
    /// offset from where it was when precision started sets the camera *speed*, so
    /// breathing/tremor (tiny offsets) leave the camera still and aiming is easy.
    public var precisionVelocity: Bool
    public var precisionMaxSpeed: Double
    public var precisionRange: Double
    private var anchorYaw = 0.0
    private var anchorPitch = 0.0
    private var cameraX = 0.0
    private var cameraY = 0.0
    private var lastTargetX = 0.0
    private var lastTargetY = 0.0
    private var lastTime: Double?

    /// Gaze snap: camera offset (counts) added on top of the head mapping; cleared by recenter.
    private var snapX = 0.0
    private var snapY = 0.0

    public init(settings: Settings) {
        yawAxis = settings.yaw
        pitchAxis = settings.pitch
        releaseDecay = settings.releaseDecay
        precisionFactor = settings.precisionFactor
        precisionVelocity = settings.precisionMode == "velocity"
        precisionMaxSpeed = settings.precisionMaxSpeed
        precisionRange = settings.precisionRange
    }

    /// Turning on keeps the camera where it is; turning off returns it to the full
    /// head mapping (the caller should glide that jump).
    public mutating func setPrecise(_ on: Bool) {
        guard on != isPrecise else { return }
        isPrecise = on
        anchorX = lastFullX
        anchorY = lastFullY
        anchorYaw = lastYaw
        anchorPitch = lastPitch
        cameraX = lastTargetX
        cameraY = lastTargetY
    }

    /// Head angle (filtered, degrees) relative to the recenter pose — i.e. relative to
    /// facing the screen center if the user recentered while looking at it.
    public var headOffset: (yaw: Double, pitch: Double) { (lastYaw - centerYaw, lastPitch - centerPitch) }

    /// Head pose that currently means "straight ahead"; nil before the first pose.
    var center: (yaw: Double, pitch: Double)? { hasCenter ? (centerYaw, centerPitch) : nil }

    /// Takes over the center of a previous mapper instead of centering on the first pose.
    mutating func restoreCenter(yaw: Double, pitch: Double) {
        centerYaw = yaw
        centerPitch = pitch
        lastYaw = yaw // a recenter before the first pose keeps this center
        lastPitch = pitch
        hasCenter = true
    }

    /// Shifts the camera by (dx, dy) counts on top of the head mapping (gaze snap).
    public mutating func snap(dx: Double, dy: Double) {
        guard dx.isFinite, dy.isFinite else { return }
        snapX = Self.clampCounts(snapX + dx)
        snapY = Self.clampCounts(snapY + dy)
        if let limit = yawAxis.limit { snapX = min(max(snapX, -2 * limit), 2 * limit) }
        if let limit = pitchAxis.limit { snapY = min(max(snapY, -2 * limit), 2 * limit) }
    }

    /// Hard bound for any camera offset (counts): far beyond any game's view limit, but
    /// keeps `Int` conversion and the HID report loop safe whatever the input.
    static let maxCounts = 1_000_000.0

    /// Clamps to ±`maxCounts`; NaN becomes 0.
    static func clampCounts(_ v: Double) -> Double {
        v.isNaN ? 0 : min(max(v, -maxCounts), maxCounts)
    }

    /// Gompertz speed curve (Evaluation of control modes for head motion-based control,
    /// MeMeA 2015): ~0 for small offsets, rising through the middle, saturating at
    /// `precisionMaxSpeed` around `precisionRange` degrees. Returns signed counts/s.
    func precisionSpeed(_ offset: Double) -> Double {
        guard precisionRange > 0 else { return 0 }
        let n = abs(offset) / precisionRange
        let speed = precisionMaxSpeed * exp(-30 * exp(-10 * n))
        return offset < 0 ? -speed : speed
    }

    /// Current head pose becomes neutral. The camera stays where it is
    /// (fix any leftover camera offset with the real mouse).
    public mutating func recenter() {
        centerYaw = lastYaw
        centerPitch = lastPitch
        outX.reset(to: 0)
        outY.reset(to: 0)
        lastFullX = 0
        lastFullY = 0
        anchorX = 0
        anchorY = 0
        snapX = 0
        snapY = 0
        anchorYaw = lastYaw
        anchorPitch = lastPitch
        cameraX = 0
        cameraY = 0
        lastTargetX = 0
        lastTargetY = 0
        hasCenter = true
    }

    /// - Parameter emit: false while paused / suspended / target app not frontmost. The camera
    ///   does not move then, so nothing is sent and nothing is forgotten: the first emitting
    ///   update returns the whole distance to where the head points now, keeping the
    ///   head-camera relation (the caller should glide that jump).
    /// - Returns: mouse delta in counts (screen coords: +x right, +y down).
    /// - Parameter time: sample time (s); drives velocity precision mode (default 60 Hz steps).
    public mutating func update(yaw: Double, pitch: Double, emit: Bool, time: Double? = nil) -> (dx: Int, dy: Int) {
        let dt: Double = {
            guard let time, let last = lastTime else { return 1.0 / 60 }
            return min(max(time - last, 0), 0.1)
        }()
        if let time { lastTime = time }
        lastYaw = yaw
        lastPitch = pitch
        if !hasCenter { recenter() }

        let fullX = Self.shape(yaw - centerYaw, axis: yawAxis)
        // Head up (positive pitch) -> camera up -> negative screen y.
        let fullY = -Self.shape(pitch - centerPitch, axis: pitchAxis)
        lastFullX = fullX
        lastFullY = fullY

        var targetXD: Double
        var targetYD: Double
        if isPrecise && precisionVelocity {
            // Same sign conventions as `shape`: invert flips, head up -> negative y.
            let yawOffset = (yawAxis.invert ? -1 : 1) * (yaw - anchorYaw)
            let pitchOffset = (pitchAxis.invert ? -1 : 1) * (pitch - anchorPitch)
            cameraX += precisionSpeed(yawOffset) * dt
            cameraY -= precisionSpeed(pitchOffset) * dt
            if let limit = yawAxis.limit { cameraX = min(max(cameraX, -limit), limit) }
            if let limit = pitchAxis.limit { cameraY = min(max(cameraY, -limit), limit) }
            targetXD = cameraX
            targetYD = cameraY
        } else {
            let px = isPrecise ? (yawAxis.precisionFactor ?? precisionFactor) : 1
            let py = isPrecise ? (pitchAxis.precisionFactor ?? precisionFactor) : 1
            targetXD = anchorX + (fullX - anchorX) * px
            targetYD = anchorY + (fullY - anchorY) * py
        }
        lastTargetX = targetXD
        lastTargetY = targetYD
        // Gaze snap offset; the game's view limit still applies to the total.
        targetXD += snapX
        targetYD += snapY
        if let limit = yawAxis.limit { targetXD = min(max(targetXD, -limit), limit) }
        if let limit = pitchAxis.limit { targetYD = min(max(targetYD, -limit), limit) }
        let targetX = Int(Self.clampCounts(targetXD).rounded())
        let targetY = Int(Self.clampCounts(targetYD).rounded())

        guard emit else { return (0, 0) }
        // No sticky band in precision mode: involuntary head wander and deliberate aiming
        // micro-moves look the same, so a band swallows both. Scaling by p already shrinks
        // the wander, and aiming (look-to-lock) needs every count.
        let dx = outX.step(target: targetX, band: isPrecise ? 0 : (yawAxis.hysteresis ?? 0), releaseDecay: releaseDecay)
        let dy = outY.step(target: targetY, band: isPrecise ? 0 : (pitchAxis.hysteresis ?? 0), releaseDecay: releaseDecay)
        return (dx, dy)
    }

    /// Deadzone -> curve -> gain. Output in mouse counts.
    static func shape(_ degrees: Double, axis: Settings.Axis) -> Double {
        let v = axis.invert ? -degrees : degrees
        let magnitude = max(0, abs(v) - axis.deadzone)
        guard magnitude > 0, axis.range > 0 else { return 0 }
        let curved = ResponseCurve(axis: axis).value(magnitude / axis.range) * axis.range
        var counts = curved * axis.gain
        if let limit = axis.limit { counts = min(counts, limit) }
        return v < 0 ? -counts : counts
    }
}

/// Sticky deadband for one axis.
///
/// At rest the head wanders slowly (breathing, posture: ~0.3-0.6°), which the filter cannot
/// remove without lag. So when the head settles we latch the camera, and ignore target
/// changes within `band` counts. Leaving the band unlatches and we follow every count
/// (full precision while moving) until the target has been still for a moment again.
/// `sent` is always the exact integer total emitted, so no drift.
struct AxisOutput {
    /// Packets (~60 Hz) the target must stay within half the band before latching (~0.25 s).
    static let settlePackets = 15

    private(set) var sent = 0
    private var latched = true
    /// Target at the start of the current "is it still?" window.
    private var anchor = 0
    private var stillPackets = 0
    /// Soft release: on unlatch the camera is `offset` counts behind the target.
    /// Instead of catching up in one step (a visible nudge) we follow `target - offset`
    /// and shrink the offset by `releaseDecay` per packet.
    private var offset = 0.0

    mutating func reset(to target: Int) {
        sent = target
        anchor = target
        latched = true
        stillPackets = 0
        offset = 0
    }

    mutating func step(target: Int, band: Double, releaseDecay: Double = 0) -> Int {
        if band > 0 {
            if latched {
                if Double(abs(target - sent)) <= band { return 0 }
                latched = false
                anchor = target
                stillPackets = 0
                offset = Double(target - sent)
            } else if Double(abs(target - anchor)) <= max(1, band / 2) {
                // Small wander around one spot counts as still.
                stillPackets += 1
                if stillPackets >= Self.settlePackets {
                    // Flush what soft release still owes, or the camera would latch short of the target.
                    latched = true
                    offset = 0
                }
            } else {
                anchor = target
                stillPackets = 0
            }
        }
        offset *= releaseDecay
        if abs(offset) < 0.5 { offset = 0 }
        let desired = target - Int(offset.rounded())
        let delta = desired - sent
        sent = desired
        return delta
    }
}
