// Checks for fan curves, rule selection and profiles. Run from the repository root:
//   swiftc tools/rule-tests/main.swift Models/TriggerRule.swift Models/FanProfile.swift Core/PowerConditions.swift Core/ThermalController.swift -o .build/rule-tests && .build/rule-tests
import Foundation
import CoreLocation

var failures = 0
func check(_ condition: Bool, _ name: String) {
    print(condition ? "ok   \(name)" : "FAIL \(name)")
    if !condition { failures += 1 }
}
func curve(_ values: [(Double, Double)]) -> [CurvePoint] { values.map { CurvePoint(temp: $0.0, speed: $0.1) } }

let points = curve([(50, 20), (60, 40), (80, 100)])
func at(_ temp: Double, _ mode: FanCurve.Interpolation) -> Double? { FanCurve.speed(at: temp, points: points, interpolation: mode) }
check(at(49.9, .linear) == nil, "no request below the first point")
check(at(50, .linear) == 20 && at(55, .linear) == 30 && at(70, .linear) == 70, "smooth values")
check(at(59.9, .stepped) == 20 && at(60, .stepped) == 40 && at(79.9, .stepped) == 40, "stepped values")
check(at(80, .stepped) == 100 && at(110, .linear) == 100, "last speed holds above the curve")

let legacy = #"{"isEnabled":true,"sensor":"GPU","ruleType":"Min/Max Curve","minTemp":45,"maxTemp":85,"minSpeedPercent":30,"maxSpeedPercent":90}"#
let old = try JSONDecoder().decode(TriggerRule.self, from: Data(legacy.utf8))
check(old.points.map(\.temp) == [45, 85] && old.points.map(\.speed) == [30, 90], "version 2.0 curve is converted")
check(old.requestedSpeed(at: 65) == 60, "converted curve gives the same speed")
let threshold = try JSONDecoder().decode(TriggerRule.self, from: Data(#"{"thresholdTemp":70,"targetSpeedPercent":65}"#.utf8))
check(threshold.requestedSpeed(at: 69) == nil && threshold.requestedSpeed(at: 70) == 65, "old threshold rule still works")
var rule = TriggerRule(ruleType: .curve, points: points, interpolation: .stepped)
check(try JSONDecoder().decode(TriggerRule.self, from: JSONEncoder().encode(rule)) == rule, "round trip")

check(FanCurve.sanitized(curve([(80, 50), (60, 70), (60, 30)]))?.map(\.speed) == [70, 70], "stored points are sorted, merged and never fall")
check(FanCurve.sanitized(curve([(60, 50)])) == nil, "a single point is not a curve")
let many = (0..<FanCurve.maximumStoredPoints).map { (Double(30 + $0), Double($0)) }
check(FanCurve.sanitized(curve(many))?.count == FanCurve.maximumStoredPoints, "a long stored curve is kept")
check(FanCurve.sanitized(curve(many + [(99, 100)])) == nil, "a much longer list is refused")
let moved = FanCurve.move(points[1].id, temp: 99, speed: 5, in: points)
check(moved[1].temp == 78 && moved[1].speed == 20, "dragging stops at the neighbours")
check(FanCurve.insert(temp: 61, speed: 50, in: points) == nil, "points keep a minimum distance")
check(FanCurve.insertInWidestGap(points)?.map(\.temp) == [50, 60, 70, 80], "new stage splits the widest gap")
var full = points
while let next = FanCurve.insertInWidestGap(full) { full = next }
check(full.count == 8 && FanCurve.sanitized(full) == full, "stages stop at the limit and stay valid")
for preset in FanCurve.Preset.allCases {
    let values = preset.points
    check(FanCurve.sanitized(values) == values && values.last?.speed == 100, "preset \(preset.rawValue)")
}

let low = TriggerRule(thresholdTemp: 40, targetSpeedPercent: 30)
let high = TriggerRule(thresholdTemp: 70, targetSpeedPercent: 80)
let emergency = TriggerRule(thresholdTemp: 90, targetSpeedPercent: 100)
let silent = TriggerRule(thresholdTemp: 30, targetSpeedPercent: 0)
let battery = TriggerRule(sensor: .battery, thresholdTemp: 30, targetSpeedPercent: 60)
func decide(_ rules: [TriggerRule], _ temp: Double, _ policy: RulePolicy) -> UUID? {
    RuleEvaluator.decide(rules: rules, temperatures: [.cpu: temp], policy: policy)?.ruleID
}
check(decide([low, high], 75, .highest) == high.id, "highest wins")
check(decide([low, high], 75, .firstMatch) == low.id, "first match wins")
check(decide([high, low], 75, .firstMatch) == high.id, "order is the priority")
check(decide([low, emergency], 95, .firstMatch) == emergency.id, "protection cannot be hidden")
check(decide([silent, low], 50, .firstMatch) == low.id, "a 0 % request does not hide other rules")
check(decide([battery, low], 50, .firstMatch) == low.id, "a missing sensor is skipped")
check(decide([low], 35, .highest) == nil, "nothing matches")
rule.isEnabled = false
check(decide([rule], 95, .highest) == nil, "disabled rules are ignored")

let fallback = FanProfile(id: FanProfile.defaultID, name: "Default", rules: [low])
let place = ProfileContext.Place(latitude: 37, longitude: 127, radius: 500)
let here = CLLocation(latitude: 37, longitude: 127)
let away = CLLocation(latitude: 38, longitude: 127)
check(!FanProfile.Conditions.validSSID("  ") && !FanProfile.Conditions.validSSID(String(repeating: "x", count: 33))
      && FanProfile.Conditions.validSSID(" Studio "), "reject blank and oversize SSIDs without trimming valid names")
let wifi = FanProfile.Conditions(ssid: "Studio")
let both = FanProfile.Conditions(power: .adapter, ssid: "Studio", place: place)
let office = ProfileContext(ssid: "Studio", location: here)
check(wifi.matches(.init(), context: .init(ssid: "Studio")), "SSID works without a location fix")
check(!wifi.matches(.init(), context: .init(ssid: "studio")), "SSID case matters")
check(!wifi.matches(.init()), "unknown network never matches")
check(both.matches(.init(), context: office), "place and network match")
check(!both.matches(.init(isOnBattery: true), context: office), "power is also required")
check(!both.matches(.init(), context: .init(ssid: "Studio", location: away)), "outside radius")
check(!both.matches(.init(), context: .init(ssid: "Studio")), "missing location")
check(!place.contains(CLLocation(coordinate: here.coordinate, altitude: 0, horizontalAccuracy: 700,
                                verticalAccuracy: 0, timestamp: Date())), "insufficient accuracy")
let oldConditions = try JSONDecoder().decode(FanProfile.Conditions.self, from:
    Data(#"{"power":"any","lid":"any","onlyInLowPowerMode":false}"#.utf8))
check(oldConditions == .init(), "older profiles require no network or location")
check(!FanProfile.Conditions(lid: .open).matches(.init()), "a desktop has no open lid")
check(RuleEvaluator.minimumPercent(hottest: 79.9) == 0 && RuleEvaluator.minimumPercent(hottest: nil) == 0
      && RuleEvaluator.minimumPercent(hottest: .nan) == 0, "no minimum below 80 °C")
check(RuleEvaluator.minimumPercent(hottest: 80) == 50 && RuleEvaluator.minimumPercent(hottest: 85) == 75
      && RuleEvaluator.minimumPercent(hottest: 90) == 100 && RuleEvaluator.minimumPercent(hottest: 120) == 100,
      "the minimum rises from 50% at 80 °C to full speed at 90 °C")
var quiet = FanProfile(name: "Quiet", mode: .fixed)
quiet.fixedSpeedPercent = 20
check(RuleEvaluator.decide(profile: quiet, temperatures: [.cpu: 70])?.percent == 20, "a quiet speed holds while cool")
check(RuleEvaluator.decide(profile: quiet, temperatures: [.cpu: 85])?.percent == 75, "a quiet speed rises with heat")
check(RuleEvaluator.decide(profile: quiet, temperatures: [.cpu: 60, .gpu: 90])?.percent == 100, "the GPU counts too")
check(RuleEvaluator.decide(profile: quiet, temperatures: [.battery: 99]) == nil, "the battery alone gives no fixed speed")
let desk = "0123456789abcdef", laptop = "fedcba9876543210"
let deskOnly = FanProfile.Conditions(device: desk)
check(deskOnly.matches(.init(), context: .init(device: desk)), "a profile for this Mac matches here")
check(!deskOnly.matches(.init(), context: .init(device: laptop)), "a profile for another Mac never matches")
check(!deskOnly.matches(.init()), "a profile for one Mac needs to know this Mac")
check(FanProfile.Conditions().matches(.init(), context: .init(device: laptop)), "profiles without a Mac match everywhere")
let deskProfile = FanProfile(name: "Desk", conditions: .init(lid: .closed, device: desk), mode: .system)
let laptopProfile = FanProfile(name: "Laptop", conditions: .init(device: laptop), mode: .fixed)
let shared = [deskProfile, laptopProfile, FanProfile(id: FanProfile.defaultID, name: "Default")]
check(ProfileSelector.select(from: shared, pinned: nil, state: PowerConditions(batteryLevel: 80, isLidClosed: true),
                             context: .init(device: desk))?.name == "Desk", "each Mac picks its own profile")
check(ProfileSelector.select(from: shared, pinned: nil, state: PowerConditions(batteryLevel: 80, isLidClosed: true),
                             context: .init(device: laptop))?.name == "Laptop", "the other Mac picks its own")
check(ProfileSelector.select(from: shared, pinned: deskProfile.id, state: PowerConditions(),
                             context: .init(device: laptop))?.name == "Laptop", "a profile pinned for another Mac is ignored")
let encodedDevice = try JSONEncoder().encode(deskOnly)
check(try JSONDecoder().decode(FanProfile.Conditions.self, from: encodedDevice).device == desk, "the Mac is stored")
check((try? JSONDecoder().decode(FanProfile.Conditions.self, from:
    Data(#"{"power":"any","lid":"any","onlyInLowPowerMode":false,"device":"../x"}"#.utf8))) == nil,
      "an invalid Mac identifier is refused, not ignored")
check(FanProfile.Conditions(sleep: .asleep).matches(PowerConditions(isAsleep: true)), "display sleep profile while asleep")
check(!FanProfile.Conditions(sleep: .asleep).matches(PowerConditions()), "display sleep profile while awake")
check(!FanProfile.Conditions(sleep: .awake).matches(PowerConditions(isAsleep: true)), "awake profile while asleep")
let sleepJSON = try JSONEncoder().encode(FanProfile.Conditions(sleep: .asleep))
check(try JSONDecoder().decode(FanProfile.Conditions.self, from: sleepJSON).sleep == .asleep, "sleep condition round trip")
check((try? JSONDecoder().decode(FanProfile.Conditions.self, from:
    Data(#"{"power":"any","lid":"any","onlyInLowPowerMode":false,"sleep":"dozing"}"#.utf8))) == nil,
      "an unknown sleep value is not read as any")
check((try? JSONDecoder().decode(FanProfile.Conditions.self, from: Data(#"{"lid":"any","onlyInLowPowerMode":false}"#.utf8))) == nil,
      "a missing power source is still refused")
let onBattery = FanProfile(name: "Battery", conditions: .init(power: .battery), mode: .system)
let clamshell = FanProfile(name: "Lid", conditions: .init(power: .adapter, lid: .closed))
let nearlyEmpty = FanProfile(name: "Low", conditions: .init(batteryAtMost: 20))
let all = [clamshell, nearlyEmpty, onBattery, fallback]
func selected(_ state: PowerConditions, _ profiles: [FanProfile] = all, pinned: UUID? = nil) -> String? {
    ProfileSelector.select(from: profiles, pinned: pinned, state: state)?.name
}
check(selected(PowerConditions(batteryLevel: 80)) == "Default", "default profile without a match")
check(selected(PowerConditions(isOnBattery: true, batteryLevel: 80)) == "Battery", "battery profile")
check(selected(PowerConditions(batteryLevel: 80, isLidClosed: true)) == "Lid", "lid and adapter together")
check(selected(PowerConditions(isOnBattery: true, batteryLevel: 80, isLidClosed: true)) == "Battery", "all conditions are required")
check(selected(PowerConditions(isOnBattery: true, batteryLevel: 20)) == "Low", "the first match has priority")
check(selected(PowerConditions()) == "Default", "a Mac without a battery never matches a charge level")
check(selected(PowerConditions(batteryLevel: 80), pinned: onBattery.id) == "Battery", "a pinned profile ignores conditions")
check(selected(PowerConditions(batteryLevel: 80), pinned: UUID()) == "Default", "an unknown pin is ignored")
var disabled = all
disabled[2].isEnabled = false
check(selected(PowerConditions(isOnBattery: true, batteryLevel: 80), disabled) == "Default", "disabled profiles are skipped")
check(try JSONDecoder().decode([FanProfile].self, from: JSONEncoder().encode(all)) == all, "profile round trip")
let damaged = #"{"id":"11111111-1111-1111-1111-111111111111","name":"X","conditions":{"power":"solar"}}"#
check(try JSONDecoder().decode(FanProfile.self, from: Data(damaged.utf8)).isEnabled == false, "unreadable conditions disable a profile")
var fixed = FanProfile(name: "Fixed", mode: .fixed)
fixed.fixedSpeedPercent = 30
check(RuleEvaluator.decide(profile: fixed, temperatures: [.cpu: 60])?.percent == 30, "constant speed")
check(RuleEvaluator.decide(profile: fixed, temperatures: [.gpu: 95])?.percent == 100, "constant speed yields to overheating")
check(RuleEvaluator.decide(profile: onBattery, temperatures: [.cpu: 99]) == nil, "macOS profile makes no request")

// Response timing is deterministic: no timers, hardware writes or sleeping.
let start = Date(timeIntervalSince1970: 1000)
var response = ThermalController()
check(response.filteredRuleTarget(toward: 20, now: start) == 20, "first demand is immediate")
check(response.filteredRuleTarget(toward: 80, now: start.addingTimeInterval(1)) == 26, "rise is six percent per second")
check(response.filteredRuleTarget(toward: 80, now: start.addingTimeInterval(5)) == 50, "rise accounts for elapsed time")
check(response.filteredRuleTarget(toward: 0, now: start.addingTimeInterval(6)) == 47, "fall is three percent per second")
check(response.filteredRuleTarget(toward: 0, now: start.addingTimeInterval(8)) == 41, "fall accounts for elapsed time")
check(response.filteredRuleTarget(toward: 100, now: start.addingTimeInterval(8)) == 100, "emergency bypasses slew")

var protected = ThermalController()
func protectedCommand(_ temperature: Double, second: Double) -> Double {
    let now = start.addingTimeInterval(second)
    let floor = RuleEvaluator.minimumPercent(hottest: temperature)
    let target = protected.deadbandedRuleTarget(toward: max(20, floor), now: now)
    return protected.filteredRuleTarget(toward: target, now: now, minimumPercent: floor)
}
check(protectedCommand(79, second: 0) == 20, "normal speed below the thermal floor")
check(protectedCommand(80, second: 1) == 50, "thermal minimum bypasses the rise limiter")
check(protectedCommand(80.5, second: 2) == 52.5, "thermal minimum bypasses a small-change deadband")
check(protectedCommand(80.5, second: 62) == 52.5, "steady heat keeps the minimum")
check(protectedCommand(90, second: 63) == 100, "full speed at 90 degrees")
check(protected.filteredRuleTarget(toward: 20, now: start.addingTimeInterval(64)) == 97,
      "cooling ramps down from the actual thermal command")

var release = ThermalController()
check(release.deadbandedRuleTarget(toward: 3.3, now: start) == 3.3, "small manual target accepted")
check(release.deadbandedRuleTarget(toward: 0, now: start) == 3.3, "release still confirms cooling")
check(release.deadbandedRuleTarget(toward: 0, now: start.addingTimeInterval(8)) == 0, "zero bypasses command deadband")
_ = release.filteredRuleTarget(toward: 3.3, now: start)
check(release.filteredRuleTarget(toward: 0, now: start.addingTimeInterval(2)) == 0, "small held command ramps to Auto")

var switched = ThermalController()
_ = switched.deadbandedRuleTarget(toward: 50, now: start)
_ = switched.filteredRuleTarget(toward: 50, now: start)
_ = switched.deadbandedRuleTarget(toward: 20, now: start)
switched.profileDidChange()
check(switched.deadbandedRuleTarget(toward: 48, now: start.addingTimeInterval(1)) == 48, "profile switch clears deadband and cooling wait")
check(switched.filteredRuleTarget(toward: 20, now: start.addingTimeInterval(1)) == 47, "profile switch preserves slew")
check(switched.temperatureForFanControl(70, sensor: .cpu) == 70, "hysteresis begins at measured temperature")
check(switched.temperatureForFanControl(68, sensor: .cpu) == 70, "hysteresis holds small cooling")
check(switched.temperatureForFanControl(64, sensor: .cpu) == 64, "hysteresis accepts sustained cooling range")
switched.profileDidChange()
check(switched.temperatureForFanControl(62, sensor: .cpu) == 62, "profile switch forgets held temperatures")

var sanitizer = TemperatureSanitizer()
check(sanitizer.acceptTemperature(60, previous: nil, sensor: .cpu) == 60, "sanitizer accepts plausible reading")
check(sanitizer.acceptTemperature(90, previous: 60, sensor: .cpu) == 60, "abrupt step requires confirmation")
check(sanitizer.acceptTemperature(91, previous: 60, sensor: .cpu) == 91, "second reading confirms real heating")
check(sanitizer.acceptTemperature(.infinity, previous: 60, sensor: .gpu) == 60, "nonfinite reading is missed")
check(sanitizer.acceptTemperature(120, previous: 60, sensor: .cpu) == 60, "out of range reading is missed")
var missing = TemperatureSanitizer()
var held: Double? = 60
for _ in 0..<9 { held = missing.acceptTemperature(nil, previous: held, sensor: .cpu) }
check(held == 60, "short sensor outage bridges nine readings")
held = missing.acceptTemperature(nil, previous: held, sensor: .cpu)
check(held == nil, "tenth missed reading forgets temperature")
check(RuleEvaluator.decide(profile: fixed, temperatures: [:]) == nil, "fixed profile releases without CPU or GPU")
check(RuleEvaluator.decide(profile: fixed, temperatures: [.battery: 40]) == nil, "battery cannot sustain fixed control")
let cpuCurve = TriggerRule(sensor: .cpu, ruleType: .curve)
let gpuCurve = TriggerRule(sensor: .gpu, ruleType: .curve)
func releases(_ rules: [TriggerRule], driving: TriggerRule.SensorType,
              _ temperatures: [TriggerRule.SensorType: Double]) -> Bool {
    RuleEvaluator.mustRelease(drivingSensor: driving, temperatures: temperatures, hasDemand: RuleEvaluator.decide(
        profile: FanProfile(name: "Sensors", rules: rules), temperatures: temperatures) != nil)
}
check(!releases([cpuCurve, gpuCurve], driving: .gpu, [.cpu: 50]), "CPU rule takes over from an idle GPU")
check(releases([gpuCurve], driving: .gpu, [.cpu: 50]), "lost GPU without another rule releases")
check(releases([cpuCurve, gpuCurve], driving: .cpu, [.gpu: 50]), "lost CPU always releases")
check(releases([cpuCurve, gpuCurve], driving: .gpu, [.battery: 30]), "lost chip sensors release")
check(!releases([gpuCurve], driving: .gpu, [.gpu: 50]), "readable driving sensor keeps control")
let warmRules = FanProfile(name: "Protected rules", rules: [low])
check(RuleEvaluator.decide(profile: warmRules, temperatures: [.cpu: 95])?.percent == 100, "rules yield to die protection")
check(RuleEvaluator.decide(profile: FanProfile(name: "No demand"), temperatures: [.cpu: 95]) == nil, "protection does not create manual demand")
check(selected(PowerConditions(batteryLevel: 80), disabled, pinned: onBattery.id) == "Default", "disabled pin is ignored")
let invalidFixed = #"{"id":"11111111-1111-1111-1111-111111111111","name":"X","fixedSpeedPercent":999}"#
check(try JSONDecoder().decode(FanProfile.self, from: Data(invalidFixed.utf8)).fixedSpeedPercent == 100, "decoded fixed speed is clamped")
let invalidRule = #"{"thresholdTemp":999,"targetSpeedPercent":-5}"#
let clampedRule = try JSONDecoder().decode(TriggerRule.self, from: Data(invalidRule.utf8))
check(clampedRule.thresholdTemp == 95 && clampedRule.targetSpeedPercent == 0, "decoded threshold and speed are clamped")
let nonfiniteDecoder = JSONDecoder()
nonfiniteDecoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "INF", negativeInfinity: "-INF", nan: "NaN")
let nonfiniteRule = try nonfiniteDecoder.decode(TriggerRule.self, from: Data(#"{"thresholdTemp":"NaN","targetSpeedPercent":"INF"}"#.utf8))
check(nonfiniteRule.thresholdTemp == 45 && nonfiniteRule.targetSpeedPercent == 50, "decoded nonfinite rule values use safe defaults")
let nonfiniteFixed = try nonfiniteDecoder.decode(FanProfile.self, from: Data(#"{"id":"11111111-1111-1111-1111-111111111111","name":"X","fixedSpeedPercent":"NaN"}"#.utf8))
check(nonfiniteFixed.fixedSpeedPercent == 50, "decoded nonfinite fixed value uses safe default")

var cooling = ThermalController()
let coolingStart = Date(timeIntervalSince1970: 100)
_ = cooling.deadbandedRuleTarget(toward: 80, now: coolingStart)
_ = cooling.deadbandedRuleTarget(toward: 50, now: coolingStart)
_ = cooling.deadbandedRuleTarget(toward: 79, now: coolingStart.addingTimeInterval(4))
check(cooling.deadbandedRuleTarget(toward: 50, now: coolingStart.addingTimeInterval(20)) == 80, "insignificant cooling cancels earlier confirmation")
check(cooling.deadbandedRuleTarget(toward: 50, now: coolingStart.addingTimeInterval(28)) == 50, "renewed cooling needs a full confirmation interval")

print(failures == 0 ? "All checks passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
