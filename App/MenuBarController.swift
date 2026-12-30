import AppKit
import Combine
import SwiftUI

extension FanStyle {
    var label: String {
        switch self {
        case .round: return L10n.text("Round")
        case .angular: return L10n.text("Angular")
        case .apple: return L10n.text("Apple style")
        case .tahoe: return L10n.text("Tahoe")
        }
    }
}

// MARK: - Menu Bar Options

enum MenuBarIcon: String, CaseIterable, Identifiable {
    case fan, ring, dot, ringedDot, none
    var id: String { rawValue }

    var label: String {
        switch self {
        case .fan: return L10n.text("Fan")
        case .ring: return L10n.text("Ring gauge")
        case .dot: return L10n.text("Dot")
        case .ringedDot: return L10n.text("Dot in circle")
        case .none: return L10n.text("No icon")
        }
    }
}

enum MenuBarColor: String, CaseIterable, Identifiable {
    case monochrome, temperature, green, teal, blue, purple, orange, red, custom
    var id: String { rawValue }

    var label: String {
        switch self {
        case .monochrome: return L10n.text("Match menu bar")
        case .temperature: return L10n.text("By temperature")
        case .green: return L10n.text("Green")
        case .teal: return L10n.text("Teal")
        case .blue: return L10n.text("Blue")
        case .purple: return L10n.text("Purple")
        case .orange: return L10n.text("Orange")
        case .red: return L10n.text("Red")
        case .custom: return L10n.text("Custom")
        }
    }
}

enum MenuBarSpeedFormat: String, CaseIterable, Identifiable {
    case full, number, compact, percent
    var id: String { rawValue }

    func string(for fan: FanJSON) -> String {
        string(rpm: fan.currentSpeed, percent: fan.speedPercent)
    }

    func string(rpm: Int, percent: Double) -> String {
        switch self {
        case .full: return L10n.format("%ld RPM", rpm)
        case .number: return "\(rpm)"
        case .compact: return String(format: "%.1fk", Double(rpm) / 1000)
        case .percent: return "\(Int(percent.rounded()))%"
        }
    }
}

enum MenuBarFanSource: String, CaseIterable, Identifiable {
    case first, fastest, average, all
    var id: String { rawValue }

    var label: String {
        switch self {
        case .first: return L10n.text("First fan")
        case .fastest: return L10n.text("Fastest fan")
        case .average: return L10n.text("Average")
        case .all: return L10n.text("All fans")
        }
    }
}

/// A snapshot of the stored preferences. Settings views write the same keys through
/// `@AppStorage`.
struct MenuBarOptions: Equatable {
    enum Key {
        static let icon = "menuBarIcon"
        static let fanStyle = "fanStyle"
        static let animates = "menuBarAnimates"
        static let animatesOnBattery = "menuBarAnimatesOnBattery"
        static let color = "menuBarColor"
        static let customColor = "menuBarCustomColor"
        static let showsSpeed = "menuBarShowsFanSpeed"
        static let speedFormat = "menuBarSpeedFormat"
        static let fanSource = "menuBarFanSource"
        static let showsCPU = "menuBarShowsCPUTemp"
        static let showsGPU = "menuBarShowsGPUTemp"
        static let showsBattery = "menuBarShowsBatteryTemp"
    }

    static let defaultCustomColor = "#34C759"

    var icon = MenuBarIcon.fan
    var fanStyle = FanStyle.round
    var animates = false
    var animatesOnBattery = false
    var color = MenuBarColor.monochrome
    var customColor = defaultCustomColor
    var showsSpeed = true
    var speedFormat = MenuBarSpeedFormat.full
    var fanSource = MenuBarFanSource.first
    var showsCPU = false
    var showsGPU = false
    var showsBattery = false

    func allowsAnimation(power: PowerConditions) -> Bool {
        animates && !power.isLowPowerMode && (!power.isOnBattery || animatesOnBattery)
    }

    static func load(from defaults: UserDefaults = .standard) -> MenuBarOptions {
        func value<T: RawRepresentable>(_ key: String, _ fallback: T) -> T where T.RawValue == String {
            defaults.string(forKey: key).flatMap(T.init(rawValue:)) ?? fallback
        }
        var options = MenuBarOptions()
        options.icon = value(Key.icon, options.icon)
        options.fanStyle = value(Key.fanStyle, options.fanStyle)
        options.animates = defaults.bool(forKey: Key.animates)
        options.animatesOnBattery = defaults.bool(forKey: Key.animatesOnBattery)
        options.color = value(Key.color, options.color)
        options.customColor = defaults.string(forKey: Key.customColor) ?? options.customColor
        options.showsSpeed = defaults.object(forKey: Key.showsSpeed) as? Bool ?? true
        options.speedFormat = value(Key.speedFormat, options.speedFormat)
        options.fanSource = value(Key.fanSource, options.fanSource)
        options.showsCPU = defaults.bool(forKey: Key.showsCPU)
        options.showsGPU = defaults.bool(forKey: Key.showsGPU)
        options.showsBattery = defaults.bool(forKey: Key.showsBattery)
        return options
    }

    /// Text shown next to the icon, or nil when nothing is selected.
    func title(
        fans: [FanJSON],
        temperatures: [TriggerRule.SensorType: Double],
        measuring: Bool = false
    ) -> String? {
        var parts: [String] = []

        if showsSpeed {
            let speeds = selectedFans(from: fans).map { fan -> String in
                guard measuring else { return speedFormat.string(for: fan) }
                // Reserve the range of the hardware, including stopped fans.
                let maximum = fanSource == .fastest ? fans.map(\.maxSpeed).max() : fan.maxSpeed
                // Allow for overshoot near a digit boundary and a missing maximum.
                let limit = max(maximum ?? fan.maxSpeed, 6000)
                return speedFormat.string(rpm: limit + limit / 10, percent: 100)
            }
            if !speeds.isEmpty { parts.append(speeds.joined(separator: " · ")) }
        }

        func appendTemperature(_ label: String, _ sensor: TriggerRule.SensorType) {
            if let value = measuring ? 100.0 : temperatures[sensor] {
                parts.append(L10n.format("%@ %.0f°", L10n.text(label), value))
            } else {
                parts.append(L10n.format("%@ --°", L10n.text(label)))
            }
        }
        if showsCPU { appendTemperature("CPU", .cpu) }
        if showsGPU { appendTemperature("GPU", .gpu) }
        if showsBattery { appendTemperature("BAT", .battery) }

        if parts.isEmpty {
            return showsSpeed ? L10n.text("Fanner") : nil
        }
        return parts.joined(separator: "  ")
    }

    /// What the menu bar shows for a reading. The settings preview uses the same result.
    struct Content {
        let title: String?
        let widthSample: String?
        let icon: MenuBarIcon
        let color: NSColor?
        /// Speed of the fastest fan, from 0 to 1.
        let level: Double
    }

    /// Only preferences and hardware limits affect reserved width. Keep one
    /// sample per consumer instead of formatting a second label on every poll.
    final class WidthCache {
        private var previous: MenuBarOptions?
        private var limits: [Int] = []
        private var sample: String?

        func sample(for options: MenuBarOptions, fans: [FanJSON]) -> String? {
            if previous != options || (options.showsSpeed &&
                !limits.elementsEqual(fans, by: { $0 == $1.maxSpeed })) {
                previous = options
                limits = fans.map(\.maxSpeed)
                sample = options.title(fans: fans, temperatures: [:], measuring: true)
            }
            return sample
        }
    }

    func content(for reading: FanViewModel.Reading, cache: WidthCache = WidthCache()) -> Content {
        let title = title(fans: reading.fans, temperatures: reading.temperatures)
        let hottest = [reading.temperatures[.cpu], reading.temperatures[.gpu]].compactMap { $0 }.max()
        return Content(
            title: title,
            widthSample: cache.sample(for: self, fans: reading.fans),
            // The item must always remain clickable, so an empty label falls back to the fan.
            icon: icon == .none && title == nil ? .fan : icon,
            color: resolvedColor(hottest: hottest),
            level: reading.fans.map(\.speedRatio).max() ?? 0
        )
    }

    private func selectedFans(from fans: [FanJSON]) -> [FanJSON] {
        guard let first = fans.first else { return [] }
        switch fanSource {
        case .first: return [first]
        case .all: return fans
        case .fastest: return [fans.max { $0.currentSpeed < $1.currentSpeed } ?? first]
        case .average:
            func mean(_ value: (FanJSON) -> Int) -> Int {
                fans.map(value).reduce(0, +) / fans.count
            }
            return [FanJSON(
                id: first.id,
                name: first.name,
                currentSpeed: mean(\.currentSpeed),
                minSpeed: mean(\.minSpeed),
                maxSpeed: mean(\.maxSpeed),
                targetSpeed: mean(\.targetSpeed),
                mode: first.mode
            )]
        }
    }

    private func resolvedColor(hottest: Double?) -> NSColor? {
        switch color {
        case .monochrome: return nil
        case .temperature: return hottest.map(FanPalette.color(forTemperature:))
        case .green: return FanPalette.green
        case .teal: return FanPalette.teal
        case .blue: return FanPalette.blue
        case .purple: return FanPalette.purple
        case .orange: return FanPalette.orange
        case .red: return FanPalette.red
        case .custom: return NSColor(hex: customColor) ?? FanPalette.green
        }
    }
}

extension NSColor {
    convenience init?(hex: String) {
        guard hex.hasPrefix("#"), hex.count == 7, let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        self.init(
            srgbRed: CGFloat(value >> 16 & 0xFF) / 255,
            green: CGFloat(value >> 8 & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }

    var hex: String? {
        guard let color = usingColorSpace(.sRGB) else { return nil }
        func byte(_ component: CGFloat) -> Int { Int((component.clamped(to: 0...1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(color.redComponent), byte(color.greenComponent), byte(color.blueComponent))
    }
}

// MARK: - Icon Rendering

enum MenuBarIconRenderer {
    /// Frames for one blade pitch; after that the rotated shape repeats itself.
    static let spinFrameCount = 6

    static func frameCount(for icon: MenuBarIcon) -> Int {
        switch icon {
        case .fan: return spinFrameCount
        case .dot, .ringedDot: return 2
        case .ring, .none: return 1
        }
    }

    /// Everything that changes the picture. Colours are compared as objects, because the
    /// description of a SwiftUI colour is different every time.
    private struct CacheKey: Hashable {
        let icon: MenuBarIcon
        let style: FanStyle
        let frame: Int
        let level: Double
        let color: NSColor?
    }

    /// Used on the main thread only, by views and the menu bar controller.
    private static var cache: [CacheKey: NSImage] = [:]
    /// Enough for every icon and style in a few colours.
    private static let cacheLimit = 120

    static func frames(for content: MenuBarOptions.Content, style: FanStyle) -> [NSImage] {
        (0..<frameCount(for: content.icon)).compactMap {
            image(for: content.icon, style: style, frame: $0, level: content.level, color: content.color)
        }
    }

    /// A nil colour produces a template image, which macOS tints to suit the menu bar.
    /// `level`, from 0 to 1, is the filled part of the ring gauge.
    static func image(
        for icon: MenuBarIcon,
        style: FanStyle = .round,
        frame: Int = 0,
        level: Double = 0,
        color: NSColor?
    ) -> NSImage? {
        guard icon != .none else { return nil }
        let key = CacheKey(
            icon: icon,
            // Inputs that do not affect this icon must not cause another rendering.
            style: icon == .fan ? style : .round,
            frame: frame,
            // In steps of 5 %, which is about what can be seen at this size.
            level: icon == .ring ? (level * 20).rounded() / 20 : 0,
            color: color
        )
        if let image = cache[key] { return image }
        // Dragging in the colour picker produces many colours that are never used again.
        if cache.count >= cacheLimit { cache.removeAll() }
        let image = render(key)
        cache[key] = image
        return image
    }

    private static func render(_ key: CacheKey) -> NSImage {
        let (icon, style, frame, level, color) = (key.icon, key.style, key.frame, key.level, key.color)
        let size: NSSize
        switch icon {
        case .dot: size = NSSize(width: 10, height: 18)
        case .fan, .ring, .ringedDot, .none: size = NSSize(width: 18, height: 18)
        }

        let image = NSImage(size: size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let ink = (color ?? .black).cgColor
            let center = CGPoint(x: rect.midX, y: rect.midY)
            context.setFillColor(ink)
            context.setStrokeColor(ink)

            switch icon {
            case .fan:
                let count = style.bladeCount(small: true)
                let pitch = 2 * CGFloat.pi / CGFloat(count)
                let radius = 8.5 * style.bladeScale
                context.addPath(FanArtwork.blades(
                    style: style,
                    center: center,
                    radius: radius,
                    count: count,
                    rotation: .pi / 2 - pitch * CGFloat(frame) / CGFloat(spinFrameCount)
                ))
                // Filled apart: blades and hub wind in opposite directions, and one fill
                // would cut holes where they overlap.
                context.fillPath()
                context.addPath(FanArtwork.circle(center: center, radius: radius * style.hubRatio))
                context.fillPath()
                if style.hasShroud {
                    // The shroud stands still while the blades turn.
                    context.setLineWidth(1.15)
                    context.addPath(FanArtwork.circle(center: center, radius: 8.5 - 0.65))
                    context.strokePath()
                }
            case .ring:
                context.setLineWidth(3)
                context.setLineCap(.round)
                context.setAlpha(0.28)
                context.addPath(FanArtwork.circle(center: center, radius: 6.5))
                context.strokePath()
                context.setAlpha(1)
                if level > 0 {
                    context.addArc(
                        center: center, radius: 6.5,
                        startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi * level, clockwise: true
                    )
                    context.strokePath()
                }
            case .ringedDot:
                context.setLineWidth(1.4)
                context.addPath(FanArtwork.circle(center: center, radius: 6.8))
                context.strokePath()
                context.setAlpha(frame == 0 ? 1 : 0.2)
                context.addPath(FanArtwork.circle(center: center, radius: 3.6))
                context.fillPath()
            case .dot:
                context.setAlpha(frame == 0 ? 1 : 0.25)
                context.addPath(FanArtwork.circle(center: center, radius: 4))
                context.fillPath()
            case .none:
                break
            }
            return true
        }
        image.isTemplate = color == nil
        image.accessibilityDescription = L10n.text("Fanner")
        return image
    }
}

// MARK: - Controller

/// Turns fan status and preferences into the menu bar label.
///
/// A status item can only show plain images, so animation means swapping prepared
/// frames. The timer runs only while something has to move: at most 8 times a second
/// for the fan and about twice a second for a dot, and by default not on battery.
@MainActor
final class MenuBarController: ObservableObject {
    @Published private(set) var image: NSImage?
    @Published private(set) var title: String?
    @Published private(set) var widthSample: String?

    private unowned let viewModel: FanViewModel
    private var options = MenuBarOptions.load()
    private let widthCache = MenuBarOptions.WidthCache()
    private var frames: [NSImage] = []
    private var frame = 0
    private var timer: Timer?
    private var isScreenAsleep = false
    private var subscriptions: Set<AnyCancellable> = []

    init(viewModel: FanViewModel) {
        self.viewModel = viewModel
        #if DEBUG
        if viewModel.isPreview {
            title = "2,240 RPM"
            return
        }
        #endif

        viewModel.menuTrackingChanged
            .sink { [weak self] tracking in
                if tracking {
                    self?.timer?.invalidate()
                    self?.timer = nil
                } else {
                    self?.refresh()
                }
            }
            .store(in: &subscriptions)
        viewModel.liveDidChange
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                // Sent for every stored value, including the history and other settings.
                let options = MenuBarOptions.load()
                guard let self, options != self.options else { return }
                self.options = options
                self.refresh()
            }
            .store(in: &subscriptions)

        let workspace = NSWorkspace.shared.notificationCenter
        for (name, asleep) in [
            (NSWorkspace.screensDidSleepNotification, true),
            (NSWorkspace.screensDidWakeNotification, false)
        ] {
            workspace.publisher(for: name)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    self?.isScreenAsleep = asleep
                    self?.refresh()
                }
                .store(in: &subscriptions)
        }
        workspace.publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &subscriptions)

        refresh()
    }

    private func refresh() {
        // Defer even preference changes until AppKit releases the menu anchor.
        guard !isScreenAsleep, !viewModel.isMenuOpen else {
            timer?.invalidate()
            timer = nil
            return
        }
        let content = options.content(for: viewModel.live, cache: widthCache)
        if content.widthSample != widthSample { widthSample = content.widthSample }
        if content.title != title { title = content.title }

        let power = viewModel.powerConditions
        let moves = options.allowsAnimation(power: power) && content.level > 0
            && MenuBarIconRenderer.frameCount(for: content.icon) > 1
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // Do not render unused animation frames, especially for changing temperature colours.
        let newFrames = moves
            ? MenuBarIconRenderer.frames(for: content, style: options.fanStyle)
            : MenuBarIconRenderer.image(for: content.icon, style: options.fanStyle, level: content.level, color: content.color).map { [$0] } ?? []
        if !newFrames.elementsEqual(frames, by: ===) {
            frames = newFrames
            showFrame(frame)
        }
        updateTimer(icon: content.icon, ratio: content.level, moves: moves)
    }

    private func showFrame(_ index: Int) {
        frame = frames.isEmpty ? 0 : index % frames.count
        let next = frames.isEmpty ? nil : frames[frame]
        if next !== image { image = next }
    }

    private func updateTimer(icon: MenuBarIcon, ratio: Double, moves: Bool) {
        guard moves && frames.count > 1 else {
            timer?.invalidate()
            timer = nil
            if frame != 0 { showFrame(0) }
            return
        }

        // Rounded to a few steps so that small RPM changes do not restart the timer.
        let step = (ratio * 4).rounded(.up) / 4
        let interval = icon == .fan ? 1 / (4 + 4 * step) : 1.1 - 0.7 * step
        if let timer, abs(timer.timeInterval - interval) < 0.001 { return }

        timer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            // Scheduled on the main run loop.
            MainActor.assumeIsolated {
                guard let self else { return }
                self.showFrame(self.frame + 1)
            }
        }
        timer.tolerance = interval * 0.15
        // Keep moving while a slider is dragged.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}

/// Monospaced digits alone do not reserve space for 99 → 100 or 999 → 1000.
struct MenuBarReadingText: View {
    let title: String
    let widthSample: String?

    var body: some View {
        ZStack(alignment: .trailing) {
            Text(verbatim: widthSample ?? title).hidden().accessibilityHidden(true)
            Text(verbatim: title)
        }
        .monospacedDigit()
        .lineLimit(1)
    }
}

struct MenuBarLabel: View {
    @ObservedObject var controller: MenuBarController

    var body: some View {
        MenuBarLabelContent(image: controller.image, title: controller.title, widthSample: controller.widthSample)
    }
}

struct MenuBarLabelContent: View {
    let image: NSImage?
    let title: String?
    let widthSample: String?

    var body: some View {
        HStack(spacing: 4) {
            if let image {
                Image(nsImage: image).frame(width: 18, height: 18)
            }
            if let title {
                MenuBarReadingText(title: title, widthSample: widthSample).fixedSize()
            }
        }
        // VoiceOver reads the reading with the app's name, not a bare number.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title.map { L10n.text("Fanner") + ", " + $0 } ?? L10n.text("Fanner"))
    }
}

#if DEBUG
#Preview("Status item") {
    MenuBarLabelContent(image: NSImage(systemSymbolName: "fan", accessibilityDescription: nil),
                        title: "2,240 RPM  62°C", widthSample: "6,000 RPM  99°C").padding()
}

#endif

#if DEBUG
#Preview("Live label") {
    FannerPreview { model in MenuBarLabel(controller: MenuBarController(viewModel: model)).padding() }
}
#endif
