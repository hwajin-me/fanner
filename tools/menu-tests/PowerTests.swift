import Combine
import Foundation

enum PowerTests {
    @MainActor static func run() {
        let ac = PowerConditions()
        let battery = PowerConditions(isOnBattery: true)
        let low = PowerConditions(isOnBattery: true, isLowPowerMode: true)
        func policy(_ power: PowerConditions, visible: Bool = true, active: Bool = true,
                    asleep: Bool = false, profile: Bool = false, controlling: Bool = false,
                    manual: Bool = false, pending: Bool = false) -> RefreshPolicy {
            RefreshPolicy(power: power, visible: visible, active: active, asleep: asleep,
                          profileEnabled: profile, controlling: controlling, manual: manual, pending: pending)
        }
        for power in [ac, battery, low] {
            for visible in [true, false] {
                for asleep in [true, false] {
                    precondition(policy(power, visible: visible, asleep: asleep, profile: true,
                                        controlling: true).sensorInterval == 1)
                    precondition(policy(power, visible: visible, asleep: asleep, pending: true).sensorInterval == 1)
                    precondition(policy(power, visible: visible, asleep: asleep, profile: true)
                        .sensorInterval == (visible && !asleep ? 1 : 3))
                    precondition(policy(power, visible: visible, asleep: asleep, manual: true)
                        .sensorInterval == (visible && !asleep ? 1 : 3))
                    if asleep { precondition(policy(power, visible: visible, asleep: true).sensorInterval == nil) }
                }
            }
        }
        precondition(policy(ac).sensorInterval == 1)
        precondition(policy(ac, active: false).sensorInterval == 2)
        precondition(policy(battery).sensorInterval == 2 && policy(low).sensorInterval == 3)
        precondition(policy(ac, visible: false).sensorInterval == 3)
        precondition(policy(battery, visible: false).sensorInterval == 6)
        precondition(policy(low, visible: false).sensorInterval == 10)
        print("ok   monitor reads/min foreground AC, battery, low power:",
              [ac, battery, low].map { Int(60 / policy($0).sensorInterval!) })
        print("ok   monitor reads/min hidden AC, battery, low power:",
              [ac, battery, low].map { Int(60 / policy($0, visible: false).sensorInterval!) })

        var options = MenuBarOptions()
        options.animates = true
        precondition(options.allowsAnimation(power: ac) && !options.allowsAnimation(power: battery))
        options.animatesOnBattery = true
        precondition(options.allowsAnimation(power: battery) && !options.allowsAnimation(power: low))

        func fan(_ speed: Int, target: Int = 3000, mode: Int = 0) -> FanJSON {
            FanJSON(id: 0, name: "Fan", currentSpeed: speed, minSpeed: 1200, maxSpeed: 6000,
                    targetSpeed: target, mode: mode)
        }
        precondition(!RefreshPolicy.controlsChanged([fan(2000)], [fan(2200)]))
        precondition(RefreshPolicy.controlsChanged([fan(2000)], [fan(2000, mode: 1)]))
        precondition(RefreshPolicy.controlsChanged([fan(2000, mode: 1)], [fan(2000, target: 3500, mode: 1)]))
        precondition(RefreshPolicy.controlsChanged([fan(2000)], []))
        // A delayed polling tick shouldn't cause the following early tick to be dropped.
        precondition(policy(low).shouldPublish(elapsed: 2.4, old: [], new: []))
        let controlled = policy(low, profile: true, controlling: true)
        precondition(!controlled.shouldPublish(elapsed: 1, old: [fan(2000)], new: [fan(2200)]))
        precondition(controlled.shouldPublish(elapsed: 1, old: [fan(2000)], new: [fan(2000, mode: 1)]))
        precondition(controlled.shouldPublish(elapsed: 3, old: [fan(2000)], new: [fan(2100)]))
        let window = FanViewModel.WindowReadings()
        var count = 0
        let observation = window.objectWillChange.sink { count += 1 }
        for i in 0..<1000 {
            let value = FanViewModel.Reading(fans: [fan(2000 + i)],
                temperatures: [.cpu: Double(50 + i % 10), .gpu: Double(40 + i % 10), .battery: Double(30 + i % 5)])
            window.update(value, history: [], power: battery)
            window.update(value, history: [], power: battery)
            precondition(window.value == value)
        }
        precondition(count == 1000)
        window.update(window.value, history: [], power: low)
        precondition(count == 1001 && window.power.isLowPowerMode)
        observation.cancel()
        print("ok   1000 changing snapshots and 1000 duplicates produced 1000 window notifications")
    }
}
