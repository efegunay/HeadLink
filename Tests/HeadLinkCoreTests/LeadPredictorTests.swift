import XCTest
@testable import HeadLinkCore

final class LeadPredictorTests: XCTestCase {
    private func run(speed: Double, seconds: Double = 0.5, lead: Double = 0.04) -> (actual: Double, predicted: Double) {
        var p = LeadPredictor(maxLead: lead)
        var t = 0.0
        var out = (yaw: 0.0, pitch: 0.0)
        var yaw = 0.0
        while t < seconds {
            t += 1.0 / 60
            yaw = speed * t
            out = p.predict(yaw: yaw, pitch: 0, time: t)
        }
        return (yaw, out.yaw)
    }

    func testFastTurnGetsFullLead() {
        let r = run(speed: 90) // 90°/s, above fullSpeed
        XCTAssertEqual(r.predicted - r.actual, 90 * 0.04, accuracy: 0.1)
    }

    func testSlowMotionGetsNoLead() {
        let r = run(speed: 5) // below minSpeed
        XCTAssertEqual(r.predicted, r.actual, accuracy: 1e-9)
    }

    func testDisabledPassesThrough() {
        var p = LeadPredictor(maxLead: 0.04)
        _ = p.predict(yaw: 0, pitch: 0, time: 0)
        let out = p.predict(yaw: 2, pitch: 1, time: 1.0 / 60, enabled: false)
        XCTAssertEqual(out.yaw, 2)
        XCTAssertEqual(out.pitch, 1)
    }
}
