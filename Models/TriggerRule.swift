import Foundation

// MARK: - Fan Curve

/// One draggable point of a fan curve: at `temp` °C, request `speed` percent.
struct CurvePoint: Identifiable, Codable, Hashable {
    var id = UUID()
    var temp: Double
    var speed: Double

    init(id: UUID = UUID(), temp: Double, speed: Double) {
        self.id = id
        self.temp = temp
        self.speed = speed
    }
}

/// Editing constraints and evaluation for a list of curve points. Points are always
/// ordered by temperature and speed never falls as temperature rises.
enum FanCurve {
    static let tempRange: ClosedRange<Double> = 20...100
    static let speedRange: ClosedRange<Double> = 0...100
    static let minimumTempGap = 2.0
    static let pointCount = 2...8
    static let maximumStoredPoints = 64

    enum Interpolation: String, Codable, CaseIterable, Hashable {
        /// Speed changes gradually between two points.
        case linear
        /// Each point starts a temperature range with one constant speed.
        case stepped
    }

    enum Preset: String, CaseIterable, Identifiable {
        case quiet = "Quiet"
        case balanced = "Balanced"
        case performance = "Performance"
        case maximumCooling = "Maximum cooling"

        var id: String { rawValue }

        var points: [CurvePoint] {
            let values: [(Double, Double)]
            switch self {
            case .quiet: values = [(60, 0), (72, 20), (84, 50), (94, 100)]
            case .balanced: values = [(50, 10), (62, 30), (75, 60), (88, 100)]
            case .performance: values = [(45, 25), (55, 45), (68, 75), (80, 100)]
            case .maximumCooling: values = [(35, 50), (50, 75), (62, 100)]
            }
            return values.map { CurvePoint(temp: $0.0, speed: $0.1) }
        }
    }

    /// Requested speed at `temp`, or nil below the first point, where the curve makes
    /// no request and macOS stays in charge.
    static func speed(at temp: Double, points: [CurvePoint], interpolation: Interpolation) -> Double? {
        guard let first = points.first, let last = points.last, temp >= first.temp else { return nil }
        guard temp < last.temp,
              let upper = points.firstIndex(where: { $0.temp > temp }), upper > 0 else {
            return last.speed
        }
        let low = points[upper - 1]
        let high = points[upper]
        switch interpolation {
        case .stepped:
            return low.speed
        case .linear:
            return low.speed + (temp - low.temp) / (high.temp - low.temp) * (high.speed - low.speed)
        }
    }

    /// Repairs stored or imported points so that evaluation never divides by zero and
    /// never lowers the fans while the Mac gets hotter. Returns nil when unusable.
    static func sanitized(_ points: [CurvePoint]) -> [CurvePoint]? {
        // The editor makes at most eight. A list far longer can only come from an edited
        // file, and would cost time on every reading and drawing.
        guard points.count <= maximumStoredPoints else { return nil }
        var result: [CurvePoint] = []
        for point in points.filter({ $0.temp.isFinite && $0.speed.isFinite }).sorted(by: { $0.temp < $1.temp }) {
            var point = point
            point.temp = point.temp.clamped(to: tempRange)
            point.speed = point.speed.clamped(to: speedRange)
            if let previous = result.last {
                guard point.temp > previous.temp else {
                    result[result.count - 1].speed = max(previous.speed, point.speed)
                    continue
                }
                point.speed = max(point.speed, previous.speed)
            }
            result.append(point)
        }
        return result.count >= pointCount.lowerBound ? result : nil
    }

    /// Moves one point, stopping at its neighbours so the order cannot change.
    static func move(_ id: UUID, temp: Double, speed: Double, in points: [CurvePoint]) -> [CurvePoint] {
        guard let index = points.firstIndex(where: { $0.id == id }) else { return points }
        var result = points
        let previous = index > 0 ? points[index - 1] : nil
        let next = index < points.count - 1 ? points[index + 1] : nil

        let lowTemp = previous.map { $0.temp + minimumTempGap } ?? tempRange.lowerBound
        let highTemp = next.map { $0.temp - minimumTempGap } ?? tempRange.upperBound
        if lowTemp <= highTemp {
            result[index].temp = temp.rounded().clamped(to: lowTemp...highTemp)
        }
        let lowSpeed = previous?.speed ?? speedRange.lowerBound
        let highSpeed = next?.speed ?? speedRange.upperBound
        if lowSpeed <= highSpeed {
            result[index].speed = speed.rounded().clamped(to: lowSpeed...highSpeed)
        }
        return result
    }

    /// Adds a point near `temp`; returns nil when there is no room for it.
    static func insert(temp: Double, speed: Double, in points: [CurvePoint]) -> [CurvePoint]? {
        guard points.count < pointCount.upperBound else { return nil }
        let temp = temp.rounded().clamped(to: tempRange)
        guard points.allSatisfy({ abs($0.temp - temp) >= minimumTempGap }) else { return nil }
        let index = points.firstIndex { $0.temp > temp } ?? points.count
        let low = index > 0 ? points[index - 1].speed : speedRange.lowerBound
        let high = index < points.count ? points[index].speed : speedRange.upperBound
        var result = points
        result.insert(CurvePoint(temp: temp, speed: speed.rounded().clamped(to: low...max(low, high))), at: index)
        return result
    }

    /// Adds a stage in the widest free interval, including the space above the last point.
    static func insertInWidestGap(_ points: [CurvePoint]) -> [CurvePoint]? {
        guard let first = points.first, let last = points.last else { return nil }
        var bounds = zip(points, points.dropFirst()).map { ($0, $1) }
        bounds.append((last, CurvePoint(temp: tempRange.upperBound, speed: speedRange.upperBound)))
        bounds.append((CurvePoint(temp: tempRange.lowerBound, speed: speedRange.lowerBound), first))
        // Prefer splitting the curve itself; its outer ends are used only when it is full.
        let inner = bounds.dropLast(2).max { $0.1.temp - $0.0.temp < $1.1.temp - $1.0.temp }
        let outer = bounds.suffix(2).max { $0.1.temp - $0.0.temp < $1.1.temp - $1.0.temp }
        for gap in [inner, outer].compactMap({ $0 }) {
            if let result = insert(
                temp: (gap.0.temp + gap.1.temp) / 2,
                speed: (gap.0.speed + gap.1.speed) / 2,
                in: points
            ) {
                return result
            }
        }
        return nil
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

// MARK: - Auto-Trigger Rules Model
struct TriggerRule: Identifiable, Codable, Hashable {
    var id = UUID()
    var isEnabled: Bool = true
    var sensor: SensorType = .cpu
    var ruleType: RuleType = .threshold

    // Single threshold
    var thresholdTemp: Double = 45.0
    var targetSpeedPercent: Double = 50.0

    // Fan curve
    var points: [CurvePoint] = FanCurve.Preset.balanced.points
    var interpolation: FanCurve.Interpolation = .linear

    enum SensorType: String, Codable, CaseIterable, Hashable {
        case cpu = "CPU"
        case gpu = "GPU"
        case battery = "Battery"
    }

    enum RuleType: String, Codable, CaseIterable {
        case threshold = "Threshold"
        // The stored value predates multi-point curves and is kept so that rules can be
        // read by both older and newer versions.
        case curve = "Min/Max Curve"
    }

    init(
        id: UUID = UUID(),
        isEnabled: Bool = true,
        sensor: SensorType = .cpu,
        ruleType: RuleType = .threshold,
        thresholdTemp: Double = 45.0,
        targetSpeedPercent: Double = 50.0,
        points: [CurvePoint] = FanCurve.Preset.balanced.points,
        interpolation: FanCurve.Interpolation = .linear
    ) {
        self.id = id
        self.isEnabled = isEnabled
        self.sensor = sensor
        self.ruleType = ruleType
        self.thresholdTemp = thresholdTemp
        self.targetSpeedPercent = targetSpeedPercent
        self.points = points
        self.interpolation = interpolation
    }

    enum CodingKeys: String, CodingKey {
        case id, isEnabled, sensor, thresholdTemp, targetSpeedPercent, ruleType
        case points, interpolation
        // Two-point curve of version 2.0 and earlier.
        case minTemp, maxTemp, minSpeedPercent, maxSpeedPercent
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        sensor = try container.decodeIfPresent(SensorType.self, forKey: .sensor) ?? .cpu
        thresholdTemp = try container.decodeIfPresent(Double.self, forKey: .thresholdTemp) ?? 45.0
        targetSpeedPercent = try container.decodeIfPresent(Double.self, forKey: .targetSpeedPercent) ?? 50.0
        thresholdTemp = thresholdTemp.isFinite ? min(max(thresholdTemp, 30), 95) : 45
        targetSpeedPercent = targetSpeedPercent.isFinite ? min(max(targetSpeedPercent, 0), 100) : 50
        ruleType = try container.decodeIfPresent(RuleType.self, forKey: .ruleType) ?? .threshold
        interpolation = (try? container.decodeIfPresent(FanCurve.Interpolation.self, forKey: .interpolation)) ?? .linear

        let stored = (try? container.decodeIfPresent([CurvePoint].self, forKey: .points)) ?? []
        if let curve = FanCurve.sanitized(stored) {
            points = curve
        } else {
            let legacy = [
                CurvePoint(
                    temp: try container.decodeIfPresent(Double.self, forKey: .minTemp) ?? 40.0,
                    speed: try container.decodeIfPresent(Double.self, forKey: .minSpeedPercent) ?? 20.0
                ),
                CurvePoint(
                    temp: try container.decodeIfPresent(Double.self, forKey: .maxTemp) ?? 80.0,
                    speed: try container.decodeIfPresent(Double.self, forKey: .maxSpeedPercent) ?? 100.0
                )
            ]
            points = FanCurve.sanitized(legacy) ?? FanCurve.Preset.balanced.points
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(isEnabled, forKey: .isEnabled)
        try container.encode(sensor, forKey: .sensor)
        try container.encode(thresholdTemp, forKey: .thresholdTemp)
        try container.encode(targetSpeedPercent, forKey: .targetSpeedPercent)
        try container.encode(ruleType, forKey: .ruleType)
        try container.encode(points, forKey: .points)
        try container.encode(interpolation, forKey: .interpolation)
        // Closest two-point equivalent, for a downgrade to version 2.0.
        if let first = points.first, let last = points.last {
            try container.encode(first.temp, forKey: .minTemp)
            try container.encode(last.temp, forKey: .maxTemp)
            try container.encode(first.speed, forKey: .minSpeedPercent)
            try container.encode(last.speed, forKey: .maxSpeedPercent)
        }
    }

    /// Speed requested by this rule at `temp`, or nil while its condition is not met.
    func requestedSpeed(at temp: Double) -> Double? {
        switch ruleType {
        case .threshold:
            return temp >= thresholdTemp ? targetSpeedPercent : nil
        case .curve:
            return FanCurve.speed(at: temp, points: points, interpolation: interpolation)
        }
    }
}

// MARK: - Combining Rules

enum RulePolicy: String, Codable, CaseIterable, Identifiable {
    /// Every matching rule is considered and the fastest request is used.
    case highest
    /// Rules are read from top to bottom and the first match is used.
    case firstMatch

    var id: String { rawValue }
}

enum RuleEvaluator {
    /// Requests at or above this level are treated as thermal protection: they skip
    /// response smoothing and cannot be hidden by a higher-priority rule.
    static let emergencyPercent = 90.0

    struct Decision: Equatable {
        let ruleID: UUID
        let percent: Double
    }

    /// Whether macOS has to take over because the sensor that last asked for a speed is
    /// gone. That alone is no sign of cooling. But Apple Silicon powers down an idle GPU,
    /// whose sensors then stop responding for a while. As long as the CPU is readable and
    /// another rule still asks for a speed, that rule takes over; giving the fans to macOS
    /// would stop them.
    static func mustRelease(
        drivingSensor: TriggerRule.SensorType,
        temperatures: [TriggerRule.SensorType: Double],
        hasDemand: Bool
    ) -> Bool {
        guard temperatures[drivingSensor] == nil else { return false }
        return temperatures[.cpu] == nil || !hasDemand
    }

    static func decide(
        rules: [TriggerRule],
        temperatures: [TriggerRule.SensorType: Double],
        policy: RulePolicy
    ) -> Decision? {
        let matches = rules.compactMap { rule -> Decision? in
            guard rule.isEnabled,
                  let temperature = temperatures[rule.sensor],
                  // 0 % means "leave it to macOS", so such a rule must not hide the others.
                  let percent = rule.requestedSpeed(at: temperature), percent > 0 else { return nil }
            return Decision(ruleID: rule.id, percent: percent)
        }
        // `max(by:)` keeps the last of equal elements; the earlier rule should be credited.
        let highest = matches.reversed().max { $0.percent < $1.percent }
        switch policy {
        case .highest:
            return highest
        case .firstMatch:
            if let highest, highest.percent >= emergencyPercent { return highest }
            return matches.first
        }
    }
}
