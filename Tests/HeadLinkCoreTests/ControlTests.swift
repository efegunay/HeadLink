import XCTest
@testable import HeadLinkCore

final class ControlTests: XCTestCase {
    func testTokenComparison() {
        XCTAssertTrue(ControlAuth.matches("abc123", "abc123"))
        XCTAssertFalse(ControlAuth.matches("abc124", "abc123"))
        XCTAssertFalse(ControlAuth.matches("abc12", "abc123"))
        XCTAssertFalse(ControlAuth.matches("", "abc123"))
    }

    func testRequestRoundTrip() throws {
        let request = ControlRequest(token: "secret", command: .pair(key: "a2V5"))
        let decoded = try JSONDecoder().decode(ControlRequest.self, from: JSONEncoder().encode(request))
        XCTAssertEqual(decoded.token, "secret")
        guard case .pair(let key) = decoded.command else { return XCTFail("wrong command") }
        XCTAssertEqual(key, "a2V5")
    }

    func testBareCommandIsNotARequest() throws {
        // Old clients sent the command alone; the daemon must not accept that as authorized.
        let bare = try JSONEncoder().encode(ControlCommand.recenter)
        XCTAssertNil(try? JSONDecoder().decode(ControlRequest.self, from: bare))
    }
}
