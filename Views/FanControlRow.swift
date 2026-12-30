import SwiftUI

/// Also allows layout tests to render controls without touching the SMC.
@MainActor
protocol DashboardFanActions: AnyObject {
    func changeFanMode(fanId: Int, mode: Int)
    func changeFanSpeed(fanId: Int, fraction: Double)
}

extension FanViewModel: DashboardFanActions {}

struct FanControlRow: View, Equatable {
    let fan: FanJSON
    let controls: FanControls

    init(fan: FanJSON, viewModel: FanViewModel) {
        self.init(fan: fan, actions: viewModel, authorized: viewModel.isAuthorized,
                  profileRunning: viewModel.isProfileControlRunning, feedback: viewModel.modeFeedback)
    }

    init(fan: FanJSON, actions: DashboardFanActions, authorized: Bool, profileRunning: Bool, feedback: FanModeFeedback) {
        self.fan = fan
        controls = FanControls(fan: fan, viewModel: actions, authorized: authorized,
                               profileRunning: profileRunning, pendingMode: feedback[fan.id],
                               failed: feedback.failed.contains(fan.id))
    }

    static func displayTarget(_ fan: FanJSON, drag: Double?) -> Double {
        let range = Double(fan.minSpeed)...Double(max(fan.maxSpeed, fan.minSpeed))
        return (drag ?? Double(fan.targetSpeed)).clamped(to: range)
    }

    var body: some View {
        HStack(spacing: 14) {
            FanGauge(percent: Int((fan.speedRatio * 100).rounded())).equatable()
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: fan.name)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(fan.name)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(fan.currentSpeed, format: .number)
                        .font(.system(size: 23, weight: .medium, design: .rounded))
                        .monospacedDigit()
                    Text("RPM").font(.caption).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
            .frame(minWidth: 94, idealWidth: 115, maxWidth: 145, alignment: .leading)
            .accessibilityElement(children: .combine)
            controls.equatable()
        }
        .frame(minHeight: 56)
        .padding(.vertical, 10)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(fan.name)
    }
}

/// Measured RPM fluctuates even at a constant setpoint. Only actual control
/// inputs should invalidate the picker, slider and preset menu.
struct FanControls: View, Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.fan.id == rhs.fan.id && lhs.fan.isManual == rhs.fan.isManual &&
        lhs.fan.minSpeed == rhs.fan.minSpeed && lhs.fan.maxSpeed == rhs.fan.maxSpeed &&
        (!lhs.fan.isManual || lhs.fan.targetSpeed == rhs.fan.targetSpeed) &&
        lhs.authorized == rhs.authorized && lhs.profileRunning == rhs.profileRunning &&
        lhs.pendingMode == rhs.pendingMode && lhs.failed == rhs.failed && lhs.viewModel === rhs.viewModel
    }

    let fan: FanJSON
    let viewModel: DashboardFanActions
    let authorized: Bool
    let profileRunning: Bool
    let pendingMode: Int?
    let failed: Bool

    // The device is authoritative outside an active drag. In particular the
    // target can change in the same reading that inserts the manual controls.
    @State private var dragTarget: Double?
    @State private var dragging = false

    private func commitTarget() {
        guard let target = dragTarget else { return }
        dragTarget = nil
        guard fan.isManual, authorized, pendingMode == nil else { return }
        viewModel.changeFanSpeed(fanId: fan.id, fraction: fan.fraction(forRPM: Int(target.clamped(to: speedRange).rounded())))
    }

    private func cancelEdit() {
        dragTarget = nil
        dragging = false
    }

    private var sliderVal: Double { FanControlRow.displayTarget(fan, drag: dragTarget) }

    private var speedRange: ClosedRange<Double> {
        Double(fan.minSpeed)...Double(max(fan.maxSpeed, fan.minSpeed))
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 20) {
                mode
                detail.frame(minWidth: 178)
            }
            VStack(alignment: .leading, spacing: 8) {
                mode
                detail
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: fan.isManual) { _ in cancelEdit() }
        .onChange(of: pendingMode) { _ in cancelEdit() }
        .onDisappear { cancelEdit() }
    }

    private var mode: some View {
        Picker("Mode", selection: Binding(
            get: { pendingMode ?? (fan.isManual ? 1 : 0) },
            set: { viewModel.changeFanMode(fanId: fan.id, mode: $0) }
        )) {
            Text("Auto").tag(0)
            Text("Manual").tag(1)
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .fixedSize()
        .disabled(!authorized)
        .help(profileRunning ? L10n.text("Manual changes turn profile control off.") : "")
    }

    @ViewBuilder private var detail: some View {
        VStack(alignment: .leading, spacing: 5) {
            if pendingMode != nil {
                Label("Changing fan mode…", systemImage: "clock")
            } else {
                if failed {
                    Label("Could not confirm fan mode. Try again.", systemImage: "exclamationmark.triangle")
                }
                if fan.isManual {
                    manual
                } else {
                    Text("Managed by macOS")
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var manual: some View {
        VStack(spacing: 2) {
            HStack(spacing: 6) {
                Text("Target Speed")
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 0)
                Menu {
                    presetButton(L10n.text("Min"), 0)
                    presetButton("20%", 0.2)
                    presetButton("50%", 0.5)
                    presetButton("80%", 0.8)
                    presetButton(L10n.text("Max"), 1)
                } label: {
                    Text(verbatim: "\(L10n.format("%ld RPM", Int(sliderVal.rounded()))) · \(Int(speedPercentage.rounded()))%")
                        .monospacedDigit()
                        .fontWeight(.medium)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .foregroundStyle(.primary)
                .accessibilityLabel(Text("Target Speed"))
                .accessibilityValue(Text(verbatim: L10n.format("%ld RPM", Int(sliderVal.rounded()))))
            }
            .font(.callout)
            // Without `step`, which would draw a tick mark for every 50 RPM.
            Slider(
                value: Binding(
                    get: { sliderVal.clamped(to: speedRange) },
                    set: { value in
                        let rounded = value >= speedRange.upperBound ? value : (value / 50).rounded() * 50
                        dragTarget = rounded.clamped(to: speedRange)
                    }
                ),
                in: Double(fan.minSpeed)...Double(max(fan.maxSpeed, fan.minSpeed + 1))
            ) {
                Text("Target Speed")
            } onEditingChanged: { editing in
                dragging = editing
                if !editing { commitTarget() }
            }
            // Keyboard and accessibility writes may omit the drag-end callback.
            .task(id: dragging ? nil : dragTarget) {
                guard let target = dragTarget, !dragging else { return }
                do { try await Task.sleep(nanoseconds: 200_000_000) } catch { return }
                guard !Task.isCancelled, !dragging, dragTarget == target else { return }
                commitTarget()
            }
            .labelsHidden()
            .accessibilityValue(Text(verbatim: L10n.format("%ld RPM", Int(sliderVal.rounded()))))

        }
        .disabled(!authorized || pendingMode != nil)
    }

    private var speedPercentage: Double {
        let range = Double(fan.maxSpeed - fan.minSpeed)
        guard range > 0 else { return 0 }
        // A resting fan may report a target below its adjustable range.
        return ((sliderVal - Double(fan.minSpeed)) / range * 100).clamped(to: 0...100)
    }

    private func presetButton(_ title: String, _ fraction: Double) -> some View {
        Button {
            cancelEdit()
            viewModel.changeFanSpeed(fanId: fan.id, fraction: fraction)
        } label: {
            Text(verbatim: title)
        }
    }
}

#if DEBUG
#Preview("Automatic and manual") {
    FannerPreview(.dual) { model in
        VStack {
            ForEach(model.live.fans) { FanControlRow(fan: $0, viewModel: model) }
        }.padding()
    }.frame(width: 620, height: 300).allowsHitTesting(false)
}

#Preview("Locked") {
    FannerPreview(.locked) { model in
        VStack {
            ForEach(model.live.fans) { FanControlRow(fan: $0, viewModel: model) }
        }.padding()
    }.frame(width: 620, height: 300).allowsHitTesting(false)
}

#Preview("Rule control") {
    FannerPreview(.hot) { model in
        VStack {
            ForEach(model.live.fans) { FanControlRow(fan: $0, viewModel: model) }
        }.padding()
    }.frame(width: 620, height: 300).allowsHitTesting(false)
}

#endif
