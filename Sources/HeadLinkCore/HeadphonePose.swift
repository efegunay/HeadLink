import Foundation

/// Head pose from headphone motion sensors (AirPods): rotation only, no position. Turns the
/// attitude angles into the same pose packet as the iPhone app, so the daemon treats the
/// headphones like any other sender.
///
/// The headphones' yaw is relative to an arbitrary start heading and can jump when macOS resets
/// its reference (for example when Spatial Audio switches on). Yaw is therefore made relative to
/// the first sample, and a jump no head could make between two samples is absorbed into that
/// reference instead of moving the view.
///
/// Headphones have no compass: yaw comes from the gyro alone and slowly drifts one way (Efe,
/// 2026-12-08: visible within a minute in joystick output). While the head is still and
/// within `driftWindow` of straight ahead, the reference is pulled toward the head at
/// `driftRate`. Straight ahead is the user's recenter pose (`recenter()`), not the first sample. That close to center the view barely moves (dead zone and curve), so the
/// correction is not seen; a deliberate look further to the side is never touched.
public struct HeadphonePose: Sendable {
    /// Largest believable head turn between two samples, degrees per second. Fast head turns
    /// peak around 600°/s; a larger step is a sensor reference reset.
    public static let maxTurnRate = 1500.0
    /// Samples further apart than this (seconds) are not compared for jumps.
    public static let jumpWindow = 0.2
    /// Drift correction only within this yaw of straight ahead (degrees).
    public static let driftWindow = 3.0
    /// Head counts as still below this turn rate (degrees per second) ...
    public static let stillSpeed = 5.0
    /// ... held for this long (seconds).
    public static let stillTime = 0.5
    /// How fast the reference follows a still head near center (degrees per second). Well
    /// above gyro drift (a few degrees per minute), well below a deliberate glance.
    public static let driftRate = 0.2

    private var reference: Double?
    private var lastYaw = 0.0
    private var lastTime = 0.0
    /// How long the head has been still (s).
    private var still = 0.0
    /// Output yaw the user last recentered at; drift is pulled toward it.
    private var center = 0.0

    public init() {}

    /// True until the first sample after `init` or `reset`.
    public var needsReference: Bool { reference == nil }

    /// Forget the reference; the next sample becomes straight ahead.
    public mutating func reset() {
        reference = nil
        still = 0
        center = 0
    }

    /// The user recentered at the current pose (the daemon's mapper now treats it as straight
    /// ahead): drift correction pulls toward it from now on. The output does not jump.
    public mutating func recenter() {
        center = reference == nil ? 0 : lastYaw
    }

    /// Opentrack order: x, y, z (cm, always 0), yaw, pitch, roll (degrees).
    /// Signs follow the iPhone app: turning left = negative yaw, looking up = positive pitch.
    /// - Parameters:
    ///   - yaw, pitch, roll: attitude angles in radians (Core Motion: yaw counterclockwise
    ///     seen from above, pitch positive nose up, both in a Z-vertical frame).
    ///   - time: sample time in seconds.
    public mutating func pose(yaw: Double, pitch: Double, roll: Double, time: Double) -> [Double]? {
        guard [yaw, pitch, roll, time].allSatisfy(\.isFinite) else { return nil }
        let deg = 180 / Double.pi
        let rawYaw = -yaw * deg
        var dt = 0.0
        if let reference {
            let step = Self.wrap(rawYaw - reference - lastYaw)
            dt = time - lastTime
            if dt > 0, dt <= Self.jumpWindow, abs(step) > Self.maxTurnRate * dt {
                // Reference reset: keep the view where it was.
                self.reference = Self.wrap(reference + step)
                still = 0
            } else if dt > 0, dt <= Self.jumpWindow, abs(step) < Self.stillSpeed * dt {
                still += dt
            } else {
                still = 0
            }
        } else {
            reference = rawYaw
            still = 0
        }
        var relative = Self.wrap(rawYaw - reference!)
        let offset = Self.wrap(relative - center)
        if still >= Self.stillTime, abs(offset) < Self.driftWindow {
            // Gyro drift: move straight ahead toward where the still head points.
            let correction = min(abs(offset), Self.driftRate * dt) * (offset < 0 ? -1 : 1)
            reference = Self.wrap(reference! + correction)
            relative -= correction
        }
        lastYaw = relative
        lastTime = time
        return [0, 0, 0, relative, pitch * deg, roll * deg]
    }

    /// Angle in (−180, 180].
    static func wrap(_ degrees: Double) -> Double {
        var a = degrees.truncatingRemainder(dividingBy: 360)
        if a > 180 { a -= 360 } else if a <= -180 { a += 360 }
        return a
    }
}
