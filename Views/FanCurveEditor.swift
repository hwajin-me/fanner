import SwiftUI
import AppKit

// MARK: - Fan Curve Editor

/// Edits a whole fan curve at once: drag points on the graph, or type exact values in
/// the stage table below it. Both show the same points.
struct FanCurveEditor: View {
    @Binding var rule: TriggerRule
    let currentTemp: Double?

    /// Points while a drag is in progress. They are stored when it ends, so the fans do
    /// not follow every intermediate position.
    @State private var draft: [CurvePoint]?
    @State private var selection: UUID?

    private var points: [CurvePoint] { draft ?? rule.points }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("Transition", selection: $rule.interpolation) {
                    Text("Smooth").tag(FanCurve.Interpolation.linear)
                    Text("Steps").tag(FanCurve.Interpolation.stepped)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()

                Spacer()

                Menu("Presets") {
                    ForEach(FanCurve.Preset.allCases) { preset in
                        Button(L10n.text(preset.rawValue)) {
                            draft = nil
                            selection = nil
                            rule.points = preset.points
                        }
                    }
                }
                .fixedSize()
                Button {
                    addStage()
                } label: {
                    Label("Add Stage", systemImage: "plus")
                }
                .fixedSize()
                .disabled(FanCurve.insertInWidestGap(points) == nil)
            }

            FanCurveGraph(
                points: points,
                interpolation: rule.interpolation,
                currentTemp: currentTemp,
                tint: rule.sensor.color,
                selection: $selection,
                onDrag: { id, temp, speed in
                    draft = FanCurve.move(id, temp: temp, speed: speed, in: points)
                },
                onDragEnd: {
                    if let draft { rule.points = draft }
                    draft = nil
                },
                onNudge: { id, temp, speed in
                    guard let point = rule.points.first(where: { $0.id == id }) else { return }
                    update(id, temp: point.temp + temp, speed: point.speed + speed)
                },
                onInsert: { temp, speed in
                    draft = nil
                    if let result = FanCurve.insert(temp: temp, speed: speed, in: rule.points) {
                        // Before storing the result: afterwards no point is new any more.
                        selection = result.first { !rule.points.contains($0) }?.id
                        rule.points = result
                    } else {
                        // Too close to another point, or no room left: say so instead of nothing.
                        NSSound.beep()
                    }
                },
                onDelete: delete
            )
            .frame(height: 230)

            Text("Drag points to shape the curve. Double-click or right-click the graph to add a point; press Delete or right-click a point to remove it. Below the first point, macOS controls the fans.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            stageTable
        }
        .onChange(of: rule.points) { updated in
            if let selection, !updated.contains(where: { $0.id == selection }) {
                self.selection = nil
            }
        }
    }

    private var stageTable: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
            GridRow {
                Text("Stage")
                // A smooth curve has no single speed for a temperature range.
                Text(L10n.text(rule.interpolation == .linear ? "Between" : "Temperature range"))
                Text("From")
                Text("Fan speed")
                Color.clear.frame(width: 1, height: 1)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)

            ForEach(Array(points.enumerated()), id: \.element.id) { index, point in
                GridRow {
                    Button {
                        selection = point.id
                    } label: {
                        Text(verbatim: "\(index + 1)")
                            .fontWeight(.medium)
                            .foregroundStyle(point.id == selection ? rule.sensor.color : .primary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.format("Stage %d", index + 1))
                    .accessibilityAddTraits(point.id == selection ? .isSelected : [])
                    Text(verbatim: rangeText(index))
                        .monospacedDigit()
                        .lineLimit(1)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    valueField(
                        label: "From",
                        value: point.temp,
                        unit: "°C",
                        step: 1
                    ) {
                        selection = point.id
                        update(point.id, temp: $0)
                    }
                    valueField(
                        label: "Fan speed",
                        value: point.speed,
                        unit: "%",
                        step: 5
                    ) {
                        selection = point.id
                        update(point.id, speed: $0)
                    }
                    Button {
                        delete(point.id)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .disabled(points.count <= FanCurve.pointCount.lowerBound)
                    .help("Remove stage")
                    .accessibilityLabel(Text("Remove stage"))
                }
                .font(.callout)
            }
        }
    }

    private func valueField(
        label: LocalizedStringKey,
        value: Double,
        unit: String,
        step: Double,
        commit: @escaping (Double) -> Void
    ) -> some View {
        // `TextField(value:)` stores on Return or focus loss, not on every keystroke.
        let binding = Binding(get: { value }, set: commit)
        return HStack(spacing: 4) {
            TextField(label, value: binding, format: .number.precision(.fractionLength(0)))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(minWidth: 48)
            Text(verbatim: unit)
                .foregroundStyle(.secondary)
                .frame(width: 20, alignment: .leading)
            Stepper(label, onIncrement: { commit(value + step) }, onDecrement: { commit(value - step) })
                .labelsHidden()
                .accessibilityValue(Text(verbatim: "\(Int(value))\(unit)"))
        }
        .fixedSize()
    }

    private func rangeText(_ index: Int) -> String {
        let point = points[index]
        let next = index + 1 < points.count ? points[index + 1] : nil
        let range = next.map { "\(Int(point.temp))–\(Int($0.temp))°C" } ?? "≥ \(Int(point.temp))°C"
        guard rule.interpolation == .linear else { return range }
        guard let next, next.speed != point.speed else { return "\(range): \(Int(point.speed))%" }
        return "\(range): \(Int(point.speed))→\(Int(next.speed))%"
    }

    /// Changes only what was edited. A text field that stores its value late, when it loses
    /// the focus, must not bring back an old value of its neighbour.
    private func update(_ id: UUID, temp: Double? = nil, speed: Double? = nil) {
        draft = nil
        guard let point = rule.points.first(where: { $0.id == id }) else { return }
        rule.points = FanCurve.move(id, temp: temp ?? point.temp, speed: speed ?? point.speed, in: rule.points)
    }

    private func addStage() {
        draft = nil
        if let result = FanCurve.insertInWidestGap(rule.points) {
            selection = result.first { !rule.points.contains($0) }?.id
            rule.points = result
        }
    }

    private func delete(_ id: UUID) {
        draft = nil
        guard rule.points.count > FanCurve.pointCount.lowerBound else { return }
        rule.points.removeAll { $0.id == id }
        if selection == id { selection = nil }
    }
}

// MARK: - Graph

private final class PointerLocation {
    var location: CGPoint?
}

private struct FanCurveGraph: View {
    let points: [CurvePoint]
    let interpolation: FanCurve.Interpolation
    let currentTemp: Double?
    let tint: Color
    @Binding var selection: UUID?
    let onDrag: (UUID, Double, Double) -> Void
    let onDragEnd: () -> Void
    let onNudge: (UUID, Double, Double) -> Void
    let onInsert: (Double, Double) -> Void
    let onDelete: (UUID) -> Void

    @GestureState private var activeDragID: UUID? = nil
    /// Where the pointer last was, for adding a point from the context menu. A plain
    /// reference, so that moving the pointer does not redraw the graph.
    @State private var pointer = PointerLocation()
    @FocusState private var isFocused: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    private let insets = EdgeInsets(top: 12, leading: 38, bottom: 22, trailing: 16)

    var body: some View {
        GeometryReader { geometry in
            let plot = CGRect(
                x: insets.leading,
                y: insets.top,
                width: max(geometry.size.width - insets.leading - insets.trailing, 1),
                height: max(geometry.size.height - insets.top - insets.bottom, 1)
            )
            ZStack {
                grid(plot)
                curve(plot)
                currentMarker(plot)
                Color.clear
                    .contentShape(Rectangle())
                    // Exclusive, because the second click of a double-click would
                    // otherwise clear the selection of the point it has just added.
                    .gesture(
                        SpatialTapGesture(count: 2).onEnded { tap in
                            isFocused = true
                            guard plot.contains(tap.location) else { return }
                            onInsert(temperature(at: tap.location.x, plot), speed(at: tap.location.y, plot))
                        }
                        .exclusively(before: TapGesture().onEnded {
                            isFocused = true
                            selection = nil
                        })
                    )
                    .onContinuousHover(coordinateSpace: .named("fanCurve")) { phase in
                        if case .active(let location) = phase { pointer.location = location }
                    }
                    .contextMenu {
                        Button("Add stage here") {
                            isFocused = true
                            // The pointer left the graph for the menu, so this is where it was opened.
                            guard let location = pointer.location, plot.contains(location) else { return NSSound.beep() }
                            onInsert(temperature(at: location.x, plot), speed(at: location.y, plot))
                        }
                        .disabled(points.count >= FanCurve.pointCount.upperBound)
                    }
                ForEach(Array(points.enumerated()), id: \.element.id) { index, point in
                    handle(point, index: index, plot: plot)
                }
            }
            .coordinateSpace(name: "fanCurve")
        }
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(contrast == .increased ? Color.primary.opacity(0.28) : .clear, lineWidth: 1)
        )
        // The focus ring follows the rounded background instead of cutting its corners.
        .contentShape(.focusEffect, RoundedRectangle(cornerRadius: 12, style: .continuous))
        .focusable()
        .focused($isFocused)
        .onChange(of: activeDragID) { current in
            // Commit and clear any draft even when a drag is cancelled (e.g. Escape or Cmd-Tab).
            if current == nil { onDragEnd() }
        }
        .onExitCommand {
            selection = nil
        }
        .onDeleteCommand {
            if let selection { onDelete(selection) }
        }
        .onMoveCommand { direction in
            guard let id = selection ?? points.first?.id else { return }
            selection = id
            switch direction {
            case .left: onNudge(id, -1, 0)
            case .right: onNudge(id, 1, 0)
            case .up: onNudge(id, 0, 1)
            case .down: onNudge(id, 0, -1)
            @unknown default: break
            }
        }
    }

    // MARK: Coordinates

    private func position(temp: Double, speed: Double, _ plot: CGRect) -> CGPoint {
        let range = FanCurve.tempRange
        return CGPoint(
            x: plot.minX + plot.width * (temp - range.lowerBound) / (range.upperBound - range.lowerBound),
            y: plot.maxY - plot.height * speed / 100
        )
    }

    private func temperature(at x: CGFloat, _ plot: CGRect) -> Double {
        let range = FanCurve.tempRange
        return range.lowerBound + (x - plot.minX) / plot.width * (range.upperBound - range.lowerBound)
    }

    private func speed(at y: CGFloat, _ plot: CGRect) -> Double {
        (plot.maxY - y) / plot.height * 100
    }

    // MARK: Layers

    private func grid(_ plot: CGRect) -> some View {
        let highContrast = contrast == .increased
        return Canvas { context, _ in
            for speed in stride(from: 0.0, through: 100, by: 25) {
                let y = position(temp: 0, speed: speed, plot).y
                context.stroke(
                    Path { $0.move(to: CGPoint(x: plot.minX, y: y)); $0.addLine(to: CGPoint(x: plot.maxX, y: y)) },
                    with: .color(.primary.opacity(speed == 0 ? (highContrast ? 0.4 : 0.2) : (highContrast ? 0.22 : 0.08))),
                    lineWidth: 1
                )
                context.draw(
                    Text(verbatim: "\(Int(speed))%").font(.system(size: 10)).foregroundColor(.secondary),
                    at: CGPoint(x: plot.minX - 6, y: y), anchor: .trailing
                )
            }
            for temp in stride(from: FanCurve.tempRange.lowerBound, through: FanCurve.tempRange.upperBound, by: 10) {
                let x = position(temp: temp, speed: 0, plot).x
                context.stroke(
                    Path { $0.move(to: CGPoint(x: x, y: plot.minY)); $0.addLine(to: CGPoint(x: x, y: plot.maxY)) },
                    with: .color(.primary.opacity(highContrast ? 0.18 : 0.06)), lineWidth: 1
                )
                context.draw(
                    Text(verbatim: "\(Int(temp))°").font(.system(size: 10)).foregroundColor(.secondary),
                    at: CGPoint(x: x, y: plot.maxY + 5), anchor: .top
                )
            }
        }
        .accessibilityHidden(true)
    }

    private func curve(_ plot: CGRect) -> some View {
        let line = FanCurveShape.path(points: points, interpolation: interpolation) { temp, speed in
            position(temp: temp, speed: speed, plot)
        }
        let start = points.first.map { position(temp: $0.temp, speed: 0, plot) } ?? .zero
        var area = line
        area.addLine(to: CGPoint(x: plot.maxX, y: plot.maxY))
        area.addLine(to: start)
        area.closeSubpath()

        return ZStack {
            area.fill(LinearGradient(colors: [tint.opacity(0.22), tint.opacity(0.03)], startPoint: .top, endPoint: .bottom))
            line.stroke(tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            if start.x - plot.minX > 60 {
                Text(verbatim: "macOS")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .position(x: (plot.minX + start.x) / 2, y: plot.maxY - 12)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func currentMarker(_ plot: CGRect) -> some View {
        if let currentTemp, FanCurve.tempRange.contains(currentTemp) {
            let request = FanCurve.speed(at: currentTemp, points: points, interpolation: interpolation)
            let x = position(temp: currentTemp, speed: 0, plot).x
            ZStack {
                Path { $0.move(to: CGPoint(x: x, y: plot.minY)); $0.addLine(to: CGPoint(x: x, y: plot.maxY)) }
                    .stroke(Color.primary.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                Text(verbatim: "\(Int(currentTemp.rounded()))°C" + (request.map { " → \(Int($0.rounded()))%" } ?? ""))
                    .font(.system(size: 10, weight: .semibold))
                    .monospacedDigit()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color(nsColor: .controlBackgroundColor), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.15)))
                    .position(x: x.clamped(to: plot.minX + 42...max(plot.maxX - 42, plot.minX + 42)), y: plot.minY + 4)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func handle(_ point: CurvePoint, index: Int, plot: CGRect) -> some View {
        let isSelected = selection == point.id
        let isDragged = activeDragID == point.id
        let location = position(temp: point.temp, speed: point.speed, plot)
        let xOffset: CGFloat = location.x > plot.maxX - 40 ? -28 : (location.x < plot.minX + 40 ? 28 : 0)
        let yOffset: CGFloat = location.y < plot.minY + 36 ? 26 : -32
        return Circle()
            .fill(isSelected ? tint : Color(nsColor: .controlBackgroundColor))
            .overlay(Circle().strokeBorder(tint, lineWidth: 2.5))
            .frame(width: isSelected ? 17 : 14, height: isSelected ? 17 : 14)
            .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
            .overlay(alignment: .top) {
                if isDragged {
                    Text(verbatim: "\(Int(point.temp))°C · \(Int(point.speed))%")
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .fixedSize()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .glassSurface(in: Capsule())
                        // Keep the readout inside the graph near its edges.
                        .offset(x: xOffset, y: yOffset)
                }
            }
            .frame(width: 30, height: 30)
            .contentShape(Circle())
            .position(location)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("fanCurve"))
                    .updating($activeDragID) { value, state, _ in
                        if state != nil || hypot(value.translation.width, value.translation.height) > 2 {
                            state = point.id
                        }
                    }
                    .onChanged { value in
                        isFocused = true
                        selection = point.id
                        // A plain click selects the point without moving it.
                        guard activeDragID != nil || hypot(value.translation.width, value.translation.height) > 2 else { return }
                        onDrag(point.id, temperature(at: value.location.x, plot), speed(at: value.location.y, plot))
                    }
                    .onEnded { _ in
                        onDragEnd()
                    }
            )
            .contextMenu {
                Button("Remove stage", role: .destructive) { onDelete(point.id) }
                    .disabled(points.count <= FanCurve.pointCount.lowerBound)
            }
            .zIndex(isSelected ? 1 : 0)
            .accessibilityElement()
            .accessibilityLabel(L10n.format("Stage %d", index + 1))
            .accessibilityValue(Text(verbatim: "\(Int(point.temp))°C, \(Int(point.speed))%"))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityAdjustableAction { direction in
                onNudge(point.id, 0, direction == .increment ? 5 : -5)
            }
            .accessibilityAction(named: Text("Remove stage")) {
                onDelete(point.id)
            }
    }
}

// MARK: - Shapes

enum FanCurveShape {
    /// The requested speed from the first point to the end of the temperature scale.
    static func path(
        points: [CurvePoint],
        interpolation: FanCurve.Interpolation,
        position: (Double, Double) -> CGPoint
    ) -> Path {
        Path { path in
            guard let first = points.first, let last = points.last else { return }
            path.move(to: position(first.temp, first.speed))
            for (previous, point) in zip(points, points.dropFirst()) {
                if interpolation == .stepped {
                    path.addLine(to: position(point.temp, previous.speed))
                }
                path.addLine(to: position(point.temp, point.speed))
            }
            path.addLine(to: position(FanCurve.tempRange.upperBound, last.speed))
        }
    }
}

/// Miniature of any rule for its collapsed row. A threshold is drawn as a single step.
struct RuleSparkline: View {
    let rule: TriggerRule

    var body: some View {
        GeometryReader { geometry in
            let range = FanCurve.tempRange
            let points = rule.ruleType == .curve ? rule.points : [
                CurvePoint(temp: rule.thresholdTemp, speed: 0),
                CurvePoint(temp: rule.thresholdTemp, speed: rule.targetSpeedPercent)
            ]
            FanCurveShape.path(points: points, interpolation: rule.ruleType == .curve ? rule.interpolation : .linear) { temp, speed in
                CGPoint(
                    x: geometry.size.width * (temp - range.lowerBound) / (range.upperBound - range.lowerBound),
                    y: geometry.size.height * (1 - speed / 100)
                )
            }
            .stroke(rule.sensor.color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
        .padding(4)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
        .accessibilityHidden(true)
    }
}

#if DEBUG
@available(macOS 14.0, *)
#Preview("Linear · drag points") {
    @Previewable @State var rule = TriggerRule(ruleType: .curve, interpolation: .linear)
    FanCurveEditor(rule: $rule, currentTemp: 68).padding().frame(width: 620)
}

@available(macOS 14.0, *)
#Preview("Stepped · no reading") {
    @Previewable @State var rule = TriggerRule(ruleType: .curve, interpolation: .stepped)
    FanCurveEditor(rule: $rule, currentTemp: nil).padding().frame(width: 620)
}

#Preview("Sparkline") {
    RuleSparkline(rule: TriggerRule(ruleType: .curve)).frame(width: 120, height: 40).padding()
}

#endif
