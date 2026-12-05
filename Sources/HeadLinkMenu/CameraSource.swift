import AVFoundation
import CoreMedia
import HeadLinkCore
import Network
import Vision

/// "No iPhone" head tracking: reads a Mac camera (built-in, USB or Continuity Camera), gets the
/// head angles from Apple Vision and sends the same pose packet as the iPhone app to the
/// daemon on 127.0.0.1. Capture must run here: the root daemon cannot get camera permission.
final class CameraSource: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    struct Camera: Hashable, Identifiable {
        let id: String
        let name: String
    }

    /// Called on the main queue: face visible, frames per second (nil until measured).
    var onStatus: ((_ faceVisible: Bool, _ fps: Int?) -> Void)?

    private let session = AVCaptureSession()
    private let videoQueue = DispatchQueue(label: "headlink.camera", qos: .userInteractive)
    private let request: VNDetectFaceRectanglesRequest = {
        let r = VNDetectFaceRectanglesRequest()
        r.revision = VNDetectFaceRectanglesRequestRevision3 // continuous yaw/pitch/roll
        return r
    }()
    private var connection: NWConnection?
    private var signer: Pairing?
    private var lastSequence: UInt64 = 0
    private var horizontalFOV = 70.0
    // Status, throttled to 10 Hz (videoQueue).
    private var lastStatus = 0.0
    private var frames = 0
    private var rateStart = 0.0
    private var lastVisible: Bool?
    /// `defaults write com.headlink.menu cameraDebug -bool YES`: logs where the latency goes.
    private let debugTiming = UserDefaults.standard.bool(forKey: "cameraDebug")
    private var timing: [(Double, Double)] = []

    static func cameras() -> [Camera] {
        devices().map { Camera(id: $0.uniqueID, name: $0.localizedName) }
    }

    /// Asks for camera permission (once) and starts capturing. Returns an error text or nil.
    func start(cameraID: String?, pairing: Pairing?, port: UInt16 = 4242) async -> String? {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: break
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .video) else { return "Camera access denied" }
        default:
            return "Allow HeadLink in System Settings › Privacy & Security › Camera"
        }
        let devices = Self.devices()
        guard let device = devices.first(where: { $0.uniqueID == cameraID }) ?? devices.first else {
            return "No camera found"
        }
        return await withCheckedContinuation { done in
            videoQueue.async {
                done.resume(returning: self.configure(device: device, pairing: pairing, port: port))
            }
        }
    }

    func stop() {
        videoQueue.async {
            self.session.stopRunning()
            self.session.inputs.forEach(self.session.removeInput)
            self.session.outputs.forEach(self.session.removeOutput)
            self.connection?.cancel()
            self.connection = nil
            self.lastVisible = nil
        }
    }

    private static func devices() -> [AVCaptureDevice] {
        var types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera]
        if #available(macOS 14.0, *) {
            types += [.external, .continuityCamera]
        } else {
            types.append(.externalUnknown)
        }
        return AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .unspecified).devices
    }

    // MARK: - videoQueue

    private func configure(device: AVCaptureDevice, pairing: Pairing?, port: UInt16) -> String? {
        session.stopRunning()
        session.beginConfiguration()
        session.inputs.forEach(session.removeInput)
        session.outputs.forEach(session.removeOutput)
        guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
            session.commitConfiguration()
            return "Cannot open \(device.localizedName)"
        }
        session.addInput(input)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        output.setSampleBufferDelegate(self, queue: videoQueue)
        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            return "Cannot read \(device.localizedName)"
        }
        session.addOutput(output)
        session.commitConfiguration()

        signer = pairing
        connection?.cancel()
        let c = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .udp)
        c.start(queue: videoQueue)
        connection = c
        rateStart = ProcessInfo.processInfo.systemUptime
        frames = 0
        session.startRunning()
        // After startRunning: starting the session applies its preset (1080p on a MacBook
        // camera) and would undo an earlier format choice.
        selectFastestFormat(device)
        return nil
    }

    /// Highest frame rate up to 60 fps, then the largest size up to 1280 wide. Vision's time
    /// barely depends on size (MacBook camera: 25 ms at 640×480, 27 ms at 1080p), so keep detail.
    private func selectFastestFormat(_ device: AVCaptureDevice) {
        let candidates = device.formats.compactMap { format -> (AVCaptureDevice.Format, Double, Int32)? in
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            guard size.width >= 480, size.width <= 1280 else { return nil }
            let fps = min(60, format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0)
            return (format, fps, size.width)
        }
        guard let best = candidates.max(by: { ($0.1, $0.2) < ($1.1, $1.2) }),
              (try? device.lockForConfiguration()) != nil else { return }
        device.activeFormat = best.0
        let duration = CMTime(value: 1, timescale: CMTimeScale(best.1.rounded()))
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
        device.unlockForConfiguration()
        // macOS does not report the field of view; ~70° fits Mac, Continuity and most webcams.
        // It only scales the x/y/z estimate.
        horizontalFOV = 70
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        // Host-clock capture time (same uptime clock as ARKit's frame timestamps).
        let capture = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        let received = ProcessInfo.processInfo.systemUptime
        try? VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up).perform([request])
        if debugTiming {
            timing.append((received - capture, ProcessInfo.processInfo.systemUptime - received))
            if timing.count >= 60 {
                let queue = timing.map(\.0).sorted()[30] * 1000, vision = timing.map(\.1).sorted()[30] * 1000
                let line = String(format: "%.1f %dx%d capture→callback %.0f ms, Vision %.0f ms (medians)\n",
                                  received, CVPixelBufferGetWidth(pixels), CVPixelBufferGetHeight(pixels), queue, vision)
                let url = FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent("Library/Logs/HeadLink-camera.txt")
                if let handle = try? FileHandle(forWritingTo: url) {
                    handle.seekToEndOfFile(); handle.write(Data(line.utf8)); try? handle.close()
                } else {
                    try? Data(line.utf8).write(to: url)
                }
                timing.removeAll()
            }
        }
        let best = (request.results ?? []).max { $0.boundingBox.width < $1.boundingBox.width }

        var visible = false
        if let face = best, let yaw = face.yaw?.doubleValue, let roll = face.roll?.doubleValue {
            let measurement = CameraPose.Face(
                yaw: yaw, pitch: face.pitch?.doubleValue ?? 0, roll: roll,
                x: face.boundingBox.minX, y: face.boundingBox.minY,
                width: face.boundingBox.width, height: face.boundingBox.height)
            if let pose = CameraPose.pose(measurement, horizontalFOV: horizontalFOV) {
                send(CameraPose.payload(pose, captureTime: capture.isFinite ? capture : 0))
                visible = true
            }
        }
        // Face lost: send nothing, the daemon keeps the last camera position (as with the phone).
        report(visible: visible)
    }

    private func send(_ payload: Data) {
        var packet = payload
        if let signer {
            lastSequence = max(lastSequence + 1, UInt64(Date().timeIntervalSince1970 * 1_000_000))
            packet = signer.sign(payload, sequence: lastSequence)
        }
        connection?.send(content: packet, completion: .idempotent)
    }

    private func report(visible: Bool) {
        frames += 1
        let now = ProcessInfo.processInfo.systemUptime
        var fps: Int?
        if now - rateStart >= 1 {
            fps = Int((Double(frames) / (now - rateStart)).rounded())
            frames = 0
            rateStart = now
        }
        guard fps != nil || visible != lastVisible || now - lastStatus > 0.5 else { return }
        lastStatus = now
        lastVisible = visible
        let callback = onStatus
        DispatchQueue.main.async { callback?(visible, fps) }
    }
}
