import XCTest
@testable import HeadLinkCore

final class SourceProfileTests: XCTestCase {
    private let profile = Data("""
    {"filterMinCutoff": 0.5, "yaw": {"gain": 22, "deadzone": 0.3, "exponent": 1.3, "range": 30, "invert": false, "smoothing": 0.6},
     "pitch": {"gain": 30, "deadzone": 0.3, "exponent": 1.3, "range": 20, "invert": false, "smoothing": 0.6},
     "targetBundleID": "com.example.game"}
    """.utf8)

    private func settings(_ json: Data, camera: Bool) throws -> Settings {
        try JSONDecoder().decode(Settings.self, from: SourceProfile.effective(json, camera: camera))
    }

    private func root(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testIPhoneUsesTopLevelKeys() throws {
        let s = try settings(profile, camera: false)
        XCTAssertEqual(s.yaw.gain, 22)
        XCTAssertEqual(s.filterMinCutoff, 0.5)
    }

    func testCameraWithoutSectionGetsSteadierDefaults() throws {
        let s = try settings(profile, camera: true)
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
        let cam = try settings(json, camera: true)
        XCTAssertEqual(cam.yaw.deadzone, 1.0)
        XCTAssertEqual(cam.yaw.gain, 22)      // rest of the axis kept
        XCTAssertEqual(cam.maxSpeed, 400)
        XCTAssertEqual(cam.filterMinCutoff, 0.5) // a section replaces the defaults entirely
        let phone = try settings(json, camera: false)
        XCTAssertEqual(phone.yaw.deadzone, 0.3)
        XCTAssertEqual(phone.maxSpeed, 0)
        XCTAssertNil(try root(SourceProfile.effective(json, camera: false))["camera"])
    }

    func testTuningCameraWritesIntoCameraSection() throws {
        var t = Tuning(settings: try settings(profile, camera: true))
        t.yawGain = 18
        t.deadzone = 0.9
        let out = try Tuning.apply(t, to: profile, fallback: Settings(), camera: true)
        let r = try root(out)
        let yaw = try XCTUnwrap(r["yaw"] as? [String: Any])
        XCTAssertEqual(yaw["gain"] as? Double, 22)    // iPhone values untouched
        XCTAssertEqual(yaw["deadzone"] as? Double, 0.3)
        let cam = try settings(out, camera: true)
        XCTAssertEqual(cam.yaw.gain, 18)
        XCTAssertEqual(cam.pitch.deadzone, 0.9)
        XCTAssertEqual(cam.filterMinCutoff, 0.3, accuracy: 1e-9) // seeded defaults kept
        XCTAssertEqual(Tuning(settings: cam), t)
    }

    func testTuningIPhoneLeavesCameraSectionAlone() throws {
        var r = try root(profile)
        r["camera"] = ["yaw": ["deadzone": 1.0]]
        var t = Tuning(settings: try settings(profile, camera: false))
        t.deadzone = 0.4
        let out = try Tuning.apply(t, to: JSONSerialization.data(withJSONObject: r), fallback: Settings())
        XCTAssertEqual(try settings(out, camera: false).yaw.deadzone, 0.4)
        XCTAssertEqual(try settings(out, camera: true).yaw.deadzone, 1.0)
    }
}
