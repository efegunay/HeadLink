import Foundation

/// The joystick part of a profile, edited in the Tuning pane: output on/off, look range, reverse.
/// Stored at the top level of the profile, so it is the same for every pose source.
public struct JoystickTuning: Equatable, Sendable {
    public var enabled: Bool
    /// Head turn (degrees) for a full look to the side / up or down.
    public var rangeX: Double
    public var rangeY: Double
    public var invertX: Bool
    public var invertY: Bool

    /// Slider and ⌃⌥↑ / ⌃⌥↓ limits.
    public static let rangeLimits = 10.0...90.0

    public init(settings: Settings) {
        enabled = settings.isJoystickOutput
        rangeX = settings.joystick.rangeX
        rangeY = settings.joystick.rangeY
        invertX = settings.joystick.invertX
        invertY = settings.joystick.invertY
    }

    /// Writes these values into a profile's JSON object, keeping every other key.
    /// Removes `fullScaleX/Y`, which would override the ranges.
    public static func apply(_ tuning: JoystickTuning, to root: inout [String: Any]) {
        root["output"] = tuning.enabled ? "joystick" : "mouse"
        var joystick = root["joystick"] as? [String: Any] ?? [:]
        joystick["rangeX"] = SourceProfile.round(clamp(tuning.rangeX), 0)
        joystick["rangeY"] = SourceProfile.round(clamp(tuning.rangeY), 0)
        joystick["invertX"] = tuning.invertX
        joystick["invertY"] = tuning.invertY
        joystick["fullScaleX"] = nil
        joystick["fullScaleY"] = nil
        root["joystick"] = joystick
    }

    /// ⌃⌥↑ / ⌃⌥↓ in joystick output: "faster" means less head turn for the same view.
    public func stepped(faster: Bool, factor: Double = 1.15) -> JoystickTuning {
        var new = self
        let f = faster ? 1 / factor : factor
        new.rangeX = Self.clamp((rangeX * f).rounded())
        new.rangeY = Self.clamp((rangeY * f).rounded())
        return new
    }

    static func clamp(_ value: Double) -> Double {
        min(max(value, rangeLimits.lowerBound), rangeLimits.upperBound)
    }
}
