import SwiftUI

// MARK: - Fan Rules
struct RulesEngineView: View {
    @ObservedObject var viewModel: FanViewModel
    @ObservedObject var readings: FanViewModel.WindowReadings
    @State private var expandedRules: Set<UUID> = []
    @State private var showsResponse = false
    @State private var dropTargetRuleID: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if !viewModel.isAuthorized {
                    AuthorizationCard(viewModel: viewModel)
                }

                header
                if viewModel.profiles.contains(where: {
                    $0.isEnabled && !$0.isDefault && $0.conditions.isAvailable(on: MacIdentity.current)
                        && ($0.conditions.ssid != nil || $0.conditions.place != nil)
                }) {
                    LocationAccessNotice(monitor: viewModel.contextMonitor)
                }
                if readings.power.isLidClosed == nil && viewModel.profiles.contains(where: {
                    $0.isEnabled && !$0.isDefault && $0.conditions.lid != .any
                }) {
                    Label("Lid conditions cannot match on a Mac without lid data.", systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }
                ProfileList(viewModel: viewModel)
                // Bound to one ID and rebuilt for another: a text field that stores its value
                // late, when it loses the focus, can then never reach a different profile.
                ProfileEditor(monitor: viewModel.contextMonitor, profile: viewModel.binding(forProfile: viewModel.editedProfileID))
                    .id(viewModel.editedProfileID)

                if viewModel.editedProfile.mode == .rules {
                    ForEach(viewModel.rules) { rule in
                        ruleCard(rule)
                    }
                    addButtons
                }

                DisclosureGroup(isExpanded: $showsResponse) {
                    FanResponseSettingsView(viewModel: viewModel)
                        .padding(.top, 12)
                } label: {
                    Label("Fan response", systemImage: "waveform.path.ecg")
                        .font(.headline)
                }
                .card()
            }
            .padding(20)
        }
    }

    private var header: some View {
        Toggle(isOn: $viewModel.isRulesEngineEnabled) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Control fans with profiles")
                    .font(.headline)
                Text("The first enabled profile whose conditions are met controls the fans. This switch is set on each Mac.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .card()
    }

    private func ruleCard(_ rule: TriggerRule) -> some View {
        let index = viewModel.rules.firstIndex { $0.id == rule.id } ?? 0
        return RuleCard(
            rule: viewModel.binding(forRule: rule.id),
            index: index,
            count: viewModel.rules.count,
            isActive: viewModel.isProfileControlRunning
                && viewModel.activeProfileID == viewModel.editedProfileID
                && viewModel.activeRuleID == rule.id,
            isDropTarget: dropTargetRuleID == rule.id,
            currentTemp: readings.value.temperatures[rule.sensor],
            isExpanded: Binding(
                get: { expandedRules.contains(rule.id) },
                set: { expanded in
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
                        if expanded { expandedRules.insert(rule.id) } else { expandedRules.remove(rule.id) }
                    }
                }
            ),
            onMove: { offset in withAnimation(reduceMotion ? nil : .default) { viewModel.moveRule(id: rule.id, by: offset) } },
            onDuplicate: { withAnimation(reduceMotion ? nil : .default) { viewModel.duplicateRule(id: rule.id) } },
            onDelete: {
                withAnimation(reduceMotion ? nil : .default) {
                    expandedRules.remove(rule.id)
                    viewModel.removeRule(id: rule.id)
                }
            }
        )
        .dropDestination(for: String.self) { items, _ in
            dropTargetRuleID = nil
            guard let id = items.first.flatMap(UUID.init(uuidString:)),
                  id != rule.id,
                  viewModel.rules.contains(where: { $0.id == id }) else { return false }
            withAnimation(reduceMotion ? nil : .default) { viewModel.moveRule(id: id, onto: rule.id) }
            return true
        } isTargeted: { targeted in
            if targeted {
                dropTargetRuleID = rule.id
            } else if dropTargetRuleID == rule.id {
                dropTargetRuleID = nil
            }
        }
    }

    private var addButtons: some View {
        GlassGroup {
            HStack(spacing: 8) {
                Button {
                    add(TriggerRule(ruleType: .curve))
                } label: {
                    Label("Add Fan Curve", systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                }
                .glassButton(prominent: true)
                Button {
                    add(TriggerRule(thresholdTemp: 60, targetSpeedPercent: 50))
                } label: {
                    Label("Add Threshold", systemImage: "plus")
                }
                .glassButton()
                Spacer()
            }
        }
    }

    private func add(_ rule: TriggerRule) {
        withAnimation(reduceMotion ? nil : .default) {
            viewModel.addRule(rule)
            expandedRules.insert(rule.id)
        }
    }
}

// MARK: - Rule Card

struct RuleCard: View {
    @Binding var rule: TriggerRule
    let index: Int
    let count: Int
    let isActive: Bool
    var isDropTarget: Bool = false
    let currentTemp: Double?
    @Binding var isExpanded: Bool
    let onMove: (Int) -> Void
    let onDuplicate: () -> Void
    let onDelete: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            summaryRow
            if isExpanded {
                Divider()
                HStack(spacing: 16) {
                    Picker("Sensor", selection: $rule.sensor) {
                        ForEach(TriggerRule.SensorType.allCases, id: \.self) { sensor in
                            Text(sensor.displayName).tag(sensor)
                        }
                    }
                    .fixedSize()
                    Picker("Type", selection: $rule.ruleType) {
                        Text("Fan curve").tag(TriggerRule.RuleType.curve)
                        Text("Threshold").tag(TriggerRule.RuleType.threshold)
                    }
                    .fixedSize()
                    Spacer()
                }
                switch rule.ruleType {
                case .curve: FanCurveEditor(rule: $rule, currentTemp: currentTemp)
                case .threshold: thresholdEditor
                }
            }
        }
        .card(padding: 12, highlight: isDropTarget ? .accentColor : (isActive ? .accentColor.opacity(0.7) : nil))
    }

    private var summaryRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(contrast == .increased ? .secondary : .tertiary)
                .frame(width: 20, height: 28)
                .accessibilityHidden(true)
                .contentShape(Rectangle())
                .draggable(rule.id.uuidString) {
                    Label(summary, systemImage: rule.sensor.icon)
                        .padding(8)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                }
                .help("Drag to reorder")
                .accessibilityHidden(true)

            Toggle("Enable rule", isOn: $rule.isEnabled)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)

            Button {
                isExpanded.toggle()
            } label: {
                HStack(spacing: 12) {
                    RuleSparkline(rule: rule)
                        .frame(width: 64, height: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(verbatim: "\(index + 1).")
                                .foregroundStyle(.secondary)
                            Text(rule.sensor.displayName)
                            if isActive {
                                ActiveBadge()
                            }
                        }
                        .fontWeight(.medium)
                        Text(verbatim: summary)
                            .font(.callout)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .help(summary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(rule.isEnabled ? 1 : 0.55)
            .accessibilityValue(L10n.text(isExpanded ? "Expanded" : "Collapsed"))
            .accessibilityHint(Text("Shows or hides the rule editor"))

            HStack(spacing: 4) {
                Button { onMove(-1) } label: { Image(systemName: "arrow.up") }
                    .disabled(index == 0)
                    .help("Move Up")
                    .accessibilityLabel(Text("Move Up"))
                Button { onMove(1) } label: { Image(systemName: "arrow.down") }
                    .disabled(index >= count - 1)
                    .help("Move Down")
                    .accessibilityLabel(Text("Move Down"))
                Menu {
                    Button("Duplicate", action: onDuplicate)
                    Button("Delete", role: .destructive, action: onDelete)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuIndicator(.hidden)
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Rule actions")
                .accessibilityLabel(Text("Rule actions"))
            }
            .buttonStyle(.borderless)
        }
        // Tells the otherwise identical switches and buttons of the rows apart.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: "\(index + 1). \(rule.sensor.displayName)"))
    }

    private var summary: String {
        switch rule.ruleType {
        case .threshold:
            return "≥ \(Int(rule.thresholdTemp))°C → \(Int(rule.targetSpeedPercent))%"
        case .curve:
            return rule.points.map { "\(Int($0.temp))° \(Int($0.speed))%" }.joined(separator: "  ›  ")
        }
    }

    private var thresholdEditor: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
            sliderRow("If temp ≥", value: $rule.thresholdTemp, range: 30...95, step: 1, unit: "°C")
            sliderRow("Set speed to", value: $rule.targetSpeedPercent, range: 0...100, step: 5, unit: "%")
        }
    }

    private func sliderRow(
        _ title: LocalizedStringKey,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        unit: String
    ) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            SteppedSlider(title: title, value: value, range: range, step: step)
                .accessibilityValue(Text(verbatim: "\(Int(value.wrappedValue))\(unit)"))
            Text(verbatim: "\(Int(value.wrappedValue))\(unit)")
                .fontWeight(.medium)
                .monospacedDigit()
                .frame(minWidth: 48, alignment: .trailing)
        }
        .font(.callout)
    }
}

/// A slider that snaps to `step` without drawing a tick mark for every value.
struct SteppedSlider: View {
    let title: LocalizedStringKey
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double

    var body: some View {
        Slider(value: Binding(
            get: { value.clamped(to: range) },
            set: { newValue in
                let snapped = ((newValue / step).rounded() * step).clamped(to: range)
                if snapped != value { value = snapped }
            }
        ), in: range) {
            Text(title)
        }
        .labelsHidden()
    }
}

// MARK: - Fan Response

struct FanResponseSettingsView: View {
    @ObservedObject var viewModel: FanViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                row("Rise command rate", $viewModel.maximumCommandRiseRatePercentPerSecond, 0.5...10, 0.5, "%/s")
                row("Fall command rate", $viewModel.maximumCommandFallRatePercentPerSecond, 0.5...10, 0.5, "%/s")
                row("Cooling hysteresis", $viewModel.coolingTemperatureHysteresis, 0...5, 0.5, "°C")
                row("Min. target change", $viewModel.minimumCommandChangePercent, 1...5, 1, "%")
                row("Cooling confirmation", $viewModel.coolingConfirmationSeconds, 0...15, 1, "s")
            }
            Text("Temperature rises use the faster rise rate. A lower target must persist for the selected cooling confirmation time before the gentler fall rate begins; 0 s disables this hold. Requests of 90% or more are applied immediately.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(
        _ title: LocalizedStringKey,
        _ value: Binding<Double>,
        _ range: ClosedRange<Double>,
        _ step: Double,
        _ unit: String
    ) -> some View {
        GridRow {
            Text(title)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            SteppedSlider(title: title, value: value, range: range, step: step)
                .accessibilityValue(Text(verbatim: String(format: "%.1f %@", value.wrappedValue, unit)))
            Text(verbatim: String(format: "%.1f %@", value.wrappedValue, unit))
                .fontWeight(.medium)
                .monospacedDigit()
                .frame(minWidth: 64, alignment: .trailing)
        }
        .font(.callout)
    }
}

#if DEBUG
#Preview("Active rules") {
    FannerPreview(.hot) { model in
        RulesEngineView(viewModel: model, readings: model.windowReadings)
    }.frame(width: 820, height: 900).allowsHitTesting(false)
}

#Preview("Response settings") {
    FannerPreview { model in
        FanResponseSettingsView(viewModel: model).padding()
    }.frame(width: 620, height: 550).allowsHitTesting(false)
}

@available(macOS 14.0, *)
#Preview("Expanded curve") {
    @Previewable @State var rule = TriggerRule(ruleType: .curve)
    @Previewable @State var expanded = true
    RuleCard(rule: $rule, index: 0, count: 3, isActive: true, currentTemp: 73,
             isExpanded: $expanded, onMove: { _ in }, onDuplicate: {}, onDelete: {})
        .padding().frame(width: 680)
}

#endif
