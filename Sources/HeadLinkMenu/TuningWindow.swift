import AppKit
import HeadLinkCore
import SwiftUI

/// "Tuning" pane: the feel of the current profile, in the System Settings form style.
struct TuningView: View {
    @ObservedObject var model: AppModel
    @State var tuning: Tuning

    var body: some View {
        Form {
            Section {
                LabeledContent("Editing", value: "\(model.poseSourceName) settings"
                               + (model.poseSource == .iPhone ? "" : " (experimental)"))
            } footer: {
                Text("Each profile keeps separate settings for the iPhone, the Mac camera and AirPods; switch the source in Overview.")
            }

            Section {
                sliderRow("Left / right", detail: "Camera movement per degree of head turn",
                          value: $tuning.yawGain, range: 5...80, format: "%.0f")
                sliderRow("Up / down", detail: "Usually a bit higher: heads tilt less than they turn",
                          value: $tuning.pitchGain, range: 5...80, format: "%.0f")
            } header: {
                Text("Speed")
            } footer: {
                Text("Speed depends on the game's own mouse sensitivity, so set it once per game. Easiest in the game itself: look straight ahead and recenter (⌃⌥C), turn your head as far as is comfortable, then press ⌃⌥↑ or ⌃⌥↓ until the view reaches where you want it.")
            }

            Section("Response") {
                sliderRow("Dead zone", detail: "Small movements around center that are ignored",
                          value: $tuning.deadzone, range: 0...3, format: "%.1f°")
                sliderRow("Curve", detail: "Higher is finer near center and faster at the edges",
                          value: $tuning.exponent, range: 1...2, format: "%.2f")
                sliderRow("Smoothing", detail: "Holds the view still against tiny tremors",
                          value: $tuning.smoothing, range: 0...1.5, format: "%.2f°")
            }

            Section {
                LabeledContent("Network", value: model.networkSummary.replacingOccurrences(of: "Network: ", with: ""))
            } footer: {
                Text("Network timing adjusts itself to your Wi-Fi.")
            }

            Section {
                HStack {
                    Button("Recenter") { model.recenter() }
                    Spacer()
                    Button("Undo Changes") { tuning = model.tuningAtOpen }
                        .disabled(tuning == model.tuningAtOpen)
                }
            } footer: {
                Text("Editing the \(model.poseSourceName) settings of the \(model.selectedProfile ?? "") profile. Changes apply right away.")
            }
        }
        .formStyle(.grouped)
        .onChange(of: tuning) { model.scheduleTuning($0) }
    }

    private func sliderRow(_ title: String, detail: String, value: Binding<Double>,
                           range: ClosedRange<Double>, format: String) -> some View {
        LabeledContent {
            HStack(spacing: 10) {
                Slider(value: value, in: range).frame(width: 180)
                Text(String(format: format, value.wrappedValue))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
            }
        } label: {
            Text(title)
            Text(detail)
        }
    }
}
