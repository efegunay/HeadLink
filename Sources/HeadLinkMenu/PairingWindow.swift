import AppKit
import CoreImage.CIFilterBuiltins
import HeadLinkCore
import SwiftUI

/// "Pair iPhone…": shows the pairing QR code. The phone scans it once; from then on the
/// daemon only accepts pose packets signed with this key.
@MainActor
final class PairingController {
    private var window: NSWindow?

    func show(model: AppModel) {
        if let window { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 520),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Pair iPhone"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: PairingView(model: model))
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = window
    }
}

struct PairingView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 14) {
            if let payload = model.pairingPayload, let image = Self.qrImage(payload) {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 260, height: 260)
                Text("On the iPhone: HeadLink → Pair with Mac → scan this code.")
                    .multilineTextAlignment(.center)
                Text("Or copy the code and paste it on the iPhone (Universal Clipboard).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Copy Pairing Code") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(payload, forType: .string)
                }
                Text(model.pairingSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Divider()
                HStack {
                    Button("New Key") { model.newPairingKey() }
                        .help("The paired iPhone stops working until it scans the new code.")
                    Button("Turn Off Pairing") { model.unpair() }
                        .help("Accept unsigned packets again (any opentrack sender on the local network).")
                }
            } else {
                Text("Pairing is off: any device on the local network can send head poses.")
                    .multilineTextAlignment(.center)
                Button("Create Pairing Code") { model.newPairingKey() }
            }
        }
        .padding(24)
        .frame(width: 360)
    }

    static func qrImage(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)) else { return nil }
        let rep = NSCIImageRep(ciImage: output)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}
