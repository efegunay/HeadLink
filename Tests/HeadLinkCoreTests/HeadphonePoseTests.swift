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
}
