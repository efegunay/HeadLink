import XCTest
@testable import HeadLinkCore

/// Hostile or corrupt input must never crash the root daemon or flood the HID device.
final class InputSafetyTests: XCTestCase {
    private func packet(_ values: [Double]) -> Data {
        var data = Data()
        for v in values { withUnsafeBytes(of: v.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
        return data
    }

    func testPoseParsesAllFormats() throws {
        let six = try XCTUnwrap(Pose(opentrack: packet([1, 2, 60, 10, -5, 0])))
        XCTAssertEqual(six.yaw, 10)
        XCTAssertNil(six.captureTime)
        let seven = try XCTUnwrap(Pose(opentrack: packet([1, 2, 60, 10, -5, 0, 123.5])))
        XCTAssertEqual(seven.captureTime, 123.5)
        let nine = try XCTUnwrap(Pose(opentrack: packet([1, 2, 60, 10, -5, 0, 123.5, 3, 4])))
        XCTAssertEqual(nine.eyeYaw, 3)
        XCTAssertNil(Pose(opentrack: packet([1, 2, 3, 4, 5])))
    }

    func testPoseRejectsNonFiniteAndAbsurdValues() {
        XCTAssertNil(Pose(opentrack: packet([0, 0, 60, .nan, 0, 0])))
        XCTAssertNil(Pose(opentrack: packet([0, 0, 60, 0, .infinity, 0])))
        XCTAssertNil(Pose(opentrack: packet([0, 0, 60, 1e10, 0, 0])))
        XCTAssertNil(Pose(opentrack: packet([1e300, 0, 60, 0, 0, 0])))
        // Bad eye angles only drop the eye data.
        let pose = Pose(opentrack: packet([0, 0, 60, 5, 0, 0, 1, .nan, 0]))
        XCTAssertNotNil(pose)
        XCTAssertNil(pose?.eyeYaw)
    }

    func testMapperSurvivesGarbage() {
        var s = Settings()
        s.yaw.limit = nil
        s.pitch.limit = nil
        var mapper = Mapper(settings: s)
        _ = mapper.update(yaw: 0, pitch: 0, emit: true)
        for value in [Double.nan, .infinity, -.infinity, 1e300] {
            let d = mapper.update(yaw: value, pitch: value, emit: true)
            XCTAssertLessThanOrEqual(abs(d.dx), 2 * Int(Mapper.maxCounts))
            XCTAssertLessThanOrEqual(abs(d.dy), 2 * Int(Mapper.maxCounts))
        }
        mapper.snap(dx: .nan, dy: 1)
        mapper.snap(dx: 1e300, dy: -1e300)
        let d = mapper.update(yaw: 0, pitch: 0, emit: true)
        XCTAssertLessThanOrEqual(abs(d.dx), 2 * Int(Mapper.maxCounts))
    }

    func testLocalNetworkFilter() {
        for host in ["192.168.1.113", "10.0.0.5", "172.20.1.1", "169.254.3.4", "127.0.0.1",
                     "::1", "fe80::1%en0", "fd12::5", "::ffff:192.168.1.9"] {
            XCTAssertTrue(UDPReceiver.isLocalNetwork(host), host)
        }
        for host in ["8.8.8.8", "172.32.0.1", "100.64.0.1", "2001:db8::1", "phone.local"] {
            XCTAssertFalse(UDPReceiver.isLocalNetwork(host), host)
        }
    }
}
