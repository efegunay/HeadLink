import AppKit
import CoreImage.CIFilterBuiltins
import HeadLinkCore
import SwiftUI

/// "Pair iPhone…": shows the pairing QR code. The phone scans it once; from then on the
/// daemon only accepts pose packets signed with this key.
struct PairingView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            if let payload = model.pairingPayload, let image = Self.qrImage(payload) {
                Section {
                    HStack {
                        Spacer()
                        Image(nsImage: image)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 200, height: 200)
                            .padding(10)
                            .background(.white, in: RoundedRectangle(cornerRadius: 12))
                        Spacer()
                    }
                    .padding(.vertical, 6)
                } footer: {
                    Text("Open HeadLink on your iPhone, tap Scan Pairing Code and point the camera here.")
                }
                Section {
                    LabeledContent("Pairing", value: model.pairingSummary)
                    LabeledContent("Pairing code") {
                        Button("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(payload, forType: .string)
                        }
                    }
                } footer: {
                    Text("The code can also be pasted on the iPhone through Universal Clipboard.")
                }
                Section {
                    LabeledContent {
                        Button("New Key") { model.newPairingKey() }
                    } label: {
                        Text("Replace key")
                        Text("The paired iPhone stops working until it scans the new code")
                    }
                    LabeledContent {
                        Button("Turn Off", role: .destructive) { model.unpair() }
                    } label: {
                        Text("Turn off pairing")
                        Text("Accept unsigned poses from any device on the local network")
                    }
                }
            } else {
                Section {
                    LabeledContent {
                        Button("Create Pairing Code") { model.newPairingKey() }
                    } label: {
                        Text("Pairing is off")
                        Text("Any device on the local network can send head poses")
                    }
                }
            }
        }
        .formStyle(.grouped)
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
