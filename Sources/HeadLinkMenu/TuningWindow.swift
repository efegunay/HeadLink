import AppKit
import HeadLinkCore
import SwiftUI

/// "Tuning" pane: the feel of the current profile, in the System Settings form style.
struct TuningView: View {
    @ObservedObject var model: AppModel
    @State var tuning: Tuning
    @State var joystick: JoystickTuning

    var body: some View {
        Form {
            Section {
                LabeledContent("Editing", value: "\(model.poseSourceName) settings"
                               + (model.poseSource == .iPhone ? "" : " (experimental)"))
            } footer: {
                Text("Each profile keeps separate settings for the iPhone, the Mac camera and AirPods; switch the source in Overview.")
            }

            Section {
                Picker("Output", selection: $joystick.enabled) {
                    Text("Mouse").tag(false)
                    Text("Joystick (HeadLink Pico)").tag(true)
                }
                if joystick.enabled {
                    LabeledContent("Pico", value: picoStatus)
                }
            } header: {
                Text("Output")
            } footer: {
                Text(joystick.enabled
                     ? "The Pico shows up in games as a Thrustmaster Warthog stick. Bind its X and Y axes to the game's absolute camera axes (DCS: Absolute Camera Horizontal / Vertical View)."
                     : "The camera turns with virtual mouse movement.")
            }

            if joystick.enabled {
                Section {
                    sliderRow("Left / right", detail: "Head turn for a full look to the side",
                              value: $joystick.rangeX, range: JoystickTuning.rangeLimits, format: "%.0f°")
                    sliderRow("Up / down", detail: "Head tilt for a full look up or down",
                              value: $joystick.rangeY, range: JoystickTuning.rangeLimits, format: "%.0f°")
                    Toggle("Reverse left / right", isOn: $joystick.invertX)
                    Toggle("Reverse up / down", isOn: $joystick.invertY)
                } header: {
                    Text("Look Range")
                } footer: {
                    Text("Smaller turns the view further with less head movement. In the game, ⌃⌥↑ and ⌃⌥↓ change both ranges.")
                }
            } else {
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
                    Button("Undo Changes") {
                        tuning = model.tuningAtOpen
                        joystick = model.joystickAtOpen
                    }
                    .disabled(tuning == model.tuningAtOpen && joystick == model.joystickAtOpen)
                }
            } footer: {
                Text("Editing the \(model.poseSourceName) settings of the \(model.selectedProfile ?? "") profile. Changes apply right away.")
            }
        }
        .formStyle(.grouped)
        .onChange(of: tuning) { model.scheduleTuning($0) }
        .onChange(of: joystick) { model.scheduleJoystick($0) }
    }

    private var picoStatus: String {
        guard let status = model.status, status.engineRunning else { return "Waiting for HeadLink" }
        guard let name = status.joystick else { return "Starting…" }
        return name.isEmpty ? "Not found: plug it straight into the Mac" : "Connected"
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
