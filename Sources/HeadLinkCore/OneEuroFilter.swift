import Foundation

/// One Euro filter (Casiez et al. 2012): strong smoothing when still,
/// low lag when moving fast.
/// - minCutoff: lower = less jitter at rest, more lag.
/// - beta: higher = less lag during fast motion.
public struct OneEuroFilter {
    public var minCutoff: Double
    public var beta: Double
    public var derivativeCutoff: Double = 1.0

    private var lastValue: Double?
    private var lastDerivative: Double = 0
    private var lastTime: Double?

    public init(minCutoff: Double, beta: Double) {
        self.minCutoff = minCutoff
        self.beta = beta
    }

    public mutating func reset() {
        lastValue = nil
        lastTime = nil
        lastDerivative = 0
    }

    /// - Parameter time: timestamp in seconds (monotonic).
    public mutating func filter(_ value: Double, time: Double) -> Double {
        guard let prevValue = lastValue, let prevTime = lastTime, time > prevTime else {
            lastValue = value
            lastTime = time
            return value
        }
        let dt = time - prevTime
        let derivative = (value - prevValue) / dt
        let smoothedDerivative = Self.lowPass(derivative, prev: lastDerivative, alpha: Self.alpha(cutoff: derivativeCutoff, dt: dt))
        let cutoff = minCutoff + beta * abs(smoothedDerivative)
        let result = Self.lowPass(value, prev: prevValue, alpha: Self.alpha(cutoff: cutoff, dt: dt))

        lastValue = result
        lastDerivative = smoothedDerivative
        lastTime = time
        return result
    }

    private static func alpha(cutoff: Double, dt: Double) -> Double {
        let tau = 1.0 / (2 * .pi * cutoff)
        return 1.0 / (1.0 + tau / dt)
    }

    private static func lowPass(_ value: Double, prev: Double, alpha: Double) -> Double {
        alpha * value + (1 - alpha) * prev
    }
}
