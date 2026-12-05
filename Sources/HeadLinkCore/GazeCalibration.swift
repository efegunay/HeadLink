import Foundation

/// Maps ARKit eye angles (relative to the head) to a normalized screen point.
///
/// Quadratic least-squares fit (1, yaw, pitch, yaw², pitch², yaw·pitch) on the detailed
/// Gaze Test: ARKit compresses and skews eye rotation (measured: −7° left / +15° right for
/// the full screen width), which the quadratic terms absorb. On held-out dots it reached
/// ~3° horizontal / ~2° vertical error, versus ~4° / 13° worst case for a linear fit.
public struct GazeCalibration: Codable, Sendable {
    public var wx: [Double]
    public var wy: [Double]
    public var screenWidth: Double
    public var screenHeight: Double
    /// Mean absolute error on validation dots, as a fraction of screen width / height.
    public var validationErrorX: Double?
    public var validationErrorY: Double?
    public var created: Date

    public struct Dot: Sendable {
        public var x, y: Double       // normalized screen position of the shown dot
        public var eyeYaw, eyePitch: Double
        public var isValidation: Bool
        public init(x: Double, y: Double, eyeYaw: Double, eyePitch: Double, isValidation: Bool) {
            (self.x, self.y, self.eyeYaw, self.eyePitch, self.isValidation) = (x, y, eyeYaw, eyePitch, isValidation)
        }
    }

    static func features(_ yaw: Double, _ pitch: Double) -> [Double] {
        [1, yaw, pitch, yaw * yaw, pitch * pitch, yaw * pitch]
    }

    /// True when the model was refit with head-angle terms (8 coefficients): the head's
    /// contribution is learned from data instead of assumed from the screen's visual size.
    public var usesHead: Bool { wx.count == 8 && wy.count == 8 }

    /// Normalized screen point (0…1, origin top-left) the eyes are estimated to look at.
    /// Head angles (relative to the recenter pose) are used only by head-aware models.
    public func predict(eyeYaw: Double, eyePitch: Double, headYaw: Double = 0, headPitch: Double = 0) -> (x: Double, y: Double) {
        var f = Self.features(eyeYaw, eyePitch)
        if usesHead { f += [headYaw, headPitch] }
        return (zip(wx, f).map(*).reduce(0, +), zip(wy, f).map(*).reduce(0, +))
    }

    /// Fits on the calibration dots and scores on the validation dots. nil if too few dots.
    public static func fit(dots: [Dot], screenWidth: Double, screenHeight: Double) -> GazeCalibration? {
        let cal = dots.filter { !$0.isValidation }
        guard cal.count >= 9 else { return nil }
        let a = cal.map { features($0.eyeYaw, $0.eyePitch) }
        guard let wx = leastSquares(a, cal.map(\.x)), let wy = leastSquares(a, cal.map(\.y)) else { return nil }
        var model = GazeCalibration(wx: wx, wy: wy, screenWidth: screenWidth, screenHeight: screenHeight,
                                    validationErrorX: nil, validationErrorY: nil, created: Date())
        let val = dots.filter(\.isValidation)
        if !val.isEmpty {
            let p = val.map { model.predict(eyeYaw: $0.eyeYaw, eyePitch: $0.eyePitch) }
            model.validationErrorX = zip(p, val).map { abs($0.x - $1.x) }.reduce(0, +) / Double(val.count)
            model.validationErrorY = zip(p, val).map { abs($0.y - $1.y) }.reduce(0, +) / Double(val.count)
        }
        return model
    }

    /// Per-dot median eye angles from a daemon trace and a Gaze Test schedule, skipping the
    /// first `settle` seconds of each dot (saccade).
    public static func dots(trace: String, schedule: Data, settle: Double = 0.8) -> (dots: [Dot], width: Double, height: Double)? {
        struct Point: Decodable { var x: Double; var y: Double; var set: String?; var start: Double; var end: Double }
        struct Schedule: Decodable { var screenWidth: Double; var screenHeight: Double; var points: [Point] }
        guard let s = try? JSONDecoder().decode(Schedule.self, from: schedule) else { return nil }
        var samples: [(t: Double, yaw: Double, pitch: Double)] = []
        for line in trace.split(separator: "\n") where line.hasPrefix("trace t ") {
            let parts = line.split(separator: " ")
            guard let ti = parts.firstIndex(of: "t"), let ei = parts.firstIndex(of: "eye"), ei + 2 < parts.count,
                  let t = Double(parts[ti + 1]), let y = Double(parts[ei + 1]), let p = Double(parts[ei + 2]) else { continue }
            samples.append((t, y, p))
        }
        func median(_ v: [Double]) -> Double { let s = v.sorted(); return s[s.count / 2] }
        let dots: [Dot] = s.points.compactMap { point in
            let w = samples.filter { $0.t >= point.start + settle && $0.t <= point.end }
            guard w.count >= 10 else { return nil }
            return Dot(x: point.x, y: point.y, eyeYaw: median(w.map(\.yaw)), eyePitch: median(w.map(\.pitch)),
                       isValidation: point.set == "validation")
        }
        return (dots, s.screenWidth, s.screenHeight)
    }

    /// Normal-equation least squares with Gauss–Jordan elimination.
    static func leastSquares(_ a: [[Double]], _ b: [Double]) -> [Double]? {
        let n = a[0].count
        var m = [[Double]](repeating: [Double](repeating: 0, count: n + 1), count: n)
        for (row, target) in zip(a, b) {
            for i in 0..<n {
                for j in 0..<n { m[i][j] += row[i] * row[j] }
                m[i][n] += row[i] * target
            }
        }
        for i in 0..<n { m[i][i] += 1e-9 }
        for c in 0..<n {
            guard let p = (c..<n).max(by: { abs(m[$0][c]) < abs(m[$1][c]) }), abs(m[p][c]) > 1e-12 else { return nil }
            m.swapAt(c, p)
            for r in 0..<n where r != c {
                let f = m[r][c] / m[c][c]
                m[r] = zip(m[r], m[c]).map { $0 - f * $1 }
            }
        }
        return (0..<n).map { m[$0][n] / m[$0][$0] }
    }
}

/// Per-session correction on top of a `GazeCalibration`: target = offset + scale · raw, per
/// axis. ARKit's eye estimate drifts between sessions in both offset and scale (measured:
/// horizontal scale ~0.8, vertical offset −8 %), which a single-point drift reset can't fix.
/// Fitted from the 5-point quick adjustment (center + 4 corners).
public struct GazeAdjust: Codable, Sendable, Equatable {
    public var offsetX = 0.0, scaleX = 1.0, offsetY = 0.0, scaleY = 1.0

    public init() {}

    public func apply(_ p: (x: Double, y: Double)) -> (x: Double, y: Double) {
        (offsetX + scaleX * p.x, offsetY + scaleY * p.y)
    }

    /// Least-squares line per axis through (raw → target) pairs; needs ≥ 3 spread points.
    public static func fit(raw: [(x: Double, y: Double)], target: [(x: Double, y: Double)]) -> GazeAdjust? {
        guard raw.count == target.count, raw.count >= 3 else { return nil }
        func line(_ xs: [Double], _ ys: [Double]) -> (Double, Double)? {
            let mx = xs.reduce(0, +) / Double(xs.count), my = ys.reduce(0, +) / Double(ys.count)
            let sxx = xs.map { ($0 - mx) * ($0 - mx) }.reduce(0, +)
            guard sxx > 1e-6 else { return nil }
            let b = zip(xs, ys).map { ($0 - mx) * ($1 - my) }.reduce(0, +) / sxx
            return (my - b * mx, b)
        }
        guard let lx = line(raw.map(\.x), target.map(\.x)), let ly = line(raw.map(\.y), target.map(\.y)) else { return nil }
        var a = GazeAdjust()
        (a.offsetX, a.scaleX, a.offsetY, a.scaleY) = (lx.0, lx.1, ly.0, ly.1)
        return a
    }
}
