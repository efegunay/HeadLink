import XCTest
@testable import HeadLinkCore

final class UpdateCheckTests: XCTestCase {
    func testVersionOrder() {
        XCTAssertTrue(UpdateCheck.isNewer("1.1.0", than: "1.0.0"))
        XCTAssertTrue(UpdateCheck.isNewer("1.10.0", than: "1.9.2"))
        XCTAssertTrue(UpdateCheck.isNewer("2", than: "1.9.9"))
        XCTAssertFalse(UpdateCheck.isNewer("1.0.0", than: "1.0.0"))
        XCTAssertFalse(UpdateCheck.isNewer("1.1", than: "1.1.0"))
        XCTAssertFalse(UpdateCheck.isNewer("1.0.9", than: "1.1.0"))
        XCTAssertFalse(UpdateCheck.isNewer("1.1.0-beta", than: "1.1.0"))
    }

    func testParseRelease() {
        let json = #"{"tag_name":"v1.2.0","html_url":"https://github.com/efegunay/HeadLink/releases/tag/v1.2.0","draft":false,"prerelease":false}"#
        XCTAssertEqual(UpdateCheck.parse(Data(json.utf8)),
                       .init(version: "1.2.0", page: URL(string: "https://github.com/efegunay/HeadLink/releases/tag/v1.2.0")!))
        let pre = #"{"tag_name":"v2.0.0","html_url":"https://example.com","prerelease":true}"#
        XCTAssertNil(UpdateCheck.parse(Data(pre.utf8)))
        XCTAssertNil(UpdateCheck.parse(Data(#"{"message":"Not Found"}"#.utf8)))
    }
}
