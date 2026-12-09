import XCTest
@testable import HeadLinkCore

final class ResponseCurveTests: XCTestCase {
    private func axis(_ json: String) throws -> Settings.Axis {
        try JSONDecoder().decode(Settings.Axis.self, from: Data(json.utf8))
    }

    private func assertNonDecreasing(_ c: ResponseCurve, to end: Double = 1.5, file: StaticString = #filePath, line: UInt = #line) {
        var last = 0.0
        for i in 0...300 {
            let v = c.value(end * Double(i) / 300)
            XCTAssertTrue(v.isFinite, "not finite at step \(i)", file: file, line: line)
            XCTAssertGreaterThanOrEqual(v, last - 1e-12, "decreases at step \(i)", file: file, line: line)
            last = v
        }
    }

    func testOldProfileAxisIsPowerAndMapsExactlyAsBefore() throws {
        let a = try axis(#"{"gain": 40, "deadzone": 0.5, "exponent": 1.3, "range": 30, "invert": false}"#)
        XCTAssertNil(a.curve)
        XCTAssertEqual(ResponseCurve(axis: a).kind, .power)
        for deg in [-40.0, -12.5, -0.3, 0, 0.6, 7, 29.5, 45] {
            let magnitude = max(0, abs(deg) - 0.5)
            let old = magnitude > 0 ? pow(magnitude / 30, 1.3) * 30 * 40 : 0
            XCTAssertEqual(Mapper.shape(deg, axis: a), deg < 0 ? -old : old, accuracy: 1e-9, "\(deg)°")
        }
    }

    func testUnknownKindFallsBackToPower() throws {
        let a = try axis(#"{"gain": 1, "deadzone": 0, "exponent": 2, "range": 10, "invert": false, "curve": "wobbly"}"#)
        XCTAssertEqual(ResponseCurve(axis: a).kind, .power)
        XCTAssertEqual(Mapper.shape(5, axis: a), pow(0.5, 2) * 10, accuracy: 1e-9)
    }

    func testLinearIgnoresExponent() throws {
        let a = try axis(#"{"gain": 10, "deadzone": 1, "exponent": 2.5, "range": 20, "invert": false, "curve": "linear"}"#)
        XCTAssertEqual(Mapper.shape(11, axis: a), 100, accuracy: 1e-9)
        XCTAssertEqual(Mapper.shape(-41, axis: a), -400, accuracy: 1e-9)
        XCTAssertEqual(Mapper.shape(0.5, axis: a), 0)
    }

    func testSCurveIsSymmetricAndHoldsAtTheEnd() {
        let c = ResponseCurve(kind: .scurve, exponent: 2)
        XCTAssertEqual(c.value(0), 0)
        XCTAssertEqual(c.value(0.5), 0.5, accuracy: 1e-12)
        XCTAssertEqual(c.value(0.25) + c.value(0.75), 1, accuracy: 1e-12)
        XCTAssertLessThan(c.value(0.1), 0.1)            // softer than linear near center
        XCTAssertEqual(c.value(1), 1)
        XCTAssertEqual(c.value(3), 1)                   // holds past the end
        assertNonDecreasing(c)
        XCTAssertEqual(ResponseCurve(kind: .scurve, exponent: 1).value(0.3), 0.3, accuracy: 1e-12)
    }

    func testCustomPassesThroughPointsAndStaysMonotone() {
        let pts = [ResponseCurve.Point(x: 0.2, y: 0.05), .init(x: 0.5, y: 0.2), .init(x: 0.8, y: 0.7)]
        let c = ResponseCurve(kind: .custom, points: pts)
        for p in pts { XCTAssertEqual(c.value(p.x), p.y, accuracy: 1e-12) }
        XCTAssertEqual(c.value(1), 1, accuracy: 1e-12)
        XCTAssertGreaterThan(c.value(1.2), 1)           // continues past the end
        assertNonDecreasing(c)
        // Flat stretch stays flat (no overshoot).
        let flat = ResponseCurve(kind: .custom, points: [.init(x: 0.3, y: 0.4), .init(x: 0.6, y: 0.4)])
        XCTAssertEqual(flat.value(0.45), 0.4, accuracy: 1e-12)
        assertNonDecreasing(flat)
    }

    func testCustomWithoutPointsIsLinear() {
        let c = ResponseCurve(kind: .custom)
        XCTAssertEqual(c.value(0.37), 0.37, accuracy: 1e-12)
        XCTAssertEqual(c.value(1.5), 1.5, accuracy: 1e-12)
    }

    func testBadCustomPointsAreMadeSafe() throws {
        let a = try axis(#"""
        {"gain": 10, "deadzone": 0, "exponent": 1, "range": 30, "invert": false, "curve": "custom",
         "curvePoints": [[0.9, 0.2], [0.5], [-3, 2], [0.5, 0.6], [0.505, 0.1], [7, 0.5], [0.3, -1]]}
        """#)
        let c = ResponseCurve(axis: a)
        let safe = c.sanitizedPoints
        XCTAssertEqual(safe.map(\.x), [0.3, 0.5, 0.9])   // bad pair, clamped ends and near-duplicate dropped
        XCTAssertEqual(safe.map(\.y), [0, 0.6, 0.6])     // y never decreases
        assertNonDecreasing(c)
        for deg in stride(from: -50.0, through: 50, by: 0.5) {
            XCTAssertTrue(Mapper.shape(deg, axis: a).isFinite)
        }
    }

    func testNonFiniteValuesGiveFiniteOutput() {
        XCTAssertEqual(ResponseCurve(kind: .power, exponent: .nan).value(0.5), 0.5, accuracy: 1e-12)
        XCTAssertEqual(ResponseCurve(kind: .scurve, exponent: .infinity).value(0.3), 0.3, accuracy: 1e-12)
        XCTAssertEqual(ResponseCurve(kind: .linear).value(.nan), 0)
        let c = ResponseCurve(kind: .custom, points: [.init(x: .nan, y: 0.5), .init(x: 0.5, y: .infinity)])
        assertNonDecreasing(c)
    }

    func testSeededPointsFollowTheCurrentCurve() {
        let c = ResponseCurve(kind: .power, exponent: 2)
        var custom = c
        custom.kind = .custom
        custom.points = c.seededPoints()
        for u in [0.25, 0.5, 0.75] { XCTAssertEqual(custom.value(u), c.value(u), accuracy: 1e-12) }
    }

    func testTuningKeepsSeparateCurvesPerAxis() throws {
        let profile = Data(#"""
        {"yaw": {"gain": 22, "deadzone": 0.3, "exponent": 1.3, "range": 30, "invert": false},
         "pitch": {"gain": 30, "deadzone": 0.3, "exponent": 1.3, "range": 20, "invert": false}}
        """#.utf8)
        let base = try JSONDecoder().decode(Settings.self, from: profile)
        var t = Tuning(settings: base)
        t.yawCurve = ResponseCurve(kind: .custom, exponent: 1.3, points: [.init(x: 0.4, y: 0.2)])
        t.pitchCurve = ResponseCurve(kind: .scurve, exponent: 2.2)
        t.pitchRange = 15
        let out = try Tuning.apply(t, to: profile, fallback: base)
        let s = try JSONDecoder().decode(Settings.self, from: out)
        XCTAssertEqual(s.yaw.curve, "custom")
        XCTAssertEqual(s.yaw.curvePoints ?? [], [[0.4, 0.2]])
        XCTAssertEqual(s.pitch.curve, "scurve")
        XCTAssertEqual(s.pitch.exponent, 2.2)
        XCTAssertEqual(s.pitch.range, 15)
        XCTAssertEqual(s.yaw.range, 30)
        XCTAssertEqual(Tuning(settings: s), t)
    }

    func testCameraSectionDoesNotInheritTheIPhoneCurve() throws {
        let profile = Data(#"""
        {"yaw": {"gain": 22, "deadzone": 0.3, "exponent": 1.3, "range": 30, "invert": false, "curve": "scurve"},
         "pitch": {"gain": 30, "deadzone": 0.3, "exponent": 1.3, "range": 20, "invert": false, "curve": "scurve"}}
        """#.utf8)
        let cam = try JSONDecoder().decode(Settings.self, from: SourceProfile.effective(profile, source: .camera))
        var t = Tuning(settings: cam)
        XCTAssertEqual(t.yawCurve.kind, .scurve)
        t.yawCurve.kind = .power
        let out = try Tuning.apply(t, to: profile, fallback: cam, source: .camera)
        let camOut = try JSONDecoder().decode(Settings.self, from: SourceProfile.effective(out, source: .camera))
        XCTAssertEqual(ResponseCurve(axis: camOut.yaw).kind, .power)
        let phone = try JSONDecoder().decode(Settings.self, from: SourceProfile.effective(out, source: .iPhone))
        XCTAssertEqual(phone.yaw.curve, "scurve")
    }

    func testRemovingAllCustomPointsIsSaved() throws {
        let profile = Data(#"""
        {"yaw": {"gain": 22, "deadzone": 0.3, "exponent": 1.3, "range": 30, "invert": false,
                 "curve": "custom", "curvePoints": [[0.5, 0.2]]},
         "pitch": {"gain": 30, "deadzone": 0.3, "exponent": 1.3, "range": 20, "invert": false,
                   "curve": "custom", "curvePoints": [[0.5, 0.2]]}}
        """#.utf8)
        let base = try JSONDecoder().decode(Settings.self, from: profile)
        var t = Tuning(settings: base)
        t.yawCurve.points = []
        t.pitchCurve = ResponseCurve(kind: .linear)
        let s = try JSONDecoder().decode(Settings.self, from: Tuning.apply(t, to: profile, fallback: base))
        XCTAssertEqual(s.yaw.curvePoints ?? [[9]], [])
        XCTAssertNil(s.pitch.curvePoints)
        XCTAssertEqual(Tuning(settings: s), t)
    }

    func testRangeOutsideSliderLimitsSurvivesOtherEdits() throws {
        let profile = Data(#"""
        {"yaw": {"gain": 22, "deadzone": 0.3, "exponent": 1.3, "range": 120, "invert": false},
         "pitch": {"gain": 30, "deadzone": 0.3, "exponent": 1.3, "range": 20, "invert": false}}
        """#.utf8)
        let base = try JSONDecoder().decode(Settings.self, from: profile)
        var t = Tuning(settings: base)
        t.yawGain = 25
        let s = try JSONDecoder().decode(Settings.self, from: Tuning.apply(t, to: profile, fallback: base))
        XCTAssertEqual(s.yaw.range, 120)
        XCTAssertEqual(s.yaw.gain, 25)
    }

    func testSteepCustomEndIsCappedPastTheRange() {
        let c = ResponseCurve(kind: .custom, points: [.init(x: 0.97, y: 0)])
        XCTAssertLessThanOrEqual(c.value(2), 1 + Spline.maxEndSlope + 1e-9)
    }

    func testProfilePointsAreLoadedSortedAndSafe() throws {
        let a = try axis(#"{"gain": 1, "deadzone": 0, "exponent": 1, "range": 10, "invert": false, "curve": "custom", "curvePoints": [[0.7, 0.8], [0.2, 0.1]]}"#)
        XCTAssertEqual(ResponseCurve(axis: a).points.map(\.x), [0.2, 0.7])
    }
}
