import Foundation

/// Reading hardware and drawing the window have different deadlines. A hidden
/// window must never slow a curve, a pending write, or a handoff back to macOS.
struct RefreshPolicy {
    let sensorInterval: TimeInterval?
    let displayInterval: TimeInterval

    init(power: PowerConditions, visible: Bool, active: Bool, asleep: Bool,
         profileEnabled: Bool, controlling: Bool, manual: Bool, pending: Bool) {
        let foreground = visible && active
        let low = power.isLowPowerMode
        let battery = power.isOnBattery
        displayInterval = low ? 3 : (battery || !foreground ? 2 : 1)

        if controlling || pending {
            sensorInterval = 1
        } else if asleep && !profileEnabled && !manual {
            sensorInterval = nil
        } else if profileEnabled || manual {
            // Preserve the previous cadence for system profiles and manual fans. Manual
            // fans are read while the displays sleep too, so that a fan macOS took back
            // is noticed.
            sensorInterval = visible && !asleep ? 1 : 3
        } else if visible {
            sensorInterval = displayInterval
        } else {
            sensorInterval = low ? 10 : (battery ? 6 : 3)
        }
    }

    /// When the sensor timer is already paced for the display, accept every tick.
    /// Otherwise timer tolerance could turn a single late tick into a skipped one.
    func shouldPublish(elapsed: TimeInterval, old: [FanJSON], new: [FanJSON]) -> Bool {
        guard let sensorInterval, sensorInterval < displayInterval else { return true }
        return elapsed >= displayInterval - 0.2 || Self.controlsChanged(old, new)
    }

    /// A fresh mode or user target must bypass the display rate limit.
    static func controlsChanged(_ old: [FanJSON], _ new: [FanJSON]) -> Bool {
        !old.elementsEqual(new) { a, b in
            a.id == b.id && a.isManual == b.isManual &&
            (!b.isManual || a.targetSpeed == b.targetSpeed)
        }
    }
}
