import Foundation

/// Head pose from a plain camera (no depth): Vision's face angles plus a position estimated
/// from the face rectangle. Produces the same pose packet as the iPhone app, so the daemon
/// treats the Mac camera like any other sender.
public enum CameraPose {
    /// Average adult face width covered by Vision's face rectangle (cm). Only scales x/y/z.
    public static let faceWidth = 15.0

    /// One camera observation.
    public struct Face: Equatable, Sendable {
        /// Vision angles in radians, image (not mirrored) frame.
        public var yaw: Double
        public var pitch: Double
        public var roll: Double
        /// Normalized face rectangle, origin bottom-left, as Vision reports it.
        public var x: Double, y: Double, width: Double, height: Double

        public init(yaw: Double, pitch: Double, roll: Double,
                    x: Double, y: Double, width: Double, height: Double) {
            self.yaw = yaw; self.pitch = pitch; self.roll = roll
            self.x = x; self.y = y; self.width = width; self.height = height
        }
    }

    /// Opentrack order: x, y, z (cm), yaw, pitch, roll (degrees).
    /// Signs follow the iPhone app: turning left = negative yaw, looking up = positive pitch.
    /// The camera sees the user mirrored, so Vision's image-frame yaw is flipped; Vision's
    /// pitch is positive looking down (measured 2026-12-05), so it is flipped too.
    /// - Parameter horizontalFOV: camera field of view (degrees); ~70 for Mac and iPhone cameras.
    public static func pose(_ face: Face, horizontalFOV: Double = 70) -> [Double]? {
        guard face.width > 0.01, [face.yaw, face.pitch, face.roll, face.x, face.y].allSatisfy(\.isFinite)
        else { return nil }
        let deg = 180 / Double.pi
        // Distance: the face rectangle spans `width` of the image, which spans
        // 2·z·tan(fov/2) at distance z.
        let spanAtUnit = 2 * tan(horizontalFOV / 2 / deg)
        let z = faceWidth / (face.width * spanAtUnit)
        // Lateral offset of the face center from the optical axis, at that distance.
        let cx = face.x + face.width / 2 - 0.5
        let cy = face.y + face.height / 2 - 0.5
        let x = -cx * spanAtUnit * z
        let y = cy * spanAtUnit * z
        return [x, y, z, -face.yaw * deg, -face.pitch * deg, -face.roll * deg]
    }

    /// 72-byte HeadLink pose payload: the 6 opentrack doubles, the capture time (s, host
    /// uptime clock) and two NaN eye angles (no gaze from a plain camera).
    public static func payload(_ pose: [Double], captureTime: Double) -> Data {
        precondition(pose.count == 6)
        var data = Data(capacity: Pairing.payloadSize)
        for value in pose + [captureTime, .nan, .nan] {
            withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) }
        }
        return data
    }
}
