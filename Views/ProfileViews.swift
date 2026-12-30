import SwiftUI

// MARK: - Profile List

/// All profiles in order of priority. Selecting one opens it in the editor below.
struct ProfileList: View {
    @ObservedObject var viewModel: FanViewModel
    @State private var isConfirmingDeletion = false
    @State private var profileToDelete: FanProfile?
    @State private var dropTargetID: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Profiles")
                    .font(.headline)
                    .fixedSize()
                Spacer()
                Picker("Active profile", selection: $viewModel.effectivePin) {
                    Text("Automatic").tag(UUID?.none)
                    Divider()
                    ForEach(viewModel.selectableProfiles) { Text($0.displayName).tag(Optional($0.id)) }
                }
                .lineLimit(1)
                .frame(maxWidth: 240)
                .disabled(!viewModel.isRulesEngineEnabled)
                .help(viewModel.isRulesEngineEnabled
                      ? L10n.text("Automatic chooses by conditions. Choose a profile to keep it active.")
                      : L10n.text("Turn on Control fans with profiles to choose a profile."))
                addMenu
            }

            VStack(spacing: 4) {
                ForEach(Array(viewModel.profiles.enumerated()), id: \.element.id) { index, profile in
                    row(profile, index: index)
                }
            }
        }
        .card()
        .confirmationDialog(
            L10n.format("Delete the profile “%@”?", profileToDelete?.displayName ?? ""),
            isPresented: $isConfirmingDeletion,
            presenting: profileToDelete
        ) { profile in
            Button("Delete", role: .destructive) {
                withAnimation(reduceMotion ? nil : .default) { viewModel.removeProfile(id: profile.id) }
            }
        } message: { _ in
            Text("Its rules are deleted as well. This cannot be undone.")
        }
    }

    private var addMenu: some View {
        Menu {
            Button("On battery") {
                add(FanProfile(
                    name: L10n.text("On battery"),
                    conditions: .init(power: .battery),
                    rules: [TriggerRule(ruleType: .curve, points: FanCurve.Preset.quiet.points)]
                ))
            }
            Button("Lid closed") {
                add(FanProfile(
                    name: L10n.text("Lid closed"),
                    conditions: .init(lid: .closed),
                    rules: [TriggerRule(ruleType: .curve, points: FanCurve.Preset.performance.points)]
                ))
            }
            Button("Low Power Mode") {
                add(FanProfile(
                    name: L10n.text("Low Power Mode"),
                    conditions: .init(onlyInLowPowerMode: true),
                    mode: .system
                ))
            }
            Divider()
            Button("Custom") {
                add(FanProfile(name: L10n.text("New profile"), rules: [TriggerRule(ruleType: .curve)]))
            }
        } label: {
            Label("Add Profile", systemImage: "plus")
        }
        .fixedSize()
    }

    private func add(_ profile: FanProfile) {
        withAnimation(reduceMotion ? nil : .default) { viewModel.addProfile(profile) }
    }

    private func row(_ profile: FanProfile, index: Int) -> some View {
        let isEdited = profile.id == viewModel.editedProfileID
        let isActive = viewModel.isProfileControlRunning && profile.id == viewModel.activeProfileID
        let isDropTarget = dropTargetID == profile.id
        return HStack(spacing: 12) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(contrast == .increased ? .secondary : .tertiary)
                .frame(width: 20, height: 28)
                .accessibilityHidden(true)
                .contentShape(Rectangle())
                .draggable(profile.id.uuidString) {
                    Text(verbatim: profile.displayName)
                        .padding(8)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                }
                .help("Drag to reorder")
                .accessibilityHidden(true)
                // The default profile always stays last. Its handle only keeps the space.
                .opacity(profile.isDefault ? 0 : 1)
                .allowsHitTesting(!profile.isDefault)

            Toggle("Enable profile", isOn: Binding(
                get: { profile.isEnabled || profile.isDefault },
                set: { viewModel.setProfile(id: profile.id, enabled: $0) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .disabled(profile.isDefault)

            Button {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { viewModel.editedProfileID = profile.id }
            } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: profile.displayName).fontWeight(.medium)
                        Text(verbatim: profile.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .help(profile.summary)
                    }
                    .lineLimit(1)
                    if profile.id == viewModel.effectivePin {
                        Image(systemName: "pin.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .help("Chosen as the active profile")
                            .accessibilityLabel(Text("Chosen as the active profile"))
                    }
                    if isActive { ActiveBadge() }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(profile.isEnabled || profile.isDefault ? 1 : 0.55)
            .accessibilityAddTraits(isEdited ? .isSelected : [])

            if !profile.isDefault {
                HStack(spacing: 4) {
                    Button { move(profile, -1) } label: { Image(systemName: "arrow.up") }
                        .disabled(index == 0)
                        .help("Move Up")
                        .accessibilityLabel(Text("Move Up"))
                    Button { move(profile, 1) } label: { Image(systemName: "arrow.down") }
                        .disabled(index >= viewModel.profiles.count - 2)
                        .help("Move Down")
                        .accessibilityLabel(Text("Move Down"))
                    Button {
                        profileToDelete = profile
                        isConfirmingDeletion = true
                    } label: {
                        Image(systemName: "trash")
                    }
                        .help("Delete")
                        .accessibilityLabel(Text("Delete"))
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isEdited ? Color.accentColor.opacity(0.14) : .clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isDropTarget ? Color.accentColor : (isEdited && contrast == .increased ? Color.accentColor.opacity(0.6) : .clear),
                    lineWidth: isDropTarget ? 1.5 : 1
                )
        )
        .dropDestination(for: String.self) { items, _ in
            dropTargetID = nil
            guard let id = items.first.flatMap(UUID.init(uuidString:)) else { return false }
            return move(id, onto: index)
        } isTargeted: { targeted in
            if targeted {
                dropTargetID = profile.id
            } else if dropTargetID == profile.id {
                dropTargetID = nil
            }
        }
        // Tells the otherwise identical switches and buttons of the rows apart.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(profile.displayName)
    }

    private func move(_ profile: FanProfile, _ offset: Int) {
        withAnimation(reduceMotion ? nil : .default) { viewModel.moveProfile(id: profile.id, by: offset) }
    }

    /// Places a dragged profile at the position of the row it was dropped on.
    private func move(_ id: UUID, onto index: Int) -> Bool {
        // Rules are dragged as IDs too, and must not be accepted here.
        guard let source = viewModel.profiles.firstIndex(where: { $0.id == id && !$0.isDefault }) else { return false }
        // Dropping on the default profile means the last position above it.
        let target = min(index, viewModel.profiles.count - 2)
        guard target >= 0, target != source else { return false }
        withAnimation(reduceMotion ? nil : .default) {
            var reordered = viewModel.profiles
            reordered.insert(reordered.remove(at: source), at: target)
            viewModel.profiles = reordered
            viewModel.updateActiveProfile()
        }
        return true
    }
}

struct ActiveBadge: View {
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Text("Active")
            .font(.caption)
            .fontWeight(.medium)
            .padding(.horizontal, 7)
            .padding(.vertical, 1)
            // Accent-coloured text of this size would have too little contrast on the tint.
            .background(Color.accentColor.opacity(0.22), in: Capsule())
            .overlay(Capsule().strokeBorder(contrast == .increased ? Color.accentColor.opacity(0.65) : .clear, lineWidth: 1))
            .foregroundStyle(.primary)
            .fixedSize()
    }
}

extension FanProfile {
    /// When the profile applies and what it does. Profiles made from a template are named
    /// after their condition, which is then left out.
    var summary: String {
        let condition = conditionSummary
        let repeatsName = condition.localizedCaseInsensitiveCompare(displayName) == .orderedSame
        return repeatsName ? controlSummary : "\(condition) · \(controlSummary)"
    }

    private var controlSummary: String {
        switch mode {
        case .rules: return L10n.text("Rules and curves")
        case .fixed: return L10n.text("Constant speed") + " \(Int(fixedSpeedPercent))%"
        case .system: return L10n.text("Managed by macOS")
        }
    }

    var conditionSummary: String {
        if isDefault { return L10n.text("When no other profile applies") }
        var parts: [String] = []
        if let device = conditions.device {
            parts.append(device == MacIdentity.current ? L10n.text("This Mac")
                         : MacIdentity.name(of: device) ?? L10n.text("Another Mac"))
        }
        switch conditions.power {
        case .any: break
        case .battery: parts.append(L10n.text("On battery"))
        case .adapter: parts.append(L10n.text("On power adapter"))
        }
        switch conditions.lid {
        case .any: break
        case .open: parts.append(L10n.text("Lid open"))
        case .closed: parts.append(L10n.text("Lid closed"))
        }
        switch conditions.sleep {
        case .any: break
        case .awake: parts.append(L10n.text("Display awake"))
        case .asleep: parts.append(L10n.text("Display asleep"))
        }
        if conditions.onlyInLowPowerMode { parts.append(L10n.text("Low Power Mode")) }
        if let level = conditions.batteryAtMost { parts.append(L10n.format("Battery ≤ %d%%", level)) }
        if let ssid = conditions.ssid { parts.append("Wi-Fi · " + ssid) }
        if let place = conditions.place { parts.append(L10n.text("Location") + " · " + String(place.radius) + " m") }
        return parts.isEmpty ? L10n.text("Always") : parts.joined(separator: " + ")
    }
}

// MARK: - Profile Editor

struct ProfileEditor: View {
    @ObservedObject var monitor: ProfileContextMonitor
    @Binding var profile: FanProfile

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if profile.isDefault {
                Text(verbatim: profile.displayName).font(.headline)
            } else {
                TextField("Profile name", text: $profile.name)
                    .textFieldStyle(.roundedBorder)
                    .font(.headline)
                    .frame(maxWidth: 320)
                conditions
                ContextConditionsEditor(conditions: $profile.conditions, monitor: monitor)
                Divider()
            }

            row("Fan control") {
                Picker("Fan control", selection: $profile.mode) {
                    Text("Rules and curves").tag(FanProfile.Mode.rules)
                    Text("Constant speed").tag(FanProfile.Mode.fixed)
                    Text("Managed by macOS").tag(FanProfile.Mode.system)
                }
            }

            switch profile.mode {
            case .rules:
                row("When several rules match") {
                    Picker("When several rules match", selection: $profile.policy) {
                        Text("Highest speed wins").tag(RulePolicy.highest)
                        Text("First in list wins").tag(RulePolicy.firstMatch)
                    }
                }
                caption(profile.policy == .highest
                    ? "The order of the rules does not change the result."
                    : "Rules are checked from top to bottom. Requests of 90% or more always win, so that a higher rule cannot block protection from overheating.")
                caption("While a rule asks for a speed, the fans run at least at 50% from 80 °C and at full speed from 90 °C.")
            case .fixed:
                HStack(spacing: 12) {
                    Text("Fan speed")
                    SteppedSlider(title: "Fan speed", value: $profile.fixedSpeedPercent, range: 5...100, step: 5)
                        .accessibilityValue(Text(verbatim: "\(Int(profile.fixedSpeedPercent))%"))
                    Text(verbatim: "\(Int(profile.fixedSpeedPercent))%")
                        .fontWeight(.medium)
                        .monospacedDigit()
                        .frame(minWidth: 48, alignment: .trailing)
                }
                caption("For safety, the fans run at least at 50% from 80 °C and at full speed from 90 °C.")
            case .system:
                EmptyView()
            }
        }
        .card()
    }

    @ViewBuilder
    private var conditions: some View {
        Text("Active when all of these apply")
            .font(.callout)
            .foregroundStyle(.secondary)
        row("Mac") {
            Picker("Mac", selection: $profile.conditions.device) {
                Text("Any Mac").tag(String?.none)
                Text(verbatim: L10n.format("This Mac (%@)", MacIdentity.currentName)).tag(Optional(MacIdentity.current))
                ForEach(otherMacs, id: \.id) { mac in
                    Text(verbatim: mac.name).lineLimit(1).truncationMode(.middle).tag(Optional(mac.id))
                }
                if let device = profile.conditions.device, device != MacIdentity.current,
                   !otherMacs.contains(where: { $0.id == device }) {
                    Text("Another Mac").tag(Optional(device))
                }
            }
        }
        if let device = profile.conditions.device, device != MacIdentity.current {
            caption("This profile is used only on that Mac, which shares it through iCloud. This Mac never uses it.")
        }
        row("Power source") {
            Picker("Power source", selection: $profile.conditions.power) {
                Text("Any").tag(FanProfile.PowerSource.any)
                Text("On battery").tag(FanProfile.PowerSource.battery)
                Text("On power adapter").tag(FanProfile.PowerSource.adapter)
            }
        }
        row("Lid") {
            Picker("Lid", selection: $profile.conditions.lid) {
                Text("Any").tag(FanProfile.Lid.any)
                Text("Lid open").tag(FanProfile.Lid.open)
                Text("Lid closed").tag(FanProfile.Lid.closed)
            }
        }
        row("Display sleep") {
            Picker("Display sleep", selection: $profile.conditions.sleep) {
                Text("Any").tag(FanProfile.Sleep.any)
                Text("Display awake").tag(FanProfile.Sleep.awake)
                Text("Display asleep").tag(FanProfile.Sleep.asleep)
            }
        }
        row("Battery level") {
            Picker("Battery level", selection: $profile.conditions.batteryAtMost) {
                Text("Any").tag(Int?.none)
                ForEach([80, 50, 40, 30, 20, 10], id: \.self) { Text(verbatim: "≤ \($0)%").tag(Optional($0)) }
            }
        }
        row("Only in Low Power Mode") {
            Toggle("Only in Low Power Mode", isOn: $profile.conditions.onlyInLowPowerMode)
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }

    /// Other Macs that sync, by name.
    private var otherMacs: [(id: String, name: String)] {
        MacIdentity.knownMacs().filter { $0.key != MacIdentity.current }
            .map { (id: $0.key, name: $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func row<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        HStack {
            Text(title)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            // Long names, such as of a Mac, are shortened instead of pushing the title away.
            content().labelsHidden().fixedSize(horizontal: false, vertical: true).frame(maxWidth: 260, alignment: .trailing)
        }
    }

    private func caption(_ text: String) -> some View {
        Text(L10n.text(text))
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

#if DEBUG
#Preview("Profiles") {
    FannerPreview(.hot) { model in
        ProfileList(viewModel: model).padding()
    }.frame(width: 640, height: 340)
}

#Preview("Edit profile") {
    FannerPreview { model in
        ProfileEditor(monitor: model.contextMonitor, profile: model.binding(forProfile: model.editedProfileID)).padding()
    }.frame(width: 650, height: 600).allowsHitTesting(false)
}

#endif
