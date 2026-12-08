import XCTest
@testable import HeadLinkCore

/// A slow head return to center (no recenter) must reach the axes without any step:
/// the filter -> mapper -> interpolator -> axis chain as `Engine` wires it.
final class JoystickReturnTests: XCTestCase {
    func testSlowReturnToCenterHasNoStep() throws {
        let json = """
        {"output": "joystick", "filterMinCutoff": 0.3, "filterBeta": 0.05, "smoothingTime": 2,
         "outputSpan": 0.017, "outputSpring": 0.04, "predictTime": 0.03,
         "joystick": {"rangeX": 45},
         "yaw": {"gain": 100, "exponent": 1, "deadzone": 0.32, "range": 30, "smoothing": 0.6, "invert": false}}
        """
        let s = try JSONDecoder().decode(Settings.self, from: Data(json.utf8))
        for duration in [1.0, 3.0, 10.0] {
            var euro = OneEuroFilter(minCutoff: s.filterMinCutoff, beta: s.filterBeta)
            var accela = AccelaFilter(threshold: s.yaw.smoothing ?? 0, maxTime: s.smoothingTime)
            var mapper = Mapper(settings: s)
            var interp = Interpolator(minSpan: s.outputSpan, springTime: s.outputSpring)
            interp.predictTime = s.predictTime
            var axes = JoystickAxes(settings: s.joystickScaled)

            var target = 0, packet = 0, previous: Int16 = 0, maxStep = 0, maxStepNearCenter = 0
            for tick in 0..<Int((duration + 8) * 250) {
                let now = Double(tick) / 250
                while Double(packet) / 60 <= now {
                    let t = Double(packet) / 60
                    // Center at 0, turn to 20°, hold, then ease back; ±0.05° sensor noise.
                    let turn = min(max(t - 0.5, 0), 1)
                    let back = min(max((t - 3) / duration, 0), 1)
                    let head = 20 * turn * (1 - back) + (packet % 2 == 0 ? 0.05 : -0.05)
                    let yaw = accela.filter(euro.filter(head, time: t), time: t)
                    target += mapper.update(yaw: yaw, pitch: 0, emit: true, time: t).dx
                    interp.setTarget(target, now: now, sampleInterval: 1.0 / 60)
                    packet += 1
                }
                axes.add(dx: interp.tick(now: now), dy: 0)
                let x = axes.values(now: now).x
                if now > 3 {
                    let step = abs(Int(x) - Int(previous))
                    maxStep = max(maxStep, step)
                    if abs(Int(x)) < 1500 { maxStepNearCenter = max(maxStepNearCenter, step) }
                }
                previous = x
            }
            print("return over \(duration) s: max step \(maxStep), near center \(maxStepNearCenter), end \(previous) (of 32767)")
            // 0.3% of full deflection per 4 ms tick.
            XCTAssertLessThan(maxStep, 100)
            XCTAssertLessThan(maxStepNearCenter, 100)
            XCTAssertLessThan(abs(Int(previous)), 100, "ends at center")
        }
    }
}
