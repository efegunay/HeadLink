import SwiftUI

@main
struct HeadLinkPhoneApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    @StateObject private var tracker = FaceTracker()
    @State private var scanning = false
    @State private var pairError: String?

    var body: some View {
        NavigationStack {
            Form {
                if !FaceTracker.isSupported {
                    Section {
                        Text("This device has no TrueDepth camera; face tracking is not supported.")
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    if let pairing = tracker.pairing {
                        LabeledContent("Paired with", value: pairing.macName)
                        Button("Unpair", role: .destructive) { tracker.unpair() }
                    } else {
                        Text("Not paired: on the Mac, open HeadLink › iPhone and scan the code.")
                            .foregroundStyle(.secondary)
                        Button("Scan Pairing Code") { scanning = true }
                        Button("Paste Pairing Code") {
                            pairError = tracker.pair(with: UIPasteboard.general.string ?? "")
                                ? nil : "The clipboard holds no HeadLink pairing code."
                        }
                    }
                    if let pairError {
                        Text(pairError).foregroundStyle(.red)
                    }
                } header: {
                    Text("Pairing")
                }
                .disabled(tracker.isRunning)

                Section {
                    Button(tracker.isRunning ? "Stop" : "Start") {
                        tracker.isRunning ? tracker.stop() : tracker.start()
                    }
                    .disabled(!FaceTracker.isSupported)
                    if !tracker.linkStatus.isEmpty {
                        Text(tracker.linkStatus).foregroundStyle(.secondary)
                    }
                    if tracker.isRunning {
                        LabeledContent("Face", value: tracker.faceVisible ? "visible" : "not visible")
                    }
                }

                Section {
                    DisclosureGroup("Advanced") {
                        TextField("Mac IP (empty = find automatically)", text: $tracker.host)
                            .keyboardType(.numbersAndPunctuation)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .disabled(tracker.isRunning)
                        if tracker.isRunning {
                            LabeledContent("Yaw", value: String(format: "%+.1f°", tracker.yaw))
                            LabeledContent("Pitch", value: String(format: "%+.1f°", tracker.pitch))
                            LabeledContent("Packets/s", value: "\(tracker.packetsPerSecond)")
                        }
                    }
                } footer: {
                    Text("Set the Mac IP only if the Mac is not found automatically (some networks block discovery), or to send to another opentrack receiver on port \(tracker.port).")
                }
            }
            .monospacedDigit()
            .navigationTitle("HeadLink")
            .sheet(isPresented: $scanning) {
                QRScannerView { code in
                    scanning = false
                    pairError = tracker.pair(with: code) ? nil : "That QR code is not a HeadLink pairing code."
                }
                .ignoresSafeArea()
            }
        }
    }
}
