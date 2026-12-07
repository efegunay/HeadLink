import AppKit
import HeadLinkCore
import SwiftUI

/// Gaze accuracy experiment: 9 dots shown one by one (2.5 s each) while the daemon records
/// a trace (head pose + ARKit eye gaze). The dot schedule is saved next to the pointing
/// test results; the analysis pairs it with /Library/Logs/HeadLink-trace.txt offline.
@MainActor
final class GazeSession: ObservableObject {
    enum Phase { case intro, countdown(Int), running, aim, quick, done }

    @Published private(set) var phase: Phase = .intro
    @Published private(set) var dot: CGPoint?
    @Published private(set) var savedPath: String?

    struct Dot { var point: CGPoint; var set: String }

    /// Quick test: 3×3 grid (10 % margins), 2.5 s per dot.
    static let quickDots: [Dot] = {
        let xs = [0.1, 0.5, 0.9], ys = [0.1, 0.5, 0.9]
        let grid = ys.flatMap { y in xs.map { x in CGPoint(x: x, y: y) } }
        return [4, 0, 8, 2, 6, 1, 7, 3, 5].map { Dot(point: grid[$0], set: "calibration") }
    }()

    /// Detailed calibration: 5×5 grid (5 % margins) to fit the model, plus 8 validation dots
    /// between grid points that the model never sees. Fixed shuffled order, 2 s per dot.
    static let detailedDots: [Dot] = {
        let v = [0.05, 0.275, 0.5, 0.725, 0.95]
        var grid = v.flatMap { y in v.map { x in Dot(point: CGPoint(x: x, y: y), set: "calibration") } }
        let validation = [(0.17, 0.39), (0.39, 0.83), (0.61, 0.17), (0.83, 0.61),
                          (0.39, 0.39), (0.61, 0.61), (0.17, 0.83), (0.83, 0.17)]
            .map { Dot(point: CGPoint(x: $0.0, y: $0.1), set: "validation") }
        grid += validation
        var rng = SeededRandom(seed: 7)
        return grid.shuffled(using: &rng)
    }()

    struct SeededRandom: RandomNumberGenerator {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state
        }
    }

    @Published private(set) var detailed = false
    private var dots: [Dot] { detailed ? Self.detailedDots : Self.quickDots }
    private var dwell: Double { detailed ? 2.0 : 2.5 }
    private var duration: Double { Double(dots.count) * dwell }

    private var size = CGSize(width: 1200, height: 800)
    private let startRecording: (Double) -> Void
    private let save: (Data) -> String?
    private let saveAim: (Data) -> String?
    private let rawGaze: () async -> (x: Double, y: Double)?
    private let applyAdjust: (GazeAdjust) -> Void

    init(startRecording: @escaping (Double) -> Void, save: @escaping (Data) -> String?,
         saveAim: @escaping (Data) -> String?, rawGaze: @escaping () async -> (x: Double, y: Double)?,
         applyAdjust: @escaping (GazeAdjust) -> Void) {
        self.startRecording = startRecording
        self.save = save
        self.saveAim = saveAim
        self.rawGaze = rawGaze
        self.applyAdjust = applyAdjust
    }

    // MARK: - Quick adjustment (Q): 5 dots, per-session offset + scale on top of the calibration

    static let quickTargets: [(x: Double, y: Double)] = [(0.5, 0.5), (0.15, 0.15), (0.85, 0.15), (0.85, 0.85), (0.15, 0.85)]
    /// Per-dot error after the fit (fraction of width / height), shown on the result screen.
    @Published private(set) var quickResult: [(x: Double, y: Double)]?

    func startQuick() {
        if case .done = phase { phase = .intro }
        guard case .intro = phase else { return }
        quickResult = nil
        Task { @MainActor in
            for n in stride(from: 3, through: 1, by: -1) {
                phase = .countdown(n)
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            phase = .quick
            var raws: [(x: Double, y: Double)] = []
            var targets: [(x: Double, y: Double)] = []
            for t in Self.quickTargets {
                dot = CGPoint(x: t.x * size.width, y: t.y * size.height)
                try? await Task.sleep(nanoseconds: 1_100_000_000) // saccade + settle
                var xs: [Double] = [], ys: [Double] = []
                for _ in 0..<5 {
                    if let g = await rawGaze() { xs.append(g.x); ys.append(g.y) }
                    try? await Task.sleep(nanoseconds: 150_000_000)
                }
                if !xs.isEmpty {
                    raws.append((xs.sorted()[xs.count / 2], ys.sorted()[ys.count / 2]))
                    targets.append(t)
                }
            }
            dot = nil
            if let adjust = GazeAdjust.fit(raw: raws, target: targets) {
                applyAdjust(adjust)
                quickResult = zip(raws, targets).map { r, t in
                    let p = adjust.apply(r)
                    return (abs(p.x - t.x), abs(p.y - t.y))
                }
            } else {
                quickResult = []
            }
            phase = .done
        }
    }

    // MARK: - Aim mode (A): eye-only gaze snap accuracy with drift reset per target

    /// 20 targets spread over the screen (not near the center fixation dot), fixed order.
    static let aimTargets: [CGPoint] = {
        var rng = SeededRandom(seed: 11)
        var points: [CGPoint] = []
        while points.count < 20 {
            let p = CGPoint(x: Double.random(in: 0.05...0.95, using: &rng), y: Double.random(in: 0.05...0.95, using: &rng))
            if hypot(p.x - 0.5, p.y - 0.5) > 0.15 { points.append(p) }
        }
        return points
    }()

    struct AimSample: Codable {
        var targetX, targetY, predictedX, predictedY: Double // normalized
        var eyeYaw, eyePitch, headYaw, headPitch, biasX, biasY: Double
    }
    @Published private(set) var aimIndex = 0
    @Published private(set) var aimMarker: CGPoint?
    private var aimSamples: [AimSample] = []
    var isAiming: Bool { if case .aim = phase { return true } else { return false } }
    var aimTarget: CGPoint? {
        guard isAiming, Self.aimTargets.indices.contains(aimIndex) else { return nil }
        let p = Self.aimTargets[aimIndex]
        return CGPoint(x: p.x * size.width, y: p.y * size.height)
    }

    func startAim() {
        if case .done = phase { phase = .intro }
        guard case .intro = phase else { return }
        aimIndex = 0
        aimSamples = []
        aimMarker = nil
        phase = .aim
    }

    /// Button 2 during aim mode: record the prediction for the current target and advance.
    func aimSample(predicted: CGPoint, eyeYaw: Double, eyePitch: Double, headYaw: Double, headPitch: Double,
                   bias: (x: Double, y: Double)) {
        guard isAiming, let target = aimTarget else { return }
        aimMarker = CGPoint(x: predicted.x * size.width, y: predicted.y * size.height)
        aimSamples.append(.init(targetX: target.x / size.width, targetY: target.y / size.height,
                                predictedX: predicted.x, predictedY: predicted.y,
                                eyeYaw: eyeYaw, eyePitch: eyePitch, headYaw: headYaw, headPitch: headPitch,
                                biasX: bias.x, biasY: bias.y))
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 700_000_000) // let the marker be seen
            aimMarker = nil
            aimIndex += 1
            if aimIndex >= Self.aimTargets.count { finishAim() }
        }
    }

    private func finishAim() {
        phase = .done
        struct Report: Encodable { var screenWidth: Double; var screenHeight: Double; var samples: [AimSample] }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(Report(screenWidth: size.width, screenHeight: size.height, samples: aimSamples)) {
            savedPath = saveAim(data)
        }
    }

    func layout(size: CGSize) { self.size = size }

    func start(detailed: Bool = false) {
        if case .done = phase { phase = .intro }
        guard case .intro = phase else { return }
        self.detailed = detailed
        Task { @MainActor in
            for n in stride(from: 3, through: 1, by: -1) {
                phase = .countdown(n)
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            startRecording(duration + 1.5)
            try? await Task.sleep(nanoseconds: 500_000_000) // let recording begin
            phase = .running
            struct Shown: Encodable {
                var index: Int; var x: Double; var y: Double; var set: String; var start: Double; var end: Double
            }
            var shown: [Shown] = []
            for (i, d) in dots.enumerated() {
                dot = CGPoint(x: d.point.x * size.width, y: d.point.y * size.height)
                let start = ProcessInfo.processInfo.systemUptime
                try? await Task.sleep(nanoseconds: UInt64(dwell * 1_000_000_000))
                shown.append(.init(index: i, x: d.point.x, y: d.point.y, set: d.set,
                                   start: start, end: ProcessInfo.processInfo.systemUptime))
            }
            dot = nil
            phase = .done
            struct Report: Encodable {
                var screenWidth: Double; var screenHeight: Double; var dwell: Double; var points: [Shown]
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(Report(screenWidth: size.width, screenHeight: size.height,
                                                     dwell: dwell, points: shown)) {
                savedPath = save(data)
            }
        }
    }
}

struct GazeTestView: View {
    @ObservedObject var session: GazeSession

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                switch session.phase {
                case .intro:
                    VStack(spacing: 14) {
                        Text("Gaze Accuracy Test").font(.largeTitle).bold()
                        Text("Keep your head still and look at each red dot with your eyes only.")
                        Text("Space: quick test, 9 dots (~25 s)  ·  D: detailed calibration, 33 dots (~70 s)")
                        Text("A: aim test — look at the center dot, press recenter (button 3), look at the target, press gaze (button 2); 20 targets")
                        Text("Q: quick adjustment — 5 dots (~10 s), do it at the start of each session")
                        Text("Tracking output is paused meanwhile.  ·  Esc: close").padding(.top, 10).foregroundStyle(.gray)
                    }
                case .countdown(let n):
                    Text("\(n)").font(.system(size: 96, weight: .bold))
                case .running, .quick:
                    if let dot = session.dot {
                        ZStack {
                            Circle().fill(.red).frame(width: 28, height: 28)
                            Circle().fill(.white).frame(width: 6, height: 6)
                        }
                        .position(dot)
                    }
                case .aim:
                    ZStack {
                        Circle().fill(.white).frame(width: 10, height: 10)
                            .position(x: geo.size.width / 2, y: geo.size.height / 2)
                        if let t = session.aimTarget {
                            ZStack {
                                Circle().fill(.red).frame(width: 28, height: 28)
                                Circle().fill(.white).frame(width: 6, height: 6)
                            }
                            .position(t)
                        }
                        if let m = session.aimMarker {
                            Image(systemName: "plus").font(.system(size: 28, weight: .bold)).foregroundStyle(.yellow)
                                .position(m)
                        }
                        VStack {
                            Text("\(min(session.aimIndex + 1, GazeSession.aimTargets.count)) / \(GazeSession.aimTargets.count)   ·   center → button 3 → target → button 2   ·   Esc: cancel")
                                .foregroundStyle(.gray).padding()
                            Spacer()
                        }
                    }
                case .done:
                    VStack(spacing: 12) {
                        Text("Done").font(.largeTitle).bold()
                        if let q = session.quickResult {
                            if q.isEmpty {
                                Text("Quick adjustment failed (no eye data?). Try again.").foregroundStyle(.red)
                            } else {
                                let mx = q.map(\.x).reduce(0, +) / Double(q.count) * 100
                                let my = q.map(\.y).reduce(0, +) / Double(q.count) * 100
                                Text(String(format: "Quick adjustment saved — fit error %.1f%% width, %.1f%% height", mx, my))
                                Text("Gaze snap now uses it. Recenter (button 3) while looking at the center as usual.")
                                    .foregroundStyle(.gray)
                            }
                        }
                        if let path = session.savedPath {
                            Text("Saved: \(path)").font(.caption).foregroundStyle(.gray)
                        }
                        Text("Space: quick test  ·  D: detailed  ·  A: aim  ·  Q: quick adjust  ·  Esc: close")
                            .padding(.top, 10).foregroundStyle(.gray)
                    }
                }
            }
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .onAppear { session.layout(size: geo.size) }
            .onChange(of: geo.size) { session.layout(size: $0) }
        }
        .ignoresSafeArea()
    }
}

private final class GazeWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class GazeTestController {
    private var window: NSWindow?
    private var keyMonitor: Any?
    private(set) var session: GazeSession?
    var onClose: (() -> Void)?

    var isAiming: Bool { session?.isAiming ?? false }

    func show(startRecording: @escaping (Double) -> Void, save: @escaping (Data) -> String?,
              saveAim: @escaping (Data) -> String?, rawGaze: @escaping () async -> (x: Double, y: Double)?,
              applyAdjust: @escaping (GazeAdjust) -> Void) {
        if let window { window.makeKeyAndOrderFront(nil); return }
        let session = GazeSession(startRecording: startRecording, save: save, saveAim: saveAim,
                                  rawGaze: rawGaze, applyAdjust: applyAdjust)
        self.session = session
        let frame = NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let window = GazeWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.level = .floating
        window.contentView = NSHostingView(rootView: GazeTestView(session: session))
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        NSCursor.hide()
        self.window = window
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.window is NSPanel { return event } // the menu bar panel's keys
            switch event.keyCode {
            case 53: self?.close(); return nil
            case 49: session.start(); return nil
            case 2: session.start(detailed: true); return nil // D
            case 0: session.startAim(); return nil // A
            case 12: session.startQuick(); return nil // Q
            default: return event
            }
        }
    }

    func close() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        NSCursor.unhide()
        window?.orderOut(nil)
        window = nil
        session = nil
        onClose?()
    }
}
