import CoreMotion
import Foundation
import HeadLinkCore

/// "No camera" head tracking: reads the motion sensors of AirPods (or other headphones that
/// report head motion) and sends the same pose packet as the iPhone app to the daemon on
/// 127.0.0.1. Rotation only, 50 Hz on AirPods with Bluetooth bursts; the daemon's jitter buffer and
/// interpolator even that out.
/// Must run here: motion permission belongs to the user's app, not the root daemon.
@available(macOS 14.0, *)
final class AirPodsSource: NSObject, CMHeadphoneMotionManagerDelegate, @unchecked Sendable {
    /// Called on the main queue on changes and once a second: headphones connected, samples
    /// in the last second (only in the once-a-second call, else nil), error text (nil = fine).
    var onStatus: ((_ connected: Bool, _ rate: Int?, _ error: String?) -> Void)?

    private let manager = CMHeadphoneMotionManager()
    private let dispatchQueue = DispatchQueue(label: "headlink.airpods", qos: .userInteractive)
    private lazy var queue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 1
        q.underlyingQueue = dispatchQueue
        return q
    }()
    private let sender = PoseSender()
    // dispatchQueue state
    private var pose = HeadphonePose()
    private var connected = false
    private var samples = 0
    private var error: String?
    private var timer: DispatchSourceTimer?

    /// Starts reading headphone motion (macOS asks for permission the first time).
    /// Returns an error text when it cannot start at all, or nil.
    func start(pairing: Pairing?, port: UInt16 = 4242) -> String? {
        guard manager.isDeviceMotionAvailable else { return "This Mac cannot read headphone motion" }
        switch CMHeadphoneMotionManager.authorizationStatus() {
        case .denied, .restricted:
            return "Motion access is off: allow HeadLink in System Settings › Privacy & Security › Motion & Fitness"
        default: break
        }
        manager.stopDeviceMotionUpdates()
        manager.delegate = self
        dispatchQueue.sync {
            sender.open(pairing: pairing, port: port, queue: dispatchQueue)
            pose.reset()
            connected = false
            samples = 0
            error = nil
            startTimer()
        }
        manager.startConnectionStatusUpdates()
        manager.startDeviceMotionUpdates(to: queue) { [weak self] motion, error in
            self?.handle(motion, error)
        }
        return nil
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
        manager.stopConnectionStatusUpdates()
        manager.delegate = nil
        dispatchQueue.async {
            self.timer?.cancel()
            self.timer = nil
            self.sender.close()
            self.connected = false
        }
    }

    /// The user recentered: drift correction now pulls toward this pose.
    func recenter() {
        dispatchQueue.async { self.pose.recenter() }
    }

    // MARK: - CMHeadphoneMotionManagerDelegate (any thread)

    func headphoneMotionManagerDidConnect(_ manager: CMHeadphoneMotionManager) {
        dispatchQueue.async {
            self.connected = true
            self.report()
        }
    }

    func headphoneMotionManagerDidDisconnect(_ manager: CMHeadphoneMotionManager) {
        dispatchQueue.async {
            // The next headphones (or the same ones again) start a new heading reference.
            self.connected = false
            self.pose.reset()
            self.report()
        }
    }

    // MARK: - dispatchQueue

    private func handle(_ motion: CMDeviceMotion?, _ failure: Error?) {
        if let failure {
            let text = (failure as NSError).domain == CMErrorDomain
                && (failure as NSError).code == Int(CMErrorMotionActivityNotAuthorized.rawValue)
                ? "Motion access is off: allow HeadLink in System Settings › Privacy & Security › Motion & Fitness"
                : failure.localizedDescription
            if text != error { error = text; report() }
            return
        }
        guard let motion else { return }
        let a = motion.attitude
        // Sensor time on the host uptime clock, like the iPhone's capture time: the daemon
        // spaces samples by when they were measured, not when Bluetooth delivered them.
        guard let values = pose.pose(yaw: a.yaw, pitch: a.pitch, roll: a.roll, time: motion.timestamp) else { return }
        sender.send(CameraPose.payload(values, captureTime: motion.timestamp))
        samples += 1
        if !connected || error != nil {
            connected = true
            error = nil
            report()
        }
    }

    private func startTimer() {
        timer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: dispatchQueue)
        t.schedule(deadline: .now() + 1, repeating: 1)
        t.setEventHandler { [weak self] in
            guard let self else { return }
            self.report(rate: self.samples)
            self.samples = 0
        }
        t.resume()
        timer = t
    }

    private func report(rate: Int? = nil) {
        let (connected, error) = (connected, error)
        let callback = onStatus
        DispatchQueue.main.async { callback?(connected, rate, error) }
    }
}
