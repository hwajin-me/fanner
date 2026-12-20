import Foundation
import IOKit
import IOKit.ps

/// The state of the Mac that profiles can depend on.
struct PowerConditions: Equatable {
    var isOnBattery = false
    /// Remaining charge in percent, or nil on a Mac without a battery.
    var batteryLevel: Int?
    var isLidClosed: Bool?
    var isLowPowerMode = false
    /// The displays sleep. Set by the app from workspace notifications, not read here.
    var isAsleep = false

    /// Cheap enough to call with every sensor reading: no process is started and no
    /// file is read.
    static func current() -> PowerConditions {
        var result = PowerConditions()
        result.isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled

        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() {
            let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
            result.isOnBattery = type == kIOPSBatteryPowerValue
            let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] ?? []
            for source in sources {
                guard let details = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                      details[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                      let level = details[kIOPSCurrentCapacityKey] as? Int,
                      let maximum = details[kIOPSMaxCapacityKey] as? Int, maximum > 0,
                      (0...maximum).contains(level) else { continue }
                // Through Double so an unexpected IOKit capacity cannot overflow.
                result.batteryLevel = Int((Double(level) * 100 / Double(maximum)).rounded(.down))
            }
        }

        guard result.batteryLevel != nil else { return result }
        // A null port selects the default one on every supported macOS version.
        let root = IOServiceGetMatchingService(0, IOServiceMatching("IOPMrootDomain"))
        if root != 0 {
            let closed = IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)
            result.isLidClosed = closed?.takeRetainedValue() as? Bool
            IOObjectRelease(root)
        }
        return result
    }
}
