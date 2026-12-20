import Foundation

// Shared by the app, which reads sensors directly, and by the privileged helper, whose
// `get` command prints the same data as JSON.

struct FanJSON: Codable, Identifiable, Equatable {
    let id: Int
    let name: String
    let currentSpeed: Int
    let minSpeed: Int
    let maxSpeed: Int
    let targetSpeed: Int
    let mode: Int

    var isManual: Bool { mode == 1 }

    /// Current speed within the adjustable range, matching the percentages of rules.
    var speedPercent: Double {
        let range = Double(maxSpeed - minSpeed)
        guard range > 0 else { return 0 }
        return min(max(Double(currentSpeed - minSpeed) / range * 100, 0), 100)
    }

    /// Current speed relative to the fastest possible speed, from 0 to 1.
    var speedRatio: Double {
        min(max(Double(currentSpeed) / Double(max(maxSpeed, 1)), 0), 1)
    }
}

struct SystemStatusJSON: Codable {
    let fans: [FanJSON]
    let cpuTemp: Double?
    let gpuTemp: Double?
    let batteryTemp: Double?
    var reportedFanCount: Int? = nil
}

/// Decides for the helper's watchdog when manual fans go back to macOS. The watchdog
/// runs as root while any fan is manual, also after Fanner quits or when another program
/// runs the helper, so that a low manual speed cannot hold while the Mac overheats.
/// Fanner itself asks for full speed from 95 °C, so the watchdog stays out of its way.
struct HelperWatchdog {
    static let releaseTemperature = 97.0
    static let requiredHotReadings = 3
    static let interval: TimeInterval = 2
    /// Readings can fail for a while, for example after wake. The watchdog keeps trying,
    /// less often, since a fan may still be manual.
    static let maximumInterval: TimeInterval = 30

    enum Action: Equatable { case keepWatching, release, stop }

    private(set) var hotReadings = 0
    private(set) var failedReadings = 0

    /// Doubles after every five failed readings in a row, up to `maximumInterval`.
    var interval: TimeInterval {
        min(Self.interval * pow(2, Double(min(failedReadings / 5, 8))), Self.maximumInterval)
    }

    mutating func evaluate(_ status: SystemStatusJSON?) -> Action {
        guard let status, !status.fans.isEmpty else {
            hotReadings = 0
            failedReadings += 1
            return .keepWatching
        }
        failedReadings = 0
        let manual = status.fans.filter(\.isManual)
        guard !manual.isEmpty else { return .stop }
        let hottest = [status.cpuTemp, status.gpuTemp].compactMap { $0 }.filter(\.isFinite).max()
        guard let hottest, hottest >= Self.releaseTemperature,
              manual.contains(where: { $0.targetSpeed < $0.maxSpeed }) else {
            hotReadings = 0
            return .keepWatching
        }
        hotReadings += 1
        guard hotReadings >= Self.requiredHotReadings else { return .keepWatching }
        hotReadings = 0
        return .release
    }
}

enum SystemStatusReader {
    // Typical temperature sensors, with a comprehensive Intel / Apple Silicon fallback list.
    private static let cpuKeys = [
        "TC0P", "TC0D", "TC0F", "TC1C", "TCAD", "TCBD",
        "Tp09", "Tp0T", "Tp01", "Tp05", "Tp0D", "Tp0C", "Tp0g", "Tp0h", "Te0S"
    ]
    private static let gpuKeys = [
        "TG0D", "TG0H", "TG0P",
        "Tg05", "Tg0j", "Tg0g", "Tg01", "Tg0c"
    ]
    private static let batteryKeys = [
        "TB0T", "TB1T", "TB2T", "Tw0P", "Ts0P", "Th0H"
    ]

    static func rpm(_ value: Double?) -> Int? {
        guard let value, value.isFinite, (0...100000).contains(value) else { return nil }
        return Int(value)
    }

    /// Older Intel Macs report forced fans through a shared bit mask.
    static func fanMode(index: Int, mode: Double?, forcedMask: Double?) -> Int {
        if let forcedMask, forcedMask.isFinite, (0...65535).contains(forcedMask),
           (0..<16).contains(index), Int(forcedMask) & (1 << index) != 0 { return 1 }
        guard let mode, mode.isFinite, (0...255).contains(mode) else { return 0 }
        return Int(mode)
    }

    static func count(_ raw: Double?) -> Int? {
        guard let raw, raw.isFinite, (0...10).contains(raw), raw.rounded() == raw else { return nil }
        return Int(raw)
    }

    /// Missing FNum must not suppress otherwise readable temperature sensors.
    static func read(from smc: SMC, allowSensorOnly: Bool = false) -> SystemStatusJSON? {
        let reported = count(smc.getValue("FNum"))
        guard reported != nil || allowSensorOnly else { return nil }
        let fanCount = reported ?? 0
        let mask = fanCount > 0 ? smc.getValue("FS! ") : nil
        let fans = (0..<fanCount).compactMap { index -> FanJSON? in
            guard let minimum = rpm(smc.getValue("F\(index)Mn")),
                  let maximum = rpm(smc.getValue("F\(index)Mx")), maximum > 0, maximum >= minimum else { return nil }
            return FanJSON(
                id: index,
                name: smc.getStringValue("F\(index)ID") ?? "Fan \(index)",
                currentSpeed: rpm(smc.getValue("F\(index)Ac")) ?? 0,
                minSpeed: minimum,
                maxSpeed: maximum,
                targetSpeed: rpm(smc.getValue("F\(index)Tg")) ?? 0,
                mode: fanMode(index: index, mode: smc.getValue(smc.fanModeKey(index)), forcedMask: mask)
            )
        }

        // Ignore values outside a physically plausible die-temperature range. Some
        // Apple Silicon SMC keys temporarily report tiny non-zero values.
        func validTemperature(_ key: String) -> Double? {
            guard let value = smc.getValue(key), value >= 10, value <= 115 else { return nil }
            return value
        }
        func firstValidTemperature(_ keys: [String]) -> Double? {
            for key in keys {
                if let value = validTemperature(key) { return value }
            }
            return nil
        }

        return SystemStatusJSON(
            fans: fans,
            // CPU keys describe several plausible CPU-adjacent sensors. Using the
            // highest valid reading is conservative for thermal control and avoids
            // making the result depend on the first key that happens to respond.
            cpuTemp: cpuKeys.compactMap(validTemperature).max(),
            // Never use `lazy.compactMap(...).first` here: it runs the transform
            // once to find the index and again to read it, force-unwrapping the
            // second SMC read, which traps when a sensor flickers in between.
            gpuTemp: firstValidTemperature(gpuKeys),
            batteryTemp: firstValidTemperature(batteryKeys),
            reportedFanCount: reported
        )
    }
}
