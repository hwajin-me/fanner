import ServiceManagement
import SwiftUI

// MARK: - Main Content View
struct ContentView: View {
    @ObservedObject var viewModel: FanViewModel

    var body: some View {
        NavigationSplitView {
            List(AppPage.allCases, selection: Binding(
                get: { viewModel.selectedPage },
                // Clicking empty sidebar space clears the selection; keep the page instead.
                set: { if let page = $0 { viewModel.selectedPage = page } }
            )) { page in
                Label(page.title, systemImage: page.icon).tag(page)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
        } detail: {
            detail
                .navigationTitle(viewModel.selectedPage.title)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            viewModel.resetAll()
                        } label: {
                            Label("Reset All to Auto", systemImage: "arrow.counterclockwise")
                                .labelStyle(.titleAndIcon)
                        }
                        .help(viewModel.isProfileControlRunning
                            ? L10n.text("Manual changes turn profile control off.")
                            : L10n.text("Reset All to Auto"))
                        .disabled(!viewModel.isAuthorized || !viewModel.hasFans)
                    }
                }
        }
        .frame(minWidth: 780, minHeight: 560)
        .background(WindowAccessor { window in
            #if DEBUG
            guard !viewModel.isPreview else { return }
            #endif
            MainWindowDelegate.shared.attach(to: window) { viewModel.setWindowVisible($0) }
        })
    }

    @ViewBuilder
    private var detail: some View {
        switch viewModel.selectedPage {
        case .dashboard: DashboardView(viewModel: viewModel, readings: viewModel.windowReadings.dashboard)
        case .rules: RulesEngineView(viewModel: viewModel, readings: viewModel.windowReadings)
        case .menuBar: MenuBarSettingsView(viewModel: viewModel, readings: viewModel.windowReadings)
        case .settings: SettingsView(viewModel: viewModel)
        }
    }
}

// MARK: - Dashboard

struct DashboardView: View {
    @ObservedObject var viewModel: FanViewModel
    @ObservedObject var readings: FanViewModel.DashboardReadings

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if !viewModel.isAuthorized && readings.state == .available {
                    AuthorizationCard(viewModel: viewModel)
                }

                if readings.state != .available {
                    Group {
                        switch readings.state {
                        case .loading:
                            ProgressView("Reading SMC registers...")
                        case .fanless:
                            Label("No fans reported by this Mac", systemImage: "thermometer.medium")
                        case .unavailable, .available:
                            Label("Fan data unavailable", systemImage: "questionmark.circle")
                        }
                    }
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .card()
                } else {
                    FanPanel(viewModel: viewModel, readings: readings.panel)

                    if viewModel.isProfileControlRunning {
                        Label("Manual changes turn profile control off.", systemImage: "info.circle")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 4)
                    }
                }

                if !readings.sensors.isEmpty || readings.state == .available {
                    TempHistoryChartView(history: readings.history, sensors: readings.sensors,
                                         hasFans: readings.state == .available, timeBucket: readings.timeBucket).equatable()
                } else if readings.state != .loading {
                    Text("Temperature data unavailable").foregroundStyle(.secondary)
                }
            }
            .padding(20)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            StatusBar(viewModel: viewModel, readings: viewModel.windowReadings)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
        }
    }
}

private struct FanPanel: View {
    @ObservedObject var viewModel: FanViewModel
    @ObservedObject var readings: FanViewModel.FanPanelReadings

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Fans").font(.headline)
                Spacer()
                if viewModel.isAuthorized && readings.fans.count > 1 {
                    Toggle("Sync All Fans Together", isOn: Binding(
                        get: { viewModel.linkedFans }, set: { viewModel.setFanLink($0) }
                    ))
                        .help("Use the same percentage of each fan’s speed range.")
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .font(.callout)
                }
            }
            .padding(.bottom, 10)
            ForEach(readings.fans) { fan in
                Divider()
                FanControlRow(fan: fan, viewModel: viewModel).equatable()
            }
        }
        .padding(.bottom, -6)
        .card()
    }
}

/// Live readings that stay visible above the scrolling dashboard.
private struct StatusBar: View {
    @ObservedObject var viewModel: FanViewModel
    @ObservedObject var readings: FanViewModel.WindowReadings

    var body: some View {
        // In a narrow window the icons alone identify the sensors, which leaves room for
        // the name of the active profile.
        ViewThatFits(in: .horizontal) {
            content(showsNames: true)
            content(showsNames: false)
            content(showsNames: false, compact: true)
        }
        .font(.callout)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .glassSurface(in: Capsule())
    }

    private func content(showsNames: Bool, compact: Bool = false) -> some View {
        HStack(spacing: showsNames ? 16 : 12) {
            ForEach(TriggerRule.SensorType.allCases.filter { readings.dashboard.sensors.contains($0) }, id: \.self) { sensor in
                HStack(spacing: 7) {
                    Image(systemName: sensor.icon)
                        .foregroundStyle(.secondary)
                        .frame(width: 18)
                        .accessibilityHidden(true)
                    if showsNames {
                        Text(sensor.displayName)
                            .foregroundStyle(.secondary)
                    }
                    Text(verbatim: temperature(of: sensor))
                        .fontWeight(.semibold)
                        .monospacedDigit()
                }
                .lineLimit(1)
                .fixedSize()
                .help(sensor.displayName)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(sensor.displayName)
                .accessibilityValue(accessibleTemperature(of: sensor))
            }
            Spacer(minLength: 0)
            if compact {
                Image(systemName: controlStatus.icon)
                    .accessibilityLabel(controlStatus.text)
                    .help(controlStatus.text)
            } else {
                Label(controlStatus.text, systemImage: controlStatus.icon)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(controlStatus.text)
            }
        }
    }

    private func temperature(of sensor: TriggerRule.SensorType) -> String {
        readings.value.temperatures[sensor].map { String(format: "%.1f°C", $0) } ?? "--"
    }

    private func accessibleTemperature(of sensor: TriggerRule.SensorType) -> String {
        readings.value.temperatures[sensor].map { String(format: "%.1f°C", $0) } ?? L10n.text("Unavailable")
    }

    private var controlStatus: (text: String, icon: String) {
        if readings.value.fans.isEmpty { return (L10n.text("Monitoring"), "waveform.path.ecg") }
        if !viewModel.isAuthorized {
            return (L10n.text("Authorization Required"), "lock")
        }
        if viewModel.isRulesEngineEnabled, let profile = viewModel.activeProfile {
            if let index = profile.rules.firstIndex(where: { $0.id == viewModel.activeRuleID }) {
                return ("\(profile.displayName) · " + L10n.format("Rule %d active", index + 1), "bolt.fill")
            }
            return (profile.displayName, "person.crop.rectangle.stack")
        }
        if readings.value.fans.contains(where: \.isManual) {
            return (L10n.text("Manual"), "hand.raised")
        }
        return (L10n.text("Managed by macOS"), "checkmark.circle")
    }
}

// MARK: - Authorization

struct AuthorizationCard: View {
    @ObservedObject var viewModel: FanViewModel

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 28))
                .foregroundStyle(Color(nsColor: FanPalette.orange))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 8) {
                Text("Helper Authentication Required")
                    .font(.headline)
                Text("SMC (System Management Controller) fan modification requires root privileges. A local helper tool is bundled to perform these actions safely. Click below to authorize it (requires administrator password once).")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let error = viewModel.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Button {
                    viewModel.authorize()
                } label: {
                    Label("Authorize & Enable Fan Adjustments", systemImage: "key.fill")
                }
                .glassButton(prominent: true)
                .padding(.top, 4)
            }
        }
        .card(highlight: Color(nsColor: FanPalette.orange).opacity(0.4))
    }
}

// MARK: - Settings

struct SettingsView: View {
    @AppStorage("startAtLogin") private var loginPreference = false
    @AppStorage(FanViewModel.keepsFanSpeedsOnQuitKey) private var keepsFanSpeedsOnQuit = false
    @AppStorage(FanViewModel.autoFansDuringSleepKey) private var autoFansDuringSleep = true
    @ObservedObject var viewModel: FanViewModel

    var body: some View {
        Form {
            Section {
                // Use a binding directly so a failed registration does not trigger unregister via onChange.
                Toggle("Start at login (background)", isOn: Binding(
                    get: { viewModel.isAutoStart },
                    set: { viewModel.toggleAutoStart($0) }
                ))
                if loginPreference != viewModel.isAutoStart {
                    HStack {
                        Text(loginPreference ? LocalizedStringKey("Shared preference: start at login") : "Shared preference: do not start at login")
                        Spacer()
                        Button("Apply on this Mac") { viewModel.toggleAutoStart(loginPreference) }
                    }
                }
                if viewModel.loginChangeFailed {
                    Text("Check Login Items in System Settings and try again.").foregroundStyle(.secondary)
                }
                Toggle(isOn: $viewModel.runInAccessoryMode) {
                    Text("Run in accessory mode")
                    Text("Hides the Dock icon. Fanner stays available in the menu bar.")
                }
                Toggle(isOn: $keepsFanSpeedsOnQuit) {
                    Text("Keep fan speeds when quitting")
                    Text("Fans set to Manual or by a profile keep their speed after quitting, until Fanner starts again or macOS takes them back, for example after a restart. Otherwise macOS takes over at once, which can stop them for a while.")
                }
                Toggle(isOn: $autoFansDuringSleep) {
                    Text("Automatic fan speed during sleep")
                    Text("macOS sets the fan speed while the Mac sleeps. Profiles and manual speeds resume on wake. To change the fans while only the display sleeps, use a profile with the Display sleep condition.")
                }
            }
            CloudSyncSection()
            UpdateSection()
        }
        .formStyle(.grouped)
        .onAppear {
            #if DEBUG
            guard !viewModel.isPreview else { return }
            #endif
            viewModel.isAutoStart = SMAppService.mainApp.status == .enabled
        }
    }
}

// MARK: - Window Accessor and Delegate for Menu Bar Mode
struct WindowAccessor: NSViewRepresentable {
    var onWindowBind: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        BindingView(onWindowBind: onWindowBind)
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    /// Reports every window it is moved to, however late SwiftUI does that.
    private final class BindingView: NSView {
        private let onWindowBind: (NSWindow) -> Void

        init(onWindowBind: @escaping (NSWindow) -> Void) {
            self.onWindowBind = onWindowBind
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) {
            nil
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // This runs inside a SwiftUI update, where published values must not change,
            // and SwiftUI may still set its own window delegate afterwards.
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                self.onWindowBind(window)
            }
        }
    }
}

class MainWindowDelegate: NSObject, NSWindowDelegate {
    static let shared = MainWindowDelegate()
    static let windowID = "main"
    private(set) weak var window: NSWindow?
    private var onVisibilityChange: (Bool) -> Void = { _ in }

    func attach(to window: NSWindow, onVisibilityChange: @escaping (Bool) -> Void) {
        self.window = window
        self.onVisibilityChange = onVisibilityChange
        window.delegate = self
        onVisibilityChange(window.occlusionState.contains(.visible))
    }

    /// Also covers windows that are closed, minimised, on another space or fully
    /// behind other windows.
    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let window, notification.object as? NSWindow === window else { return }
        onVisibilityChange(window.occlusionState.contains(.visible))
    }

    /// Reopening the window at once may not change the occlusion state again.
    func windowDidBecomeKey(_ notification: Notification) {
        guard let window, notification.object as? NSWindow === window else { return }
        onVisibilityChange(window.occlusionState.contains(.visible))
    }

    /// Closes the window the way its close button does.
    func hide() {
        guard let window else { return }
        _ = windowShouldClose(window)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        // The occlusion state may follow late, or not at all.
        onVisibilityChange(false)
        return false
    }
}

#if DEBUG
#Preview("Main window") {
    FannerPreview { model in
        ContentView(viewModel: model)
    }.frame(width: 980, height: 820).allowsHitTesting(false)
}

#Preview("High load") {
    FannerPreview(.hot) { model in
        DashboardView(viewModel: model, readings: model.windowReadings.dashboard)
    }.frame(width: 740, height: 760).allowsHitTesting(false)
}

#Preview("Authorization required") {
    FannerPreview(.locked) { model in
        DashboardView(viewModel: model, readings: model.windowReadings.dashboard)
    }.frame(width: 740, height: 760).allowsHitTesting(false)
}

#Preview("Fanless Mac") {
    FannerPreview(.fanless) { model in
        DashboardView(viewModel: model, readings: model.windowReadings.dashboard)
    }.frame(width: 740, height: 760).allowsHitTesting(false)
}

#Preview("Loading") {
    FannerPreview(.loading) { model in
        DashboardView(viewModel: model, readings: model.windowReadings.dashboard)
    }.frame(width: 740, height: 760).allowsHitTesting(false)
}

#Preview("Unavailable") {
    FannerPreview(.offline) { model in
        DashboardView(viewModel: model, readings: model.windowReadings.dashboard)
    }.frame(width: 740, height: 760).allowsHitTesting(false)
}

#Preview("Settings") {
    FannerPreview { model in
        SettingsView(viewModel: model)
    }.frame(width: 720, height: 800).allowsHitTesting(false)
}

#endif
