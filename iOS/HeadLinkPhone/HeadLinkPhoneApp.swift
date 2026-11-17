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

    var body: some View {
        NavigationStack {
            Form {
                if !FaceTracker.isSupported {
                    Section {
                        Text("This device has no TrueDepth camera; face tracking is not supported.")
                            .foregroundStyle(.red)
                    }
                }

                Section("Mac") {
                    TextField("Mac IP address (e.g. 192.168.1.117)", text: $tracker.host)
                        .keyboardType(.numbersAndPunctuation)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .disabled(tracker.isRunning)
                    LabeledContent("Port", value: "\(tracker.port)")
                }

                Section {
                    Button(tracker.isRunning ? "Stop" : "Start") {
                        tracker.isRunning ? tracker.stop() : tracker.start()
                    }
                    .disabled(!FaceTracker.isSupported || tracker.host.isEmpty)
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
        }
    }
}
