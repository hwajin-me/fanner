import Foundation
import CoreFoundation

/// Share preferences, never permission grants, live observations or history.
struct SettingsSnapshot: Equatable {
    // Older readers must not silently drop network/place constraints.
    // Version 3 adds the display sleep condition and version 4 profiles for one Mac, which
    // older readers would drop: the profile would then apply on every Mac.
    static let version = 4
    private var documentVersion = version
    /// Keys that a document of an older version cannot have, by the version that added them.
    private static let keysAddedInVersion: [Int: Set<String>] = [2: addedKeys, 3: ["autoFansDuringSleep"]]
    private static let addedKeys: Set<String> = [
        "pinnedProfile", "temperatureHistoryDisplayWindow", "isRulesEngineEnabled",
        "linkedFans", "runInAccessoryMode", "checksForUpdates", "startAtLogin",
        "showCPUHistory", "showGPUHistory", "showBatteryHistory", "showFanTargetHistory"
    ]
    static let jsonKeys: Set<String> = ["fanProfiles"]
    /// The ranges that the settings page offers. Values outside of them could keep the fans
    /// from following the temperature.
    static let numberRanges: [String: ClosedRange<Double>] = [
        "maximumCommandRiseRatePercentPerSecond": 0.5...10, "maximumCommandFallRatePercentPerSecond": 0.5...10,
        "coolingTemperatureHysteresis": 0...5, "minimumCommandChangePercent": 1...5, "coolingConfirmationSeconds": 0...15
    ]
    static let textKeys: Set<String> = [
        "pinnedProfile", "temperatureHistoryDisplayWindow",
        "menuBarIcon", "fanStyle", "menuBarColor", "menuBarCustomColor", "menuBarSpeedFormat", "menuBarFanSource"
    ]
    static let flagKeys: Set<String> = [
        "isRulesEngineEnabled", "linkedFans", "runInAccessoryMode", "checksForUpdates", "startAtLogin",
        "showCPUHistory", "showGPUHistory", "showBatteryHistory", "showFanTargetHistory",
        "menuBarAnimates", "menuBarAnimatesOnBattery", "menuBarShowsFanSpeed",
        "menuBarShowsCPUTemp", "menuBarShowsGPUTemp", "menuBarShowsBatteryTemp", "autoFansDuringSleep"
    ]
    static let keys = jsonKeys.union(numberRanges.keys).union(textKeys).union(flagKeys)
    /// Set on each Mac. Still written, since versions before 2.6.1 apply them and would
    /// otherwise turn profile control off; this version ignores them when it compares or
    /// applies settings.
    static let perMacKeys: Set<String> = ["isRulesEngineEnabled"]

    enum Failure: Error { case unreadable, newerVersion }

    /// Property list values. `fanProfiles` is kept as a JSON value, since the encoded data of
    /// equal profiles can differ.
    private(set) var settings: [String: Any]

    static func == (left: Self, right: Self) -> Bool {
        NSDictionary(dictionary: left.shared).isEqual(to: right.shared)
    }

    private var shared: [String: Any] { settings.filter { !Self.perMacKeys.contains($0.key) } }

    /// Capture the preferences together on the main thread. Keep profile JSON as
    /// bytes until the sync queue needs it, and check for edits before applying.
    struct Input: Equatable {
        fileprivate let values: [String: Any]

        init(defaults: UserDefaults) {
            var result: [String: Any] = [:]
            for key in SettingsSnapshot.keys { result[key] = defaults.object(forKey: key) }
            values = result
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            NSDictionary(dictionary: lhs.values).isEqual(to: rhs.values)
        }
    }

    init(defaults: UserDefaults) { self.init(input: Input(defaults: defaults)) }

    init(input: Input) {
        settings = [:]
        for (key, value) in input.values {
            if Self.jsonKeys.contains(key) {
                settings[key] = (value as? Data).flatMap { try? JSONSerialization.jsonObject(with: $0) }
            } else if let range = Self.numberRanges[key] {
                settings[key] = (value as? Double).map { Self.clamp($0, to: range) }
            } else if Self.flagKeys.contains(key) {
                // Only values that the document can hold: a damaged preference of another
                // type would make encoding raise an exception.
                if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
                    settings[key] = number.boolValue
                }
            } else if let text = value as? String {
                settings[key] = text
            }
        }
    }

    /// Only the common ancestor is cached. The file itself is always read again.
    struct BaseCache {
        private var data: Data?
        private var snapshot: SettingsSnapshot?

        mutating func load(_ bytes: Data?) -> SettingsSnapshot? {
            if bytes != data {
                data = bytes
                snapshot = bytes.flatMap { try? SettingsSnapshot.decode($0).snapshot }
            }
            return snapshot
        }
    }

    /// Reads a shared document. It may come from another version or have been edited, so
    /// values that do not fit are refused before they can reach the fan rules.
    static func decode(_ data: Data) throws -> (snapshot: Self, modified: Date) {
        guard let document = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let versionNumber = document["version"] as? NSNumber,
              CFGetTypeID(versionNumber) != CFBooleanGetTypeID(),
              let version = document["version"] as? Int, version >= 1,
              let modifiedNumber = document["modified"] as? NSNumber,
              CFGetTypeID(modifiedNumber) != CFBooleanGetTypeID(),
              let modified = document["modified"] as? Double, modified.isFinite,
              let values = document["settings"] as? [String: Any] else { throw Failure.unreadable }
        guard version <= Self.version else { throw Failure.newerVersion }
        var snapshot = Self(settings: [:])
        snapshot.documentVersion = version
        for (key, value) in values where keys.contains(key) {
            if let range = numberRanges[key] {
                guard let raw = value as? NSNumber, CFGetTypeID(raw) != CFBooleanGetTypeID(),
                      let number = value as? Double, number.isFinite else { throw Failure.unreadable }
                snapshot.settings[key] = clamp(number, to: range)
                continue
            }
            let isValid: Bool
            switch key {
            case _ where jsonKeys.contains(key): isValid = containsDefaultProfile(value)
            case _ where flagKeys.contains(key):
                isValid = (value as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } ?? false
            case "pinnedProfile": isValid = (value as? String).flatMap(UUID.init(uuidString:)) != nil
            default: isValid = value is String
            }
            guard isValid else { throw Failure.unreadable }
            snapshot.settings[key] = value
        }
        // Every Mac saves its profiles before it uploads. Without them the file is damaged,
        // and applying it would replace the profiles here and release the fans.
        guard snapshot.settings["fanProfiles"] != nil else { throw Failure.unreadable }
        return (snapshot, Date(timeIntervalSince1970: modified))
    }

    private init(settings: [String: Any]) { self.settings = settings }

    static func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : range.lowerBound
    }

    /// Every stored list has the default profile. Without it the list is damaged, and loading
    /// it would replace the profiles of this Mac with the standard ones.
    private static func containsDefaultProfile(_ value: Any) -> Bool {
        guard value is [Any], let data = try? JSONSerialization.data(withJSONObject: value),
              let profiles = try? JSONDecoder().decode([Lossy<FanProfile>].self, from: data) else { return false }
        return profiles.contains { $0.value?.isDefault == true }
    }

    /// The oldest version that understands these settings, so that Macs with an older
    /// version keep syncing until a profile for one Mac exists.
    var requiredVersion: Int {
        let profiles = settings["fanProfiles"] as? [[String: Any]] ?? []
        let forOneMac = profiles.contains { ($0["conditions"] as? [String: Any])?["device"] != nil }
        return forOneMac ? Self.version : 3
    }

    func encode(modified: Date) throws -> Data {
        let document: [String: Any] = [
            "version": requiredVersion, "modified": modified.timeIntervalSince1970, "settings": settings
        ]
        // JSONSerialization raises an exception, which Swift cannot catch, for other values.
        guard JSONSerialization.isValidJSONObject(document) else { throw Failure.unreadable }
        return try JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys])
    }

    func apply(to defaults: UserDefaults) {
        for key in Self.keys.subtracting(Self.perMacKeys) {
            if Self.keysAddedInVersion.contains(where: { $0.key > documentVersion && $0.value.contains(key) }) { continue }
            switch settings[key] {
            case nil: defaults.removeObject(forKey: key)
            case let value? where Self.jsonKeys.contains(key):
                if let data = try? JSONSerialization.data(withJSONObject: value) { defaults.set(data, forKey: key) }
            case let value?: defaults.set(value, forKey: key)
            }
        }
    }

    enum Action: Equatable { case nothing, upload, apply }

    /// Compares both sides with the state after the last synchronization. If both changed,
    /// the later change wins.
    static func action(
        local: Self, localChange: Date?, remote: Self?, remoteChange: Date?, base: Self?
    ) -> Action {
        guard let remote else { return .upload }
        if local == remote { return .nothing }
        if local == base { return .apply }
        if remote == base { return .upload }
        return (localChange ?? .distantPast) > (remoteChange ?? .distantPast) ? .upload : .apply
    }
}

/// Call inside a single coordinated accessor. A missing file is distinct from a
/// placeholder, an unreadable document, or one a different writer just replaced.
enum SettingsFile {
    static let limit = 1_000_000
    enum Failure: Error { case tooLarge, unreadable, placeholder, changed, cancelled }

    static func read(at url: URL) throws -> Data? {
        do {
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
            else { throw Failure.unreadable }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var data = Data()
            while let chunk = try handle.read(upToCount: limit + 1 - data.count), !chunk.isEmpty {
                data.append(chunk)
                guard data.count <= limit else { throw Failure.tooLarge }
            }
            return data
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            let placeholder = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).icloud")
            guard !FileManager.default.fileExists(atPath: placeholder.path) else { throw Failure.placeholder }
            return nil
        }
    }

    static func replace(at url: URL, expected: Data?, with data: Data, cancellation: Progress) throws {
        guard data.count <= limit else { throw Failure.tooLarge }
        guard try read(at: url) == expected else { throw Failure.changed }
        guard !cancellation.isCancelled else { throw Failure.cancelled }
        try data.write(to: url, options: .atomic)
    }
}
