import SwiftUI
import Charts

struct TempHistoryChartView: View, Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.timeBucket == rhs.timeBucket && lhs.sensors == rhs.sensors && lhs.hasFans == rhs.hasFans && lhs.history == rhs.history }

    /// Read in `body`, so that the chart follows appearance changes although
    /// its history and available hardware are unchanged.
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    private let summaryLabelWidth: CGFloat = 74

    enum ChartSeries: Hashable {
        case sensor(TriggerRule.SensorType)
        case fanTarget
    }

    private enum TimeWindow: String, CaseIterable, Identifiable {
        case thirtyMinutes
        case oneHour
        case twoHours
        case twelveHours
        case twentyFourHours

        var id: String { rawValue }

        var interval: TimeInterval {
            switch self {
            case .thirtyMinutes: return 30 * 60
            case .oneHour: return 60 * 60
            case .twoHours: return 2 * 60 * 60
            case .twelveHours: return 12 * 60 * 60
            case .twentyFourHours: return 24 * 60 * 60
            }
        }

        var label: String {
            switch self {
            case .thirtyMinutes: return L10n.text("Last 30 min")
            case .oneHour: return L10n.text("Last hour")
            case .twoHours: return L10n.text("Last 2 hours")
            case .twelveHours: return L10n.text("Last 12 hours")
            case .twentyFourHours: return L10n.text("Last 24 hours")
            }
        }
    }

    let history: [TempRecord]
    let sensors: Set<TriggerRule.SensorType>
    let hasFans: Bool
    let timeBucket: Int

    // Only the two small cursor consumers observe movement. The chart and
    // its axes keep their identity even with thousands of visible samples.
    final class Cursor: ObservableObject {
        @Published private(set) var time: Date?
        func move(to next: Date?) {
            if time != next { time = next }
        }
    }

    private struct CursorLayer<Content: View>: View {
        @ObservedObject var cursor: Cursor
        @ViewBuilder let content: (Date?) -> Content
        var body: some View { content(cursor.time) }
    }

    @State private var cursor = Cursor()
    @AppStorage("temperatureHistoryDisplayWindow") private var timeWindowRawValue = TimeWindow.twoHours.rawValue
    @AppStorage("showCPUHistory") private var showCPUHistory = true
    @AppStorage("showGPUHistory") private var showGPUHistory = true
    @AppStorage("showBatteryHistory") private var showBatteryHistory = true
    @AppStorage("showFanTargetHistory") private var showFanTargetHistory = true

    struct ChartPoint: Identifiable {
        struct ID: Hashable { let record: UUID; let series: ChartSeries }
        let id: ID
        let series: ChartSeries
        var seriesKey: String {
            switch series {
            case .sensor(let sensor): return sensor.rawValue
            case .fanTarget: return "fanTarget"
            }
        }
        let time: Date
        let value: Double
    }

    private var selectedTimeWindow: TimeWindow {
        TimeWindow(rawValue: timeWindowRawValue) ?? .twoHours
    }

    private var selectedSensors: [TriggerRule.SensorType] {
        var sensors: [TriggerRule.SensorType] = []
        if showCPUHistory { sensors.append(.cpu) }
        if showGPUHistory { sensors.append(.gpu) }
        if showBatteryHistory { sensors.append(.battery) }
        return sensors.filter { self.sensors.contains($0) }
    }

    // Creating a formatter is slow, and one is needed for every movement of the pointer.
    private static let timeFormatter = formatter("HH:mm")
    private static let dayTimeFormatter = formatter("MMM d HH:mm")

    private static func formatter(_ template: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter
    }

    private func timeText(_ time: Date) -> String {
        (selectedTimeWindow == .twentyFourHours ? Self.dayTimeFormatter : Self.timeFormatter).string(from: time)
    }

    private func seriesName(_ series: ChartSeries) -> String {
        switch series {
        case .sensor(let sensor): return sensor.displayName
        case .fanTarget: return L10n.text("Fan target")
        }
    }

    private func seriesColor(_ series: ChartSeries) -> Color {
        switch series {
        case .sensor(let sensor): return sensor.color
        case .fanTarget: return Color(nsColor: FanPalette.blue)
        }
    }

    // Hover changes frequently. Build the rolling window only when its input
    // changes and keep the original points for exact inspection.
    @State private var cache = HistoryCache()

    final class HistoryCache {
        private var history: [TempRecord] = []
        private var selection: [ChartSeries] = []
        private var interval: TimeInterval = 0
        private(set) var end = Date.distantPast
        private(set) var points: [ChartSeries: [ChartPoint]] = [:]
        private(set) var marks: [ChartSeries: [ChartPoint]] = [:]
        private(set) var maximum = 105.0

        func prepare(_ records: [TempRecord], series: [ChartSeries], duration: TimeInterval, now: Date) {
            guard records != history || series != selection || duration != interval ||
                    Int(now.timeIntervalSince1970 / 30) != Int(end.timeIntervalSince1970 / 30) || now < end else { return }
            history = records
            selection = series
            interval = duration
            end = now
            let start = now.addingTimeInterval(-duration)
            points.removeAll(keepingCapacity: true)
            maximum = 105
            // Records are in timestamp order: skip everything before the window at once.
            var low = 0, high = records.count
            while low < high {
                let mid = (low + high) / 2
                if records[mid].timestamp < start { low = mid + 1 } else { high = mid }
            }
            for record in records[low...] {
                guard record.timestamp <= now else { continue }
                for kind in series {
                    let value: Double?
                    switch kind {
                    case .sensor(.cpu): value = record.cpu
                    case .sensor(.gpu): value = record.gpu
                    case .sensor(.battery): value = record.battery
                    case .fanTarget: value = record.fanTargetPercent.flatMap { (0...100).contains($0) ? $0 : nil }
                    }
                    guard let value else { continue }
                    points[kind, default: []].append(ChartPoint(id: .init(record: record.id, series: kind),
                        series: kind, time: record.timestamp, value: value))
                    maximum = max(maximum, value)
                }
            }
            maximum = ceil(maximum / 5) * 5
            // TempHistoryStore sorts on load and appends in timestamp order.
            marks = points.mapValues(Self.envelope)
        }

        // Preserve the first/last sample and both extrema in chronological order.
        private static func envelope(_ values: [ChartPoint]) -> [ChartPoint] {
            guard values.count > 480 else { return values }
            var result = [values[0]]
            let step = (values.count - 2 + 238) / 239
            for start in stride(from: 1, to: values.count - 1, by: step) {
                var low = start, high = start
                for index in start..<min(start + step, values.count - 1) {
                    if values[index].value < values[low].value { low = index }
                    if values[index].value >= values[high].value { high = index }
                }
                result.append(values[min(low, high)])
                if low != high { result.append(values[max(low, high)]) }
            }
            result.append(values[values.count - 1])
            return result
        }

        static func nearest(_ values: [ChartPoint], to time: Date) -> ChartPoint? {
            guard !values.isEmpty else { return nil }
            var low = 0, high = values.count
            while low < high {
                let mid = (low + high) / 2
                if values[mid].time < time { low = mid + 1 } else { high = mid }
            }
            if low == 0 { return values.first }
            if low == values.count { return values.last }
            let before = values[low - 1], after = values[low]
            return time.timeIntervalSince(before.time) <= after.time.timeIntervalSince(time) ? before : after
        }
    }

    var body: some View {
        let _ = colorScheme
        let highContrast = contrast == .increased
        // The graph is a rolling window ending at the present moment, rather
        // than a calendar-day view beginning at midnight.
        let displayedSeries = selectedSensors.map(ChartSeries.sensor)
            + (hasFans && showFanTargetHistory ? [.fanTarget] : [])
        let _ = cache.prepare(history, series: displayedSeries, duration: selectedTimeWindow.interval, now: Date())
        let now = cache.end
        let windowStart = now.addingTimeInterval(-selectedTimeWindow.interval)
        let pointsBySeries = cache.points
        let marks = cache.marks
        let chartScaleMaximum = cache.maximum

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(hasFans ? LocalizedStringKey("Temperature & fan target history") : "Temperature history")
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer()

                Picker("History duration", selection: $timeWindowRawValue) {
                    ForEach(TimeWindow.allCases) { window in
                        Text(window.label).tag(window.rawValue)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .help(L10n.text("Choose the rolling time range shown in the graph"))
            }

            HStack(spacing: 10) {
                Color.clear.frame(width: summaryLabelWidth, height: 1)
                if sensors.contains(.cpu) {
                    sensorToggle(.cpu, isOn: $showCPUHistory)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                }
                if sensors.contains(.gpu) {
                    sensorToggle(.gpu, isOn: $showGPUHistory)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                }
                if sensors.contains(.battery) {
                    sensorToggle(.battery, isOn: $showBatteryHistory)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                }
                if hasFans {
                    fanTargetToggle
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                }
            }
            // Match the inset of the value rows below so the columns line up.
            .padding(.horizontal, 8)

            if selectedSensors.isEmpty && !(hasFans && showFanTargetHistory) {
                emptyState(
                    icon: "chart.xyaxis.line",
                    message: "Select one or more series to display their history."
                )
            } else if pointsBySeries.isEmpty {
                emptyState(
                    icon: "chart.xyaxis.line",
                    message: "No temperature data recorded in this time range yet."
                )
            } else {
                CursorLayer(cursor: cursor) { hoveredTime in
                    let inspectionPoints = displayedSeries.compactMap { kind -> ChartPoint? in
                        guard let values = pointsBySeries[kind] else { return nil }
                        guard let hoveredTime else { return values.last }
                        return HistoryCache.nearest(values, to: hoveredTime)
                    }
                    HStack(spacing: 10) {
                        Text(verbatim: hoveredTime.map(timeText) ?? L10n.text("Now"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(width: summaryLabelWidth, alignment: .leading)

                        if sensors.contains(.cpu) {
                            inspectionColumn(for: .sensor(.cpu), in: inspectionPoints)
                        }
                        if sensors.contains(.gpu) {
                            inspectionColumn(for: .sensor(.gpu), in: inspectionPoints)
                        }
                        if sensors.contains(.battery) {
                            inspectionColumn(for: .sensor(.battery), in: inspectionPoints)
                        }
                        if hasFans {
                            inspectionColumn(for: .fanTarget, in: inspectionPoints)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.primary.opacity(0.06))
                .cornerRadius(6)

                HStack(spacing: 10) {
                    Text("Range")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(width: summaryLabelWidth, alignment: .leading)
                    if sensors.contains(.cpu) {
                        periodRangeColumn(for: .sensor(.cpu), points: marks[.sensor(.cpu)])
                    }
                    if sensors.contains(.gpu) {
                        periodRangeColumn(for: .sensor(.gpu), points: marks[.sensor(.gpu)])
                    }
                    if sensors.contains(.battery) {
                        periodRangeColumn(for: .sensor(.battery), points: marks[.sensor(.battery)])
                    }
                    if hasFans {
                        periodRangeColumn(for: .fanTarget, points: marks[.fanTarget])
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.035))
                .cornerRadius(6)

                Text(hasFans ? LocalizedStringKey("Shared scale: temperature in °C; blue fan target in % (limited to 100%).") : "Temperature in °C")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                historyChart(marks)
                .chartXScale(domain: windowStart...now)
                .chartYScale(domain: 0.0...chartScaleMaximum)
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 6)) { _ in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.8))
                            .foregroundStyle(Color.primary.opacity(highContrast ? 0.28 : 0.14))
                        AxisTick(stroke: StrokeStyle(lineWidth: 0.8))
                            .foregroundStyle(Color.primary.opacity(highContrast ? 0.35 : 0.18))
                        AxisValueLabel(format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute())
                            .foregroundStyle(Color.secondary)
                            .font(.system(size: 10))
                    }
                }
                .chartYAxis {
                    AxisMarks(values: .stride(by: 5)) { value in
                        if let temperature = value.as(Double.self) {
                            let roundedTemperature = Int(temperature.rounded())
                            let isMajor = roundedTemperature.isMultiple(of: 10)
                            AxisGridLine(stroke: StrokeStyle(lineWidth: isMajor ? 0.9 : 0.4))
                                .foregroundStyle(Color.primary.opacity(isMajor ? (highContrast ? 0.32 : 0.18) : (highContrast ? 0.16 : 0.08)))
                            if isMajor {
                                AxisTick(stroke: StrokeStyle(lineWidth: 0.9))
                                    .foregroundStyle(Color.primary.opacity(highContrast ? 0.38 : 0.22))
                                AxisValueLabel {
                                    Text(verbatim: String(format: "%.0f", temperature))
                                        .foregroundColor(.secondary)
                                        .font(.system(size: 10))
                                        .padding(.leading, 3)
                                }
                            }
                        }
                    }
                }
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        let plotFrame: CGRect = {
                            if #available(macOS 14.0, *), let anchor = proxy.plotFrame {
                                return geometry[anchor]
                            }
                            return geometry[proxy.plotAreaFrame]
                        }()
                        CursorLayer(cursor: cursor) { time in
                            if let time, let x = proxy.position(forX: time) {
                                Path { path in
                                    path.move(to: CGPoint(x: x + plotFrame.minX, y: plotFrame.minY))
                                    path.addLine(to: CGPoint(x: x + plotFrame.minX, y: plotFrame.maxY))
                                }
                                .stroke(Color.primary.opacity(highContrast ? 0.45 : 0.25),
                                        style: StrokeStyle(lineWidth: 1, dash: [4]))
                                ForEach(displayedSeries, id: \.self) { kind in
                                    if let point = HistoryCache.nearest(pointsBySeries[kind] ?? [], to: time),
                                       let px = proxy.position(forX: point.time),
                                       let py = proxy.position(forY: point.value) {
                                        Circle().fill(seriesColor(kind))
                                            .frame(width: 9, height: 9)
                                            .position(x: px + plotFrame.minX, y: py + plotFrame.minY)
                                    }
                                }
                            }
                        }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        Rectangle()
                            .fill(Color.clear)
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { value in
                                        updateHoveredTime(at: value.location.x, in: plotFrame, using: proxy, from: pointsBySeries)
                                    }
                                    .onEnded { _ in
                                        cursor.move(to: nil)
                                    }
                            )
                            .onContinuousHover { phase in
                                switch phase {
                                case .active(let location):
                                    updateHoveredTime(at: location.x, in: plotFrame, using: proxy, from: pointsBySeries)
                                case .ended:
                                    cursor.move(to: nil)
                                }
                            }
                    }
                }
                .frame(height: 240)
            }
        }
        .card()
        .onChange(of: displayedSeries) { _ in
            cursor.move(to: nil)
        }
        .onChange(of: timeWindowRawValue) { _ in
            cursor.move(to: nil)
        }
    }

    private func sensorToggle(_ sensor: TriggerRule.SensorType, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            seriesLabel(sensor.displayName, icon: sensor.icon, color: sensor.color)
        }
        .toggleStyle(CheckboxToggleStyle())
        .help(L10n.format("Show %@ temperature in the graph", sensor.displayName))
    }

    /// `if #available` lives in a `ViewBuilder`: the Chart builder of older SDKs
    /// (CI) has no `buildLimitedAvailability`, so the check cannot sit inside `Chart`.
    @ViewBuilder
    private func historyChart(_ marks: [ChartSeries: [ChartPoint]]) -> some View {
        if #available(macOS 15, *) {
            Chart {
                // One vectorized plot per series instead of a SwiftUI mark per sample.
                ForEach(selectedSensors, id: \.self) { sensor in
                    LinePlot(marks[.sensor(sensor)] ?? [],
                             x: .value("Time", \.time),
                             y: .value(Text(sensor.displayName), \.value),
                             series: .value("Series", \.seriesKey))
                        .foregroundStyle(sensor.color)
                        .interpolationMethod(.monotone)
                }
                if hasFans && showFanTargetHistory {
                    LinePlot(marks[.fanTarget] ?? [],
                             x: .value("Time", \.time),
                             y: .value("Fan target", \.value),
                             series: .value("Series", \.seriesKey))
                        .foregroundStyle(Color(nsColor: FanPalette.blue))
                        .lineStyle(StrokeStyle(lineWidth: 2.2))
                        .interpolationMethod(.stepCenter)
                }
            }
        } else {
            Chart {
                ForEach(selectedSensors, id: \.self) { sensor in
                    ForEach(marks[.sensor(sensor)] ?? []) { point in
                        LineMark(
                            x: .value(L10n.text("Time"), point.time),
                            y: .value(L10n.text("Temperature"), point.value),
                            series: .value(L10n.text("Sensor"), sensor.displayName)
                        )
                        .foregroundStyle(sensor.color)
                        .interpolationMethod(.monotone)
                    }
                }

                if hasFans && showFanTargetHistory {
                    ForEach(marks[.fanTarget] ?? []) { point in
                        LineMark(
                            x: .value(L10n.text("Time"), point.time),
                            y: .value(L10n.text("Fan target"), point.value),
                            series: .value(L10n.text("Series"), L10n.text("Fan target"))
                        )
                        .foregroundStyle(Color(nsColor: FanPalette.blue))
                        .lineStyle(StrokeStyle(lineWidth: 2.2))
                        .interpolationMethod(.stepCenter)
                    }
                }
            }
        }
    }

    private var fanTargetToggle: some View {
        Toggle(isOn: $showFanTargetHistory) {
            seriesLabel(L10n.text("Fan target"), icon: "fanblades", color: Color(nsColor: FanPalette.blue))
        }
        .toggleStyle(CheckboxToggleStyle())
        .help(L10n.text("Show the highest requested fan speed as a percentage"))
    }

    /// Only the icon is coloured: small text in these colours is hard to read on a light
    /// background.
    private func seriesLabel(_ title: String, icon: String, color: Color) -> some View {
        // Tighter than a `Label`, which would truncate the longer names in a narrow window.
        HStack(spacing: 4) {
            Image(systemName: icon)
                .foregroundStyle(color)
                .accessibilityHidden(true)
            Text(verbatim: title)
        }
        .font(.system(size: 11, weight: .semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.75)
    }

    private func emptyState(icon: String, message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 18))
                .foregroundColor(.secondary)
                .accessibilityHidden(true)
            Text(L10n.text(message))
                .font(.system(size: 12))
                .foregroundColor(.secondary)
        }
        .frame(height: 72)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
    }

    private func inspectionValue(_ point: ChartPoint) -> some View {
        columnValue(
            String(format: point.series == .fanTarget ? "%.1f%%" : "%.1f°C", point.value),
            series: point.series
        )
    }

    /// The checkboxes above already name the columns. Repeating the names here would
    /// truncate the values in a narrow window, so they are only spoken.
    private func columnValue(_ value: String, series: ChartSeries) -> some View {
        Text(verbatim: value)
            .font(.system(size: 11, weight: .semibold))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .accessibilityLabel(seriesName(series))
            .accessibilityValue(value)
    }

    private func inspectionColumn(for series: ChartSeries, in points: [ChartPoint]) -> some View {
        Group {
            if let point = points.first(where: { $0.series == series }) {
                inspectionValue(point)
            } else {
                Color.clear
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }

    private func periodRangeColumn(for series: ChartSeries, points: [ChartPoint]?) -> some View {
        Group {
            if let points, !points.isEmpty {
                periodRange(series: series, points: points)
            } else {
                Color.clear
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }

    private func periodRange(series: ChartSeries, points: [ChartPoint]) -> some View {
        let minimum = points.map(\.value).min() ?? 0
        let maximum = points.map(\.value).max() ?? 0
        let unit = series == .fanTarget ? "%" : "°C"

        return columnValue(String(format: "%.1f–%.1f%@", minimum, maximum, unit), series: series)
    }

    private func updateHoveredTime(
        at xPosition: CGFloat,
        in plotFrame: CGRect,
        using proxy: ChartProxy,
        from points: [ChartSeries: [ChartPoint]]
    ) {
        let plotX = xPosition - plotFrame.origin.x
        guard plotX >= 0, plotX <= plotFrame.width,
              let date: Date = proxy.value(atX: plotX) else {
            cursor.move(to: nil)
            return
        }
        let nearest = points.values.compactMap { HistoryCache.nearest($0, to: date) }.min {
            abs($0.time.timeIntervalSince(date)) < abs($1.time.timeIntervalSince(date))
        }?.time
        cursor.move(to: nearest)
    }
}

#if DEBUG
#Preview("One hour") {
    FannerPreview(.dual) { model in
        let data = model.windowReadings.dashboard
        TempHistoryChartView(history: data.history, sensors: data.sensors,
                             hasFans: model.hasFans, timeBucket: data.timeBucket).padding()
    }.frame(width: 700, height: 420)
}

#Preview("Empty") {
    FannerPreview(.loading) { model in
        let data = model.windowReadings.dashboard
        TempHistoryChartView(history: data.history, sensors: data.sensors,
                             hasFans: model.hasFans, timeBucket: data.timeBucket).padding()
    }.frame(width: 700, height: 420)
}

#Preview("Sensors only") {
    FannerPreview(.fanless) { model in
        let data = model.windowReadings.dashboard
        TempHistoryChartView(history: data.history, sensors: data.sensors,
                             hasFans: model.hasFans, timeBucket: data.timeBucket).padding()
    }.frame(width: 700, height: 420)
}

#endif
