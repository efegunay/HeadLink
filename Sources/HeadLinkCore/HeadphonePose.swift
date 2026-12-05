import Foundation

/// Head pose from headphone motion sensors (AirPods): rotation only, no position. Turns the
/// attitude angles into the same pose packet as the iPhone app, so the daemon treats the
/// headphones like any other sender.
///
/// The headphones' yaw is relative to an arbitrary start heading and can jump when macOS resets
/// its reference (for example when Spatial Audio switches on). Yaw is therefore made relative to
/// the first sample, and a jump no head could make between two samples is absorbed into that
/// reference instead of moving the view.
public struct HeadphonePose: Sendable {
    /// Largest believable head turn between two samples, degrees per second. Fast head turns
    /// peak around 600°/s; a larger step is a sensor reference reset.
    public static let maxTurnRate = 1500.0
    /// Samples further apart than this (seconds) are not compared for jumps.
    public static let jumpWindow = 0.2

    private var reference: Double?
    private var lastYaw = 0.0
    private var lastTime = 0.0

    public init() {}

    /// True until the first sample after `init` or `reset`.
    public var needsReference: Bool { reference == nil }

    /// Forget the reference; the next sample becomes straight ahead.
    public mutating func reset() { reference = nil }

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
        if let reference {
            let step = Self.wrap(rawYaw - reference - lastYaw)
            let dt = time - lastTime
            if dt > 0, dt <= Self.jumpWindow, abs(step) > Self.maxTurnRate * dt {
                // Reference reset: keep the view where it was.
                self.reference = Self.wrap(reference + step)
            }
        } else {
            reference = rawYaw
        }
        let relative = Self.wrap(rawYaw - reference!)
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
