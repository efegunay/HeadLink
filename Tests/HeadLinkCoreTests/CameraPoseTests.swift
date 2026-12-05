import XCTest
@testable import HeadLinkCore

final class CameraPoseTests: XCTestCase {
    private func face(yaw: Double = 0, pitch: Double = 0, roll: Double = 0,
                      cx: Double = 0.5, cy: Double = 0.5, width: Double = 0.25) -> CameraPose.Face {
        .init(yaw: yaw, pitch: pitch, roll: roll,
              x: cx - width / 2, y: cy - width / 2, width: width, height: width)
    }

    func testCenteredFaceAtExpectedDistance() throws {
        let p = try XCTUnwrap(CameraPose.pose(face()))
        // 15 cm face filling 25% of a 70° image: z = 15 / (0.25 · 2 tan 35°) ≈ 42.8 cm.
        XCTAssertEqual(p[2], 15 / (0.25 * 2 * tan(35 * Double.pi / 180)), accuracy: 1e-9)
        XCTAssertEqual(p[0], 0, accuracy: 1e-9)
        XCTAssertEqual(p[1], 0, accuracy: 1e-9)
        XCTAssertEqual(Array(p[3...5]), [0, 0, 0])
    }

    func testCloserFaceIsSmallerZ() throws {
        let far = try XCTUnwrap(CameraPose.pose(face(width: 0.2)))
        let near = try XCTUnwrap(CameraPose.pose(face(width: 0.4)))
        XCTAssertEqual(near[2], far[2] / 2, accuracy: 1e-9)
    }

    func testAnglesInDegreesWithPhoneSigns() throws {
        let p = try XCTUnwrap(CameraPose.pose(face(yaw: 0.2, pitch: -0.1, roll: 0.05)))
        let deg = 180 / Double.pi
        XCTAssertEqual(p[3], -0.2 * deg, accuracy: 1e-9) // mirrored: image yaw flips
        XCTAssertEqual(p[4], 0.1 * deg, accuracy: 1e-9)  // Vision pitch > 0 = looking down
        XCTAssertEqual(p[5], -0.05 * deg, accuracy: 1e-9)
    }

    func testFaceRightInImageIsUserLeft() throws {
        // The camera mirrors the user: a face on the image's right side is the user's left.
        let p = try XCTUnwrap(CameraPose.pose(face(cx: 0.7, cy: 0.6)))
        XCTAssertLessThan(p[0], 0)
        XCTAssertGreaterThan(p[1], 0)
    }

    func testRejectsBadInput() {
        XCTAssertNil(CameraPose.pose(face(width: 0)))
        XCTAssertNil(CameraPose.pose(face(yaw: .nan)))
    }

    func testPayloadRoundTripsThroughPoseParser() throws {
        let values = try XCTUnwrap(CameraPose.pose(face(yaw: 0.3, pitch: 0.1)))
        let data = CameraPose.payload(values, captureTime: 1234.5)
        XCTAssertEqual(data.count, Pairing.payloadSize)
        let pose = try XCTUnwrap(Pose(opentrack: data))
        XCTAssertEqual(pose.yaw, values[3], accuracy: 1e-12)
        XCTAssertEqual(pose.pitch, values[4], accuracy: 1e-12)
        XCTAssertEqual(pose.z, values[2], accuracy: 1e-12)
        XCTAssertEqual(pose.captureTime, 1234.5)
        XCTAssertNil(pose.eyeYaw) // NaN eyes = no gaze data
        // Signed like the phone's packets.
        let pairing = Pairing.generate()
        XCTAssertEqual(pairing.sign(data, sequence: 1).count, Pairing.packetSize)
    }

    func testLoopbackSenderIsThisMac() {
        // The Mac camera source sends from loopback; allowedSender must not block it.
        XCTAssertTrue(UDPReceiver.isLoopback("127.0.0.1"))
        XCTAssertTrue(UDPReceiver.isLoopback("::1"))
        XCTAssertTrue(UDPReceiver.isLoopback("::ffff:127.0.0.1"))
        XCTAssertFalse(UDPReceiver.isLoopback("192.168.1.115"))
    }
}
