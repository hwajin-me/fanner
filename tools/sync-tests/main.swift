// Run from repository root:
// swiftc tools/sync-tests/main.swift Core/SettingsSnapshot.swift Models/TriggerRule.swift Models/FanProfile.swift Core/PowerConditions.swift -o .build/sync-tests && .build/sync-tests
import Foundation

var failures = 0
func check(_ value: Bool, _ label: String) {
    print(value ? "ok   \(label)" : "FAIL \(label)")
    if !value { failures += 1 }
}
func store(_ name: String, speed: Double) -> UserDefaults {
    let suite = "fanny.sync-tests.\(name)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    defaults.set(Data(#"[{"id":"\#(FanProfile.defaultID)","name":"Quiet","rules":[]}]"#.utf8), forKey: "fanProfiles")
    defaults.set(speed, forKey: "coolingConfirmationSeconds")
    defaults.set(true, forKey: "menuBarAnimates")
    defaults.set("dot", forKey: "menuBarIcon")
    return defaults
}

let first = store("a", speed: 8), second = store("b", speed: 3)
second.set(Data(#"[{"rules":[],"name":"Quiet","id":"\#(FanProfile.defaultID)"}]"#.utf8), forKey: "fanProfiles")
second.set(true, forKey: "isRulesEngineEnabled")
second.set("fan", forKey: "menuBarColor")
let a = SettingsSnapshot(defaults: first), b = SettingsSnapshot(defaults: second)
check(a != b, "different values differ")
let date = Date(timeIntervalSince1970: 1_700_000_000.25)
let read = try SettingsSnapshot.decode(a.encode(modified: date))
check(read.snapshot == a && read.modified == date, "document round trip")
read.snapshot.apply(to: second)
check(SettingsSnapshot(defaults: second) == a, "applied settings match, whatever the JSON key order")
check(second.object(forKey: "menuBarColor") == nil, "a value that is absent returns to its default")
check(second.bool(forKey: "isRulesEngineEnabled"), "profile control stays as set on each Mac")
var onHere = SettingsSnapshot(defaults: first)
first.set(!first.bool(forKey: "isRulesEngineEnabled"), forKey: "isRulesEngineEnabled")
check(SettingsSnapshot(defaults: first) == onHere, "profile control alone is no change to sync")
first.removeObject(forKey: "isRulesEngineEnabled")
first.set(true, forKey: "isRulesEngineEnabled")
onHere = SettingsSnapshot(defaults: first)
let forOlderMacs = try JSONSerialization.jsonObject(with: onHere.encode(modified: date)) as? [String: Any]
check((forOlderMacs?["settings"] as? [String: Any])?["isRulesEngineEnabled"] as? Bool == true,
      "older versions still find profile control in the document")
first.removeObject(forKey: "isRulesEngineEnabled")

/// The smallest valid profile list, for documents that test other keys.
let profiles = #""fanProfiles":[{"id":"\#(FanProfile.defaultID)","name":"Quiet","rules":[]}]"#
func refused(_ json: String) -> SettingsSnapshot.Failure? {
    do { _ = try SettingsSnapshot.decode(Data(json.utf8)); return nil } catch { return error as? SettingsSnapshot.Failure }
}
check(refused("{") == .unreadable, "damaged document")
let damaged = store("c", speed: 5)
damaged.set(Date(), forKey: "menuBarColor")
damaged.set("yes", forKey: "linkedFans")
let cleaned = SettingsSnapshot(defaults: damaged)
check((try? cleaned.encode(modified: Date())) != nil, "damaged preferences do not stop encoding")
check(cleaned.settings["menuBarColor"] == nil && cleaned.settings["linkedFans"] == nil, "values of the wrong type stay out")
check(refused(#"{"version":5,"modified":1,"settings":{}}"#) == .newerVersion, "newer version")
check(refused(#"{"version":4,"modified":1,"settings":{\#(profiles)}}"#) == nil, "profiles for one Mac")
func writtenVersion(_ json: String) throws -> Int? {
    let snapshot = try SettingsSnapshot.decode(Data(json.utf8)).snapshot
    let document = try JSONSerialization.jsonObject(with: snapshot.encode(modified: Date())) as? [String: Any]
    return document?["version"] as? Int
}
check(try writtenVersion(#"{"version":4,"modified":1,"settings":{\#(profiles)}}"#) == 3,
      "without a profile for one Mac, older Macs keep syncing")
let macProfiles = #""fanProfiles":[{"id":"00000000-0000-0000-0000-000000000002","name":"Desk","conditions":{"power":"any","lid":"closed","onlyInLowPowerMode":false,"device":"0123456789abcdef"}},{"id":"00000000-0000-0000-0000-000000000001","name":"Default","conditions":{"power":"any","lid":"any","onlyInLowPowerMode":false}}]"#
check(try writtenVersion(#"{"version":4,"modified":1,"settings":{\#(macProfiles)}}"#) == 4,
      "a profile for one Mac needs version 4")
check(refused(#"{"version":3,"modified":1,"settings":{"autoFansDuringSleep":false,\#(profiles)}}"#) == nil, "current version")
check(refused(#"{"version":3,"modified":1,"settings":{"autoFansDuringSleep":1,\#(profiles)}}"#) == .unreadable, "sleep setting is a flag")
check(refused(#"{"version":1,"modified":1,"settings":{"fanProfiles":[]}}"#) == .unreadable, "no profiles")
check(refused(#"{"version":1,"modified":1,"settings":{"fanProfiles":[{}]}}"#) == .unreadable, "no default profile")
let high = try SettingsSnapshot.decode(Data(#"{"version":1,"modified":1,"settings":{"coolingTemperatureHysteresis":5000,\#(profiles)}}"#.utf8))
check(high.snapshot.settings["coolingTemperatureHysteresis"] as? Double == 5, "number out of range is limited")
check(refused(#"{"version":1,"modified":1,"settings":{"menuBarIcon":3}}"#) == .unreadable, "wrong type")
check(refused(#"{"version":1,"modified":1,"settings":{"futureKey":3,\#(profiles)}}"#) == nil, "unknown keys are ignored")
check(refused(#"{"version":1,"modified":1,"settings":{"coolingTemperatureHysteresis":5}}"#) == .unreadable,
      "a document without profiles would replace them and release the fans")

let old = Date(timeIntervalSince1970: 1), new = Date(timeIntervalSince1970: 2)
let c = SettingsSnapshot(defaults: store("c", speed: 12)), d = SettingsSnapshot(defaults: store("d", speed: 1))
func action(_ local: SettingsSnapshot, _ localChange: Date?, _ remote: SettingsSnapshot?, _ remoteChange: Date?, _ base: SettingsSnapshot?) -> SettingsSnapshot.Action {
    SettingsSnapshot.action(local: local, localChange: localChange, remote: remote, remoteChange: remoteChange, base: base)
}
check(action(a, nil, nil, nil, nil) == .upload, "empty iCloud gets the settings")
check(action(a, old, a, new, nil) == .nothing, "equal settings")
check(action(a, new, c, old, a) == .apply, "only iCloud changed")
check(action(c, old, a, new, a) == .upload, "only this Mac changed")
check(action(c, new, d, old, a) == .upload && action(c, old, d, new, a) == .apply, "later change wins")
for invalid in [
    #"{"version":true,"modified":1,"settings":{}}"#,
    #"{"version":0,"modified":1,"settings":{}}"#,
    #"{"version":1,"modified":true,"settings":{}}"#,
    #"{"version":1,"modified":1,"settings":{"menuBarAnimates":1}}"#,
    #"{"version":1,"modified":1,"settings":{"coolingConfirmationSeconds":true}}"#
] { check(refused(invalid) == .unreadable, "reject ambiguous JSON types: \(invalid)") }

let shared = FanProfile(name: "Studio", conditions: .init(ssid: "Studio",
    place: .init(latitude: 37.25, longitude: 127.23, radius: 500)))
first.set(try JSONEncoder().encode([shared, FanProfile(id: FanProfile.defaultID, name: "Fallback")]), forKey: "fanProfiles")
first.set(shared.id.uuidString, forKey: "pinnedProfile")
for key in SettingsSnapshot.flagKeys { first.set(true, forKey: key) }
first.set("twelveHours", forKey: "temperatureHistoryDisplayWindow")
let full = SettingsSnapshot(defaults: first)
let cloud = try SettingsSnapshot.decode(full.encode(modified: date)).snapshot
cloud.apply(to: second)
let restored = try JSONDecoder().decode([FanProfile].self, from: second.data(forKey: "fanProfiles")!)
check(restored.first == shared && SettingsSnapshot(defaults: second) == full, "shared SSID, coordinates, radius and settings")
check(second.string(forKey: "pinnedProfile") == shared.id.uuidString &&
      second.string(forKey: "temperatureHistoryDisplayWindow") == "twelveHours" &&
      ["linkedFans","checksForUpdates","runInAccessoryMode","startAtLogin","showGPUHistory"].allSatisfy { second.bool(forKey: $0) },
      "sync profile selection and app preferences")
high.snapshot.apply(to: second)
check(second.bool(forKey: "isRulesEngineEnabled"), "v1 migration preserves previously local preferences")
second.set(false, forKey: "autoFansDuringSleep")
try SettingsSnapshot.decode(Data(#"{"version":2,"modified":1,"settings":{\#(profiles)}}"#.utf8)).snapshot.apply(to: second)
check(second.object(forKey: "autoFansDuringSleep") as? Bool == false, "a v2 document keeps the local sleep setting")
try SettingsSnapshot.decode(Data(#"{"version":3,"modified":1,"settings":{\#(profiles)}}"#.utf8)).snapshot.apply(to: second)
check(second.object(forKey: "autoFansDuringSleep") == nil, "a v3 document without the setting resets it")

for name in ["a", "b", "c", "d"] { UserDefaults.standard.removePersistentDomain(forName: "fanny.sync-tests.\(name)") }

print(failures == 0 ? "All checks passed" : "\(failures) checks failed")
exit(failures == 0 ? 0 : 1)
