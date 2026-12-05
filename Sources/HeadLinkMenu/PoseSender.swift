import Foundation
import HeadLinkCore
import Network

/// Sends pose payloads to the daemon on 127.0.0.1, signed with the pairing key when pairing is
/// on. Not thread-safe: call it from one queue (the source's capture queue).
final class PoseSender {
    private var connection: NWConnection?
    private var signer: Pairing?
    private var lastSequence: UInt64 = 0

    func open(pairing: Pairing?, port: UInt16 = 4242, queue: DispatchQueue) {
        signer = pairing
        connection?.cancel()
        let c = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .udp)
        c.start(queue: queue)
        connection = c
    }

    func close() {
        connection?.cancel()
        connection = nil
    }

    func send(_ payload: Data) {
        var packet = payload
        if let signer {
            lastSequence = max(lastSequence + 1, UInt64(Date().timeIntervalSince1970 * 1_000_000))
            packet = signer.sign(payload, sequence: lastSequence)
        }
        connection?.send(content: packet, completion: .idempotent)
    }
}
