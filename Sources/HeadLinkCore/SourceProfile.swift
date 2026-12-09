import Foundation

/// Where head poses come from.
public enum PoseSourceKind: String, CaseIterable, Sendable {
    case iPhone = "iphone"
    /// Mac camera + Apple Vision (experimental).
    case camera
    /// Headphone motion sensors, e.g. AirPods (experimental, macOS 14+).
    case airpods

    /// Profile key of this source's settings section; nil = the top-level keys.
    public var sectionKey: String? { self == .iPhone ? nil : rawValue }
}

/// Per-source settings inside one game profile. The top-level keys are for the iPhone; an
/// optional "camera" or "airpods" object overrides any of them when that source is used (the
/// camera's head angles are ~2.5× noisier than Face ID). Axis objects ("yaw", "pitch", "zoom")
/// merge key by key, so `"camera": {"yaw": {"deadzone": 0.8}}` keeps the profile's yaw gain.
public enum SourceProfile {
    public static let cameraKey = PoseSourceKind.camera.rawValue
    public static let airpodsKey = PoseSourceKind.airpods.rawValue

    /// The profile JSON the daemon should run: top-level keys, plus the source's section (or
    /// `defaults` if the profile has none). Source sections are never passed on.
    public static func effective(_ json: Data, source: PoseSourceKind) throws -> Data {
        var root = try object(json)
        var sections: [String: [String: Any]] = [:]
        for kind in PoseSourceKind.allCases {
            if let key = kind.sectionKey, let value = root.removeValue(forKey: key) {
                sections[key] = value as? [String: Any]
            }
        }
        if let key = source.sectionKey { root = merge(root, sections[key] ?? defaults(for: source, root)) }
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    }

    /// Starting settings of a source that has no section in the profile.
    public static func defaults(for source: PoseSourceKind, _ root: [String: Any]) -> [String: Any] {
        switch source {
        case .iPhone: return [:]
        case .camera: return cameraDefaults(root)
        // Gyro-based attitude is smooth (no image noise), so the iPhone tuning fits. AirPods
        // (measured 2026-12-05) sample at 50 Hz but drop ~130 ms now and then; that is not
        // a lost head, so do not restart the filters for it. Bluetooth also stalls ~100 ms
        // about once a second; waiting that out costs 100 ms of lag. A 60 ms buffer cap plus
        // late-packet prediction kept the same smoothness in replays at ~35 ms less lag.
        case .airpods: return ["gapThreshold": 0.35, "maxPlayoutDelay": 0.06, "predictTime": 0.06]
        }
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
    /// Shared by both axes (degrees).
    public var deadzone: Double
    /// Response curve of each axis, edited separately (left / right and up / down).
    public var yawCurve: ResponseCurve
    public var pitchCurve: ResponseCurve
    /// Head angle past the dead zone where each curve ends (degrees; `Settings.Axis.range`).
    public var yawRange: Double
    public var pitchRange: Double
    public var smoothing: Double

    /// Curve width slider limits (degrees).
    public static let rangeLimits = 5.0...90.0

    /// - Parameter settings: the effective settings of the source being edited.
    public init(settings: Settings) {
        yawGain = settings.yaw.gain
        pitchGain = settings.pitch.gain
        deadzone = settings.yaw.deadzone
        yawCurve = ResponseCurve(axis: settings.yaw)
        pitchCurve = ResponseCurve(axis: settings.pitch)
        yawRange = settings.yaw.range
        pitchRange = settings.pitch.range
        smoothing = settings.yaw.smoothing ?? 0
    }

    /// Writes these values into a profile's JSON, keeping every other key as it was.
    /// - Parameter source: write into that source's section (created from
    ///   `SourceProfile.defaults` if missing); the iPhone uses the top-level keys.
    public static func apply(_ tuning: Tuning, to json: Data, fallback: Settings,
                             source: PoseSourceKind = .iPhone) throws -> Data {
        var root = try SourceProfile.object(json)
        let sectionKey = source.sectionKey
        var target = sectionKey.map { root[$0] as? [String: Any] ?? SourceProfile.defaults(for: source, root) } ?? root
        func axis(_ key: String, _ current: Settings.Axis, gain: Double,
                  curve: ResponseCurve, range: Double) throws -> [String: Any] {
            // A source section stores only its overrides; the iPhone section needs a full axis.
            var dict = try target[key] as? [String: Any]
                ?? (sectionKey != nil ? [:] : JSONSerialization.jsonObject(with: JSONEncoder().encode(current)) as? [String: Any])
                ?? [:]
            dict["gain"] = SourceProfile.round(gain, 1)
            dict["deadzone"] = SourceProfile.round(tuning.deadzone, 2)
            dict["exponent"] = SourceProfile.round(curve.exponent, 2)
            dict["smoothing"] = SourceProfile.round(tuning.smoothing, 2)
            // Written even for "power": a source section must not inherit another source's kind.
            dict["curve"] = curve.kind.rawValue
            if !curve.points.isEmpty {
                dict["curvePoints"] = curve.storedPoints
            } else if curve.kind == .custom {
                dict["curvePoints"] = [[Double]]() // explicit: a section must not inherit points
            } else {
                dict["curvePoints"] = nil
            }
            // Only when changed, so a hand-set range outside the slider limits survives other edits.
            if range.isFinite, abs(range - current.range) > 1e-9 {
                dict["range"] = SourceProfile.round(min(max(range, rangeLimits.lowerBound), rangeLimits.upperBound), 1)
            }
            return dict
        }
        target["yaw"] = try axis("yaw", fallback.yaw, gain: tuning.yawGain,
                                 curve: tuning.yawCurve, range: tuning.yawRange)
        target["pitch"] = try axis("pitch", fallback.pitch, gain: tuning.pitchGain,
                                   curve: tuning.pitchCurve, range: tuning.pitchRange)
        if let sectionKey { root[sectionKey] = target } else { root = target }
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    }
}
