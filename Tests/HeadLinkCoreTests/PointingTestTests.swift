import XCTest
@testable import HeadLinkCore

final class PointingTestTests: XCTestCase {
    func testTrialLayoutFollowsISOOrder() {
        let trials = PointingTest.makeTrials(center: CGPoint(x: 500, y: 500))
        XCTAssertEqual(trials.count, PointingTest.defaultConditions.count * PointingTest.targetsPerRing)
        XCTAssertTrue(trials[0].isWarmup)
        // Every non-warmup move is close to a ring diameter (13 targets: ~0.99 A).
        for t in trials where !t.isWarmup {
            let d = hypot(t.to.x - t.from.x, t.to.y - t.from.y)
            XCTAssertGreaterThan(d, 0.95 * t.condition.amplitude)
            XCTAssertLessThanOrEqual(d, t.condition.amplitude + 0.001)
        }
    }

    func testThroughputMatchesEffectiveWidthFormula() {
        let c = PointingTest.Condition(amplitude: 400, width: 40)
        // Moves along +x from 0 to 400; endpoints scattered ±10 along the axis (SD = 10),
        // movement time 1 s -> TP = log2(400 / 41.33 + 1) ≈ 3.41 bit/s.
        let offsets: [Double] = [-10, 10, -10, 10, -10, 10]
        let results = offsets.map { o in
            PointingTest.TrialResult(condition: c, fromX: 0, fromY: 0, toX: 400, toY: 0,
                                     movementTime: 1, endX: 400 + o, endY: 0,
                                     reentries: o > 0 ? 1 : 0, dwellJitter: 2, timedOut: false, precise: false,
                                     maxExcursion: o > 0 ? 30 : 3)
        }
        let s = PointingTest.summarize(results)
        let sd = sqrt(600.0 / 5) // sample SD of ±10 x6
        XCTAssertEqual(s.throughput, log2(400 / (4.133 * sd) + 1), accuracy: 0.01)
        XCTAssertEqual(s.reentryRate, 0.5, accuracy: 1e-9)
        XCTAssertEqual(s.overshootRate, 0.5, accuracy: 1e-9, "30 pt > W/2 = 20 counts, 3 pt does not")
        XCTAssertEqual(s.dwellJitter, 2, accuracy: 1e-9)
    }

    func testTimeoutsExcludedFromMetrics() {
        let c = PointingTest.Condition(amplitude: 300, width: 30)
        var r = PointingTest.TrialResult(condition: c, fromX: 0, fromY: 0, toX: 300, toY: 0, movementTime: 6,
                                         endX: 0, endY: 0, reentries: 0, dwellJitter: 0, timedOut: true, precise: false)
        let s = PointingTest.summarize([r])
        XCTAssertEqual(s.timeouts, 1)
        XCTAssertEqual(s.movementTime, 0)
        r.timedOut = false
        _ = r
    }
}
