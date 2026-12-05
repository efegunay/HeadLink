import Foundation

/// ISO 9241-9 style multi-directional pointing test with dwell selection.
///
/// Targets sit on a ring and are visited in the standard alternating order (each move
/// crosses the ring). A target is selected by keeping the cursor inside it for `dwell`
/// seconds, so the test also measures how well the user can hold still on a target —
/// the look-to-lock skill. Metrics follow the ISO / Soukoreff & MacKenzie conventions:
/// effective width We = 4.133·SD of the endpoint along the task axis, effective
/// ID = log2(Ae/We + 1), throughput = IDe / mean movement time.
public struct PointingTest {
    public struct Condition: Codable, Sendable, Hashable {
        public var amplitude: Double // ring diameter (points)
        public var width: Double     // target diameter (points)
    }

    public struct Trial: Sendable {
        public var condition: Condition
        public var from: CGPoint
        public var to: CGPoint
        /// First trial of each ring only positions the cursor; excluded from metrics.
        public var isWarmup: Bool
    }

    public struct TrialResult: Codable, Sendable {
        public var condition: Condition
        public var fromX, fromY, toX, toY: Double
        /// Time from target appearance to the start of the successful dwell (s).
        public var movementTime: Double
        /// Mean cursor position during the successful dwell.
        public var endX, endY: Double
        /// Times the cursor entered the target and left again before the final dwell
        /// (ISO "target re-entry"; includes grazing the edge because of jitter).
        public var reentries: Int
        /// Farthest the cursor got outside the target edge after first entering it (points).
        /// Separates real overshoot (large) from edge jitter (a few points).
        public var maxExcursion: Double = 0
        /// RMS distance (points) of the cursor from its mean during the final dwell.
        public var dwellJitter: Double
        public var timedOut: Bool
        public var precise: Bool

        public init(condition: Condition, fromX: Double, fromY: Double, toX: Double, toY: Double,
                    movementTime: Double, endX: Double, endY: Double, reentries: Int,
                    dwellJitter: Double, timedOut: Bool, precise: Bool, maxExcursion: Double = 0) {
            self.maxExcursion = maxExcursion
            self.condition = condition
            (self.fromX, self.fromY, self.toX, self.toY) = (fromX, fromY, toX, toY)
            self.movementTime = movementTime
            (self.endX, self.endY) = (endX, endY)
            self.reentries = reentries
            self.dwellJitter = dwellJitter
            self.timedOut = timedOut
            self.precise = precise
        }
    }

    public struct Summary: Codable, Sendable {
        public var throughput: Double      // bits/s, mean over conditions
        public var movementTime: Double    // s, mean
        public var reentryRate: Double     // share of trials with any target re-entry (ISO TRE)
        /// Share of trials where the cursor left the target by more than half its width
        /// after entering: a real overshoot, not edge jitter.
        public var overshootRate: Double
        public var dwellJitter: Double     // points, mean
        public var timeouts: Int
        public var trials: Int
    }

    public static let defaultConditions = [
        Condition(amplitude: 250, width: 60), Condition(amplitude: 250, width: 30),
        Condition(amplitude: 500, width: 60), Condition(amplitude: 500, width: 30),
    ]
    /// Fine aiming (the look-to-lock moment): small rings and targets. Feasible with
    /// precision mode held for the whole run, so normal vs precision can be compared.
    public static let fineConditions = [
        Condition(amplitude: 50, width: 16), Condition(amplitude: 50, width: 8),
        Condition(amplitude: 100, width: 16), Condition(amplitude: 100, width: 8),
    ]
    public static let targetsPerRing = 13

    /// Builds the trial list: for each condition a ring of 13 targets in ISO order.
    public static func makeTrials(conditions: [Condition] = defaultConditions, center: CGPoint) -> [Trial] {
        var trials: [Trial] = []
        let n = targetsPerRing
        for condition in conditions {
            let r = condition.amplitude / 2
            func point(_ i: Int) -> CGPoint {
                let angle = 2 * Double.pi * Double(i) / Double(n) - .pi / 2
                return CGPoint(x: center.x + r * cos(angle), y: center.y + r * sin(angle))
            }
            // ISO order: 0, n/2+1, 1, n/2+2, ... — every move is roughly a diameter.
            let order = (0..<n).map { k in (k % 2 == 0) ? k / 2 : (k / 2 + (n + 1) / 2) % n }
            var previous = point(order[0])
            for (k, index) in order.enumerated() {
                let target = point(index)
                trials.append(Trial(condition: condition, from: previous, to: target, isWarmup: k == 0))
                previous = target
            }
        }
        return trials
    }

    /// Effective throughput etc. over non-warmup, non-timeout trials.
    public static func summarize(_ results: [TrialResult]) -> Summary {
        let valid = results.filter { !$0.timedOut }
        var throughputs: [Double] = []
        for condition in Set(valid.map(\.condition)) {
            let group = valid.filter { $0.condition == condition }
            guard group.count >= 3 else { continue }
            // Signed endpoint deviation along the task axis (positive = overshoot).
            let deviations: [Double] = group.map { t in
                let ax = t.toX - t.fromX, ay = t.toY - t.fromY
                let a = max(hypot(ax, ay), 1)
                let projection = ((t.endX - t.fromX) * ax + (t.endY - t.fromY) * ay) / a
                return projection - a
            }
            let amplitudes = group.map { hypot($0.toX - $0.fromX, $0.toY - $0.fromY) }
            let mean = deviations.reduce(0, +) / Double(deviations.count)
            let sd = sqrt(deviations.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(max(deviations.count - 1, 1)))
            let we = max(4.133 * sd, 1)
            let ae = amplitudes.reduce(0, +) / Double(amplitudes.count) + mean
            let ide = log2(ae / we + 1)
            let mt = group.map(\.movementTime).reduce(0, +) / Double(group.count)
            if mt > 0 { throughputs.append(ide / mt) }
        }
        func avg(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.reduce(0, +) / Double(v.count) }
        return Summary(
            throughput: avg(throughputs),
            movementTime: avg(valid.map(\.movementTime)),
            reentryRate: valid.isEmpty ? 0 : Double(valid.filter { $0.reentries > 0 }.count) / Double(valid.count),
            overshootRate: valid.isEmpty ? 0 : Double(valid.filter { $0.maxExcursion > $0.condition.width / 2 }.count) / Double(valid.count),
            dwellJitter: avg(valid.map(\.dwellJitter)),
            timeouts: results.filter(\.timedOut).count,
            trials: results.count
        )
    }
}
