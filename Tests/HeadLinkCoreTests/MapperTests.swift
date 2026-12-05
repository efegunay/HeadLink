import XCTest
@testable import HeadLinkCore

final class MapperTests: XCTestCase {
    /// Linear mapping, 10 counts per degree, no deadzone/limit/band unless set.
    private func makeSettings(band: Double? = nil, releaseDecay: Double = 0) -> Settings {
        var s = Settings()
        let axis = Settings.Axis(gain: 10, deadzone: 0, exponent: 1, range: 30, invert: false, hysteresis: band)
        s.yaw = axis
        s.pitch = axis
        s.releaseDecay = releaseDecay
        s.precisionFactor = 0.25
        s.precisionMode = "scale" // tests below this helper cover the scale mode; velocity mode has its own
        return s
    }

    func testPrecisionScalesAroundAnchorWithoutJump() {
        var m = Mapper(settings: makeSettings())
        XCTAssertEqual(m.update(yaw: 0, pitch: 0, emit: true).dx, 0) // centers here
        XCTAssertEqual(m.update(yaw: 10, pitch: 0, emit: true).dx, 100)

        m.setPrecise(true)
        XCTAssertEqual(m.update(yaw: 10, pitch: 0, emit: true).dx, 0, "enabling must not move the camera")
        XCTAssertEqual(m.update(yaw: 14, pitch: 0, emit: true).dx, 10, "4° x 10 counts x 0.25")

        m.setPrecise(false)
        XCTAssertEqual(m.update(yaw: 14, pitch: 0, emit: true).dx, 30, "back to full mapping (140 - 110)")
    }

    func testHoldKeepsHeadCameraRelation() {
        var m = Mapper(settings: makeSettings())
        _ = m.update(yaw: 0, pitch: 0, emit: true) // centers here
        XCTAssertEqual(m.update(yaw: 10, pitch: 0, emit: true).dx, 100)

        // Paused / mouse in use: the head turns, the camera must not.
        XCTAssertEqual(m.update(yaw: 14, pitch: 2, emit: false).dx, 0)
        XCTAssertEqual(m.update(yaw: 20, pitch: 5, emit: false).dy, 0)

        // Resuming returns the whole distance, so 20° of head is 200 counts of camera again.
        let back = m.update(yaw: 20, pitch: 5, emit: true)
        XCTAssertEqual(back.dx, 100)
        XCTAssertEqual(back.dy, -50)
        XCTAssertEqual(m.update(yaw: 0, pitch: 0, emit: true).dx, -200, "head at center = camera at center")
    }

    func testPerAxisPrecisionFactor() {
        var settings = makeSettings()
        settings.pitch.precisionFactor = 0.5
        var m = Mapper(settings: settings)
        _ = m.update(yaw: 0, pitch: 0, emit: true)
        m.setPrecise(true)
        let d = m.update(yaw: 4, pitch: -4, emit: true)
        XCTAssertEqual(d.dx, 10, "yaw uses global 0.25")
        XCTAssertEqual(d.dy, 20, "pitch uses its own 0.5")
    }

    func testPrecisionModeFollowsMicroMovesDespiteBand() {
        var m = Mapper(settings: makeSettings(band: 8))
        _ = m.update(yaw: 0, pitch: 0, emit: true)
        m.setPrecise(true)
        // 0.4° steps -> 1 count each at 10 counts/° x 0.25: all must pass.
        var total = 0
        for i in 1...5 { total += m.update(yaw: Double(i) * 0.4, pitch: 0, emit: true).dx }
        XCTAssertEqual(total, 5)
    }

    func testStickyBandHoldsSmallWanderThenFollows() {
        var m = Mapper(settings: makeSettings(band: 8))
        _ = m.update(yaw: 0, pitch: 0, emit: true)
        for wobble in [0.3, -0.5, 0.6, -0.2, 0.7] { // up to 7 counts
            XCTAssertEqual(m.update(yaw: wobble, pitch: 0, emit: true).dx, 0)
        }
        XCTAssertEqual(m.update(yaw: 2, pitch: 0, emit: true).dx, 20, "leaving the band follows fully")
    }

    func testSoftReleaseEndsExactlyOnTarget() {
        var m = Mapper(settings: makeSettings(band: 8, releaseDecay: 0.8))
        _ = m.update(yaw: 0, pitch: 0, emit: true)
        var total = 0
        let first = m.update(yaw: 2, pitch: 0, emit: true).dx
        XCTAssertLessThan(first, 20, "soft release must not catch up at once")
        total += first
        for _ in 0..<40 { total += m.update(yaw: 2, pitch: 0, emit: true).dx }
        XCTAssertEqual(total, 20, "no drift: ends exactly at the target")
    }

    func testNoDriftOverRandomWalk() {
        var m = Mapper(settings: makeSettings(band: 8, releaseDecay: 0.8))
        _ = m.update(yaw: 0, pitch: 0, emit: true)
        var rng = SystemRandomNumberGenerator()
        var total = (dx: 0, dy: 0)
        var yaw = 0.0, pitch = 0.0
        for _ in 0..<2000 {
            yaw += Double.random(in: -1...1, using: &rng)
            pitch += Double.random(in: -1...1, using: &rng)
            let d = m.update(yaw: yaw, pitch: pitch, emit: true)
            total.dx += d.dx
            total.dy += d.dy
        }
        // Make a big final move (unlatches) and settle; output must equal the target exactly.
        yaw = 20; pitch = -15
        for _ in 0..<60 {
            let d = m.update(yaw: yaw, pitch: pitch, emit: true)
            total.dx += d.dx
            total.dy += d.dy
        }
        XCTAssertEqual(total.dx, 200)
        XCTAssertEqual(total.dy, 150) // head down -> +y
    }

    // MARK: - Velocity precision mode

    private func velocitySettings() -> Settings {
        var s = makeSettings()
        s.precisionMode = "velocity"
        s.precisionMaxSpeed = 200
        s.precisionRange = 8
        return s
    }

    /// Runs `seconds` at 60 Hz with a constant head pose; returns summed deltas.
    private func hold(_ m: inout Mapper, yaw: Double, pitch: Double, seconds: Double, t: inout Double) -> (Int, Int) {
        var sum = (0, 0)
        for _ in 0..<Int(seconds * 60) {
            t += 1.0 / 60
            let d = m.update(yaw: yaw, pitch: pitch, emit: true, time: t)
            sum.0 += d.dx
            sum.1 += d.dy
        }
        return sum
    }

    func testVelocityModeStartsWithoutJumpAndIgnoresTremor() {
        var m = Mapper(settings: velocitySettings())
        var t = 0.0
        _ = hold(&m, yaw: 0, pitch: 0, seconds: 0.1, t: &t)
        _ = hold(&m, yaw: 10, pitch: 0, seconds: 0.1, t: &t) // camera at 100 counts
        m.setPrecise(true)
        // Breathing/tremor: ±0.5° around the press pose for 2 s -> camera stays put.
        var total = 0
        for i in 0..<120 {
            t += 1.0 / 60
            total += m.update(yaw: 10 + 0.5 * sin(Double(i) * 0.3), pitch: 0, emit: true, time: t).dx
        }
        XCTAssertLessThanOrEqual(abs(total), 1, "tiny offsets must not move the camera")
    }

    func testVelocityModeMovesAtSpeedAndReturnsOnRelease() {
        var m = Mapper(settings: velocitySettings())
        var t = 0.0
        _ = hold(&m, yaw: 0, pitch: 0, seconds: 0.1, t: &t)
        m.setPrecise(true)
        // Head 8° right (the saturation range) for 1 s -> close to 200 counts/s.
        let (dx, _) = hold(&m, yaw: 8, pitch: 0, seconds: 1, t: &t)
        XCTAssertGreaterThan(dx, 170)
        XCTAssertLessThanOrEqual(dx, 201)
        // Head up 4° -> camera moves up (negative y), slower than at 8°.
        let (_, dy) = hold(&m, yaw: 0, pitch: 4, seconds: 1, t: &t)
        XCTAssertLessThan(dy, 0)
        XCTAssertGreaterThan(dy, -200)
        // Release: back to the full head mapping (yaw 0, pitch 0 -> camera at 0).
        m.setPrecise(false)
        _ = hold(&m, yaw: 0, pitch: 0, seconds: 0.1, t: &t)
        var total = (0, 0)
        // Re-run from scratch to verify absolute position: sum all deltas of a fresh mapper.
        var m2 = Mapper(settings: velocitySettings())
        var t2 = 0.0
        let a = hold(&m2, yaw: 0, pitch: 0, seconds: 0.1, t: &t2)
        m2.setPrecise(true)
        let b = hold(&m2, yaw: 8, pitch: 0, seconds: 1, t: &t2)
        m2.setPrecise(false)
        let c = hold(&m2, yaw: 0, pitch: 0, seconds: 0.1, t: &t2)
        total = (a.0 + b.0 + c.0, a.1 + b.1 + c.1)
        XCTAssertEqual(total.0, 0, "after release the camera follows the head again")
        XCTAssertEqual(total.1, 0)
    }

    func testSnapShiftsCameraAndRecenterClearsIt() {
        var m = Mapper(settings: makeSettings())
        _ = m.update(yaw: 0, pitch: 0, emit: true)
        m.snap(dx: 120, dy: -40)
        let d = m.update(yaw: 0, pitch: 0, emit: true)
        XCTAssertEqual(d.dx, 120)
        XCTAssertEqual(d.dy, -40)
        XCTAssertEqual(m.update(yaw: 1, pitch: 0, emit: true).dx, 10, "head mapping continues on top of the snap")
        m.recenter()
        // Recenter makes the current pose neutral and clears the snap offset (camera stays put).
        XCTAssertEqual(m.update(yaw: 1, pitch: 0, emit: true).dx, 0)
    }

    func testSnapRespectsYawLimit() {
        var s = makeSettings()
        s.yaw.limit = 100
        var m = Mapper(settings: s)
        _ = m.update(yaw: 0, pitch: 0, emit: true)
        m.snap(dx: 500, dy: 0)
        XCTAssertEqual(m.update(yaw: 0, pitch: 0, emit: true).dx, 100, "total camera offset stays within the limit")
    }
}
