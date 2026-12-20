// Pure status and history checks; no SMC connection is opened.
// swiftc tools/status-tests/main.swift Core/SMC.swift Core/SystemStatus.swift Models/TempHistoryStore.swift Models/TempRecord.swift Models/TriggerRule.swift -o .build/status-tests
import Foundation

var failures = 0
func check(_ condition: Bool, _ name: String) {
    print(condition ? "ok   \(name)" : "FAIL \(name)")
    if !condition { failures += 1 }
}
check(SystemStatusReader.fanMode(index: 0, mode: nil, forcedMask: 1) == 1, "Intel mask reports abandoned manual control")
check(SystemStatusReader.fanMode(index: 1, mode: nil, forcedMask: 1) == 0, "Intel mask preserves independent fans")
check(SystemStatusReader.fanMode(index: 0, mode: 0, forcedMask: 1) == 1, "forced mask wins over automatic mode key")
check(SystemStatusReader.fanMode(index: 0, mode: 3, forcedMask: nil) == 3, "Apple Silicon automatic mode is preserved")
check(SystemStatusReader.fanMode(index: 0, mode: .nan, forcedMask: .infinity) == 0, "invalid mode does not trap")
check(SystemStatusReader.rpm(.nan) == nil && SystemStatusReader.rpm(.infinity) == nil, "nonfinite RPM does not trap")
check(SystemStatusReader.rpm(-1) == nil && SystemStatusReader.rpm(1e30) == nil, "invalid RPM is rejected")
check(SystemStatusReader.rpm(2500.5) == 2500 && SystemStatusReader.rpm(0) == 0, "valid RPM is decoded")
check(SystemStatusReader.count(0) == 0 && SystemStatusReader.count(nil) == nil &&
      SystemStatusReader.count(1.5) == nil && SystemStatusReader.count(.nan) == nil &&
      SystemStatusReader.count(2) == 2, "zero fans is distinct from unreadable fan count")
func fan(mode: Int, target: Int) -> FanJSON {
    FanJSON(id: 0, name: "Fan", currentSpeed: target, minSpeed: 1000, maxSpeed: 6000, targetSpeed: target, mode: mode)
}
func status(_ fans: [FanJSON], cpu: Double?, gpu: Double? = nil) -> SystemStatusJSON {
    SystemStatusJSON(fans: fans, cpuTemp: cpu, gpuTemp: gpu, batteryTemp: nil)
}
var watchdog = HelperWatchdog()
check(watchdog.evaluate(status([fan(mode: 3, target: 2000)], cpu: 99)) == .stop, "watchdog ends without manual fans")
watchdog = HelperWatchdog()
let slowAndHot = status([fan(mode: 1, target: 1500)], cpu: 98)
check(watchdog.evaluate(slowAndHot) == .keepWatching && watchdog.evaluate(slowAndHot) == .keepWatching
      && watchdog.evaluate(slowAndHot) == .release, "slow manual fans go to macOS after three hot readings")
check(watchdog.evaluate(slowAndHot) == .keepWatching, "the count starts again after a release")
watchdog = HelperWatchdog()
_ = watchdog.evaluate(slowAndHot); _ = watchdog.evaluate(slowAndHot)
_ = watchdog.evaluate(status([fan(mode: 1, target: 1500)], cpu: 90))
check(watchdog.evaluate(slowAndHot) == .keepWatching, "a cooler reading resets the count")
watchdog = HelperWatchdog()
let fullSpeed = status([fan(mode: 1, target: 6000)], cpu: 99)
check((0..<5).allSatisfy { _ in watchdog.evaluate(fullSpeed) == .keepWatching }, "full manual speed is left alone")
watchdog = HelperWatchdog()
let hotGPU = status([fan(mode: 1, target: 1500)], cpu: 60, gpu: 97)
_ = watchdog.evaluate(hotGPU); _ = watchdog.evaluate(hotGPU)
check(watchdog.evaluate(hotGPU) == .release, "the GPU counts as well")
watchdog = HelperWatchdog()
let noSensors = status([fan(mode: 1, target: 1500)], cpu: .nan)
check((0..<5).allSatisfy { _ in watchdog.evaluate(noSensors) == .keepWatching }, "no valid temperature is no reason to act")
watchdog = HelperWatchdog()
check((0..<100).allSatisfy { _ in watchdog.evaluate(nil) == .keepWatching }, "failed readings never end the watchdog")
check(watchdog.interval == HelperWatchdog.maximumInterval, "failed readings slow the watchdog down")
_ = watchdog.evaluate(slowAndHot)
check(watchdog.interval == HelperWatchdog.interval, "a reading restores the interval")
let store = TempHistoryStore()
let records = [50.0, 90, 91, 92].enumerated().map { index, temperature in
    TempRecord(timestamp: Date(timeIntervalSince1970: Double(index) * 30), cpu: temperature, gpu: nil, battery: nil)
}
check(store.cleanHistory(records).compactMap(\.cpu) == [50, 90, 91, 92], "history preserves sustained heating between samples")
let invalid = TempRecord(cpu: .nan, gpu: 200, battery: 90, fanTargetPercent: .infinity)
let cleaned = store.cleanHistory([invalid])[0]
check(cleaned.cpu == nil && cleaned.gpu == nil && cleaned.battery == nil && cleaned.fanTargetPercent == nil, "history rejects implausible values")
print(failures == 0 ? "All checks passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
