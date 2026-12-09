import XCTest
@testable import HeadLinkCore

/// The Tuning pane tells joystick users that power and linear curves look the same at any
/// curve width, and that other curves should end at the look range. These pin both claims.
final class JoystickCurveTests: XCTestCase {
    private func deflection(_ degrees: Double, curve: String, exponent: Double, range: Double) -> Double {
        var s = Settings()
        s.output = "joystick"
        s.joystick.rangeX = 45
        s.yaw = Settings.Axis(gain: 100, deadzone: 0.3, exponent: exponent, range: range, invert: false)
        s.yaw.curve = curve
        let full = s.joystickScaled.fullScaleX ?? 1
        return min(Mapper.shape(degrees, axis: s.yaw) / full, 1)
    }

    func testPowerAndLinearDeflectionDoNotDependOnCurveWidth() {
        for curve in ["power", "linear"] {
            for deg in [2.0, 10, 22.5, 40, 45] {
                XCTAssertEqual(deflection(deg, curve: curve, exponent: 1.8, range: 30),
                               deflection(deg, curve: curve, exponent: 1.8, range: 70),
                               accuracy: 1e-9, "\(curve) at \(deg)°")
            }
        }
    }

    func testSCurveMatchedToLookRangeReachesFullDeflectionThere() {
        let width = 45 - 0.3
        XCTAssertEqual(deflection(45, curve: "scurve", exponent: 2, range: width), 1, accuracy: 1e-9)
        XCTAssertEqual(deflection(0.3 + width / 2, curve: "scurve", exponent: 2, range: width), 0.5, accuracy: 1e-9)
        XCTAssertLessThan(deflection(40, curve: "scurve", exponent: 2, range: width), 1)
    }
}
