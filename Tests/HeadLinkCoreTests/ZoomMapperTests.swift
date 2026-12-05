import XCTest
@testable import HeadLinkCore

final class ZoomMapperTests: XCTestCase {
    private func settings(gain: Double = 1, deadzone: Double = 1.5, rate: Double = 0,
                          limit: Double? = nil, invert: Bool = false) -> Settings.Zoom {
        var z = Settings.Zoom()
        z.gain = gain
        z.deadzone = deadzone
        z.maxStepsPerSecond = rate
        z.limit = limit
        z.invert = invert
        return z
    }

    /// Feeds a constant distance long enough for the filter to settle; returns steps sent.
    @discardableResult
    private func hold(_ zoom: inout ZoomMapper, distance: Double, from t: inout Double,
                      seconds: Double = 1, emit: Bool = true) -> Int {
        var total = 0
        let end = t + seconds
        while t < end {
            zoom.update(distance: distance, time: t)
            total += zoom.step(now: t, emit: emit)
            t += 1.0 / 60
        }
        return total
    }

    func testLeanInZoomsInAndBackReturnsExactly() {
        var zoom = ZoomMapper(settings: settings())
        var t = 0.0
        hold(&zoom, distance: 60, from: &t)
        XCTAssertEqual(zoom.sent, 0)
        hold(&zoom, distance: 53.5, from: &t) // 6.5 cm closer: (6.5 - 1.5) * 1 = 5 steps
        XCTAssertGreaterThan(zoom.sent, 0, "closer = zoom in (wheel up)")
        XCTAssertEqual(zoom.sent, 5)
        hold(&zoom, distance: 66.5, from: &t) // 6.5 cm back
        XCTAssertEqual(zoom.sent, -5)
        hold(&zoom, distance: 60, from: &t)
        XCTAssertEqual(zoom.sent, 0, "back at the center distance = no drift")
    }

    func testDeadzoneAndNoiseSendNothing() {
        var zoom = ZoomMapper(settings: settings())
        var t = 0.0
        hold(&zoom, distance: 60, from: &t)
        var sent = 0
        for i in 0..<600 { // ±1.2 cm wobble, inside the 1.5 cm deadzone
            zoom.update(distance: 60 + 1.2 * sin(Double(i) * 0.7), time: t)
            sent += abs(zoom.step(now: t, emit: true))
            t += 1.0 / 60
        }
        XCTAssertEqual(sent, 0)
    }

    func testHysteresisStopsWiggleAtStepBoundary() {
        var zoom = ZoomMapper(settings: settings(deadzone: 0))
        var t = 0.0
        hold(&zoom, distance: 60, from: &t)
        hold(&zoom, distance: 59, from: &t) // exactly one step
        XCTAssertEqual(zoom.sent, 1)
        var changes = 0
        for i in 0..<600 { // ±0.2 cm noise around the boundary
            zoom.update(distance: 59 + 0.2 * sin(Double(i) * 1.3), time: t)
            changes += abs(zoom.step(now: t, emit: true))
            t += 1.0 / 60
        }
        XCTAssertEqual(changes, 0)
    }

    func testRecenterSendsNothingAndMovesZeroPoint() {
        var zoom = ZoomMapper(settings: settings())
        var t = 0.0
        hold(&zoom, distance: 60, from: &t)
        hold(&zoom, distance: 51.5, from: &t)
        XCTAssertEqual(zoom.sent, 7) // 8.5 - 1.5 = 7
        zoom.recenter()
        XCTAssertEqual(zoom.sent, 0)
        let afterRecenter = hold(&zoom, distance: 51.5, from: &t)
        XCTAssertEqual(afterRecenter, 0, "recenter emits no wheel steps (the game resets its own zoom)")
        hold(&zoom, distance: 45, from: &t) // 6.5 cm closer than the new center
        XCTAssertEqual(zoom.sent, 5)
        hold(&zoom, distance: 51.5, from: &t)
        XCTAssertEqual(zoom.sent, 0)
    }

    func testRecenterRightAfterMovingIgnoresFilterLag() {
        var zoom = ZoomMapper(settings: settings())
        var t = 0.0
        hold(&zoom, distance: 60, from: &t)
        hold(&zoom, distance: 50, from: &t)
        // Lean back fast and recenter within 50 ms: the filtered value still lags behind.
        hold(&zoom, distance: 60, from: &t, seconds: 0.05)
        zoom.recenter()
        let after = hold(&zoom, distance: 60, from: &t, seconds: 2)
        XCTAssertEqual(after, 0, "no zoom steps once the head stays where it was at recenter")
    }

    func testNoWheelDuringSettleAfterRecenter() {
        var zoom = ZoomMapper(settings: settings(rate: 20))
        var t = 0.0
        hold(&zoom, distance: 60, from: &t)
        hold(&zoom, distance: 50, from: &t, seconds: 0.2) // steps still queued by the rate limit
        XCTAssertLessThan(zoom.sent, zoom.target)
        zoom.recenter(now: t)
        XCTAssertEqual(zoom.target, 0, "queued steps are dropped")
        // Head moves right after recenter: nothing during the settle window, then it follows.
        let duringSettle = hold(&zoom, distance: 43.5, from: &t, seconds: 0.35)
        XCTAssertEqual(duringSettle, 0)
        hold(&zoom, distance: 43.5, from: &t, seconds: 2)
        XCTAssertEqual(zoom.sent, 5)
    }

    func testRateLimitAndLimitAndNoEmit() {
        var zoom = ZoomMapper(settings: settings(rate: 10, limit: 15))
        var t = 0.0
        hold(&zoom, distance: 60, from: &t)
        // 30 cm closer -> clamped to 15 steps, at most 10 steps/s.
        let firstHalfSecond = hold(&zoom, distance: 30, from: &t, seconds: 0.5)
        XCTAssertLessThanOrEqual(firstHalfSecond, 6)
        hold(&zoom, distance: 30, from: &t, seconds: 3)
        XCTAssertEqual(zoom.sent, 15)

        // Not emitting (paused): nothing sent, target kept; caught up afterwards.
        let whilePaused = hold(&zoom, distance: 60, from: &t, emit: false)
        XCTAssertEqual(whilePaused, 0)
        XCTAssertEqual(zoom.target, 0)
        hold(&zoom, distance: 60, from: &t, seconds: 3)
        XCTAssertEqual(zoom.sent, 0)
    }

    func testInvertAndMissingPosition() {
        var zoom = ZoomMapper(settings: settings(invert: true))
        var t = 0.0
        hold(&zoom, distance: 60, from: &t)
        hold(&zoom, distance: 53.5, from: &t)
        XCTAssertEqual(zoom.sent, -5)
        XCTAssertNil(ZoomMapper.distance(x: 0, y: 0, z: 0), "senders without position are ignored")
        XCTAssertEqual(ZoomMapper.distance(x: 3, y: 4, z: -60)!, 60.21, accuracy: 0.01)
    }

    func testSettingsDecodeZoomWithDefaults() throws {
        let json = #"{"zoom": {"gain": 2}}"#
        let s = try JSONDecoder().decode(Settings.self, from: Data(json.utf8))
        XCTAssertEqual(s.zoom?.gain, 2)
        XCTAssertEqual(s.zoom?.deadzone, 1.5)
        XCTAssertEqual(s.zoom?.enabled, true)
        XCTAssertNil(try JSONDecoder().decode(Settings.self, from: Data("{}".utf8)).zoom)
    }
}

final class RecenterKeysTests: XCTestCase {
    func testKeyNames() {
        XCTAssertEqual(KeyNames.usage("keypad_5"), 0x5D)
        XCTAssertEqual(KeyNames.usage("keypad_enter"), 0x58)
        XCTAssertEqual(KeyNames.usage("Keypad_0"), 0x62)
        XCTAssertEqual(KeyNames.usage("a"), 0x04)
        XCTAssertEqual(KeyNames.usage("0"), 0x27)
        XCTAssertEqual(KeyNames.usage("1"), 0x1E)
        XCTAssertEqual(KeyNames.usage("f12"), 0x45)
        XCTAssertNil(KeyNames.usage("num5"))
    }

    func testDecodeRecenterKeys() throws {
        let s = try JSONDecoder().decode(Settings.self, from: Data(#"{"recenterKeys": ["keypad_5", "keypad_enter"]}"#.utf8))
        XCTAssertEqual(s.recenterKeys, ["keypad_5", "keypad_enter"])
        XCTAssertEqual(try JSONDecoder().decode(Settings.self, from: Data("{}".utf8)).recenterKeys, [])
    }
}
