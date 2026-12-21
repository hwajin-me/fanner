import SwiftUI

extension FanViewModel {
    // SwiftUI may retain a row binding during its removal animation. Resolve the
    // identity each time, so that row cannot start editing its former neighbor.
    func binding(forProfile id: UUID) -> Binding<FanProfile> {
        var lastKnown = profiles.first { $0.id == id } ?? FanProfile(id: id, name: "")
        return Binding(get: { [weak self] in
            if let value = self?.profiles.first(where: { $0.id == id }) { lastKnown = value }
            return lastKnown
        }, set: { [weak self] value in
            guard let self, let index = self.profiles.firstIndex(where: { $0.id == id }) else { return }
            self.profiles[index] = value
            lastKnown = value
            if !value.isEnabled && self.pinnedProfileID == id { self.pinnedProfileID = nil }
            self.updateActiveProfile()
        })
    }

    func binding(forRule id: UUID) -> Binding<TriggerRule> {
        var lastKnown = profiles.flatMap(\.rules).first { $0.id == id } ?? TriggerRule(id: id)
        return Binding(get: { [weak self] in
            if let value = self?.profiles.flatMap(\.rules).first(where: { $0.id == id }) { lastKnown = value }
            return lastKnown
        }, set: { [weak self] value in
            guard let self, let owner = self.profiles.firstIndex(where: { $0.rules.contains { $0.id == id } }),
                  let index = self.profiles[owner].rules.firstIndex(where: { $0.id == id }) else { return }
            self.profiles[owner].rules[index] = value
            lastKnown = value
        })
    }

    // MARK: - Profiles

    var activeProfile: FanProfile? { profiles.first { $0.id == activeProfileID } }
    /// The pin as this Mac sees it. A pin is shared through iCloud; one for a profile of
    /// another Mac means automatic here.
    var effectivePin: UUID? {
        get {
            pinnedProfileID.flatMap { id in
                profiles.contains { $0.id == id && $0.isEnabled && $0.conditions.isAvailable(on: MacIdentity.current) } ? id : nil
            }
        }
        set { pinnedProfileID = newValue }
    }

    /// The profiles that can be pinned here: profiles of other Macs never apply on this one.
    var selectableProfiles: [FanProfile] {
        profiles.filter { $0.isEnabled && $0.conditions.isAvailable(on: MacIdentity.current) }
    }

    var editedProfile: FanProfile {
        get {
            profiles.first { $0.id == editedProfileID }
                ?? profiles.last
                ?? FanProfile(id: FanProfile.defaultID, name: "")
        }
        set {
            guard let index = profiles.firstIndex(where: { $0.id == newValue.id }) else { return }
            profiles[index] = newValue
            updateActiveProfile()
        }
    }

    /// Rules of the edited profile.
    var rules: [TriggerRule] {
        get { editedProfile.rules }
        set { editedProfile.rules = newValue }
    }

    func addProfile(_ profile: FanProfile) {
        profiles.insert(profile, at: max(profiles.count - 1, 0))
        editedProfileID = profile.id
        updateActiveProfile()
    }

    func removeProfile(id: UUID) {
        guard id != FanProfile.defaultID else { return }
        profiles.removeAll { $0.id == id }
        if editedProfileID == id { editedProfileID = FanProfile.defaultID }
        if pinnedProfileID == id { pinnedProfileID = nil }
        updateActiveProfile()
    }

    func moveProfile(id: UUID, by offset: Int) {
        // The default profile stays at the end, below everything with a condition.
        guard let index = profiles.firstIndex(where: { $0.id == id }),
              profiles.dropLast().indices.contains(index),
              profiles.dropLast().indices.contains(index + offset) else { return }
        profiles.swapAt(index, index + offset)
        updateActiveProfile()
    }

    func setProfile(id: UUID, enabled: Bool) {
        guard let index = profiles.firstIndex(where: { $0.id == id }) else { return }
        profiles[index].isEnabled = enabled
        if !enabled && pinnedProfileID == id { pinnedProfileID = nil }
        updateActiveProfile()
    }

    func updateActiveProfile() {
        let id = ProfileSelector.select(from: profiles, pinned: pinnedProfileID, state: powerConditions,
                                        context: contextMonitor.current)?.id
        guard id != activeProfileID else { return }
        activeProfileID = id
        // A cooling request of the previous profile must not be confirmed for this one.
        response.profileDidChange()
        // Nor may a sensor of the previous profile decide that control is lost.
        drivingSensor = nil
    }

    func saveProfiles() {
        let defaults = UserDefaults.standard
        do {
            defaults.set(try JSONEncoder().encode(profiles), forKey: "fanProfiles")
        } catch {
            Self.controlLog.error("Profiles could not be saved: \(error.localizedDescription, privacy: .public)")
        }
        // Version 2.0 reads its rules from here.
        if let fallback = profiles.last, let encoded = try? JSONEncoder().encode(fallback.rules) {
            defaults.set(encoded, forKey: "triggerRules")
        }
    }

    func loadProfiles() {
        isLoadingProfiles = true
        defer { isLoadingProfiles = false }
        let defaults = UserDefaults.standard
        let enabled = defaults.bool(forKey: "isRulesEngineEnabled")
        if isRulesEngineEnabled != enabled { isRulesEngineEnabled = enabled }

        var loaded = defaults.data(forKey: "fanProfiles")
            .flatMap { try? JSONDecoder().decode([Lossy<FanProfile>].self, from: $0) }?
            .compactMap(\.value) ?? []

        var fallback: FanProfile
        if let index = loaded.firstIndex(where: \.isDefault) {
            fallback = loaded.remove(at: index)
        } else {
            // First launch, or an update from a version with a single list of rules.
            let rules = defaults.data(forKey: "triggerRules")
                .flatMap { try? JSONDecoder().decode([Lossy<TriggerRule>].self, from: $0) }?
                .compactMap(\.value)
            fallback = FanProfile(
                id: FanProfile.defaultID,
                name: L10n.text("Default"),
                rules: rules ?? [
                    TriggerRule(isEnabled: false, sensor: .cpu, thresholdTemp: 75.0, targetSpeedPercent: 80.0),
                    TriggerRule(isEnabled: false, sensor: .battery, thresholdTemp: 40.0, targetSpeedPercent: 60.0)
                ]
            )
        }
        if defaults.object(forKey: "fanProfiles") == nil,
           let legacy = defaults.string(forKey: "rulePolicy"), let policy = RulePolicy(rawValue: legacy) {
            fallback.policy = policy
        }
        profiles = loaded + [fallback]
        pinnedProfileID = defaults.string(forKey: "pinnedProfile").flatMap(UUID.init(uuidString:))
        // Another Mac can have removed the profile that is being edited here.
        if !profiles.contains(where: { $0.id == editedProfileID }) { editedProfileID = FanProfile.defaultID }
        if let pinned = pinnedProfileID, !profiles.contains(where: { $0.id == pinned && $0.isEnabled }) {
            pinnedProfileID = nil
        }
        updateActiveProfile()
    }

    func loadResponseSettings() {
        isLoadingProfiles = true
        defer { isLoadingProfiles = false }
        let defaults = UserDefaults.standard
        func load(_ key: String, default fallback: Double) -> Double {
            guard defaults.object(forKey: key) != nil else { return fallback }
            let value = defaults.double(forKey: key)
            return SettingsSnapshot.numberRanges[key].map { SettingsSnapshot.clamp(value, to: $0) } ?? value
        }
        maximumCommandRiseRatePercentPerSecond = load("maximumCommandRiseRatePercentPerSecond", default: 6)
        maximumCommandFallRatePercentPerSecond = load("maximumCommandFallRatePercentPerSecond", default: 3)
        coolingTemperatureHysteresis = load("coolingTemperatureHysteresis", default: 5)
        minimumCommandChangePercent = load("minimumCommandChangePercent", default: 4)
        coolingConfirmationSeconds = load("coolingConfirmationSeconds", default: 8)
    }

    // MARK: - Editing Rules

    func addRule(_ rule: TriggerRule) {
        rules.append(rule)
    }

    func duplicateRule(id: UUID) {
        guard let index = rules.firstIndex(where: { $0.id == id }) else { return }
        var copy = rules[index]
        copy.id = UUID()
        rules.insert(copy, at: index + 1)
    }

    func removeRule(id: UUID) {
        rules.removeAll { $0.id == id }
    }

    func moveRule(id: UUID, by offset: Int) {
        guard let index = rules.firstIndex(where: { $0.id == id }),
              rules.indices.contains(index + offset) else { return }
        rules.swapAt(index, index + offset)
    }

    /// Places a dragged rule at the position of the rule it was dropped on.
    func moveRule(id: UUID, onto targetID: UUID) {
        guard id != targetID,
              let source = rules.firstIndex(where: { $0.id == id }),
              let target = rules.firstIndex(where: { $0.id == targetID }) else { return }
        var reordered = rules
        reordered.insert(reordered.remove(at: source), at: target)
        rules = reordered
    }

}
