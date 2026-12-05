import Foundation

/// Adaptive jitter buffer size. Each packet's lateness (arrival minus capture, above the
/// least-delayed packet seen) is kept for the last `window` packets; the playout delay
/// follows their 95th percentile plus a small margin. It rises at once when the network
/// gets worse (a late packet would otherwise stall the camera) and falls slowly when it
/// gets better (so a short calm spell does not shrink the buffer just before the next burst).
public struct PlayoutEstimator: Sendable {
    public var minDelay: Double
    public var maxDelay: Double
    /// Added on top of the percentile (s).
    public var margin: Double
    public private(set) var delay: Double
    /// 95th-percentile lateness over the window (s); nil until enough packets arrived.
    public private(set) var jitter: Double?

    private let window: Int
    private var samples: [Double] = []
    private var next = 0
    /// Packets needed before the estimate replaces the initial delay.
    static let warmup = 30
    /// Per-packet fraction of the way down to a lower target (~2 s time constant at 60 Hz).
    static let fallRate = 0.008

    public init(initial: Double, minDelay: Double = 0.010, maxDelay: Double = 0.120,
                margin: Double = 0.005, window: Int = 300) {
        self.minDelay = minDelay
        self.maxDelay = maxDelay
        self.margin = margin
        self.window = max(Self.warmup, window)
        delay = min(max(initial, minDelay), maxDelay)
    }

    /// Records one packet's lateness (s, >= 0) and returns the delay to use for it.
    @discardableResult
    public mutating func add(lateness: Double) -> Double {
        guard lateness.isFinite else { return delay }
        let value = min(max(lateness, 0), 1)
        if samples.count < window {
            samples.append(value)
        } else {
            samples[next] = value
            next = (next + 1) % window
        }
        guard samples.count >= Self.warmup else { return delay }
        let sorted = samples.sorted()
        let p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
        jitter = p95
        let target = min(max(p95 + margin, minDelay), maxDelay)
        if target > delay {
            delay = target
        } else {
            delay += (target - delay) * Self.fallRate
        }
        return delay
    }
}
