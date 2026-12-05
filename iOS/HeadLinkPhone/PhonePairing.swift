import CryptoKit
import Foundation

/// Phone side of `HeadLinkCore.Pairing` (keep the two in sync): the key from the Mac's QR
/// code, and the packet signature the Mac checks.
/// Signed packet = 72-byte pose + UInt64 LE sequence (µs since 1970) + 16-byte HMAC-SHA256 tag.
struct PhonePairing: Equatable {
    static let serviceType = "_headlink._udp"
    let key: Data
    let macName: String

    init?(key: Data, macName: String) {
        guard key.count == 32 else { return nil }
        self.key = key
        self.macName = macName
    }

    /// Parses headlink://pair?v=1&k=<base64url key>&n=<Mac name>.
    init?(payload: String) {
        guard let c = URLComponents(string: payload.trimmingCharacters(in: .whitespacesAndNewlines)),
              c.scheme == "headlink", c.host == "pair",
              let items = c.queryItems,
              items.first(where: { $0.name == "v" })?.value == "1",
              let k = items.first(where: { $0.name == "k" })?.value else { return nil }
        var b = k.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        guard let data = Data(base64Encoded: b) else { return nil }
        self.init(key: data, macName: items.first(where: { $0.name == "n" })?.value ?? "Mac")
    }

    /// Matches the Mac's Bonjour TXT "id".
    var fingerprint: String {
        SHA256.hash(data: key).prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    func sign(_ payload: Data, sequence: UInt64) -> Data {
        var packet = payload
        withUnsafeBytes(of: sequence.littleEndian) { packet.append(contentsOf: $0) }
        let tag = HMAC<SHA256>.authenticationCode(for: packet, using: SymmetricKey(data: key))
        packet.append(contentsOf: tag.prefix(16))
        return packet
    }

    // MARK: - Storage

    private static let keyDefault = "pairingKey"
    private static let nameDefault = "pairedMacName"

    static func load() -> PhonePairing? {
        let d = UserDefaults.standard
        guard let k = d.string(forKey: keyDefault), let key = Data(base64Encoded: k) else { return nil }
        return PhonePairing(key: key, macName: d.string(forKey: nameDefault) ?? "Mac")
    }

    static func save(_ pairing: PhonePairing?) {
        let d = UserDefaults.standard
        d.set(pairing?.key.base64EncodedString(), forKey: keyDefault)
        d.set(pairing?.macName, forKey: nameDefault)
    }
}
