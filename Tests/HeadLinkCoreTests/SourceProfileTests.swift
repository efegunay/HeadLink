import XCTest
@testable import HeadLinkCore

final class SourceProfileTests: XCTestCase {
    private let profile = Data("""
    {"filterMinCutoff": 0.5, "yaw": {"gain": 22, "deadzone": 0.3, "exponent": 1.3, "range": 30, "invert": false, "smoothing": 0.6},
     "pitch": {"gain": 30, "deadzone": 0.3, "exponent": 1.3, "range": 20, "invert": false, "smoothing": 0.6},
     "targetBundleID": "com.example.game"}
    """.utf8)

    private func settings(_ json: Data, _ source: PoseSourceKind) throws -> Settings {
        try JSONDecoder().decode(Settings.self, from: SourceProfile.effective(json, source: source))
    }

    private func root(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testIPhoneUsesTopLevelKeys() throws {
        let s = try settings(profile, .iPhone)
        XCTAssertEqual(s.yaw.gain, 22)
        XCTAssertEqual(s.filterMinCutoff, 0.5)
    }

    func testCameraWithoutSectionGetsSteadierDefaults() throws {
        let s = try settings(profile, .camera)
        XCTAssertEqual(s.yaw.gain, 22) // speed is per game, not per source
        XCTAssertEqual(s.filterMinCutoff, 0.3, accuracy: 1e-9)
        XCTAssertEqual(s.yaw.deadzone, 0.5, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(s.pitch.smoothing), 0.9, accuracy: 1e-9)
        XCTAssertEqual(s.targetBundleID, "com.example.game")
    }

    func testCameraSectionOverridesKeyByKey() throws {
        var r = try root(profile)
        r["camera"] = ["yaw": ["deadzone": 1.0], "maxSpeed": 400]
        let json = try JSONSerialization.data(withJSONObject: r)
        let cam = try settings(json, .camera)
        XCTAssertEqual(cam.yaw.deadzone, 1.0)
        XCTAssertEqual(cam.yaw.gain, 22)      // rest of the axis kept
        XCTAssertEqual(cam.maxSpeed, 400)
        XCTAssertEqual(cam.filterMinCutoff, 0.5) // a section replaces the defaults entirely
        let phone = try settings(json, .iPhone)
        XCTAssertEqual(phone.yaw.deadzone, 0.3)
        XCTAssertEqual(phone.maxSpeed, 0)
        XCTAssertNil(try root(SourceProfile.effective(json, source: .iPhone))["camera"])
    }

    func testTuningCameraWritesIntoCameraSection() throws {
        var t = Tuning(settings: try settings(profile, .camera))
        t.yawGain = 18
        t.deadzone = 0.9
        let out = try Tuning.apply(t, to: profile, fallback: Settings(), source: .camera)
        let r = try root(out)
        let yaw = try XCTUnwrap(r["yaw"] as? [String: Any])
        XCTAssertEqual(yaw["gain"] as? Double, 22)    // iPhone values untouched
        XCTAssertEqual(yaw["deadzone"] as? Double, 0.3)
        let cam = try settings(out, .camera)
        XCTAssertEqual(cam.yaw.gain, 18)
        XCTAssertEqual(cam.pitch.deadzone, 0.9)
        XCTAssertEqual(cam.filterMinCutoff, 0.3, accuracy: 1e-9) // seeded defaults kept
        XCTAssertEqual(Tuning(settings: cam), t)
    }

    func testTuningIPhoneLeavesCameraSectionAlone() throws {
        var r = try root(profile)
        r["camera"] = ["yaw": ["deadzone": 1.0]]
        var t = Tuning(settings: try settings(profile, .iPhone))
        t.deadzone = 0.4
        let out = try Tuning.apply(t, to: JSONSerialization.data(withJSONObject: r), fallback: Settings())
        XCTAssertEqual(try settings(out, .iPhone).yaw.deadzone, 0.4)
        XCTAssertEqual(try settings(out, .camera).yaw.deadzone, 1.0)
    }

    func testAirPodsWithoutSectionUsesIPhoneTuning() throws {
        var r = try root(profile)
        r["camera"] = ["yaw": ["deadzone": 1.0]]
        let json = try JSONSerialization.data(withJSONObject: r)
        let pods = try settings(json, .airpods)
        XCTAssertEqual(pods.yaw.deadzone, 0.3)       // not the camera's values
        XCTAssertEqual(pods.filterMinCutoff, 0.5)
        XCTAssertEqual(pods.gapThreshold, 0.35)
        XCTAssertEqual(pods.maxPlayoutDelay, 0.06)
        XCTAssertEqual(pods.predictTime, 0.06)
        XCTAssertEqual(try settings(json, .iPhone).gapThreshold, 0.1)
        let out = try root(SourceProfile.effective(json, source: .airpods))
        XCTAssertNil(out["camera"])
        XCTAssertNil(out["airpods"])
    }

    func testTuningAirPodsWritesOnlyAirPodsSection() throws {
        var r = try root(profile)
        r["camera"] = ["yaw": ["deadzone": 1.0]]
        var t = Tuning(settings: try settings(profile, .airpods))
        t.yawGain = 30
        t.deadzone = 0.1
        let out = try Tuning.apply(t, to: JSONSerialization.data(withJSONObject: r), fallback: Settings(), source: .airpods)
        let pods = try settings(out, .airpods)
        XCTAssertEqual(pods.yaw.gain, 30)
        XCTAssertEqual(pods.pitch.deadzone, 0.1)
        XCTAssertEqual(pods.pitch.gain, 30)          // pitch gain comes from the tuning too
        XCTAssertEqual(try settings(out, .iPhone).yaw.gain, 22)
        XCTAssertEqual(try settings(out, .camera).yaw.deadzone, 1.0)
        XCTAssertEqual(Tuning(settings: pods), t)
    }
}
