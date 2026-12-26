import Foundation

/// Pure response state; callers supply time so wake and timing behavior are testable.
struct ThermalController {
    var filteredRuleTargetPercent: Double?
    var deadbandedRuleTargetPercent: Double?
    var lastRuleEvaluationDate: Date?
    var heldControlTemperatures: [TriggerRule.SensorType: Double] = [:]
    var pendingCoolingTargetPercent: Double?
    var coolingConfirmationStartDate: Date?
    var maximumCommandRiseRatePercentPerSecond = 6.0
    var maximumCommandFallRatePercentPerSecond = 3.0
    var coolingTemperatureHysteresis = 5.0
    var minimumCommandChangePercent = 4.0
    var coolingConfirmationSeconds = 8.0
    let emergencyBypassPercent = RuleEvaluator.emergencyPercent
    mutating func resetRuleResponse() {
        filteredRuleTargetPercent = nil
        deadbandedRuleTargetPercent = nil
        lastRuleEvaluationDate = nil
        heldControlTemperatures.removeAll()
        clearCoolingConfirmation()
    }

    /// Lets temperature increases through immediately, but holds the last accepted
    /// temperature while cooling until it has fallen by the selected deadband. This
    /// avoids small sensor fluctuations repeatedly reducing and restoring fan demand.
    mutating func temperatureForFanControl(
        _ temperature: Double,
        sensor: TriggerRule.SensorType
    ) -> Double {
        guard let heldTemperature = heldControlTemperatures[sensor] else {
            heldControlTemperatures[sensor] = temperature
            return temperature
        }

        let hysteresis = max(coolingTemperatureHysteresis, 0)
        if temperature >= heldTemperature || temperature <= heldTemperature - hysteresis {
            heldControlTemperatures[sensor] = temperature
            return temperature
        }

        return heldTemperature
    }

    /// Ignores small demand changes before they reach the command-rate limiter.
    /// Downward changes also need a sustained lower thermal demand, which avoids
    /// releasing fan speed for a short-lived dip in CPU or GPU power.
    mutating func deadbandedRuleTarget(toward desiredPercent: Double, now: Date) -> Double {
        guard let previous = deadbandedRuleTargetPercent else {
            deadbandedRuleTargetPercent = desiredPercent
            clearCoolingConfirmation()
            return desiredPercent
        }

        if desiredPercent >= emergencyBypassPercent {
            deadbandedRuleTargetPercent = desiredPercent
            clearCoolingConfirmation()
            return desiredPercent
        }

        let change = desiredPercent - previous
        if change >= 0 {
            // A renewed thermal demand cancels any pending cooling release.
            clearCoolingConfirmation()
            if change >= minimumCommandChangePercent {
                deadbandedRuleTargetPercent = desiredPercent
            }
            return deadbandedRuleTargetPercent ?? desiredPercent
        }

        // A thermal recovery that reverses before being confirmed starts the
        // confirmation interval again, even if it remains below the current target.
        if let pendingTarget = pendingCoolingTargetPercent,
           desiredPercent > pendingTarget {
            pendingCoolingTargetPercent = desiredPercent
            coolingConfirmationStartDate = now
        }

        guard desiredPercent == 0 || abs(change) >= minimumCommandChangePercent else {
            clearCoolingConfirmation()
            return previous
        }

        let confirmationInterval = max(coolingConfirmationSeconds, 0)
        guard confirmationInterval > 0 else {
            deadbandedRuleTargetPercent = desiredPercent
            clearCoolingConfirmation()
            return desiredPercent
        }

        if pendingCoolingTargetPercent == nil {
            pendingCoolingTargetPercent = desiredPercent
            coolingConfirmationStartDate = now
            return previous
        }

        pendingCoolingTargetPercent = min(pendingCoolingTargetPercent ?? desiredPercent, desiredPercent)
        guard let startDate = coolingConfirmationStartDate,
              now.timeIntervalSince(startDate) >= confirmationInterval else {
            return previous
        }

        let confirmedTarget = pendingCoolingTargetPercent ?? desiredPercent
        deadbandedRuleTargetPercent = confirmedTarget
        clearCoolingConfirmation()
        return confirmedTarget
    }

    mutating func clearCoolingConfirmation() {
        pendingCoolingTargetPercent = nil
        coolingConfirmationStartDate = nil
    }

    /// Moves the automatic command at a bounded, predictable rate. This is a
    /// slew-rate limiter, rather than a time-constant filter: it gives the same
    /// maximum command change per second for a small or large temperature step.
    /// Heating uses a higher configurable rate than cooling by default, so the
    /// controller can react promptly to load while releasing fan speed gently.
    mutating func filteredRuleTarget(toward request: Double, now: Date, minimumPercent: Double = 0) -> Double {
        // A thermal minimum applies to the command after both filters. Store the
        // clamped result so cooling starts from the speed actually requested.
        let desiredPercent = max(request, minimumPercent)
        defer { lastRuleEvaluationDate = now }

        guard let previous = filteredRuleTargetPercent,
              let previousDate = lastRuleEvaluationDate else {
            // Apply the first demand immediately; this is the conservative choice.
            filteredRuleTargetPercent = desiredPercent
            return desiredPercent
        }

        // Do not delay a high-speed safety request.
        if desiredPercent >= emergencyBypassPercent {
            filteredRuleTargetPercent = desiredPercent
            return desiredPercent
        }

        let elapsed = max(now.timeIntervalSince(previousDate), 0.01)
        let change = desiredPercent - previous
        let maximumRate = change >= 0
            ? maximumCommandRiseRatePercentPerSecond
            : maximumCommandFallRatePercentPerSecond
        let maximumChange = max(maximumRate, 0.1) * elapsed
        let filtered = max(minimumPercent, previous + min(max(change, -maximumChange), maximumChange))

        filteredRuleTargetPercent = filtered
        return filtered
    }
    
    mutating func profileDidChange() {
        deadbandedRuleTargetPercent = nil
        heldControlTemperatures.removeAll()
        clearCoolingConfirmation()
    }
}

struct TemperatureSanitizer {
    var missedReadings: [TriggerRule.SensorType: Int] = [:]
    var rejectedReadings: [TriggerRule.SensorType: Double] = [:]
    func temperatureBounds(for sensor: TriggerRule.SensorType) -> ClosedRange<Double> {
        switch sensor {
        case .cpu, .gpu:
            return 10.0...115.0
        case .battery:
            return 5.0...70.0
        }
    }

    func maximumTemperatureStep(for sensor: TriggerRule.SensorType) -> Double {
        switch sensor {
        case .cpu, .gpu:
            return 25.0
        case .battery:
            return 8.0
        }
    }

    mutating func acceptTemperature(
        _ candidate: Double?,
        previous: Double?,
        sensor: TriggerRule.SensorType
    ) -> Double? {
        guard let candidate,
              candidate.isFinite,
              temperatureBounds(for: sensor).contains(candidate) else {
            // Bridge short gaps only. A value that stays missing must not keep driving
            // the rules; without it macOS gets control back.
            missedReadings[sensor, default: 0] += 1
            return missedReadings[sensor, default: 0] < 10 ? previous : nil
        }
        missedReadings[sensor] = 0

        // Reads are one to three seconds apart. Abrupt values are almost always a bad SMC
        // key or a transient decoding failure, not a real silicon-temperature change.
        // A protection-level rise is accepted at once: a wrong reading only costs a
        // short burst of cooling, a delayed real one an extra interval near the limit.
        if let previous, candidate > previous,
           candidate >= RuleEvaluator.fixedSpeedProtectionTemperature {
            rejectedReadings[sensor] = nil
            return candidate
        }
        if let previous,
           abs(candidate - previous) > maximumTemperatureStep(for: sensor) {
            // A second, similar reading confirms the jump. Otherwise a sudden load could
            // leave the fans following the old temperature for good.
            if let rejected = rejectedReadings[sensor],
               abs(candidate - rejected) <= maximumTemperatureStep(for: sensor) {
                rejectedReadings[sensor] = nil
                return candidate
            }
            rejectedReadings[sensor] = candidate
            return previous
        }
        rejectedReadings[sensor] = nil
        return candidate
    }

}
