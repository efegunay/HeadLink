import XCTest
@testable import HeadLinkCore

final class GazeCalibrationTests: XCTestCase {
    /// Synthetic ARKit-like eye response: compressed and asymmetric (more range to the right).
    private func eye(for x: Double, _ y: Double) -> (Double, Double) {
        let yaw = x < 0.5 ? (x - 0.5) * 14 : (x - 0.5) * 30 + 2 * (x - 0.5) * (x - 0.5) * 10
        let pitch = (0.5 - y) * 16 + 1.5 * yaw * 0.05
        return (yaw, pitch)
    }

    func testQuadraticFitRecoversScreenPointsOnHeldOutDots() {
        let v = [0.05, 0.275, 0.5, 0.725, 0.95]
        var dots = v.flatMap { y in v.map { x -> GazeCalibration.Dot in
            let e = eye(for: x, y)
            return .init(x: x, y: y, eyeYaw: e.0, eyePitch: e.1, isValidation: false)
        } }
        for (x, y) in [(0.17, 0.39), (0.61, 0.17), (0.83, 0.61), (0.39, 0.83)] {
            let e = eye(for: x, y)
            dots.append(.init(x: x, y: y, eyeYaw: e.0, eyePitch: e.1, isValidation: true))
        }
        let model = GazeCalibration.fit(dots: dots, screenWidth: 1512, screenHeight: 982)
        XCTAssertNotNil(model)
        XCTAssertLessThan(model!.validationErrorX!, 0.06, "piecewise response approximated by the quadratic")
        XCTAssertLessThan(model!.validationErrorY!, 0.03)
    }

    func testParsesTraceAndSchedule() {
        let schedule = """
        {"screenWidth": 100, "screenHeight": 50, "dwell": 2,
         "points": [{"index": 0, "x": 0.1, "y": 0.2, "set": "validation", "start": 10, "end": 12}]}
        """.data(using: .utf8)!
        var trace = "listener: ready\n"
        for i in 0..<60 {
            let t = 10.0 + Double(i) / 30
            trace += String(format: "trace t %.4f raw +0.00 +0.00 filt +0.00 +0.00 dx 0 dy 0 cap 1.0 eye %+.2f %+.2f\n",
                            t, t < 10.8 ? 9.0 : 2.0, -3.0)
        }
        let parsed = GazeCalibration.dots(trace: trace, schedule: schedule)
        XCTAssertEqual(parsed?.dots.count, 1)
        XCTAssertEqual(parsed?.dots[0].eyeYaw, 2.0, "samples in the settle time are skipped")
        XCTAssertEqual(parsed?.dots[0].isValidation, true)
        XCTAssertEqual(parsed?.width, 100)
    }

    func testHeadAwareModelAddsHeadTerms() {
        var m = GazeCalibration(wx: [0.5, 0.02, 0, 0, 0, 0, 0.0175, 0], wy: [0.5, 0, -0.03, 0, 0, 0, 0, -0.03],
                                screenWidth: 100, screenHeight: 50, validationErrorX: nil, validationErrorY: nil,
                                created: Date())
        XCTAssertTrue(m.usesHead)
        let p = m.predict(eyeYaw: 0, eyePitch: 0, headYaw: 10, headPitch: 0)
        XCTAssertEqual(p.x, 0.675, accuracy: 1e-9)
        m.wx = Array(m.wx.prefix(6)); m.wy = Array(m.wy.prefix(6))
        XCTAssertFalse(m.usesHead)
        XCTAssertEqual(m.predict(eyeYaw: 0, eyePitch: 0, headYaw: 10, headPitch: 0).x, 0.5, accuracy: 1e-9)
    }

    func testAdjustRecoversOffsetAndScale() {
        let targets: [(x: Double, y: Double)] = [(0.5, 0.5), (0.15, 0.15), (0.85, 0.15), (0.15, 0.85), (0.85, 0.85)]
        // Raw model output drifted: x stretched by 1.25 around 0.5, y shifted down by 0.1.
        let raw = targets.map { (x: 0.5 + ($0.x - 0.5) * 1.25, y: $0.y + 0.1) }
        let a = GazeAdjust.fit(raw: raw, target: targets)!
        for (r, t) in zip(raw, targets) {
            let p = a.apply(r)
            XCTAssertEqual(p.x, t.x, accuracy: 1e-9)
            XCTAssertEqual(p.y, t.y, accuracy: 1e-9)
        }
        XCTAssertEqual(a.scaleX, 0.8, accuracy: 1e-9)
    }
}
