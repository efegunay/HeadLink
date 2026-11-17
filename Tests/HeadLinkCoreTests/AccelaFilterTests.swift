import XCTest
@testable import HeadLinkCore

final class AccelaFilterTests: XCTestCase {
    private let dt = 1.0 / 60

    /// Runs `seconds` of input through the filter, returns the last output.
    private func run(_ f: inout AccelaFilter, from t0: Double, seconds: Double, input: (Double) -> Double) -> (Double, Double) {
        var t = t0
        var out = 0.0
        while t < t0 + seconds {
            t += dt
            out = f.filter(input(t), time: t)
        }
        return (out, t)
    }

    func testSustainedMicroMoveIsFollowed() {
        var f = AccelaFilter(threshold: 0.5, maxTime: 0.8)
        var (_, t) = run(&f, from: 0, seconds: 1) { _ in 0 }
        let out: Double
        (out, t) = run(&f, from: t, seconds: 3) { _ in 0.2 } // deliberate 0.2° move, held
        XCTAssertEqual(out, 0.2, accuracy: 0.02, "a held micro-move must be followed, not swallowed")
    }

    func testWanderIsAttenuated() {
        var f = AccelaFilter(threshold: 0.5, maxTime: 0.8)
        var t = 0.0
        var maxOut = 0.0
        for _ in 0..<600 { // 10 s of ±0.25° wander at 1.5 Hz
            t += dt
            let out = f.filter(0.25 * sin(2 * .pi * 1.5 * t), time: t)
            if t > 2 { maxOut = max(maxOut, abs(out)) }
        }
        XCTAssertLessThan(maxOut, 0.15, "wander should be well below its 0.25° amplitude")
    }

    func testLargeMoveIsNearlyImmediate() {
        var f = AccelaFilter(threshold: 0.5, maxTime: 0.8)
        var (_, t) = run(&f, from: 0, seconds: 1) { _ in 0 }
        t += dt
        let out = f.filter(10, time: t) // 10° jump in one frame
        XCTAssertGreaterThan(out, 8, "beyond the threshold the output should follow within a frame")
    }

    func testZeroThresholdIsPassThrough() {
        var f = AccelaFilter(threshold: 0, maxTime: 0.8)
        XCTAssertEqual(f.filter(1, time: 0), 1)
        XCTAssertEqual(f.filter(3, time: 0.016), 3)
    }
}
