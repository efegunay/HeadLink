import Foundation

/// Velocity/size-dependent smoothing in the spirit of opentrack's "Accela" filter.
///
/// The output chases the input with a time constant that depends on how far behind it is:
/// - tiny differences (head wander, sensor noise): long time constant (`maxTime`), so
///   back-and-forth wander mostly cancels out before it moves the camera;
/// - a sustained small offset (a deliberate aiming micro-move): it keeps pulling, so the
///   output follows it, just more gently;
/// - differences at or above `threshold`: time constant `minTime`, i.e. near-instant.
/// Unlike a deadband nothing is ever discarded, only slowed down.
public struct AccelaFilter {
    /// Degrees at which the output follows (almost) immediately. 0 = filter off.
    public var threshold: Double
    /// Time constant (s) for vanishingly small differences.
    public var maxTime: Double
    /// Time constant (s) at and above the threshold.
    public var minTime = 0.01

    private var output: Double?
    private var lastTime: Double?

    public init(threshold: Double, maxTime: Double) {
        self.threshold = threshold
        self.maxTime = maxTime
    }

    public mutating func reset() {
        output = nil
        lastTime = nil
    }

    /// - Parameter thresholdScale: e.g. < 1 in precision mode for a livelier response.
    public mutating func filter(_ value: Double, time: Double, thresholdScale: Double = 1) -> Double {
        let s = threshold * thresholdScale
        guard s > 0 else {
            output = value
            lastTime = time
            return value
        }
        guard let previous = output, let last = lastTime, time > last else {
            output = value
            lastTime = time
            return value
        }
        let dt = min(time - last, 0.1)
        lastTime = time

        let difference = value - previous
        let closeness = 1 - min(1, abs(difference) / s) // 1 = tiny difference, 0 = at threshold
        let tau = minTime + (maxTime - minTime) * closeness * closeness
        let next = previous + difference * (1 - exp(-dt / tau))
        output = next
        return next
    }
}

/// Speed-dependent latency compensation (Oculus Rift head tracking, ICRA 2014): extrapolate
/// the filtered angle along its current angular velocity by a lead time that grows with
/// speed. Slow motion and rest get no lead (prediction amplifies noise there), fast turns
/// get up to `maxLead` seconds — offsetting the jitter buffer + output smoothing lag.
public struct LeadPredictor {
    public var maxLead: Double
    /// Below this speed (deg/s) no lead; full lead at `fullSpeed` and above.
    public var minSpeed = 10.0
    public var fullSpeed = 60.0
    /// Velocity smoothing time constant (s).
    public var velocityTime = 0.03

    private var last: (yaw: Double, pitch: Double, time: Double)?
    private var velocity = (yaw: 0.0, pitch: 0.0)

    public init(maxLead: Double) {
        self.maxLead = maxLead
    }

    public mutating func reset() {
        last = nil
        velocity = (0, 0)
    }

    /// - Returns: the predicted (yaw, pitch); unchanged when `enabled` is false.
    public mutating func predict(yaw: Double, pitch: Double, time: Double, enabled: Bool = true) -> (yaw: Double, pitch: Double) {
        if let last, time > last.time {
            let dt = min(time - last.time, 0.1)
            let a = 1 - exp(-dt / velocityTime)
            velocity.yaw += ((yaw - last.yaw) / dt - velocity.yaw) * a
            velocity.pitch += ((pitch - last.pitch) / dt - velocity.pitch) * a
        }
        last = (yaw, pitch, time)
        guard enabled, maxLead > 0 else { return (yaw, pitch) }
        let speed = hypot(velocity.yaw, velocity.pitch)
        let share = min(max((speed - minSpeed) / (fullSpeed - minSpeed), 0), 1)
        let lead = maxLead * share
        return (yaw + velocity.yaw * lead, pitch + velocity.pitch * lead)
    }
}
