import Foundation

// The control state of `FanViewModel`, grouped by who controls the fans. Each type
// keeps the invariants of its fields, so that a reset cannot miss one of them.

/// Fans that a profile set. They go back to macOS when the profile no longer applies.
struct ProfileControl: Equatable {
    /// A profile set the fans, also after a partial failure, so that a later pass can reset them.
    var isApplied = false
    /// The fans must go back to macOS before the profile sets them again.
    var needsReset = false
    /// A command of the profile, or its release, is running.
    var isCommandPending = false
    /// The last speed that every fan accepted, or nil to send the next one in any case.
    var lastSetPercent: Double?
    /// Readings in a row that found a fan automatic although the profile set it.
    var modeMismatchCounts: [Int: Int] = [:]

    /// Ownership ends; the fans keep whatever mode they have. A running command is not
    /// affected.
    mutating func forget() {
        isApplied = false
        needsReset = false
        lastSetPercent = nil
        modeMismatchCounts.removeAll()
    }

    /// Counts a reading. A fan that stays automatic makes the next pass send the speed
    /// again: after one reading during a takeover, otherwise after three.
    mutating func recordModes(of fans: [FanJSON], duringTakeover: Bool) {
        for fan in fans {
            modeMismatchCounts[fan.id] = fan.isManual ? 0 : modeMismatchCounts[fan.id, default: 0] + 1
            if modeMismatchCounts[fan.id, default: 0] >= (duringTakeover ? 1 : 3) { lastSetPercent = nil }
        }
    }
}

/// Manual speeds, set by the user or kept from the last quit.
///
/// For a while after Fanner takes a fan from macOS, thermalmonitord can still switch it
/// back to automatic, which stops it at these temperatures. Until then a single automatic
/// reading of a fan meant to be manual sends the command again.
struct ManualControl: Equatable {
    static let takeoverWindow: TimeInterval = 20
    static let maximumReassertions = 5

    var isRequested = false
    /// The speed in RPM that each fan accepted.
    var targets: [Int: Int] = [:]
    private(set) var takeoverDeadline = Date.distantPast
    private(set) var reassertions = 0
    /// Raised when the fans go back to macOS, so that an older manual command finishing
    /// later cannot bring back its target and reassert it.
    private(set) var generation = 0

    func isTakingOver(at now: Date = Date()) -> Bool { now < takeoverDeadline }

    mutating func beginTakeover(at now: Date = Date()) {
        takeoverDeadline = now.addingTimeInterval(Self.takeoverWindow)
        reassertions = 0
    }

    /// The fans went back to macOS. `isRequested` is left to the caller.
    mutating func end() {
        generation += 1
        targets.removeAll()
        takeoverDeadline = .distantPast
    }

    /// The fans that macOS took back and their speeds, when another reassertion is allowed
    /// now. Counts it.
    mutating func reassertion(for fans: [FanJSON], at now: Date = Date()) -> [(fan: Int, speed: Int)] {
        guard isTakingOver(at: now), reassertions < Self.maximumReassertions else { return [] }
        let lost = fans.compactMap { fan in fan.isManual ? nil : targets[fan.id].map { (fan: fan.id, speed: $0) } }
        if !lost.isEmpty { reassertions += 1 }
        return lost
    }
}

/// What sleeps. The displays can sleep while the Mac runs; the whole Mac only counts
/// while the fans are returned to macOS for sleep.
struct SleepState: Equatable {
    var displays = false
    var system = false
}
