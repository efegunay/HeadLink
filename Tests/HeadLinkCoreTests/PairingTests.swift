import XCTest
@testable import HeadLinkCore

final class PairingTests: XCTestCase {
    private let now = 1_765_000_000.0 // wall clock (s since 1970)
    private var payload: Data { Data((0..<72).map { UInt8($0) }) }
    private func seq(_ t: Double) -> UInt64 { UInt64(t * 1e6) }

    func testSignedPacketVerifies() {
        let p = Pairing.generate()
        let packet = p.sign(payload, sequence: seq(now))
        XCTAssertEqual(packet.count, Pairing.packetSize)
        XCTAssertEqual(packet.prefix(72), payload, "pose bytes stay where the parser expects them")
        XCTAssertEqual(p.verify(packet, lastSequence: 0, now: now), .success(seq(now)))
    }

    func testRejectsUnsignedForgedReplayedStale() {
        let p = Pairing.generate()
        XCTAssertEqual(p.verify(payload, lastSequence: 0, now: now), .failure(.unsigned))

        var tampered = p.sign(payload, sequence: seq(now))
        tampered[10] ^= 1
        XCTAssertEqual(p.verify(tampered, lastSequence: 0, now: now), .failure(.forged))

        let other = Pairing.generate().sign(payload, sequence: seq(now))
        XCTAssertEqual(p.verify(other, lastSequence: 0, now: now), .failure(.forged))

        let packet = p.sign(payload, sequence: seq(now))
        XCTAssertEqual(p.verify(packet, lastSequence: seq(now), now: now), .failure(.replayed))

        let old = p.sign(payload, sequence: seq(now - 120))
        XCTAssertEqual(p.verify(old, lastSequence: 0, now: now), .failure(.stale))
    }

    func testPayloadRoundTripAndFingerprint() throws {
        let p = Pairing.generate()
        let text = p.payload(macName: "Pilot's MacBook Pro")
        XCTAssertTrue(text.hasPrefix("headlink://pair?"))
        let parsed = try XCTUnwrap(Pairing.parse(payload: text))
        XCTAssertEqual(parsed.pairing, p)
        XCTAssertEqual(parsed.macName, "Pilot's MacBook Pro")
        XCTAssertEqual(p.fingerprint.count, 12)
        XCTAssertNotEqual(p.fingerprint, Pairing.generate().fingerprint)
        XCTAssertNil(Pairing.parse(payload: "headlink://pair?v=1&k=short"))
        XCTAssertNil(Pairing.parse(payload: "https://example.com"))
        XCTAssertEqual(Pairing(base64: p.base64), p)
    }

    func testSignedPacketStillParsesAsPose() throws {
        var values = [Double](repeating: 0, count: 9)
        values[2] = 60; values[3] = 12.5; values[6] = 100
        var data = Data()
        for v in values { withUnsafeBytes(of: v.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
        let packet = Pairing.generate().sign(data, sequence: seq(now))
        let pose = try XCTUnwrap(Pose(opentrack: packet))
        XCTAssertEqual(pose.yaw, 12.5)
        XCTAssertEqual(pose.captureTime, 100)
    }
}
