import AppKit
import GameController
import HeadLinkCore
import SwiftUI

/// Full-screen ISO 9241-9 style pointing test driven by *raw* mouse deltas (GCMouse),
/// the same unaccelerated signal games read, so macOS pointer acceleration does not
/// distort the measurement. Selection is by dwell (0.5 s inside the target).
@MainActor
final class PointingSession: ObservableObject {
    enum Phase { case intro, running, done }

    @Published private(set) var phase: Phase = .intro
    @Published private(set) var cursor = CGPoint.zero
    @Published private(set) var trialIndex = 0
    @Published private(set) var dwellProgress = 0.0
    @Published private(set) var summary: PointingTest.Summary?
    @Published private(set) var savedPath: String?
    /// Where gaze snap estimated the eyes were looking (debug marker, shown briefly).
    @Published var gazeMarker: CGPoint?

    /// Gaze snap presses during the run, labeled with the target the user was looking at.
    struct GazeSample: Codable {
        var targetX, targetY: Double          // normalized
        var predictedX, predictedY: Double    // normalized, as used for the snap
        var eyeYaw, eyePitch, headYaw, headPitch: Double
    }
    private(set) var gazeSamples: [GazeSample] = []

    func recordGaze(predicted: CGPoint, eyeYaw: Double, eyePitch: Double, headYaw: Double, headPitch: Double) {
        guard phase == .running, let trial = currentTrial, size.width > 0, size.height > 0 else { return }
        gazeSamples.append(.init(targetX: trial.to.x / size.width, targetY: trial.to.y / size.height,
                                 predictedX: predicted.x / size.width, predictedY: predicted.y / size.height,
                                 eyeYaw: eyeYaw, eyePitch: eyePitch, headYaw: headYaw, headPitch: headPitch))
    }

    let dwell = 0.5
    let timeout = 8.0
    /// Screen points per mouse count. 1:1 keeps the test close to the camera mapping.
    let scale = 1.0

    private(set) var trials: [PointingTest.Trial] = []
    private var size = CGSize(width: 1200, height: 800)
    private var results: [PointingTest.TrialResult] = []
    private var timer: Timer?
    private var trialStart = 0.0
    private var inside = false
    private var reentries = 0
    private var everInside = false
    private var maxExcursion = 0.0
    private var dwellStart: Double?
    private var dwellSamples: [CGPoint] = []

    private let isPrecise: () -> Bool
    private let save: (Data, Bool) -> String?

    init(isPrecise: @escaping () -> Bool, save: @escaping (Data, Bool) -> String?) {
        self.isPrecise = isPrecise
        self.save = save
    }

    var currentTrial: PointingTest.Trial? { trials.indices.contains(trialIndex) ? trials[trialIndex] : nil }

    func layout(size: CGSize) {
        self.size = size
        if phase == .intro { cursor = CGPoint(x: size.width / 2, y: size.height / 2) }
    }

    /// True for the fine-aiming variant (small rings), used in the report and file name.
    @Published private(set) var fine = false

    func start(fine: Bool = false) {
        self.fine = fine
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        trials = PointingTest.makeTrials(conditions: fine ? PointingTest.fineConditions : PointingTest.defaultConditions,
                                         center: center)
        cursor = center // every run (also "run again") starts from the screen center
        results = []
        gazeSamples = []
        summary = nil
        savedPath = nil
        trialIndex = 0
        phase = .running
        beginTrial()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 120, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Raw delta from GCMouse (counts, y positive = up).
    func move(dx: Double, dy: Double) {
        cursor.x = min(max(cursor.x + dx * scale, 0), size.width)
        cursor.y = min(max(cursor.y - dy * scale, 0), size.height)
    }

    private var now: Double { ProcessInfo.processInfo.systemUptime }

    private func beginTrial() {
        trialStart = now
        inside = false
        reentries = 0
        everInside = false
        maxExcursion = 0
        dwellStart = nil
        dwellSamples = []
        dwellProgress = 0
    }

    private func tick() {
        guard phase == .running, let trial = currentTrial else { return }
        let t = now
        let distance = hypot(cursor.x - trial.to.x, cursor.y - trial.to.y)
        let isInside = distance <= trial.condition.width / 2
        if isInside { everInside = true }
        if everInside && !isInside { maxExcursion = max(maxExcursion, distance - trial.condition.width / 2) }

        if isInside {
            if dwellStart == nil { dwellStart = t; dwellSamples = [] }
            dwellSamples.append(cursor)
            dwellProgress = min(1, (t - (dwellStart ?? t)) / dwell)
            if t - (dwellStart ?? t) >= dwell {
                finish(trial: trial, timedOut: false)
                return // finish() started the next trial; don't leak this trial's state into it
            }
        } else {
            if inside { reentries += 1 } // left the target before the dwell completed
            dwellStart = nil
            dwellProgress = 0
        }
        inside = isInside
        if phase == .running, t - trialStart > timeout {
            finish(trial: trial, timedOut: true)
            return
        }
    }

    private func finish(trial: PointingTest.Trial, timedOut: Bool) {
        if !trial.isWarmup {
            let n = Double(max(dwellSamples.count, 1))
            let mx = dwellSamples.map(\.x).reduce(0, +) / n
            let my = dwellSamples.map(\.y).reduce(0, +) / n
            let jitter = sqrt(dwellSamples.map { pow($0.x - mx, 2) + pow($0.y - my, 2) }.reduce(0, +) / n)
            results.append(.init(condition: trial.condition,
                                 fromX: trial.from.x, fromY: trial.from.y, toX: trial.to.x, toY: trial.to.y,
                                 movementTime: (dwellStart ?? now) - trialStart,
                                 endX: mx, endY: my, reentries: reentries, dwellJitter: jitter,
                                 timedOut: timedOut, precise: isPrecise(), maxExcursion: maxExcursion))
        }
        trialIndex += 1
        if trialIndex >= trials.count {
            stop()
            let s = PointingTest.summarize(results)
            summary = s
            phase = .done
            struct Report: Encodable {
                var test: String; var summary: PointingTest.Summary; var trials: [PointingTest.TrialResult]
                var gazeSamples: [GazeSample]
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(Report(test: fine ? "fine" : "standard", summary: s, trials: results,
                                                     gazeSamples: gazeSamples)) {
                savedPath = save(data, fine)
            }
        } else {
            beginTrial()
        }
    }
}

struct PointingTestView: View {
    @ObservedObject var session: PointingSession

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                switch session.phase {
                case .intro:
                    instructions
                case .running:
                    Canvas { context, _ in
                        guard let trial = session.currentTrial else { return }
                        let w = trial.condition.width
                        // All ring targets faintly, current one highlighted with dwell progress.
                        for t in session.trials where t.condition == trial.condition {
                            context.stroke(Path(ellipseIn: CGRect(x: t.to.x - w / 2, y: t.to.y - w / 2, width: w, height: w)),
                                           with: .color(.gray.opacity(0.4)), lineWidth: 1)
                        }
                        let rect = CGRect(x: trial.to.x - w / 2, y: trial.to.y - w / 2, width: w, height: w)
                        context.fill(Path(ellipseIn: rect), with: .color(.blue.opacity(0.35 + 0.65 * session.dwellProgress)))
                        let c = session.cursor
                        context.fill(Path(ellipseIn: CGRect(x: c.x - 4, y: c.y - 4, width: 8, height: 8)), with: .color(.white))
                        if let g = session.gazeMarker {
                            var cross = Path()
                            cross.move(to: CGPoint(x: g.x - 12, y: g.y)); cross.addLine(to: CGPoint(x: g.x + 12, y: g.y))
                            cross.move(to: CGPoint(x: g.x, y: g.y - 12)); cross.addLine(to: CGPoint(x: g.x, y: g.y + 12))
                            context.stroke(cross, with: .color(.yellow), lineWidth: 2)
                        }
                    }
                    VStack {
                        Text("\(min(session.trialIndex + 1, session.trials.count)) / \(session.trials.count)   ·   Esc: cancel")
                            .foregroundStyle(.gray).padding()
                        Spacer()
                    }
                case .done:
                    results
                }
            }
            .onAppear { session.layout(size: geo.size) }
            .onChange(of: geo.size) { session.layout(size: $0) }
        }
        .ignoresSafeArea()
    }

    private var instructions: some View {
        VStack(spacing: 14) {
            Text("Head Pointing Test").font(.largeTitle).bold()
            Text("Move the white dot onto the highlighted circle with your head and hold it there for 0.5 s.")
            Text("Don't touch the mouse. Hold the precision button if you want to measure precision mode.")
            Text("About 2–3 minutes, 52 targets.")
            Text("Space: standard test  ·  F: fine aiming test (small targets, try it with and without precision)  ·  Esc: close")
                .padding(.top, 10).foregroundStyle(.gray)
        }
        .foregroundStyle(.white)
        .multilineTextAlignment(.center)
    }

    private var results: some View {
        VStack(spacing: 12) {
            Text(session.fine ? "Results — fine aiming" : "Results — standard").font(.largeTitle).bold()
            if let s = session.summary {
                Text(String(format: "Throughput: %.2f bit/s", s.throughput)).font(.title2)
                Text(String(format: "Mean movement time: %.2f s", s.movementTime))
                Text(String(format: "Overshoot (left target by > half its size): %.0f %%", s.overshootRate * 100))
                Text(String(format: "Edge re-entries (ISO TRE, includes jitter): %.0f %%", s.reentryRate * 100))
                    .foregroundStyle(.gray)
                Text(String(format: "Hold jitter while locking: %.1f pt", s.dwellJitter))
                Text("Timeouts: \(s.timeouts) of \(s.trials)")
            }
            if let path = session.savedPath {
                Text("Saved: \(path)").font(.caption).foregroundStyle(.gray).padding(.top, 8)
            }
            Text("Space: standard  ·  F: fine aiming  ·  Esc: close").padding(.top, 10).foregroundStyle(.gray)
        }
        .foregroundStyle(.white)
    }
}

/// Borderless full-screen window that can take keyboard focus.
private final class TestWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class PointingTestController {
    private var window: NSWindow?
    private var session: PointingSession?
    private var keyMonitor: Any?
    private var mouseObserver: NSObjectProtocol?
    var onClose: (() -> Void)?

    func show(isPrecise: @escaping () -> Bool, save: @escaping (Data, Bool) -> String?) {
        if let window { window.makeKeyAndOrderFront(nil); return }
        let session = PointingSession(isPrecise: isPrecise, save: save)
        self.session = session

        let frame = NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let window = TestWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.level = .floating
        window.contentView = NSHostingView(rootView: PointingTestView(session: session))
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = window

        // Raw input from every mouse, including Karabiner's virtual one.
        GCMouse.mice().forEach(attach)
        mouseObserver = NotificationCenter.default.addObserver(forName: .GCMouseDidConnect, object: nil, queue: .main) { [weak self] note in
            guard let mouse = note.object as? GCMouse else { return }
            Task { @MainActor in self?.attach(mouse) }
        }
        // Freeze and hide the system cursor: only our dot moves.
        CGAssociateMouseAndMouseCursorPosition(0)
        NSCursor.hide()

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.window is NSPanel { return event } // the menu bar panel's keys
            switch event.keyCode {
            case 53: self?.close(); return nil                  // Esc
            case 49: if session.phase != .running { session.start() }; return nil // Space
            case 3: if session.phase != .running { session.start(fine: true) }; return nil // F
            default: return event
            }
        }
    }

    private func attach(_ mouse: GCMouse) {
        mouse.mouseInput?.mouseMovedHandler = { [weak self] _, dx, dy in
            Task { @MainActor in self?.session?.move(dx: Double(dx), dy: Double(dy)) }
        }
    }

    func recordGaze(predicted: CGPoint, eyeYaw: Double, eyePitch: Double, headYaw: Double, headPitch: Double) {
        session?.recordGaze(predicted: predicted, eyeYaw: eyeYaw, eyePitch: eyePitch, headYaw: headYaw, headPitch: headPitch)
    }

    /// Shows the estimated gaze point for 1.5 s (gaze snap debugging).
    func showGaze(_ point: CGPoint) {
        session?.gazeMarker = point
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            if self?.session?.gazeMarker == point { self?.session?.gazeMarker = nil }
        }
    }

    /// Current test cursor (points, top-left origin) while a run is in progress.
    var cursor: CGPoint? {
        guard let session, case .running = session.phase else { return nil }
        return session.cursor
    }

    func close() {
        session?.stop()
        GCMouse.mice().forEach { $0.mouseInput?.mouseMovedHandler = nil }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let mouseObserver { NotificationCenter.default.removeObserver(mouseObserver) }
        keyMonitor = nil
        mouseObserver = nil
        CGAssociateMouseAndMouseCursorPosition(1)
        NSCursor.unhide()
        window?.orderOut(nil)
        window = nil
        session = nil
        onClose?()
    }
}
