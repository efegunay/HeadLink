import CryptoKit
import Foundation

/// Phone ⇄ Mac pairing: a shared 32-byte key, handed to the phone once through a QR code.
///
/// Signed pose packet (96 bytes): the 72-byte HeadLinkPhone pose, then an 8-byte sequence
/// number (UInt64 little-endian, microseconds since 1970 on the phone, strictly increasing),
/// then the first 16 bytes of HMAC-SHA256(key, bytes 0..<80).
/// Once paired, the Mac drops every packet that is unsigned, forged, replayed or stale.
/// The same code (copied) runs in iOS/HeadLinkPhone/PairingSigner.swift.
public struct Pairing: Equatable, Sendable {
    public static let keySize = 32
    public static let payloadSize = 72
    public static let packetSize = 96
    static let tagSize = 16
    /// Phone and Mac wall clocks (both NTP-synced) may differ by this much (s).
    static let maxClockSkew = 30.0
    /// Bonjour service type the daemon advertises (the phone browses for it).
    public static let serviceType = "_headlink._udp"

    public let key: Data

    public init?(key: Data) {
        guard key.count == Self.keySize else { return nil }
        self.key = key
    }

    public static func generate() -> Pairing {
        Pairing(key: SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) })!
    }

    /// Short public id of the key (Bonjour TXT "id"): lets the phone pick its own Mac when
    /// several run HeadLink, without revealing the key.
    public var fingerprint: String {
        SHA256.hash(data: key).prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - QR payload

    /// headlink://pair?v=1&k=<base64url key>&n=<Mac name>
    public func payload(macName: String) -> String {
        var c = URLComponents()
        c.scheme = "headlink"
        c.host = "pair"
        c.queryItems = [
            URLQueryItem(name: "v", value: "1"),
            URLQueryItem(name: "k", value: Self.base64url(key)),
            URLQueryItem(name: "n", value: macName),
        ]
        return c.string ?? ""
    }

    public static func parse(payload: String) -> (pairing: Pairing, macName: String)? {
        guard let c = URLComponents(string: payload.trimmingCharacters(in: .whitespacesAndNewlines)),
              c.scheme == "headlink", c.host == "pair",
              let items = c.queryItems,
              items.first(where: { $0.name == "v" })?.value == "1",
              let k = items.first(where: { $0.name == "k" })?.value,
              let keyData = fromBase64url(k), let pairing = Pairing(key: keyData) else { return nil }
        return (pairing, items.first(where: { $0.name == "n" })?.value ?? "Mac")
    }

    // MARK: - Signing

    /// Appends sequence + tag to a 72-byte payload (phone side; also used by tests).
    public func sign(_ payload: Data, sequence: UInt64) -> Data {
        precondition(payload.count == Self.payloadSize)
        var packet = payload
        withUnsafeBytes(of: sequence.littleEndian) { packet.append(contentsOf: $0) }
        packet.append(tag(packet))
        return packet
    }

    public enum Rejection: Error, Equatable, Sendable {
        case unsigned, forged, replayed, stale
    }

    /// Checks a packet. `lastSequence` is the highest sequence accepted so far (0 = none);
    /// `now` is the Mac's wall clock (s since 1970).
    /// - Returns: the sequence on success.
    public func verify(_ packet: Data, lastSequence: UInt64, now: Double) -> Result<UInt64, Rejection> {
        guard packet.count == Self.packetSize else { return .failure(.unsigned) }
        let signed = packet.prefix(Self.payloadSize + 8)
        let received = packet.suffix(Self.tagSize)
        guard Self.constantTimeEqual(tag(Data(signed)), Data(received)) else { return .failure(.forged) }
        let sequence = packet.withUnsafeBytes {
            UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: Self.payloadSize, as: UInt64.self))
        }
        guard sequence > lastSequence else { return .failure(.replayed) }
        guard abs(Double(sequence) / 1e6 - now) <= Self.maxClockSkew else { return .failure(.stale) }
        return .success(sequence)
    }

    private func tag(_ data: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: data, using: SymmetricKey(data: key)).prefix(Self.tagSize))
    }

    static func constantTimeEqual(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for (x, y) in zip(a, b) { diff |= x ^ y }
        return diff == 0
    }

    // MARK: - Encoding

    public var base64: String { key.base64EncodedString() }

    public init?(base64: String) {
        guard let data = Data(base64Encoded: base64) else { return nil }
        self.init(key: data)
    }

    static func base64url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func fromBase64url(_ s: String) -> Data? {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        return Data(base64Encoded: b)
    }
}
