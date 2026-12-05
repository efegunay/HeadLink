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
                    } else {
                        Text("Not paired: on the Mac, choose HeadLink › Pair iPhone… and scan the code.")
                            .foregroundStyle(.secondary)
                    }
                    Button("Scan Pairing Code") { scanning = true }
                    Button("Paste Pairing Code") {
                        pairError = tracker.pair(with: UIPasteboard.general.string ?? "")
                            ? nil : "The clipboard holds no HeadLink pairing code."
                    }
                    if let pairError {
                        Text(pairError).foregroundStyle(.red)
                    }
                    if tracker.pairing != nil {
                        Button("Unpair", role: .destructive) { tracker.unpair() }
                    }
                } header: {
                    Text("Pairing")
                }
                .disabled(tracker.isRunning)

                Section {
                    TextField("Mac IP (empty = find automatically)", text: $tracker.host)
                        .keyboardType(.numbersAndPunctuation)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .disabled(tracker.isRunning)
                    LabeledContent("Port", value: "\(tracker.port)")
                } header: {
                    Text("Mac")
                }

                Section {
                    Button(tracker.isRunning ? "Stop" : "Start") {
                        tracker.isRunning ? tracker.stop() : tracker.start()
                    }
                    .disabled(!FaceTracker.isSupported)
                    if !tracker.linkStatus.isEmpty {
                        Text(tracker.linkStatus).foregroundStyle(.secondary)
                    }
                }

                if tracker.isRunning {
                    Section("Tracking") {
                        LabeledContent("Face", value: tracker.faceVisible ? "visible" : "not visible")
                        LabeledContent("Yaw", value: String(format: "%+.1f°", tracker.yaw))
                        LabeledContent("Pitch", value: String(format: "%+.1f°", tracker.pitch))
                        LabeledContent("Roll", value: String(format: "%+.1f°", tracker.roll))
                        LabeledContent("Packets/s", value: "\(tracker.packetsPerSecond)")
                    }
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
