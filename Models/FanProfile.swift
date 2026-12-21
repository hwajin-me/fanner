import Foundation
import CoreLocation

struct ProfileContext: Equatable {
    var ssid: String?
    var location: CLLocation?
    /// The identifier of this Mac, which profiles for one Mac compare with.
    var device: String?

    struct Place: Codable, Equatable {
        let latitude: Double
        let longitude: Double
        var radius: Int

        func contains(_ fix: CLLocation?) -> Bool {
            let center = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
            guard CLLocationCoordinate2DIsValid(center), (100...5000).contains(radius),
                  let fix, CLLocationCoordinate2DIsValid(fix.coordinate),
                  (0...Double(radius)).contains(fix.horizontalAccuracy) else { return false }
            return fix.distance(from: CLLocation(latitude: latitude, longitude: longitude)) <= Double(radius)
        }
    }
}

// MARK: - Fan Profiles

/// A named fan configuration that takes effect while its conditions are met.
struct FanProfile: Identifiable, Codable, Equatable {
    enum Mode: String, Codable, CaseIterable {
        /// Follow the rules of this profile.
        case rules
        /// Keep one constant speed.
        case fixed
        /// Leave the fans to macOS.
        case system
    }

    enum PowerSource: String, Codable, CaseIterable {
        case any, battery, adapter
    }

    enum Lid: String, Codable, CaseIterable {
        case any, open, closed
    }

    /// Whether the displays sleep. While the whole Mac sleeps no profile runs; see
    /// `FanViewModel.autoFansDuringSleepKey`.
    enum Sleep: String, Codable, CaseIterable {
        case any, awake, asleep
    }

    struct Conditions: Codable, Equatable {
        var power = PowerSource.any
        var lid = Lid.any
        var onlyInLowPowerMode = false
        var sleep = Sleep.any
        /// Matches while the charge is at or below this percentage.
        var batteryAtMost: Int?

        var ssid: String?
        var place: ProfileContext.Place?
        /// The only Mac that uses the profile, or nil for every Mac that syncs it.
        var device: String?

        /// 16 lowercase hexadecimal digits, as `MacIdentity` makes them.
        static func validDevice(_ id: String) -> Bool {
            id.utf8.count == 16 && id.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }

        /// Whether the Mac with this identifier may use the profile at all, whatever the
        /// other conditions say.
        func isAvailable(on current: String?) -> Bool {
            guard let device else { return true }
            return Self.validDevice(device) && device == current
        }

        static func validSSID(_ name: String) -> Bool {
            (1...32).contains(name.utf8.count) && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        func matches(_ state: PowerConditions, context: ProfileContext = .init()) -> Bool {
            guard isAvailable(on: context.device) else { return false }
            if let ssid {
                guard Self.validSSID(ssid), let current = context.ssid,
                      ssid.utf8.elementsEqual(current.utf8) else { return false }
            }
            if let place, !place.contains(context.location) { return false }
            switch power {
            case .any: break
            case .battery: guard state.isOnBattery else { return false }
            case .adapter: guard !state.isOnBattery else { return false }
            }
            switch lid {
            case .any: break
            case .open: guard state.isLidClosed == false else { return false }
            case .closed: guard state.isLidClosed == true else { return false }
            }
            if onlyInLowPowerMode, !state.isLowPowerMode { return false }
            switch sleep {
            case .any: break
            case .awake: guard !state.isAsleep else { return false }
            case .asleep: guard state.isAsleep else { return false }
            }
            if let batteryAtMost {
                guard let level = state.batteryLevel, level <= batteryAtMost else { return false }
            }
            return true
        }
    }

    /// The profile that applies when no other one does. It cannot be removed.
    static let defaultID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!

    var id = UUID()
    var name: String
    var isEnabled = true
    var conditions = Conditions()
    var mode = Mode.rules
    var fixedSpeedPercent = 50.0
    var policy = RulePolicy.highest
    var rules: [TriggerRule] = []

    var isDefault: Bool { id == Self.defaultID }

    init(
        id: UUID = UUID(),
        name: String,
        conditions: Conditions = Conditions(),
        mode: Mode = .rules,
        policy: RulePolicy = .highest,
        rules: [TriggerRule] = []
    ) {
        self.id = id
        self.name = name
        self.conditions = conditions
        self.mode = mode
        self.policy = policy
        self.rules = rules
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, isEnabled, conditions, mode, fixedSpeedPercent, policy, rules
    }

    /// Reads whatever is usable, so that one damaged value does not discard a profile.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        isEnabled = (try? container.decode(Bool.self, forKey: .isEnabled)) ?? true
        // Conditions that cannot be read must not turn into "always active".
        if let conditions = try? container.decode(Conditions.self, forKey: .conditions) {
            self.conditions = conditions
        } else {
            isEnabled = false
        }
        mode = (try? container.decode(Mode.self, forKey: .mode)) ?? .rules
        fixedSpeedPercent = (try? container.decode(Double.self, forKey: .fixedSpeedPercent)) ?? 50
        fixedSpeedPercent = fixedSpeedPercent.isFinite ? min(max(fixedSpeedPercent, 5), 100) : 50
        policy = (try? container.decode(RulePolicy.self, forKey: .policy)) ?? .highest
        rules = (try? container.decode([Lossy<TriggerRule>].self, forKey: .rules))?.compactMap(\.value) ?? []
    }
}

extension FanProfile.Conditions {
    private enum CodingKeys: String, CodingKey {
        case power, lid, onlyInLowPowerMode, sleep, batteryAtMost, ssid, place, device
    }

    /// Profiles saved before a condition existed lack its key. A newer value that cannot be
    /// read throws, so that the profile is disabled instead of matching more often.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        power = try container.decode(FanProfile.PowerSource.self, forKey: .power)
        lid = try container.decode(FanProfile.Lid.self, forKey: .lid)
        onlyInLowPowerMode = try container.decode(Bool.self, forKey: .onlyInLowPowerMode)
        sleep = try container.decodeIfPresent(FanProfile.Sleep.self, forKey: .sleep) ?? .any
        batteryAtMost = try container.decodeIfPresent(Int.self, forKey: .batteryAtMost)
        ssid = try container.decodeIfPresent(String.self, forKey: .ssid)
        place = try container.decodeIfPresent(ProfileContext.Place.self, forKey: .place)
        device = try container.decodeIfPresent(String.self, forKey: .device)
        if let device, !Self.validDevice(device) {
            throw DecodingError.dataCorruptedError(forKey: .device, in: container, debugDescription: "Not a Mac identifier")
        }
    }
}

/// Keeps the readable elements of an array when one of them cannot be decoded.
struct Lossy<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}

enum ProfileSelector {
    /// The pinned profile if there is one, otherwise the first enabled profile from the
    /// top whose conditions are met, otherwise the default profile.
    static func select(from profiles: [FanProfile], pinned: UUID?, state: PowerConditions, context: ProfileContext = .init()) -> FanProfile? {
        // A profile of another Mac stays inactive here, even when it was pinned there.
        if let pinned, let profile = profiles.first(where: {
            $0.id == pinned && $0.isEnabled && $0.conditions.isAvailable(on: context.device)
        }) {
            return profile
        }
        return profiles.first { !$0.isDefault && $0.isEnabled && $0.conditions.matches(state, context: context) }
            ?? profiles.first(where: \.isDefault)
    }
}

extension RuleEvaluator {
    /// A constant speed would otherwise keep macOS from reacting to overheating.
    static let fixedSpeedProtectionTemperature = 95.0

    /// The lowest speed that any profile may request while Fanner controls the fans: none
    /// below 80 °C, 50% at 80 °C rising to full speed at 90 °C. Keeps a quiet profile, one
    /// synced from another Mac or one chosen by a Wi-Fi name, from holding the fans low
    /// while the chip heats up.
    static func minimumPercent(hottest: Double?) -> Double {
        guard let hottest, hottest.isFinite, hottest >= 80 else { return 0 }
        return min(50 + (hottest - 80) * 5, 100)
    }

    static func decide(
        profile: FanProfile,
        temperatures: [TriggerRule.SensorType: Double]
    ) -> (percent: Double, ruleID: UUID?)? {
        switch profile.mode {
        case .system:
            return nil
        case .fixed:
            guard let hottest = temperatures.hottest else { return nil }
            let percent = hottest >= fixedSpeedProtectionTemperature ? 100 : profile.fixedSpeedPercent
            return (max(percent, minimumPercent(hottest: hottest)), nil)
        case .rules:
            // No matching rule leaves the fans to macOS, which manages heat itself.
            return decide(rules: profile.rules, temperatures: temperatures, policy: profile.policy).map {
                let hottest = temperatures.hottest
                let percent = (hottest ?? 0) >= fixedSpeedProtectionTemperature ? 100 : $0.percent
                return (max(percent, minimumPercent(hottest: hottest)), $0.ruleID)
            }
        }
    }
}

extension Dictionary where Key == TriggerRule.SensorType, Value == Double {
    /// Battery temperatures are not die temperatures and must not trigger die protection.
    var hottest: Double? { [self[.cpu], self[.gpu]].compactMap { $0 }.filter(\.isFinite).max() }
}
