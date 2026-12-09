import Foundation

/// Shape of one axis' response, in normalized units: input `u` = degrees past the dead zone
/// divided by the axis `range` (1 = end of the curve), output 1 = `range` degrees' worth of camera
/// movement. `Mapper.shape` multiplies by `range` and `gain`.
///
/// Profiles store it per axis as `curve` (kind), `exponent` (strength) and `curvePoints`
/// (custom shape), so mouse and joystick profiles, and each pose source, keep their own curves.
/// A profile without `curve` is `power`, which is exactly the old `pow(u, exponent)` mapping.
///
/// Profiles are user-editable files read by the root daemon, so everything here is sanitized:
/// any input gives a finite, non-decreasing output (the camera never turns back while the head
/// keeps turning).
public struct ResponseCurve: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        /// `u^exponent`: finer near center, faster at the edges. Continues past the range.
        case power
        /// Every degree moves the camera the same amount.
        case linear
        /// Soft near center, fast in the middle, soft again toward the range; the camera holds
        /// at the range (useful when the game's view has a hard limit).
        case scurve
        /// Monotone smooth curve through the user's points, from (0, 0) to (1, 1).
        case custom
    }

    public struct Point: Equatable, Sendable {
        public var x: Double
        public var y: Double
        public init(x: Double, y: Double) {
            self.x = x
            self.y = y
        }
    }

    public var kind: Kind
    /// Strength of `power` and `scurve` (1 = straight line).
    public var exponent: Double
    /// Inner points of `custom`, both coordinates in 0...1. Kept while another kind is
    /// selected, so switching back restores them.
    public var points: [Point]

    /// Strength slider limits; the evaluation accepts anything finite and positive.
    public static let exponentLimits = 1.0...3.0
    /// At most this many custom points; extra ones are dropped.
    public static let maxPoints = 8
    /// Custom points closer than this in x (normalized) are merged, keeping the slope finite.
    static let minGap = 0.02

    public init(kind: Kind = .power, exponent: Double = 1.3, points: [Point] = []) {
        self.kind = kind
        self.exponent = exponent
        self.points = points
    }

    /// The curve stored in a profile axis. Unknown `curve` names fall back to `power`.
    public init(axis: Settings.Axis) {
        kind = axis.curve.flatMap(Kind.init(rawValue:)) ?? .power
        exponent = axis.exponent
        let raw = (axis.curvePoints ?? []).compactMap { pair in
            pair.count == 2 ? Point(x: pair[0], y: pair[1]) : nil
        }
        // Sanitized here too, so the editor shows and drags exactly the points that are used.
        points = ResponseCurve(kind: .custom, points: raw).sanitizedPoints
    }

    /// Points as stored in JSON (`[[x, y], ...]`), rounded to 3 decimals.
    public var storedPoints: [[Double]] {
        points.map { [($0.x * 1000).rounded() / 1000, ($0.y * 1000).rounded() / 1000] }
    }

    /// Starting points for `custom`: the current curve sampled at a quarter, half and three quarters,
    /// so switching to custom keeps the feel and the user only nudges it.
    public func seededPoints() -> [Point] {
        [0.25, 0.5, 0.75].map { Point(x: $0, y: min(max(value($0), 0), 1)) }
    }

    /// Normalized response. `u <= 0` (inside the dead zone) gives 0.
    public func value(_ u: Double) -> Double {
        guard u > 0, u.isFinite else { return 0 }
        switch kind {
        case .power:
            // Unchanged from the original mapping so existing profiles feel the same.
            let e = exponent.isFinite && exponent > 0 ? exponent : 1
            return pow(u, e)
        case .linear:
            return u
        case .scurve:
            guard u < 1 else { return 1 }
            let e = Self.clampedStrength(exponent)
            let a = pow(u, e), b = pow(1 - u, e)
            return a / (a + b)
        case .custom:
            return Spline(points: sanitizedPoints).value(u)
        }
    }

    /// Custom points made safe: finite, inside the square, sorted, spaced apart, non-decreasing.
    var sanitizedPoints: [Point] {
        var out: [Point] = []
        let valid = points
            .filter { $0.x.isFinite && $0.y.isFinite }
            .map { Point(x: min(max($0.x, 0), 1), y: min(max($0.y, 0), 1)) }
            .sorted { $0.x < $1.x }
        var lastX = 0.0, lastY = 0.0
        for p in valid where p.x - lastX >= Self.minGap && 1 - p.x >= Self.minGap {
            let y = max(p.y, lastY)
            out.append(Point(x: p.x, y: y))
            lastX = p.x
            lastY = y
            if out.count == Self.maxPoints { break }
        }
        return out
    }

    static func clampedStrength(_ e: Double) -> Double {
        e.isFinite ? min(max(e, 1), 5) : 1
    }
}

/// Monotone cubic interpolation (Fritsch-Carlson) through (0, 0), the points, (1, 1): smooth,
/// passes through every point and never overshoots, so a non-decreasing set of points gives
/// a non-decreasing curve. Past 1 it continues straight with the end slope, capped at
/// `maxEndSlope` so a steep last segment cannot fling the camera far past the range.
struct Spline {
    /// Steepest continuation past the end (output per unit of input; power 3 ends at 3).
    static let maxEndSlope = 3.0
    private var xs: [Double] = [0]
    private var ys: [Double] = [0]
    private var tangents: [Double] = []

    init(points: [ResponseCurve.Point]) {
        for p in points {
            xs.append(p.x)
            ys.append(p.y)
        }
        xs.append(1)
        ys.append(1)
        let n = xs.count
        var slopes: [Double] = []
        for i in 0..<(n - 1) {
            slopes.append((ys[i + 1] - ys[i]) / (xs[i + 1] - xs[i]))
        }
        var m = [Double](repeating: 0, count: n)
        m[0] = slopes[0]
        m[n - 1] = slopes[n - 2]
        for i in 1..<(n - 1) {
            m[i] = slopes[i - 1] * slopes[i] <= 0 ? 0 : (slopes[i - 1] + slopes[i]) / 2
        }
        for i in 0..<(n - 1) where slopes[i] == 0 {
            m[i] = 0
            m[i + 1] = 0
        }
        for i in 0..<(n - 1) where slopes[i] != 0 {
            let a = m[i] / slopes[i], b = m[i + 1] / slopes[i]
            let s = a * a + b * b
            if s > 9 {
                let t = 3 / s.squareRoot()
                m[i] = t * a * slopes[i]
                m[i + 1] = t * b * slopes[i]
            }
        }
        tangents = m
    }

    func value(_ u: Double) -> Double {
        guard u > 0 else { return 0 }
        let n = xs.count
        if u >= 1 { return 1 + min(tangents[n - 1], Self.maxEndSlope) * (u - 1) }
        var i = 0
        while i < n - 2 && u > xs[i + 1] { i += 1 }
        let h = xs[i + 1] - xs[i]
        let t = (u - xs[i]) / h
        let t2 = t * t, t3 = t2 * t
        return (2 * t3 - 3 * t2 + 1) * ys[i] + (t3 - 2 * t2 + t) * h * tangents[i]
            + (-2 * t3 + 3 * t2) * ys[i + 1] + (t3 - t2) * h * tangents[i + 1]
    }
}
