import XCTest
@testable import HeadLinkCore

final class HeadphonePoseTests: XCTestCase {
    private let rad = Double.pi / 180

    func testFirstSampleIsStraightAheadAndSignsMatchIPhone() throws {
        var p = HeadphonePose()
        XCTAssertTrue(p.needsReference)
        let first = try XCTUnwrap(p.pose(yaw: 100 * rad, pitch: 5 * rad, roll: 0, time: 0))
        XCTAssertFalse(p.needsReference)
        XCTAssertEqual(first[3], 0, accuracy: 1e-9)
        XCTAssertEqual(first[4], 5, accuracy: 1e-9)          // looking up = positive pitch
        XCTAssertEqual(Array(first[0..<3]), [0, 0, 0])        // rotation only
        // Core Motion yaw grows turning left; HeadLink wants left = negative.
        let left = try XCTUnwrap(p.pose(yaw: 110 * rad, pitch: 0, roll: 0, time: 0.04))
        XCTAssertEqual(left[3], -10, accuracy: 1e-9)
    }

    func testYawWrapsAcrossTheReference() throws {
        var p = HeadphonePose()
        _ = p.pose(yaw: 175 * rad, pitch: 0, roll: 0, time: 0)
        var t = 0.0
        var yaw = 175.0
        // Turn left 20° in small steps, through ±180 of the sensor frame.
        for _ in 0..<20 { yaw += 1; t += 0.04; _ = p.pose(yaw: yaw * rad, pitch: 0, roll: 0, time: t) }
        let out = try XCTUnwrap(p.pose(yaw: yaw * rad, pitch: 0, roll: 0, time: t + 0.04))
        XCTAssertEqual(out[3], -20, accuracy: 1e-6)
    }

    func testReferenceJumpDoesNotMoveTheView() throws {
        var p = HeadphonePose()
        _ = p.pose(yaw: 0, pitch: 0, roll: 0, time: 0)
        _ = p.pose(yaw: -10 * rad, pitch: 0, roll: 0, time: 0.04)       // head right 10°
        // Sensor reference resets by 90° in one sample: impossible head motion.
        let jumped = try XCTUnwrap(p.pose(yaw: 80 * rad, pitch: 0, roll: 0, time: 0.08))
        XCTAssertEqual(jumped[3], 10, accuracy: 1e-9)
        // Normal motion continues from there.
        let next = try XCTUnwrap(p.pose(yaw: 78 * rad, pitch: 0, roll: 0, time: 0.12))
        XCTAssertEqual(next[3], 12, accuracy: 1e-9)
    }

    func testFastButPossibleTurnIsKept() throws {
        var p = HeadphonePose()
        _ = p.pose(yaw: 0, pitch: 0, roll: 0, time: 0)
        // 30° in 40 ms = 750°/s, a very fast but real head turn.
        let out = try XCTUnwrap(p.pose(yaw: 30 * rad, pitch: 0, roll: 0, time: 0.04))
        XCTAssertEqual(out[3], -30, accuracy: 1e-9)
    }

    func testAfterAGapLargeChangeIsTrusted() throws {
        var p = HeadphonePose()
        _ = p.pose(yaw: 0, pitch: 0, roll: 0, time: 0)
        let out = try XCTUnwrap(p.pose(yaw: 90 * rad, pitch: 0, roll: 0, time: 1))
        XCTAssertEqual(out[3], -90, accuracy: 1e-9)
    }

    func testResetAndInvalidInput() throws {
        var p = HeadphonePose()
        XCTAssertNil(p.pose(yaw: .nan, pitch: 0, roll: 0, time: 0))
        XCTAssertTrue(p.needsReference)
        _ = p.pose(yaw: 50 * rad, pitch: 0, roll: 0, time: 0)
        p.reset()
        let out = try XCTUnwrap(p.pose(yaw: 20 * rad, pitch: 0, roll: 0, time: 0.04))
        XCTAssertEqual(out[3], 0, accuracy: 1e-9)
    }

    func testPayloadParsesAsPose() throws {
        var p = HeadphonePose()
        let pose = try XCTUnwrap(p.pose(yaw: 0, pitch: 3 * rad, roll: 0, time: 12.5))
        let data = CameraPose.payload(pose, captureTime: 12.5)
        let parsed = try XCTUnwrap(Pose(opentrack: data))
        XCTAssertEqual(parsed.pitch, 3, accuracy: 1e-9)
        XCTAssertEqual(parsed.captureTime, 12.5)
        XCTAssertNil(parsed.eyeYaw)
    }

    /// Feeds `seconds` of 50 Hz samples with the sensor yaw given by `yaw(t)` (degrees,
    /// Core Motion sign); returns the last HeadLink yaw.
    private func run(_ p: inout HeadphonePose, from start: Double, seconds: Double,
                     yaw: (Double) -> Double) -> Double {
        var out = 0.0
        var t = start
        while t < start + seconds {
            out = p.pose(yaw: yaw(t) * rad, pitch: 0, roll: 0, time: t)![3]
            t += 0.02
        }
        return out
    }

    func testGyroDriftNearCenterIsRemoved() {
        var p = HeadphonePose()
        // Head still, sensor drifts 3°/min (0.05°/s) to the left for two minutes.
        let out = run(&p, from: 0, seconds: 120) { -0.05 * $0 }
        XCTAssertLessThan(abs(out), 0.5, "uncorrected it would be 6°")
    }

    func testDeliberateLookToTheSideIsKept() {
        var p = HeadphonePose()
        _ = run(&p, from: 0, seconds: 1) { _ in 0 }
        let out = run(&p, from: 1, seconds: 10) { _ in -10 } // head turned 10° right, held
        XCTAssertEqual(out, 10, accuracy: 1e-9)
    }

    func testMovingHeadIsNotCorrected() throws {
        var p = HeadphonePose()
        // Slow sway near center at 20°/s: never still, so no correction.
        var out = 0.0
        for i in 0...50 {
            let t = Double(i) * 0.02
            out = try XCTUnwrap(p.pose(yaw: -20 * t * rad, pitch: 0, roll: 0, time: t))[3]
            if i == 5 { XCTAssertEqual(out, 2, accuracy: 1e-9) }
        }
        XCTAssertEqual(out, 20, accuracy: 1e-9)
    }

    func testDriftIsPulledTowardTheRecenterPoseNotTheFirstSample() {
        var p = HeadphonePose()
        _ = run(&p, from: 0, seconds: 1) { _ in 0 }
        // Head now held 2° right; the user recenters there (the daemon's center becomes 2°).
        let atRecenter = run(&p, from: 1, seconds: 1) { _ in -2 }
        p.recenter()
        // Still head, no drift: the view must stay at the new center (before the fix it slid to 0).
        let held = run(&p, from: 2, seconds: 30) { _ in -2 }
        XCTAssertEqual(held, atRecenter, accuracy: 1e-9)
        // Drift after the recenter is pulled back to the new center.
        let drifted = run(&p, from: 32, seconds: 120) { -2 - 0.05 * ($0 - 32) }
        XCTAssertEqual(drifted, atRecenter, accuracy: 0.5)
    }

    func testHoldJustOutsideTheWindowIsKept() {
        var p = HeadphonePose()
        _ = run(&p, from: 0, seconds: 1) { _ in 0 }
        let out = run(&p, from: 1, seconds: 10) { _ in -3.5 }
        XCTAssertEqual(out, 3.5, accuracy: 1e-9)
    }
}
