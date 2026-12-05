import AppKit

/// Wires the pipeline: UDP pose -> One Euro filter -> Mapper -> MouseOutput.
/// All state lives on one serial queue.
public final class Engine {
    public let settings: Settings
    /// When true, deltas are only logged (no mouse events, no permission needed).
    public let dryRun: Bool
    public var log: ((String) -> Void)?
    /// When true, logs one "trace" line per received packet (for tuning / tests).
    public var trace = false
    /// Twice-a-second "yaw/pitch" log line (off for the daemon to keep its log small).
    public var periodicLog = true
    /// CLI only: honor `targetBundleID` via NSWorkspace. The root daemon has no GUI
    /// session, so there the menu bar app decides and calls `setActive`.
    public var checksFrontmost = true

    private let queue = DispatchQueue(label: "headlink.engine")
    private var receiver: UDPReceiver?
    private var yawFilter: OneEuroFilter
    private var pitchFilter: OneEuroFilter
    private var lead: LeadPredictor
    private var yawAccela: AccelaFilter
    private var pitchAccela: AccelaFilter
    private var mapper: Mapper
    private var zoom: ZoomMapper?
    private var recenterUsages: [UInt16] = []
    private var zoomOn = true
    private let mouse = MouseOutput()
    private var paused = false
    private var active = true
    /// Physical mouse in use: no output until this time (see `Settings.mouseSuspend`).
    private var suspendedUntil = 0.0
    /// Output was live on the previous packet; coming back from a hold glides.
    private var wasEmitting = true
    private var lastSender: String?
    private var lastLogTime = 0.0

    // Smooth output stage (see Interpolator).
    private var targetX = 0
    private var targetY = 0
    private var interpX = Interpolator()
    private var interpY = Interpolator()
    private var outputTimer: DispatchSourceTimer?
    private var lastPacketTime: Double?
    /// Sender clock -> local clock offset, estimated as the minimum observed
    /// (arrival - capture): the least-delayed packets show the true offset.
    private var clockOffset: Double?
    private var lastCaptureTime: Double?
    /// Jitter buffer: targets wait here until capture time + playout delay, so Wi-Fi
    /// bursts are replayed at the camera's even 60 Hz pace.
    private struct Pending {
        var releaseAt: Double
        var x: Int
        var y: Int
        var interval: Double?
        var glide: Double?
    }
    private var pending: [Pending] = []
    /// Measures network jitter and sizes the buffer (`Settings.autoPlayout`).
    private var playout: PlayoutEstimator
    /// Recent eye gaze samples (arrival time), for gaze snap.
    private var eyeSamples: [(time: Double, yaw: Double, pitch: Double)] = []
    private var limiter: SpeedLimiter
    /// Whether `holdMouseButton` is currently reported as down.
    private var buttonHeld = false
    /// Glide to apply on the next packet (set when precision mode ends).
    private var pendingGlide: Double?
    /// Out-of-order or duplicate packets dropped (see `handle`).
    private var staleDropped = 0
    /// A capture time this far behind the last one means a new sender clock, not reordering.
    static let senderClockReset = 1.0

    /// Paired phone key (see `Pairing`); nil = accept unsigned packets (any opentrack sender).
    public let pairing: Pairing?

    public init(settings: Settings, dryRun: Bool = false, pairing: Pairing? = nil) {
        self.settings = settings
        self.dryRun = dryRun
        self.pairing = pairing
        yawFilter = OneEuroFilter(minCutoff: settings.filterMinCutoff, beta: settings.filterBeta)
        pitchFilter = OneEuroFilter(minCutoff: settings.filterMinCutoff, beta: settings.filterBeta)
        lead = LeadPredictor(maxLead: settings.leadTime)
        yawAccela = AccelaFilter(threshold: settings.yaw.smoothing ?? 0, maxTime: settings.smoothingTime)
        pitchAccela = AccelaFilter(threshold: settings.pitch.smoothing ?? 0, maxTime: settings.smoothingTime)
        mapper = Mapper(settings: settings)
        if let z = settings.zoom, z.enabled { zoom = ZoomMapper(settings: z) }
        recenterUsages = settings.recenterKeys.compactMap { KeyNames.usage($0) }
        interpX = Interpolator(minSpan: settings.outputSpan, springTime: settings.outputSpring)
        interpY = Interpolator(minSpan: settings.outputSpan, springTime: settings.outputSpring)
        limiter = SpeedLimiter(maxSpeed: settings.maxSpeed)
        playout = PlayoutEstimator(initial: settings.playoutDelay, maxDelay: settings.maxPlayoutDelay)
        interpX.predictTime = settings.predictTime
        interpY.predictTime = settings.predictTime
    }

    public func start() throws {
        if !dryRun {
            guard mouse.start() else {
                throw NSError(domain: "HeadLink", code: 2, userInfo: [
                    NSLocalizedDescriptionKey: "virtual HID mouse not ready: \(mouse.status)",
                ])
            }
            log?("virtual HID mouse ready")
            if settings.holdMouseButton != nil { mouse.setButtons(0) }
            let unknown = settings.recenterKeys.filter { KeyNames.usage($0) == nil }
            if !unknown.isEmpty { log?("unknown recenterKeys ignored: \(unknown.joined(separator: " "))") }
            if !settings.recenterKeys.isEmpty {
                log?(mouse.enableKeyboard() ? "virtual keyboard ready" : "virtual keyboard not ready")
            }
        }
        let receiver = try UDPReceiver(port: settings.port, queue: queue,
                                       allowedSender: settings.allowedSender,
                                       pairing: pairing, advertise: true) { [weak self] pose, sender in
            self?.lastSender = sender
            self?.handle(pose)
        }
        receiver.onState = { [weak self] in self?.log?($0) }
        receiver.start()
        self.receiver = receiver

        if settings.outputHz > 0 {
            let hz = settings.outputHz
            let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
            timer.schedule(deadline: .now(), repeating: 1.0 / hz, leeway: .microseconds(200))
            timer.setEventHandler { [weak self] in self?.tick() }
            timer.resume()
            outputTimer = timer
        }
    }

    /// Stops receiving and output. The virtual HID connection stays up for the next engine.
    public func stop() {
        queue.sync {
            receiver?.stop()
            receiver = nil
            outputTimer?.cancel()
            outputTimer = nil
            setButtonHeld(false)
        }
    }

    public struct Status: Sendable {
        public var paused: Bool
        public var precise: Bool
        public var active: Bool
        public var suspended: Bool
        public var receiving: Bool
        public var sender: String?
        public var eyeYaw: Double?
        public var eyePitch: Double?
        public var headYaw: Double
        public var headPitch: Double
        /// nil when the profile has no zoom.
        public var zoomOn: Bool?
        /// Why the last packet or sender was refused, if that happened in the last 10 s.
        public var rejected: String?
        /// Jitter buffer delay in use (s); nil when the buffer is off.
        public var playoutDelay: Double?
        /// Measured 95th-percentile network lateness (s); nil until measured.
        public var networkJitter: Double?
    }

    /// Gaze snap: smooth camera shift by (dx, dy) counts on top of the head mapping.
    public func snap(dx: Double, dy: Double) {
        queue.async {
            self.mapper.snap(dx: dx, dy: dy)
            self.pendingGlide = self.settings.gapGlide
            self.log?(String(format: "gaze snap %+.0f %+.0f", dx, dy))
        }
    }

    public func status() -> Status {
        queue.sync {
            let now = ProcessInfo.processInfo.systemUptime
            // Median of recent eye samples: robust to blinks and single-frame glitches.
            let recent = eyeSamples.filter { now - $0.time < 0.3 }
            func median(_ v: [Double]) -> Double? { v.isEmpty ? nil : v.sorted()[v.count / 2] }
            return Status(paused: paused, precise: mapper.isPrecise, active: active,
                          suspended: now < suspendedUntil,
                          receiving: lastPacketTime.map { now - $0 < 0.5 } ?? false,
                          sender: lastSender,
                          eyeYaw: median(recent.map(\.yaw)), eyePitch: median(recent.map(\.pitch)),
                          headYaw: mapper.headOffset.yaw, headPitch: mapper.headOffset.pitch,
                          zoomOn: zoom == nil ? nil : zoomOn,
                          rejected: receiver?.lastRejection.flatMap { now - $0.time < 10 ? $0.reason : nil },
                          playoutDelay: currentPlayoutDelay,
                          networkJitter: playout.jitter)
        }
    }

    /// Thread-safe way to switch tracing while running.
    public func setTrace(_ on: Bool) {
        queue.async { self.trace = on }
    }

    public func setPaused(_ on: Bool) {
        queue.async {
            guard on != self.paused else { return }
            self.paused = on
            self.log?(on ? "paused" : "resumed")
        }
    }

    public func setActive(_ on: Bool) {
        queue.async {
            guard on != self.active else { return }
            self.active = on
            self.log?(on ? "target app active" : "target app inactive")
        }
    }

    /// The user touched the physical mouse: hold output for `mouseSuspend` seconds from now.
    public func mouseActivity() {
        queue.async {
            guard self.settings.mouseSuspend > 0 else { return }
            let now = ProcessInfo.processInfo.systemUptime
            if now >= self.suspendedUntil { self.log?("mouse in use: suspended") }
            self.suspendedUntil = now + self.settings.mouseSuspend
        }
    }

    /// Head-distance zoom on/off. Turning it on re-zeroes at the current distance (no jump).
    public func setZoomEnabled(_ on: Bool) {
        queue.async {
            guard on != self.zoomOn else { return }
            self.zoomOn = on
            if on { self.zoom?.recenter(now: ProcessInfo.processInfo.systemUptime) }
            if self.zoom != nil { self.log?(on ? "zoom on" : "zoom off") }
        }
    }

    public func recenter() {
        queue.async {
            self.mapper.recenter()
            self.zoom?.recenter(now: ProcessInfo.processInfo.systemUptime)
            self.log?("recentered")
            self.tapRecenterKeys()
        }
    }

    /// Precision mode on while the bound button is held. Leaving it glides the camera
    /// back to the full head mapping instead of snapping.
    public func setPrecise(_ on: Bool) {
        queue.async {
            guard on != self.mapper.isPrecise else { return }
            self.mapper.setPrecise(on)
            if !on { self.pendingGlide = self.settings.gapGlide }
            self.log?(on ? "precision on" : "precision off")
        }
    }

    public func togglePause() {
        queue.async {
            self.paused.toggle()
            self.log?(self.paused ? "paused" : "resumed")
        }
    }

    private func handle(_ pose: Pose) {
        let now = ProcessInfo.processInfo.systemUptime

        // UDP may reorder or duplicate: a pose not newer than the last one would rewind the
        // filters' clocks (they pass such samples through unfiltered). Drop it. A jump back of
        // more than a second is a restarted sender clock (phone reboot, another phone): handled
        // as a tracking gap below.
        if let capture = pose.captureTime, let lastCapture = lastCaptureTime,
           capture <= lastCapture, lastCapture - capture < Self.senderClockReset {
            staleDropped += 1
            if trace { log?(String(format: "stale packet dropped (%.1f ms old)", (lastCapture - capture) * 1000)) }
            return
        }

        // Tracking gap (face lost, Wi-Fi hiccup): the filters would treat a 1 s jump
        // as one step and pass it straight through. Restart them and glide instead.
        var glide = pendingGlide
        pendingGlide = nil
        // With capture times, judge gaps by the camera clock: Wi-Fi bursts can delay
        // arrivals by 100 ms while the phone never stopped tracking.
        let gapLength: Double? = {
            if let capture = pose.captureTime, let lastCapture = lastCaptureTime { return capture - lastCapture }
            return lastPacketTime.map { now - $0 }
        }()
        // Backward = the sender's clock restarted: restart filters and clock offset as well.
        let isGap = (gapLength ?? 0) > settings.gapThreshold || (gapLength ?? 0) < 0
        if isGap, let gapLength {
            yawFilter.reset()
            pitchFilter.reset()
            yawAccela.reset()
            pitchAccela.reset()
            lead.reset()
            zoom?.resetFilter()
            glide = settings.gapGlide
            log?(gapLength < 0 ? "sender clock restarted"
                               : String(format: "tracking gap %.0f ms", gapLength * 1000))
        }
        lastPacketTime = now
        if let eyeYaw = pose.eyeYaw, let eyePitch = pose.eyePitch {
            eyeSamples.append((now, eyeYaw, eyePitch))
            eyeSamples.removeAll { now - $0.time > 0.5 }
        }

        // Sample time: when the phone's camera captured this pose, on our clock. Wi-Fi
        // jitter shifts arrival times by a few ms; capture times are evenly spaced.
        var sampleTime = now
        var sampleInterval: Double?
        if let capture = pose.captureTime {
            let observed = now - capture
            if isGap || clockOffset == nil {
                clockOffset = observed
            } else if let offset = clockOffset {
                // Allow slow clock drift (~1 ms/s) to raise the estimate again.
                clockOffset = min(offset + 0.00002, observed)
            }
            sampleTime = capture + (clockOffset ?? observed)
            if !isGap, let offset = clockOffset { playout.add(lateness: observed - offset) }
            if let lastCapture = lastCaptureTime { sampleInterval = capture - lastCapture }
            lastCaptureTime = capture
        }

        // One Euro removes high-frequency sensor noise; Accela handles slow wander
        // without discarding deliberate micro-moves.
        let scale = mapper.isPrecise ? settings.precisionSmoothingScale : 1
        let smoothedYaw = yawAccela.filter(yawFilter.filter(pose.yaw, time: sampleTime), time: sampleTime, thresholdScale: scale)
        let smoothedPitch = pitchAccela.filter(pitchFilter.filter(pose.pitch, time: sampleTime), time: sampleTime, thresholdScale: scale)
        // Lead on fast turns offsets buffer + smoothing lag; never while aiming precisely.
        let (yaw, pitch) = lead.predict(yaw: smoothedYaw, pitch: smoothedPitch, time: sampleTime,
                                        enabled: !mapper.isPrecise)

        let emit = canEmit(now: now)
        // Back from pause / suspend / another app: the head moved meanwhile, the camera did not.
        if emit && !wasEmitting { glide = settings.gapGlide }
        wasEmitting = emit
        let delta = mapper.update(yaw: yaw, pitch: pitch, emit: emit, time: sampleTime)
        if let distance = ZoomMapper.distance(x: pose.x, y: pose.y, z: pose.z) {
            zoom?.update(distance: distance, time: sampleTime)
        }
        if outputTimer == nil { sendZoom(now: now, emit: emit) }

        if trace {
            log?(String(format: "trace t %.4f raw %+.2f %+.2f filt %+.2f %+.2f dx %d dy %d cap %.4f eye %+.2f %+.2f",
                        now, pose.yaw, pose.pitch, yaw, pitch, delta.dx, delta.dy, pose.captureTime ?? 0,
                        pose.eyeYaw ?? 0, pose.eyePitch ?? 0))
        }

        if outputTimer != nil {
            targetX += delta.dx
            targetY += delta.dy
            let item = Pending(releaseAt: now, x: targetX, y: targetY, interval: sampleInterval, glide: glide)
            if pose.captureTime != nil, let delay = currentPlayoutDelay {
                // Never earlier than now, never before an already queued item.
                var queued = item
                queued.releaseAt = max(now, sampleTime + delay, pending.last?.releaseAt ?? 0)
                pending.append(queued)
            } else {
                release(item)
            }
        } else {
            send(dx: delta.dx, dy: delta.dy, now: now)
        }

        if periodicLog && now - lastLogTime > 0.5 {
            lastLogTime = now
            log?(String(format: "yaw %+6.1f  pitch %+6.1f  %@", yaw, pitch, emit ? "" : "(not sending)"))
        }
    }

    /// Holds `holdMouseButton` only while tracking is really live (queue).
    private func updateHeldButton(now: Double) {
        guard settings.holdMouseButton != nil else { return }
        let receiving = lastPacketTime.map { now - $0 < 0.5 } ?? false
        setButtonHeld(canEmit(now: now) && receiving)
    }

    private func setButtonHeld(_ on: Bool) {
        guard let button = settings.holdMouseButton, (1...3).contains(button), on != buttonHeld else { return }
        buttonHeld = on
        if dryRun {
            log?("button \(button) \(on ? "down" : "up")")
        } else {
            mouse.setButtons(on ? 1 << UInt32(button - 1) : 0)
        }
    }

    private func release(_ item: Pending) {
        interpX.setTarget(item.x, now: item.releaseAt, sampleInterval: item.interval, glide: item.glide)
        interpY.setTarget(item.y, now: item.releaseAt, sampleInterval: item.interval, glide: item.glide)
    }

    /// Fast output timer (queue).
    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        while let first = pending.first, first.releaseAt <= now {
            pending.removeFirst()
            release(first)
        }
        updateHeldButton(now: now)
        let limited = limiter.step(dx: interpX.tick(now: now), dy: interpY.tick(now: now), now: now)
        send(dx: limited.dx, dy: limited.dy, now: now)
        sendZoom(now: now, emit: canEmit(now: now))
    }

    /// The game's own view reset keys (queue). Not while output is held, so keys never
    /// land in another app.
    private func tapRecenterKeys() {
        guard !recenterUsages.isEmpty, canEmit(now: ProcessInfo.processInfo.systemUptime) else { return }
        log?("recenter keys \(settings.recenterKeys.joined(separator: " "))")
        if !dryRun { mouse.tapKeys(recenterUsages) }
    }

    /// Wheel steps toward the head-distance zoom target (queue).
    private func sendZoom(now: Double, emit: Bool) {
        guard zoomOn, let steps = zoom?.step(now: now, emit: emit), steps != 0 else { return }
        if trace || dryRun {
            log?("zoom \(steps > 0 ? "in" : "out") \(abs(steps)) (wheel \(zoom?.sent ?? 0))")
        }
        if !dryRun { mouse.scroll(steps) }
    }

    private func send(dx: Int, dy: Int, now: Double) {
        guard dx != 0 || dy != 0 else { return }
        if trace {
            log?(String(format: "out t %.4f dx %d dy %d", now, dx, dy))
        }
        if dryRun {
            if !trace { log?("delta dx=\(dx) dy=\(dy)") }
        } else {
            mouse.move(dx: dx, dy: dy)
        }
    }

    /// Jitter buffer delay (s) for the next packet; nil = buffer off.
    private var currentPlayoutDelay: Double? {
        guard settings.playoutDelay > 0 else { return nil }
        return settings.autoPlayout ? playout.delay : settings.playoutDelay
    }

    private func canEmit(now: Double) -> Bool {
        !paused && active && now >= suspendedUntil && isTargetFrontmost()
    }

    private func isTargetFrontmost() -> Bool {
        guard checksFrontmost, let target = settings.targetBundleID else { return true }
        return NSWorkspace.shared.frontmostApplication?.bundleIdentifier == target
    }
}
