import AppKit
import HeadLinkCore
import SwiftUI

/// The personal-taste part of a profile, edited with sliders ("Tune Profile…").
/// Network timing is not here: the daemon sizes the jitter buffer itself (`autoPlayout`).
struct Tuning: Equatable {
    var yawGain: Double
    var pitchGain: Double
    var deadzone: Double
    var exponent: Double
    var smoothing: Double

    init(settings: HeadLinkCore.Settings) {
        yawGain = settings.yaw.gain
        pitchGain = settings.pitch.gain
        deadzone = settings.yaw.deadzone
        exponent = settings.yaw.exponent
        smoothing = settings.yaw.smoothing ?? 0
    }

    /// Writes these values into a profile's JSON, keeping every other key as it was.
    static func apply(_ tuning: Tuning, to json: Data, fallback: HeadLinkCore.Settings) throws -> Data {
        guard var root = try JSONSerialization.jsonObject(with: json) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        func axis(_ key: String, _ current: HeadLinkCore.Settings.Axis, gain: Double) throws -> [String: Any] {
            var dict = try root[key] as? [String: Any]
                ?? (JSONSerialization.jsonObject(with: JSONEncoder().encode(current)) as? [String: Any])
                ?? [:]
            dict["gain"] = rounded(gain, 1)
            dict["deadzone"] = rounded(tuning.deadzone, 2)
            dict["exponent"] = rounded(tuning.exponent, 2)
            dict["smoothing"] = rounded(tuning.smoothing, 2)
            return dict
        }
        root["yaw"] = try axis("yaw", fallback.yaw, gain: tuning.yawGain)
        root["pitch"] = try axis("pitch", fallback.pitch, gain: tuning.pitchGain)
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    }

    private static func rounded(_ value: Double, _ digits: Int) -> Double {
        let scale = pow(10, Double(digits))
        return (value * scale).rounded() / scale
    }
}

/// "Tuning" pane: the feel of the current profile, in the System Settings form style.
struct TuningView: View {
    @ObservedObject var model: AppModel
    @State var tuning: Tuning

    var body: some View {
        Form {
            Section {
                sliderRow("Left / right", detail: "Camera movement per degree of head turn",
                          value: $tuning.yawGain, range: 5...80, format: "%.0f")
                sliderRow("Up / down", detail: "Usually a bit higher: heads tilt less than they turn",
                          value: $tuning.pitchGain, range: 5...80, format: "%.0f")
            } header: {
                Text("Speed")
            } footer: {
                Text("Speed depends on the game's own mouse sensitivity, so set it once per game.")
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
                Text("Changes are saved to the \(model.selectedProfile ?? "") profile and apply right away.")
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
