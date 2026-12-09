import AppKit
import HeadLinkCore
import SwiftUI

/// "Tuning" pane: the feel of the current profile, in the System Settings form style.
struct TuningView: View {
    @ObservedObject var model: AppModel
    @State var tuning: Tuning
    @State var joystick: JoystickTuning
    /// Curve being edited: left / right (yaw) or up / down (pitch).
    @State private var curveAxis: CurveAxis = .yaw
    /// Edits change both curves. Starts on when the two curves are already the same.
    @State private var curvesLinked: Bool
    @State private var selectedPoint: Int?

    enum CurveAxis: Hashable { case yaw, pitch }

    init(model: AppModel, tuning: Tuning, joystick: JoystickTuning) {
        _model = ObservedObject(wrappedValue: model)
        _tuning = State(initialValue: tuning)
        _joystick = State(initialValue: joystick)
        _curvesLinked = State(initialValue: tuning.yawCurve == tuning.pitchCurve)
    }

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
                sliderRow("Smoothing", detail: "Holds the view still against tiny tremors",
                          value: $tuning.smoothing, range: 0...1.5, format: "%.2f°")
            }

            curveSection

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
                        curvesLinked = tuning.yawCurve == tuning.pitchCurve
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

    // MARK: - Curve

    private var curveSection: some View {
        Section {
            Picker("Axis", selection: $curveAxis) {
                Text("Left / right").tag(CurveAxis.yaw)
                Text("Up / down").tag(CurveAxis.pitch)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onChange(of: curveAxis) { _ in selectedPoint = nil }

            CurveGraph(curve: curve, deadzone: tuning.deadzone, range: rangeBinding.wrappedValue,
                       headAngle: headAngle, fullDeflection: lookRange, selected: $selectedPoint)

            Picker("Type", selection: kind) {
                Text("Power").tag(ResponseCurve.Kind.power)
                Text("Linear").tag(ResponseCurve.Kind.linear)
                Text("S-curve").tag(ResponseCurve.Kind.scurve)
                Text("Custom").tag(ResponseCurve.Kind.custom)
            }

            switch curve.wrappedValue.kind {
            case .power:
                sliderRow("Strength", detail: "Higher is finer near center and faster at the edges",
                          value: curve.exponent, range: ResponseCurve.exponentLimits, format: "%.2f")
            case .scurve:
                sliderRow("Strength", detail: "Higher is softer at center and at the end, faster in between",
                          value: curve.exponent, range: ResponseCurve.exponentLimits, format: "%.2f")
            case .custom:
                LabeledContent {
                    HStack {
                        Button("Add Point", action: addPoint)
                            .disabled(curve.wrappedValue.points.count >= ResponseCurve.maxPoints)
                        Button("Remove Point", action: removePoint)
                            .disabled(curve.wrappedValue.points.isEmpty)
                    }
                } label: {
                    Text("Points")
                    Text("Drag the points on the graph")
                }
            case .linear:
                EmptyView()
            }

            sliderRow("Width", detail: "Head turn past the dead zone where the curve ends",
                      value: rangeBinding, range: Tuning.rangeLimits, format: "%.0f°")
            if let lookRange {
                LabeledContent {
                    let width = min(max(lookRange - tuning.deadzone, Tuning.rangeLimits.lowerBound),
                                    Tuning.rangeLimits.upperBound).rounded()
                    Button("Match Look Range") { rangeBinding.wrappedValue = width }
                        .disabled(rangeBinding.wrappedValue == width)
                } label: {
                    Text("Joystick")
                    Text("Ends the curve where the stick reaches full deflection")
                }
            }

            Toggle("Same curve for both axes", isOn: $curvesLinked)
                .onChange(of: curvesLinked) { linked in
                    if linked { setCurve(curve.wrappedValue) }
                }
        } header: {
            Text("Curve")
        } footer: {
            Text(joystick.enabled
                 ? "How far the stick moves as you turn your head. The grey band is the dead zone, the grey dashed line the end of the curve, the green lines full deflection (your look range), and the orange dot your head now. Power and linear curves look the same at any width; for an S-curve or a custom curve, match the width to the look range. Up / down shows looking up; a profile with downRangeFactor reaches full deflection sooner looking down."
                 : "How far the camera turns as you turn your head. The grey band is the dead zone, the dashed line the end of the curve, and the orange dot your head now. An S-curve holds the camera at its end.")
        }
    }

    /// The curve shown, written to both axes while they are linked.
    private var curve: Binding<ResponseCurve> {
        Binding(get: { curveAxis == .yaw ? tuning.yawCurve : tuning.pitchCurve },
                set: { setCurve($0) })
    }

    private func setCurve(_ new: ResponseCurve) {
        if curvesLinked || curveAxis == .yaw { tuning.yawCurve = new }
        if curvesLinked || curveAxis == .pitch { tuning.pitchCurve = new }
    }

    /// Kind picker; the first switch to custom starts from points on the current curve.
    private var kind: Binding<ResponseCurve.Kind> {
        Binding(get: { curve.wrappedValue.kind },
                set: { newKind in
                    var c = curve.wrappedValue
                    if newKind == .custom && c.points.isEmpty { c.points = c.seededPoints() }
                    c.kind = newKind
                    selectedPoint = nil
                    curve.wrappedValue = c
                })
    }

    private var rangeBinding: Binding<Double> {
        curveAxis == .yaw ? $tuning.yawRange : $tuning.pitchRange
    }

    /// Joystick output: the look range of the axis shown (°); nil for mouse output.
    private var lookRange: Double? {
        guard joystick.enabled else { return nil }
        return curveAxis == .yaw ? joystick.rangeX : joystick.rangeY
    }

    private var headAngle: Double? {
        guard let status = model.status, status.receiving else { return nil }
        return curveAxis == .yaw ? status.headYaw : status.headPitch
    }

    /// New point on the curve, in the middle of the widest gap.
    private func addPoint() {
        var c = curve.wrappedValue
        let xs = [0.0] + c.points.map(\.x) + [1.0]
        guard let i = xs.indices.dropLast().max(by: { xs[$0 + 1] - xs[$0] < xs[$1 + 1] - xs[$1] }) else { return }
        let x = (xs[i] + xs[i + 1]) / 2
        c.points.insert(ResponseCurve.Point(x: x, y: min(max(c.value(x), 0), 1)), at: i)
        selectedPoint = i
        curve.wrappedValue = c
    }

    /// Removes the point last dragged, or the last one.
    private func removePoint() {
        var c = curve.wrappedValue
        guard !c.points.isEmpty else { return }
        let i = selectedPoint.flatMap { c.points.indices.contains($0) ? $0 : nil } ?? c.points.count - 1
        c.points.remove(at: i)
        selectedPoint = nil
        curve.wrappedValue = c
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
