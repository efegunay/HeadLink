import Foundation

/// All tunables in one place. Saved as JSON; per-game profiles later = multiple JSON files.
public struct Settings: Codable, Sendable {
    public struct Axis: Codable, Sendable {
        /// Mouse counts per degree of (shaped) head rotation.
        public var gain: Double
        /// Degrees around center that are ignored.
        public var deadzone: Double
        /// Response curve exponent: 1 = linear, >1 = finer near center (strength of `curve`).
        public var exponent: Double
        /// Degrees past the dead zone where the curve ends (output there = range × gain counts).
        public var range: Double
        public var invert: Bool
        /// Max camera offset in mouse counts per side (the game's view limit).
        /// Clamping here keeps us from pushing past the limit, which would lose counts and shift center.
        /// nil = no limit. Measure with `headlink probe COUNTS`.
        public var limit: Double? = nil
        /// Anti-jitter sticky band (counts): once the head settles, the camera holds still
        /// until the target moves more than this; while moving, every count is followed.
        /// nil/0 = off. See `AxisOutput`.
        public var hysteresis: Double? = nil
        /// Per-axis precision mode scale; nil = use the global `precisionFactor`.
        public var precisionFactor: Double? = nil
        /// Accela-style smoothing threshold in degrees (see `AccelaFilter`). nil/0 = off.
        public var smoothing: Double? = nil
        /// Curve kind: "power" (default; uses `exponent`), "linear", "scurve" (`exponent` = strength)
        /// or "custom" (`curvePoints`). nil or unknown = "power". See `ResponseCurve`.
        public var curve: String? = nil
        /// Custom curve points `[[x, y], ...]`, both 0...1 (x: fraction of `range` past the
        /// dead zone, y: fraction of the output at `range`). Kept when another kind is chosen.
        public var curvePoints: [[Double]]? = nil
    }

    public var port: UInt16 = 4242
    public var yaw = Axis(gain: 40, deadzone: 0.5, exponent: 1.3, range: 30, invert: false, hysteresis: 0, smoothing: 0.6)
    public var pitch = Axis(gain: 40, deadzone: 0.5, exponent: 1.3, range: 20, invert: false, hysteresis: 0, smoothing: 0.8)

    /// One Euro filter parameters (applied to raw degrees).
    /// Lower minCutoff = steadier at rest; beta keeps fast moves responsive.
    public var filterMinCutoff: Double = 0.5
    public var filterBeta: Double = 0.05

    /// Output timer rate. Each packet's motion is spread evenly over one packet interval
    /// in steps at this rate (removes judder). 0 = send each packet's delta at once.
    public var outputHz: Double = 250
    /// After a tracking gap (no packets > 0.1 s, e.g. face lost) the filters restart
    /// and the camera glides to the new pose over this many seconds instead of jumping.
    public var gapGlide: Double = 0.25
    /// Samples further apart than this (s, sender clock) count as a tracking gap. Headphones
    /// drop a few samples now and then (~130 ms holes over Bluetooth) without losing the head.
    public var gapThreshold: Double = 0.1
    /// Minimum time (s) to reach each new target. Longer than the packet interval
    /// (~0.017) = smoother output, at the cost of about that much latency.
    public var outputSpan: Double = 0.017
    /// Spring smoothing after the output segments (s, ≈ added lag); 0 = off. See `Interpolator`.
    public var outputSpring: Double = 0.03
    /// Jitter buffer delay (s) after the phone's capture time. Covers Wi-Fi bursts so poses
    /// play back evenly; needs HeadLinkPhone's capture timestamps. 0 = off.
    public var playoutDelay: Double = 0.03
    /// Size the jitter buffer from measured network jitter (see `PlayoutEstimator`);
    /// `playoutDelay` is then only the starting value. false = always use `playoutDelay`.
    public var autoPlayout: Bool = true
    /// Upper limit of the automatic buffer (s). Above it, late packets are bridged by
    /// `predictTime` instead of waiting for them.
    public var maxPlayoutDelay: Double = 0.12
    /// Late-packet prediction time constant (s); 0 = off. See `Interpolator.predictTime`.
    public var predictTime: Double = 0.03
    /// Speed-dependent prediction (s): up to this much lead on fast head turns, none when
    /// slow or in precision mode. 0 = off. See `LeadPredictor`.
    public var leadTime: Double = 0
    /// Mouse speed cap (counts/s) for games that accelerate fast mouse motion; 0 = off.
    /// Excess motion is delayed, never dropped. See `SpeedLimiter`.
    public var maxSpeed: Double = 0
    /// Sticky band soft release: fraction of the catch-up offset kept per packet
    /// (0 = catch up at once, 0.8 = ~5 packets). Removes the nudge when motion starts.
    public var releaseDecay: Double = 0.8

    /// Accela time constant (s) for tiny differences: higher = steadier at rest, slower creep.
    public var smoothingTime: Double = 2.0
    /// Smoothing threshold multiplier while precision mode is on (< 1 = livelier when aiming).
    public var precisionSmoothingScale: Double = 0.5

    /// Precision mode (hold a HOTAS/joystick button): head motion is scaled by this factor.
    public var precisionFactor: Double = 0.25
    /// "velocity": while precise, head offset from the press pose sets camera speed
    /// (Gompertz curve; tiny offsets = still). "scale": position mode scaled by precisionFactor.
    public var precisionMode = "scale"
    /// Velocity mode: top camera speed (counts/s) and head offset (degrees) where it is reached.
    public var precisionMaxSpeed: Double = 200
    public var precisionRange: Double = 10
    /// Button that enables precision mode while held. Find it with `headlink buttons`.
    public var precisionButton: ButtonBinding? = nil
    /// Button that recenters (same as ⌃⌥C) when pressed.
    public var recenterButton: ButtonBinding? = nil
    /// Button that toggles pause (same as ⌃⌥P) when pressed.
    public var pauseButton: ButtonBinding? = nil
    /// Gaze snap: pressing this turns the camera toward where the eyes look (needs a
    /// detailed Gaze Test calibration). `gazeCountsPerScreen` = counts that turn the camera
    /// by one screen width in this game (depends on its FOV; tune by trial).
    public var gazeButton: ButtonBinding? = nil
    public var gazeCountsPerScreen: Double = 600
    /// Visual angle of the screen width at the seating distance (degrees): converts head
    /// rotation into screen fractions for gaze snap. 32" (70.8 cm) at ~65 cm ≈ 57°.
    public var screenVisualWidth: Double = 57

    public struct ButtonBinding: Codable, Sendable {
        /// Case-insensitive substring of the device's product name; nil = any device.
        public var device: String?
        /// HID button number as printed by `headlink buttons`.
        public var button: Int
    }

    /// Mouse button held while tracking is live (1 = left, 2 = right, 3 = middle), for games
    /// that only free-look while a button is down (MSFS: right). Released when paused, when
    /// the target app is not frontmost, or when no pose arrived for 0.5 s. nil = off.
    public var holdMouseButton: Int? = nil

    /// Seconds tracking stays suspended (and `holdMouseButton` released) after the physical
    /// mouse was last used, so cockpit controls can be clicked. Watched by the menu bar app. 0 = off.
    public var mouseSuspend: Double = 0

    /// Keys tapped on the virtual keyboard at every recenter, so the game resets its own view
    /// too (DCS: ["keypad_5", "keypad_enter"] = View Center + Zoom normal). Names: `KeyNames`.
    /// Only sent while output is allowed (target app frontmost, not paused). Empty = off.
    public var recenterKeys: [String] = []

    /// Head distance -> mouse wheel zoom (lean in = zoom in). nil = off. See `ZoomMapper`.
    public var zoom: Zoom? = nil

    public struct Zoom: Codable, Sendable {
        public var enabled = true
        /// Wheel steps per cm of head movement beyond the deadzone.
        public var gain: Double = 1
        /// Centimeters around the recenter distance that are ignored.
        public var deadzone: Double = 1.5
        /// true = leaning in zooms out.
        public var invert = false
        /// Wheel steps per second at most (games may drop steps sent faster); 0 = no cap.
        public var maxStepsPerSecond: Double = 20
        /// Max wheel steps per side from the recenter zoom; nil = no limit.
        public var limit: Double? = nil

        public init() {}

        private enum CodingKeys: String, CodingKey {
            case enabled, gain, deadzone, invert, maxStepsPerSecond, limit
        }

        /// Missing keys keep their defaults.
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let d = Zoom()
            enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
            gain = try c.decodeIfPresent(Double.self, forKey: .gain) ?? d.gain
            deadzone = try c.decodeIfPresent(Double.self, forKey: .deadzone) ?? d.deadzone
            invert = try c.decodeIfPresent(Bool.self, forKey: .invert) ?? d.invert
            maxStepsPerSecond = try c.decodeIfPresent(Double.self, forKey: .maxStepsPerSecond) ?? d.maxStepsPerSecond
            limit = try c.decodeIfPresent(Double.self, forKey: .limit) ?? d.limit
        }
    }

    /// "mouse" (default): relative motion through Karabiner's virtual mouse.
    /// "joystick": absolute camera axes through the HeadLink Pico (see `JoystickOutput`).
    public var output = "mouse"
    public var isJoystickOutput: Bool { output == "joystick" }

    /// Joystick output scaling. The head mapping (yaw/pitch gain, curve, deadzone, limit)
    /// still produces "counts"; the axis is counts / fullScale, clamped to ±1.
    /// Counts are integers, so use a large gain: with gain 100 a count is 0.01° of (shaped)
    /// head rotation and fullScaleX 4500 = full deflection at 45°.
    public var joystick = Joystick()

    public struct Joystick: Codable, Sendable {
        /// Head turn (degrees, through the same dead zone and curve as the mouse) that gives
        /// full X / Y deflection.
        public var rangeX: Double = 45
        public var rangeY: Double = 30
        /// Counts for full X / Y deflection. Set: used instead of the ranges (old profiles, tests).
        public var fullScaleX: Double?
        public var fullScaleY: Double?
        /// Looking down reaches full deflection at `rangeY × downRangeFactor` degrees: below 1
        /// makes looking down easier (less head tilt) while looking up stays the same.
        /// Clamped to 0.3...3.
        public var downRangeFactor: Double = 1
        /// Counts for full downward deflection; filled in by `joystickScaled` (nil: `fullScaleY`).
        public var fullScaleDown: Double?
        /// Flip an axis (Y: screen convention, head up = negative counts).
        public var invertX = false
        public var invertY = false
        /// Unused: the engine now writes a frame every output tick, which also keeps the Pico
        /// (it centers after 0.5 s without input) holding the view. Still decoded so profiles
        /// that set it keep loading.
        public var keepalive: Double = 0.1
        /// Duration (s) of the eased move to the new view after recenter or a profile change.
        public var recenterTime: Double = 0.5

        public init() {}

        private enum CodingKeys: String, CodingKey {
            case rangeX, rangeY, downRangeFactor, fullScaleX, fullScaleY, invertX, invertY, keepalive, recenterTime
        }

        /// Missing keys keep their defaults.
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let d = Joystick()
            rangeX = try c.decodeIfPresent(Double.self, forKey: .rangeX) ?? d.rangeX
            rangeY = try c.decodeIfPresent(Double.self, forKey: .rangeY) ?? d.rangeY
            downRangeFactor = try c.decodeIfPresent(Double.self, forKey: .downRangeFactor) ?? d.downRangeFactor
            fullScaleX = try c.decodeIfPresent(Double.self, forKey: .fullScaleX)
            fullScaleY = try c.decodeIfPresent(Double.self, forKey: .fullScaleY)
            invertX = try c.decodeIfPresent(Bool.self, forKey: .invertX) ?? d.invertX
            invertY = try c.decodeIfPresent(Bool.self, forKey: .invertY) ?? d.invertY
            keepalive = try c.decodeIfPresent(Double.self, forKey: .keepalive) ?? d.keepalive
            recenterTime = try c.decodeIfPresent(Double.self, forKey: .recenterTime) ?? d.recenterTime
        }
    }

    /// Joystick settings with `fullScaleX/Y/Down` filled in: the counts the head mapping produces
    /// at `rangeX/Y` (and `rangeY × downRangeFactor`) degrees, unless the profile sets counts directly.
    public var joystickScaled: Joystick {
        var j = joystick
        func counts(_ degrees: Double, _ axis: Axis) -> Double {
            var a = axis
            a.invert = false
            return max(1, abs(Mapper.shape(degrees, axis: a)))
        }
        if j.fullScaleX == nil { j.fullScaleX = counts(j.rangeX, yaw) }
        let down = j.downRangeFactor.isFinite ? min(max(j.downRangeFactor, 0.3), 3) : 1
        if j.fullScaleY == nil {
            j.fullScaleY = counts(j.rangeY, pitch)
            j.fullScaleDown = counts(j.rangeY * down, pitch)
        } else if let full = j.fullScaleY, down != 1 {
            // Counts set directly (no degrees to go through the curve): scale linearly.
            j.fullScaleDown = full * down
        }
        return j
    }

    /// If set, pose packets from other IPs are ignored (e.g. "192.168.1.50").
    public var allowedSender: String? = nil

    /// If set, mouse output is sent only while this app is frontmost (e.g. the GFN client).
    /// `headlink probe` prints the frontmost bundle ID so you can find the right value.
    public var targetBundleID: String? = nil

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case port, yaw, pitch, filterMinCutoff, filterBeta, outputHz, gapGlide, gapThreshold, outputSpan, outputSpring, playoutDelay, autoPlayout, maxPlayoutDelay, predictTime, leadTime, maxSpeed, releaseDecay, smoothingTime, precisionSmoothingScale, precisionFactor, precisionMode, precisionMaxSpeed, precisionRange, precisionButton, recenterButton, pauseButton, gazeButton, gazeCountsPerScreen, screenVisualWidth, holdMouseButton, mouseSuspend, recenterKeys, zoom, output, joystick, allowedSender, targetBundleID
    }

    /// Keys missing from the JSON keep their defaults (synthesized Codable would fail,
    /// or set optionals to nil), so older config files pick up new settings.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Settings()
        port = try c.decodeIfPresent(UInt16.self, forKey: .port) ?? d.port
        yaw = try c.decodeIfPresent(Axis.self, forKey: .yaw) ?? d.yaw
        pitch = try c.decodeIfPresent(Axis.self, forKey: .pitch) ?? d.pitch
        filterMinCutoff = try c.decodeIfPresent(Double.self, forKey: .filterMinCutoff) ?? d.filterMinCutoff
        filterBeta = try c.decodeIfPresent(Double.self, forKey: .filterBeta) ?? d.filterBeta
        outputHz = try c.decodeIfPresent(Double.self, forKey: .outputHz) ?? d.outputHz
        gapGlide = try c.decodeIfPresent(Double.self, forKey: .gapGlide) ?? d.gapGlide
        gapThreshold = try c.decodeIfPresent(Double.self, forKey: .gapThreshold) ?? d.gapThreshold
        outputSpan = try c.decodeIfPresent(Double.self, forKey: .outputSpan) ?? d.outputSpan
        outputSpring = try c.decodeIfPresent(Double.self, forKey: .outputSpring) ?? d.outputSpring
        playoutDelay = try c.decodeIfPresent(Double.self, forKey: .playoutDelay) ?? d.playoutDelay
        autoPlayout = try c.decodeIfPresent(Bool.self, forKey: .autoPlayout) ?? d.autoPlayout
        maxPlayoutDelay = try c.decodeIfPresent(Double.self, forKey: .maxPlayoutDelay) ?? d.maxPlayoutDelay
        predictTime = try c.decodeIfPresent(Double.self, forKey: .predictTime) ?? d.predictTime
        leadTime = try c.decodeIfPresent(Double.self, forKey: .leadTime) ?? d.leadTime
        maxSpeed = try c.decodeIfPresent(Double.self, forKey: .maxSpeed) ?? d.maxSpeed
        releaseDecay = try c.decodeIfPresent(Double.self, forKey: .releaseDecay) ?? d.releaseDecay
        smoothingTime = try c.decodeIfPresent(Double.self, forKey: .smoothingTime) ?? d.smoothingTime
        precisionSmoothingScale = try c.decodeIfPresent(Double.self, forKey: .precisionSmoothingScale) ?? d.precisionSmoothingScale
        precisionFactor = try c.decodeIfPresent(Double.self, forKey: .precisionFactor) ?? d.precisionFactor
        precisionMode = try c.decodeIfPresent(String.self, forKey: .precisionMode) ?? d.precisionMode
        precisionMaxSpeed = try c.decodeIfPresent(Double.self, forKey: .precisionMaxSpeed) ?? d.precisionMaxSpeed
        precisionRange = try c.decodeIfPresent(Double.self, forKey: .precisionRange) ?? d.precisionRange
        precisionButton = try c.decodeIfPresent(ButtonBinding.self, forKey: .precisionButton) ?? d.precisionButton
        recenterButton = try c.decodeIfPresent(ButtonBinding.self, forKey: .recenterButton) ?? d.recenterButton
        pauseButton = try c.decodeIfPresent(ButtonBinding.self, forKey: .pauseButton) ?? d.pauseButton
        gazeButton = try c.decodeIfPresent(ButtonBinding.self, forKey: .gazeButton) ?? d.gazeButton
        gazeCountsPerScreen = try c.decodeIfPresent(Double.self, forKey: .gazeCountsPerScreen) ?? d.gazeCountsPerScreen
        screenVisualWidth = try c.decodeIfPresent(Double.self, forKey: .screenVisualWidth) ?? d.screenVisualWidth
        holdMouseButton = try c.decodeIfPresent(Int.self, forKey: .holdMouseButton) ?? d.holdMouseButton
        mouseSuspend = try c.decodeIfPresent(Double.self, forKey: .mouseSuspend) ?? d.mouseSuspend
        recenterKeys = try c.decodeIfPresent([String].self, forKey: .recenterKeys) ?? d.recenterKeys
        zoom = try c.decodeIfPresent(Zoom.self, forKey: .zoom) ?? d.zoom
        output = try c.decodeIfPresent(String.self, forKey: .output) ?? d.output
        joystick = try c.decodeIfPresent(Joystick.self, forKey: .joystick) ?? d.joystick
        allowedSender = try c.decodeIfPresent(String.self, forKey: .allowedSender) ?? d.allowedSender
        targetBundleID = try c.decodeIfPresent(String.self, forKey: .targetBundleID) ?? d.targetBundleID
    }

    public static func load(from url: URL) throws -> Settings {
        try JSONDecoder().decode(Settings.self, from: Data(contentsOf: url))
    }

    public func jsonString() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = (try? encoder.encode(self)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}
