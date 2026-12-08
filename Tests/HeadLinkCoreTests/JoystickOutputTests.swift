import XCTest
import IOKit.hid
@testable import HeadLinkCore

final class JoystickOutputTests: XCTestCase {
    private func axes(full: Double = 100, recenter: Double = 0.4) -> JoystickAxes {
        var s = Settings.Joystick()
        s.fullScaleX = full
        s.fullScaleY = full
        s.recenterTime = recenter
        return JoystickAxes(settings: s)
    }

    func testScalesAndClamps() {
        var a = axes()
        a.add(dx: 50, dy: -25)
        XCTAssertEqual(a.values(now: 0).x, 16384)
        XCTAssertEqual(a.values(now: 0).y, -8192)
        a.add(dx: 500, dy: 0)
        XCTAssertEqual(a.values(now: 0).x, 32767, "clamped at full deflection")
    }

    func testInvertAndZeroFullScale() {
        XCTAssertEqual(JoystickAxes.scale(50, full: 100, invert: true), -16384)
        XCTAssertEqual(JoystickAxes.scale(50, full: 0, invert: false), 0)
        XCTAssertEqual(JoystickAxes.scale(.nan, full: 100, invert: false), 0)
    }

    func testRecenterEasesToNewCenter() {
        var a = axes()
        a.add(dx: 100, dy: 0)
        a.recenter(targetX: 100, targetY: 0, now: 0)
        XCTAssertEqual(a.values(now: 0).x, 32767, "no jump at recenter")
        XCTAssertGreaterThan(a.values(now: 0.02).x, 32400, "eases in: barely moved after 20 ms")
        XCTAssertEqual(Double(a.values(now: 0.2).x), 16384, accuracy: 1, "halfway")
        XCTAssertLessThan(a.values(now: 0.38).x, 400, "eases out")
        XCTAssertEqual(a.values(now: 0.4).x, 0, "head pose is the new center")
        a.add(dx: 10, dy: 0)
        XCTAssertEqual(a.values(now: 0.5).x, 3277, "motion after recenter maps from 0")
    }

    func testRecenterKeepsNoOffsetFromCountsInFlight() {
        var a = axes()
        a.add(dx: -80, dy: 30) // the head mapping is already at -100 / 40: the rest is still queued
        a.recenter(targetX: -100, targetY: 40, now: 0)
        a.add(dx: -20, dy: 10) // arrives after the recenter
        XCTAssertEqual(a.values(now: 1).x, 0)
        XCTAssertEqual(a.values(now: 1).y, 0)
    }

    func testHoldKeepsValuesUntilReleased() {
        var a = axes()
        a.hold(x: -16384, y: 100)
        XCTAssertEqual(a.values(now: 5).x, -16384)
        a.release(now: 5)
        XCTAssertEqual(a.values(now: 5).x, -16384)
        XCTAssertEqual(a.values(now: 6).x, 0)
    }

    func testEngineRestartKeepsViewAndCenter() throws {
        var s = Settings()
        s.output = "joystick"
        s.filterMinCutoff = 1000 // practically unfiltered
        s.joystick.recenterTime = 0
        func pose(_ yaw: Double, _ time: Double) -> Pose {
            let data = [0, 0, 0, yaw, 0, 0, time].withUnsafeBufferPointer { Data(buffer: $0) }
            return Pose(opentrack: data)!
        }
        let first = Engine(settings: s, dryRun: true)
        first.handle(pose(5, 1))
        first.handle(pose(25, 1.05))
        let carry = try XCTUnwrap(first.carryover())
        XCTAssertEqual(carry.centerYaw, 5, accuracy: 0.01)

        let second = Engine(settings: s, dryRun: true)
        second.resume(carry)
        XCTAssertEqual(second.carryover()?.x, carry.x, "view held before the first pose")
        second.recenter()
        XCTAssertEqual(second.carryover()?.centerYaw, carry.centerYaw, "no pose yet: center unchanged")

        let third = Engine(settings: s, dryRun: true)
        third.resume(carry)
        third.handle(pose(5, 2))
        let back = try XCTUnwrap(third.carryover())
        XCTAssertEqual(back.centerYaw, 5, accuracy: 0.01, "head pose at restart is not the new center")
        XCTAssertEqual(back.x, 0)
    }

    func testWarthogFrame() {
        let f = JoystickOutput.frame(x: -2, y: 0x1234, pid: JoystickOutput.warthogPID)
        XCTAssertEqual(f.type, kIOHIDReportTypeOutput)
        XCTAssertEqual(f.report.count, 12)
        XCTAssertEqual(Array(f.report.prefix(6)), [0x01, UInt8(ascii: "a"), 0xFE, 0xFF, 0x34, 0x12])
    }

    func testTFlightFrame() {
        let f = JoystickOutput.frame(x: 1, y: -1, pid: JoystickOutput.tflightPID)
        XCTAssertEqual(f.type, kIOHIDReportTypeFeature)
        XCTAssertEqual(f.report.count, 64)
        XCTAssertEqual(f.report[0], 0xF2)
    }

    func testPicoSerial() {
        XCTAssertTrue(JoystickOutput.isPicoSerial("E665983523293F36"))
        XCTAssertFalse(JoystickOutput.isPicoSerial("00000001"))
        XCTAssertFalse(JoystickOutput.isPicoSerial(nil))
    }

    func testSettingsDecodeJoystick() throws {
        let json = #"{"output": "joystick", "joystick": {"fullScaleX": 25, "invertY": true}}"#
        let s = try JSONDecoder().decode(Settings.self, from: Data(json.utf8))
        XCTAssertTrue(s.isJoystickOutput)
        XCTAssertEqual(s.joystick.fullScaleX, 25)
        XCTAssertNil(s.joystick.fullScaleY)
        XCTAssertEqual(s.joystick.rangeY, Settings.Joystick().rangeY, "missing keys keep defaults")
        XCTAssertTrue(s.joystick.invertY)
        XCTAssertEqual(s.joystickScaled.fullScaleX, 25, "counts set in the profile win over the range")
        let old = try JSONDecoder().decode(Settings.self, from: Data("{}".utf8))
        XCTAssertFalse(old.isJoystickOutput, "old profiles stay on mouse output")
    }

    func testRangeGivesFullDeflectionAtThatAngle() throws {
        var s = Settings()
        s.yaw.gain = 34
        s.yaw.deadzone = 1
        s.yaw.invert = true
        s.joystick.rangeX = 40
        s.joystick.rangeY = 25
        let full = try XCTUnwrap(s.joystickScaled.fullScaleX)
        var straight = s.yaw
        straight.invert = false
        XCTAssertEqual(full, Mapper.shape(40, axis: straight), accuracy: 1e-9)
        XCTAssertGreaterThan(full, 0, "an inverted axis still gives a positive scale")
        XCTAssertEqual(try XCTUnwrap(s.joystickScaled.fullScaleY), Mapper.shape(25, axis: s.pitch), accuracy: 1e-9)
    }

    func testJoystickTuningWritesProfile() throws {
        var root: [String: Any] = ["output": "mouse", "joystick": ["fullScaleX": 4500, "keepalive": 0.2],
                                   "yaw": ["gain": 34]]
        var t = JoystickTuning(settings: Settings())
        XCTAssertFalse(t.enabled)
        t.enabled = true
        t.rangeX = 33.4
        t.rangeY = 200
        t.invertY = true
        JoystickTuning.apply(t, to: &root)
        XCTAssertEqual(root["output"] as? String, "joystick")
        let j = try XCTUnwrap(root["joystick"] as? [String: Any])
        XCTAssertEqual(j["rangeX"] as? Double, 33)
        XCTAssertEqual(j["rangeY"] as? Double, JoystickTuning.rangeLimits.upperBound)
        XCTAssertEqual(j["invertY"] as? Bool, true)
        XCTAssertNil(j["fullScaleX"], "old counts would override the range")
        XCTAssertEqual(j["keepalive"] as? Double, 0.2, "other keys are kept")
        XCTAssertNotNil(root["yaw"])
    }

    func testJoystickSpeedKeysChangeRange() {
        var t = JoystickTuning(settings: Settings())
        t.rangeX = 45
        t.rangeY = 10
        let faster = t.stepped(faster: true)
        XCTAssertEqual(faster.rangeX, 39)
        XCTAssertEqual(faster.rangeY, 10, "stops at the limit")
        XCTAssertEqual(t.stepped(faster: false).rangeX, 52)
    }

    func testCommandReportCarriesZeroPaddedText() {
        let w = JoystickOutput.command("M 0", pid: JoystickOutput.warthogPID)
        XCTAssertEqual(w.type, kIOHIDReportTypeOutput)
        XCTAssertEqual(w.report, [0x01, 0x4D, 0x20, 0x30] + [UInt8](repeating: 0, count: 8))
        let t = JoystickOutput.command("M 0", pid: JoystickOutput.tflightPID)
        XCTAssertEqual(t.type, kIOHIDReportTypeFeature)
        XCTAssertEqual(t.report.count, 64)
        XCTAssertEqual(Array(t.report.prefix(4)), [0xF2, 0x4D, 0x20, 0x30])
        XCTAssertEqual(JoystickOutput.command(String(repeating: "N", count: 20), pid: JoystickOutput.warthogPID).report.count, 12,
                       "long text is cut to the report size")
    }

    func testPicoSmoothingTurnedOffOnConnect() {
        XCTAssertEqual(JoystickOutput.picoSetup, ["M 0"])
    }

    func testJoystickFrameWrittenEveryTickEvenWhenUnchanged() {
        var s = Settings()
        s.output = "joystick"
        let engine = Engine(settings: s, dryRun: true)
        engine.sendJoystick(now: 1.000)
        engine.sendJoystick(now: 1.004)
        engine.sendJoystick(now: 1.008)
        XCTAssertEqual(engine.joyFramesSent, 3)
    }

    func testLookingDownHasItsOwnRange() {
        var s = Settings.Joystick()
        s.fullScaleX = 100
        s.fullScaleY = 100
        s.fullScaleDown = 50
        var a = JoystickAxes(settings: s)
        a.add(dx: 0, dy: 25) // down: half of the down range
        XCTAssertEqual(a.values(now: 0).y, 16384)
        a.add(dx: 0, dy: -50) // up 25: a quarter of the normal range
        XCTAssertEqual(a.values(now: 0).y, -8192)
    }

    func testDownRangeFactorScalesThroughTheCurve() {
        var s = Settings()
        s.pitch.deadzone = 0
        s.pitch.exponent = 1
        s.pitch.range = 20
        s.pitch.gain = 100
        s.joystick.rangeY = 30
        s.joystick.downRangeFactor = 0.5
        let j = s.joystickScaled
        XCTAssertEqual(j.fullScaleY ?? 0, 3000, accuracy: 0.5)
        XCTAssertEqual(j.fullScaleDown ?? 0, 1500, accuracy: 0.5)
        s.joystick.downRangeFactor = 1
        XCTAssertEqual(s.joystickScaled.fullScaleDown ?? 0, 3000, accuracy: 0.5, "factor 1: same as up")
        s.joystick.downRangeFactor = 0.01
        XCTAssertEqual(s.joystickScaled.fullScaleDown ?? 0, 900, accuracy: 0.5, "clamped to 0.3")
    }

    func testDownRangeFactorDecodesWithDefault() throws {
        let old = try JSONDecoder().decode(Settings.Joystick.self, from: Data(#"{"rangeY": 35}"#.utf8))
        XCTAssertEqual(old.downRangeFactor, 1)
        let new = try JSONDecoder().decode(Settings.Joystick.self, from: Data(#"{"downRangeFactor": 0.7}"#.utf8))
        XCTAssertEqual(new.downRangeFactor, 0.7)
    }
}
