import HeadLinkCore
import SwiftUI

/// Response curve of one axis: head angle (°, x) against camera movement (y, 1 = the output at
/// the end of the curve). Shows the dead zone, the end of the curve and, while poses arrive,
/// the current head angle. In custom mode the points can be dragged.
struct CurveGraph: View {
    @Binding var curve: ResponseCurve
    /// Degrees.
    var deadzone: Double
    /// Degrees past the dead zone where the curve ends (`Settings.Axis.range`).
    var range: Double
    /// Current head angle (°) relative to center; nil = no data.
    var headAngle: Double?
    /// Joystick output: head angle (°, the look range) where the stick reaches full deflection.
    /// The curve is drawn flat past it, at the "100 %" line. nil = mouse output.
    var fullDeflection: Double? = nil
    /// Index of the custom point last touched (for "Remove Point").
    @Binding var selected: Int?

    @State private var dragging: Int?

    private let inset: CGFloat = 8
    private let handle: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            let frame = plotFrame(geo.size)
            Canvas { ctx, _ in draw(&ctx, frame) }
                .contentShape(Rectangle())
                .gesture(drag(frame))
        }
        .frame(height: 200)
        .accessibilityLabel("Response curve")
    }

    // MARK: - Mapping

    /// x domain: 0 ... a quarter past the end of the curve, or past full deflection (degrees).
    private var maxDegrees: Double {
        let curveEnd = deadzone + max(range, 1) * 1.25
        return max(curveEnd, (fullDeflection ?? 0) * 1.1, 1)
    }

    /// Curve output at full stick deflection (joystick output only).
    private var fullLevel: Double? {
        fullDeflection.map { curve.value(input(degrees: $0)) }
    }

    /// Output drawn at a head angle: the curve, flat past full deflection for the joystick.
    private func shown(degrees: Double) -> Double {
        let v = curve.value(input(degrees: degrees))
        guard let fullLevel else { return v }
        return min(v, fullLevel)
    }

    /// y domain: 0 ... the highest output shown, at least 1.1 (custom points reach 1).
    private var maxOutput: Double {
        let top = shown(degrees: maxDegrees)
        return max(top.isFinite ? top : 1, 1) * 1.1
    }

    private func plotFrame(_ size: CGSize) -> CGRect {
        CGRect(x: inset, y: inset, width: max(size.width - 2 * inset, 1), height: max(size.height - 2 * inset - 14, 1))
    }

    private func point(degrees: Double, output: Double, in f: CGRect) -> CGPoint {
        CGPoint(x: f.minX + f.width * min(max(degrees / maxDegrees, 0), 1),
                y: f.maxY - f.height * min(max(output / maxOutput, 0), 1))
    }

    /// Normalized curve input (fraction of `range` past the dead zone) at a head angle.
    private func input(degrees: Double) -> Double {
        range > 0 ? (degrees - deadzone) / range : 0
    }

    private func handlePosition(_ p: ResponseCurve.Point, in f: CGRect) -> CGPoint {
        point(degrees: deadzone + p.x * range, output: p.y, in: f)
    }

    // MARK: - Drawing

    private func draw(_ ctx: inout GraphicsContext, _ f: CGRect) {
        ctx.fill(Path(roundedRect: f, cornerRadius: 4), with: .color(.secondary.opacity(0.06)))

        // Dead zone.
        let dzRight = point(degrees: deadzone, output: 0, in: f).x
        ctx.fill(Path(CGRect(x: f.minX, y: f.minY, width: dzRight - f.minX, height: f.height)),
                 with: .color(.secondary.opacity(0.15)))

        // Grid every 10°, and the end of the curve.
        var grid = Path()
        for deg in stride(from: 10.0, to: maxDegrees, by: 10) {
            let x = point(degrees: deg, output: 0, in: f).x
            grid.move(to: CGPoint(x: x, y: f.minY))
            grid.addLine(to: CGPoint(x: x, y: f.maxY))
            ctx.draw(Text("\(Int(deg))°").font(.caption2).foregroundColor(.secondary),
                     at: CGPoint(x: x, y: f.maxY + 8))
        }
        let one = point(degrees: 0, output: 1, in: f).y
        grid.move(to: CGPoint(x: f.minX, y: one))
        grid.addLine(to: CGPoint(x: f.maxX, y: one))
        ctx.stroke(grid, with: .color(.secondary.opacity(0.2)), lineWidth: 0.5)

        let endX = point(degrees: deadzone + range, output: 0, in: f).x
        var end = Path()
        end.move(to: CGPoint(x: endX, y: f.minY))
        end.addLine(to: CGPoint(x: endX, y: f.maxY))
        ctx.stroke(end, with: .color(.secondary.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

        // Curve.
        var line = Path()
        let steps = 160
        for i in 0...steps {
            let deg = maxDegrees * Double(i) / Double(steps)
            let p = point(degrees: deg, output: shown(degrees: deg), in: f)
            if i == 0 { line.move(to: p) } else { line.addLine(to: p) }
        }
        ctx.stroke(line, with: .color(.accentColor), lineWidth: 2)

        // Joystick: full deflection.
        if let fullDeflection, let fullLevel, fullLevel > 0 {
            let corner = point(degrees: fullDeflection, output: fullLevel, in: f)
            var full = Path()
            full.move(to: CGPoint(x: f.minX, y: corner.y))
            full.addLine(to: CGPoint(x: f.maxX, y: corner.y))
            full.move(to: CGPoint(x: corner.x, y: f.minY))
            full.addLine(to: CGPoint(x: corner.x, y: f.maxY))
            ctx.stroke(full, with: .color(.green.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            ctx.draw(Text("100 %").font(.caption2).foregroundColor(.secondary),
                     at: CGPoint(x: f.minX + 4, y: corner.y - 7), anchor: .leading)
        }

        // Custom points.
        if curve.kind == .custom {
            for (i, p) in curve.points.enumerated() {
                let c = handlePosition(p, in: f)
                let r = CGRect(x: c.x - handle, y: c.y - handle, width: 2 * handle, height: 2 * handle)
                ctx.fill(Path(ellipseIn: r), with: .color(i == selected ? .accentColor : .white))
                ctx.stroke(Path(ellipseIn: r), with: .color(.accentColor), lineWidth: 1.5)
            }
        }

        // Live head angle.
        if let headAngle, headAngle.isFinite {
            let deg = min(abs(headAngle), maxDegrees)
            let c = point(degrees: deg, output: shown(degrees: deg), in: f)
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 4, y: c.y - 4, width: 8, height: 8)), with: .color(.orange))
        }
    }

    // MARK: - Editing

    private func drag(_ f: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard curve.kind == .custom else { return }
                if dragging == nil {
                    let near = curve.points.indices.min { a, b in
                        distance(handlePosition(curve.points[a], in: f), value.startLocation)
                            < distance(handlePosition(curve.points[b], in: f), value.startLocation)
                    }
                    guard let near, distance(handlePosition(curve.points[near], in: f), value.startLocation) < 16
                    else { return }
                    dragging = near
                    selected = near
                }
                guard let i = dragging, curve.points.indices.contains(i), range > 0 else { return }
                let deg = (Double(value.location.x - f.minX) / Double(f.width)) * maxDegrees
                let out = (Double(f.maxY - value.location.y) / Double(f.height)) * maxOutput
                // Stay between the neighbors so the points keep their order.
                let gap = 0.03
                let lo = (i > 0 ? curve.points[i - 1].x : 0) + gap
                let hi = (i < curve.points.count - 1 ? curve.points[i + 1].x : 1) - gap
                guard lo <= hi else { return }
                // Never below the previous point or above the next: the camera must not turn back.
                let yLo = i > 0 ? curve.points[i - 1].y : 0
                let yHi = i < curve.points.count - 1 ? curve.points[i + 1].y : 1
                curve.points[i].x = min(max((deg - deadzone) / range, lo), hi)
                curve.points[i].y = min(max(out, yLo), yHi)
            }
            .onEnded { _ in dragging = nil }
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }
}
