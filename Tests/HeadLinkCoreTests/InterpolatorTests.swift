import XCTest
@testable import HeadLinkCore

final class InterpolatorTests: XCTestCase {
    /// Feeds a ramp at ~57 Hz, ticks at 250 Hz, then holds; returns emitted per-tick deltas.
    private func run(springTime: Double) -> [Int] {
        var interp = Interpolator(minSpan: 0.017, springTime: springTime)
        var deltas: [Int] = []
        var t = 0.0
        var nextPacket = 0.0
        var target = 0
        while t < 2.0 {
            if t >= nextPacket {
                if t < 1.0 { target += 10 } // ~570 counts/s ramp, then hold
                interp.setTarget(target, now: t)
                nextPacket += 1.0 / 57
            }
            deltas.append(interp.tick(now: t))
            t += 1.0 / 250
        }
        return deltas
    }

    func testEndsExactlyOnTarget() {
        for spring in [0.0, 0.04] {
            let total = run(springTime: spring).reduce(0, +)
            XCTAssertEqual(total, 570, "spring \(spring): no drift, ends on the target")
        }
    }

    func testSpringSmoothsSpeedChanges() {
        // Speed per 1/120 s frame during the ramp, as a game would sample it.
        func frameJerk(_ deltas: [Int]) -> Int {
            let frames = stride(from: 25, to: 230, by: 2).map { deltas[$0] + deltas[$0 + 1] }
            return zip(frames, frames.dropFirst()).map { abs($0 - $1) }.reduce(0, +)
        }
        let linear = frameJerk(run(springTime: 0))
        let spring = frameJerk(run(springTime: 0.04))
        XCTAssertLessThan(spring, linear, "spring must reduce frame-to-frame speed changes")
    }

    func testPredictionCoastsBoundedThenCorrects() {
        var interp = Interpolator(minSpan: 0.017, springTime: 0)
        interp.predictTime = 0.03
        var t = 0.0
        var emitted = 0
        // Steady motion: +10 counts every 1/60 s (600 counts/s).
        var target = 0
        for _ in 0..<30 {
            target += 10
            interp.setTarget(target, now: t)
            for _ in 0..<4 { t += 1.0 / 240; emitted += interp.tick(now: t) }
        }
        // Next packet is 80 ms late: coast, but never more than v·τ = 600 x 0.03 = 18 counts past.
        for _ in 0..<20 { t += 1.0 / 240; emitted += interp.tick(now: t) }
        XCTAssertGreaterThan(emitted, target, "it should keep moving while the packet is late")
        XCTAssertLessThanOrEqual(emitted - target, 18, "overshoot bounded by speed x predictTime")
        // The late packet says the head stopped: the camera returns exactly to it.
        interp.setTarget(target, now: t)
        for _ in 0..<20 { t += 1.0 / 240; emitted += interp.tick(now: t) }
        XCTAssertEqual(emitted, target)
    }
}
