import XCTest
@testable import HeadLinkCore

final class PlayoutEstimatorTests: XCTestCase {
    func testKeepsInitialDelayDuringWarmup() {
        var p = PlayoutEstimator(initial: 0.03)
        for _ in 0..<(PlayoutEstimator.warmup - 1) { p.add(lateness: 0.08) }
        XCTAssertEqual(p.delay, 0.03, accuracy: 1e-9)
        XCTAssertNil(p.jitter)
    }

    func testRisesAtOnceOnBadNetwork() {
        var p = PlayoutEstimator(initial: 0.03)
        // 10 % of packets 60 ms late: p95 lands on the late ones.
        for i in 0..<300 { p.add(lateness: i % 10 == 0 ? 0.06 : 0.002) }
        XCTAssertEqual(p.delay, 0.065, accuracy: 1e-6)
    }

    func testFallsSlowlyOnCleanNetwork() {
        var p = PlayoutEstimator(initial: 0.05)
        for _ in 0..<60 { p.add(lateness: 0.001) }
        XCTAssertLessThan(p.delay, 0.05)
        XCTAssertGreaterThan(p.delay, 0.025, "one second of calm must not empty the buffer")
        for _ in 0..<3000 { p.add(lateness: 0.001) }
        XCTAssertEqual(p.delay, p.minDelay, accuracy: 0.001)
    }

    func testClampsAndIgnoresGarbage() {
        var p = PlayoutEstimator(initial: 0.03)
        for _ in 0..<100 { p.add(lateness: 5) }
        XCTAssertEqual(p.delay, p.maxDelay, accuracy: 1e-9)
        p.add(lateness: .nan)
        XCTAssertEqual(p.delay, p.maxDelay, accuracy: 1e-9)
    }

    func testSettingsDefaultToAuto() throws {
        XCTAssertTrue(Settings().autoPlayout)
        let fixed = try JSONDecoder().decode(Settings.self, from: Data(#"{"autoPlayout": false}"#.utf8))
        XCTAssertFalse(fixed.autoPlayout)
    }
}
