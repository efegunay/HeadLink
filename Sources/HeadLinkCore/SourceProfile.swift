import Foundation

/// Per-source settings inside one game profile. The top-level keys are for the iPhone; an
/// optional "camera" object overrides any of them when the Mac camera is the source (its
/// head angles are ~2.5× noisier than Face ID). Axis objects ("yaw", "pitch", "zoom") merge
/// key by key, so `"camera": {"yaw": {"deadzone": 0.8}}` keeps the profile's yaw gain.
public enum SourceProfile {
    public static let cameraKey = "camera"

    /// The profile JSON the daemon should run: top-level keys, plus the camera section
    /// (or `cameraDefaults` if the profile has none) when `camera` is true.
    public static func effective(_ json: Data, camera: Bool) throws -> Data {
        var root = try object(json)
        let section = root.removeValue(forKey: cameraKey) as? [String: Any]
        if camera { root = merge(root, section ?? cameraDefaults(root)) }
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    }

    /// Starting camera settings for a profile tuned on the iPhone: steadier filter, a little
    /// more dead zone and smoothing. Only keys that differ from the iPhone values.
    public static func cameraDefaults(_ root: [String: Any]) -> [String: Any] {
        let base = (try? JSONDecoder().decode(Settings.self, from: JSONSerialization.data(withJSONObject: root)))
            ?? Settings()
        func axis(_ a: Settings.Axis) -> [String: Any] {
            ["deadzone": round(a.deadzone + 0.2, 2), "smoothing": round((a.smoothing ?? 0.6) * 1.5, 2)]
        }
        return ["filterMinCutoff": round(base.filterMinCutoff * 0.6, 3),
                "yaw": axis(base.yaw), "pitch": axis(base.pitch)]
    }

    /// `overrides` on top of `base`; nested objects merge one level deep.
    static func merge(_ base: [String: Any], _ overrides: [String: Any]) -> [String: Any] {
        var out = base
        for (key, value) in overrides {
            if let inner = value as? [String: Any], let current = out[key] as? [String: Any] {
                out[key] = current.merging(inner) { $1 }
            } else {
                out[key] = value
            }
        }
        return out
    }

    static func object(_ json: Data) throws -> [String: Any] {
        guard let root = try JSONSerialization.jsonObject(with: json) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return root
    }

    static func round(_ value: Double, _ digits: Int) -> Double {
        let scale = pow(10, Double(digits))
        return (value * scale).rounded() / scale
    }
}

/// The personal-taste part of a profile, edited with sliders (Tuning pane).
/// Network timing is not here: the daemon sizes the jitter buffer itself (`autoPlayout`).
public struct Tuning: Equatable, Sendable {
    public var yawGain: Double
    public var pitchGain: Double
    public var deadzone: Double
    public var exponent: Double
    public var smoothing: Double

    /// - Parameter settings: the effective settings of the source being edited.
    public init(settings: Settings) {
        yawGain = settings.yaw.gain
        pitchGain = settings.pitch.gain
        deadzone = settings.yaw.deadzone
        exponent = settings.yaw.exponent
        smoothing = settings.yaw.smoothing ?? 0
    }

    /// Writes these values into a profile's JSON, keeping every other key as it was.
    /// - Parameter camera: write into the "camera" section (created from `cameraDefaults`
    ///   if missing) instead of the top-level (iPhone) keys.
    public static func apply(_ tuning: Tuning, to json: Data, fallback: Settings, camera: Bool = false) throws -> Data {
        var root = try SourceProfile.object(json)
        var target = camera
            ? (root[SourceProfile.cameraKey] as? [String: Any] ?? SourceProfile.cameraDefaults(root))
            : root
        func axis(_ key: String, _ current: Settings.Axis, gain: Double) throws -> [String: Any] {
            // A camera section stores only its overrides; the iPhone section needs a full axis.
            var dict = try target[key] as? [String: Any]
                ?? (camera ? [:] : JSONSerialization.jsonObject(with: JSONEncoder().encode(current)) as? [String: Any])
                ?? [:]
            dict["gain"] = SourceProfile.round(gain, 1)
            dict["deadzone"] = SourceProfile.round(tuning.deadzone, 2)
            dict["exponent"] = SourceProfile.round(tuning.exponent, 2)
            dict["smoothing"] = SourceProfile.round(tuning.smoothing, 2)
            return dict
        }
        target["yaw"] = try axis("yaw", fallback.yaw, gain: tuning.yawGain)
        target["pitch"] = try axis("pitch", fallback.pitch, gain: tuning.pitchGain)
        if camera { root[SourceProfile.cameraKey] = target } else { root = target }
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    }
}
