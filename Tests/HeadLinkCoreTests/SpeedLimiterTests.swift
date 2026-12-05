import XCTest
@testable import HeadLinkCore

final class SpeedLimiterTests: XCTestCase {
    func testCapsSpeedButDeliversEverything() {
        var limiter = SpeedLimiter(maxSpeed: 550)
        var t = 0.0
        var sent = (x: 0, y: 0)
        var perSecond: [Int: Double] = [:]
        // A fast head flick: 3000 x 1500 counts requested at once, then nothing.
        var first = true
        while t < 8 {
            let d = limiter.step(dx: first ? 3000 : 0, dy: first ? 1500 : 0, now: t)
            first = false
            sent.x += d.dx
            sent.y += d.dy
            perSecond[Int(t), default: 0] += hypot(Double(d.dx), Double(d.dy))
            t += 0.004
        }
        XCTAssertEqual(sent.x, 3000, "nothing is lost")
        XCTAssertEqual(sent.y, 1500, "nothing is lost")
        for (second, distance) in perSecond {
            XCTAssertLessThanOrEqual(distance, 550 * 1.03, "second \(second) exceeded the cap")
        }
    }

    func testSlowMotionPassesUnchanged() {
        var limiter = SpeedLimiter(maxSpeed: 550)
        var t = 0.0
        for _ in 0..<500 { // 1 count per 4 ms = 250 counts/s, below the cap
            let d = limiter.step(dx: 1, dy: 0, now: t)
            XCTAssertEqual(d.dx, 1)
            t += 0.004
        }
        XCTAssertEqual(limiter.backlog, 0)
    }

    func testOffWhenZero() {
        var limiter = SpeedLimiter(maxSpeed: 0)
        let d = limiter.step(dx: 5000, dy: -20, now: 0)
        XCTAssertEqual(d.dx, 5000)
        XCTAssertEqual(d.dy, -20)
    }
}
