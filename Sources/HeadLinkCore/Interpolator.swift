import Foundation

/// Turns ~57 Hz pose updates into an even, high-rate mouse stream.
///
/// Without this, each packet's delta lands in one burst; at 57 Hz input vs a 60/120 fps
/// game some frames get no motion and others get two steps (judder). Here each new
/// target is reached by moving at constant speed over one packet interval, emitted in
/// small steps by a fast timer. Cost: about one packet interval (~17 ms) of latency.
public struct Interpolator {
    /// Exact integer total already emitted (no drift: we diff against this).
    private var emitted = 0
    private var segmentFrom = 0.0
    private var segmentTo = 0.0
    private var segmentStart = 0.0
    private var segmentDuration = 0.017
    private var position = 0.0

    /// Smoothed packet interval, used as the default segment duration.
    private var packetInterval = 0.017
    private var lastPacketTime: Double?
    private var glideEnd = 0.0

    /// Minimum segment duration (s); see `Settings.outputSpan`.
    public var minSpan: Double
    /// Critically damped spring after the linear segments (s, ≈ added lag); 0 = off.
    /// Linear segments change speed abruptly at every packet; the spring makes the
    /// camera's speed continuous, so starts, stops and slow pans feel smoother.
    public var springTime: Double

    /// Late-packet prediction: when a segment ends and the next target is late, keep
    /// moving at the last speed, decaying with this time constant (s); 0 = hold instead.
    /// Max extra travel = speed x predictTime, so overshoot on a sudden stop stays small.
    public var predictTime = 0.0
    /// Stop predicting after this long without data (s).
    public var predictMax = 0.05
    /// Head speed from consecutive targets (counts/s), not from segments: a segment may be
    /// a correction after a wrong prediction, and coasting on that would overshoot backwards.
    private var targetVelocity = 0.0
    private var previousTarget: Double?

    private var springPosition = 0.0
    private var springVelocity = 0.0
    private var lastTick: Double?

    public init(minSpan: Double = 0.017, springTime: Double = 0) {
        self.minSpan = minSpan
        self.springTime = springTime
    }

    /// New target (absolute, in counts). `glide` overrides the segment duration
    /// (e.g. after tracking was lost, to avoid a visible jump). `sampleInterval` is the
    /// time between the phone's camera frames, when known: unlike arrival times it has
    /// no Wi-Fi jitter, so the segment speed matches the real head speed.
    public mutating func setTarget(_ target: Int, now: Double, sampleInterval: Double? = nil, glide: Double? = nil) {
        if let last = lastPacketTime {
            let dt = sampleInterval ?? (now - last)
            if dt > 0.005 && dt < 0.05 { // ignore gaps and bursts
                packetInterval += (dt - packetInterval) * 0.1
            }
        }
        lastPacketTime = now

        // A glide must survive the packets that follow it, so keep stretching
        // each segment to the glide's end until it is over.
        if let glide { glideEnd = now + glide }
        let interval = sampleInterval.flatMap { $0 > 0.005 && $0 < 0.05 ? $0 : nil } ?? packetInterval
        let normal = max(min(max(interval, 0.008), 0.035), minSpan)

        segmentFrom = position
        segmentTo = Double(target)
        segmentStart = now
        segmentDuration = max(normal, glideEnd - now)
        // Head speed, used to coast if the next target is late. Zero during glides:
        // those are catch-ups, not head motion.
        if glideEnd > now {
            targetVelocity = 0
        } else if let previous = previousTarget {
            targetVelocity = (segmentTo - previous) / max(interval, 0.008)
        }
        previousTarget = segmentTo
    }

    /// Called by the fast timer. Returns the integer delta to send now.
    public mutating func tick(now: Double) -> Int {
        let progress = min(1, max(0, (now - segmentStart) / segmentDuration))
        position = segmentFrom + (segmentTo - segmentFrom) * progress
        let overrun = now - (segmentStart + segmentDuration)
        if predictTime > 0, overrun > 0 {
            // Integral of v·e^(-t/τ): coasts, slows down, never travels more than v·τ.
            let t = min(overrun, predictMax)
            position = segmentTo + targetVelocity * predictTime * (1 - exp(-t / predictTime))
        }

        var output = position
        if springTime > 0 {
            let dt = min(max(now - (lastTick ?? now), 0), 0.02)
            let omega = 2 / springTime // critically damped: ramp lag = 2/omega = springTime
            let acceleration = omega * omega * (position - springPosition) - 2 * omega * springVelocity
            springVelocity += acceleration * dt
            springPosition += springVelocity * dt
            output = springPosition
        }
        lastTick = now

        let next = Int(output.rounded())
        let delta = next - emitted
        emitted = next
        return delta
    }
}

/// Caps the mouse speed (counts/s, vector length) without losing motion: whatever exceeds
/// the cap is owed and sent in the following ticks. For games that accelerate fast mouse
/// motion (MSFS via GFN: drift above ~600-1200 counts/s), where any nonlinearity would make
/// the camera drift away from the head position.
public struct SpeedLimiter {
    /// Counts per second; 0 = off.
    public var maxSpeed: Double
    private var owedX = 0
    private var owedY = 0
    private var allowance = 0.0
    private var lastTime: Double?

    public init(maxSpeed: Double) {
        self.maxSpeed = maxSpeed
    }

    /// Counts still waiting to be sent.
    public var backlog: Int { abs(owedX) + abs(owedY) }

    public mutating func step(dx: Int, dy: Int, now: Double) -> (dx: Int, dy: Int) {
        guard maxSpeed > 0 else { return (dx, dy) }
        owedX += dx
        owedY += dy
        // Unused allowance is capped (20 ms worth) so an idle period cannot release a fast burst.
        let burst = maxSpeed * 0.02
        if let last = lastTime {
            allowance = min(allowance + maxSpeed * min(max(now - last, 0), 0.05), burst)
        } else {
            allowance = burst
        }
        lastTime = now

        let magnitude = hypot(Double(owedX), Double(owedY))
        guard magnitude > 0 else { return (0, 0) }
        var sendX = owedX
        var sendY = owedY
        if magnitude > allowance {
            let f = allowance / magnitude
            sendX = Int((Double(owedX) * f).rounded(.towardZero))
            sendY = Int((Double(owedY) * f).rounded(.towardZero))
        }
        allowance = max(0, allowance - hypot(Double(sendX), Double(sendY)))
        owedX -= sendX
        owedY -= sendY
        return (sendX, sendY)
    }
}
