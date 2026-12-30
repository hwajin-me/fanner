import AppKit
import SwiftUI

/// The menu that opens from the menu bar item.
struct MenuContent: View {
    let viewModel: FanViewModel
    @ObservedObject var readings: FanViewModel.MenuReadings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        MenuPageButton(viewModel: viewModel, page: .dashboard)
        let temperatures = TriggerRule.SensorType.allCases.compactMap { sensor in
            readings.value.temperatures[sensor].map {
                sensor.displayName + " " + String(format: "%.1f°C", $0)
            }
        }
        if !temperatures.isEmpty {
            Button(temperatures.joined(separator: "  ·  ")) { viewModel.show(.dashboard, using: openWindow) }
        }
        ForEach(readings.value.fans) { fan in
            Button(L10n.format(
                "%@ — %ld RPM (%@)", fan.name, fan.currentSpeed,
                L10n.text(fan.isManual ? "Manual" : "Auto")
            )) { viewModel.show(.dashboard, using: openWindow) }
        }

        Divider()
        FanActions(viewModel: viewModel)
        Divider()
        MenuPageButton(viewModel: viewModel, page: .rules)
        MenuBarDisplayOptions(viewModel: viewModel)

        Divider()

        MenuPageButton(viewModel: viewModel, page: .settings)
        UpdateMenuButton(viewModel: viewModel)
        Divider()
        Button("Quit") {
            AppQuit.quit()
        }
    }
}

// Keep changes to checkmarks local to the submenu while the pointer is tracking.
private struct MenuBarDisplayOptions: View {
    let viewModel: FanViewModel
    @Environment(\.openWindow) private var openWindow
    @AppStorage(MenuBarOptions.Key.showsSpeed) private var showsSpeed = true
    @AppStorage(MenuBarOptions.Key.showsCPU) private var showsCPU = false
    @AppStorage(MenuBarOptions.Key.showsGPU) private var showsGPU = false
    @AppStorage(MenuBarOptions.Key.showsBattery) private var showsBattery = false
    @AppStorage(MenuBarOptions.Key.icon) private var icon = MenuBarIcon.fan
    @AppStorage(MenuBarOptions.Key.animates) private var animates = false

    var body: some View {
        Menu("Show in Menu Bar") {
            Picker("Icon", selection: $icon) {
                ForEach(MenuBarIcon.allCases) { Text($0.label).tag($0) }
            }
            Toggle("Animate icon", isOn: $animates)
                .disabled(icon == .none || icon == .ring)
            Divider()
            Toggle("Fan Speed", isOn: $showsSpeed)
            Toggle("CPU Temperature", isOn: $showsCPU)
            Toggle("GPU Temperature", isOn: $showsGPU)
            Toggle("Battery Temperature", isOn: $showsBattery)
            Divider()
            Button("More Options…") {
                viewModel.show(.menuBar, using: openWindow)
            }
        }
    }
}

struct MenuPageButton: View {
    let viewModel: FanViewModel
    let page: AppPage
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button { viewModel.show(page, using: openWindow) } label: {
            Label(page == .settings ? page.title + "…" : page.title, systemImage: page.icon)
        }
    }
}

struct UpdateMenuButton: View {
    let viewModel: FanViewModel
    @ObservedObject private var updates = UpdateController.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if case .available(let release) = updates.state {
            Button(L10n.format("Update to %@…", release.tagName)) {
                viewModel.show(.settings, using: openWindow)
            }
        } else {
            Button("Check for Updates…") {
                viewModel.show(.settings, using: openWindow)
                Task { await updates.check() }
            }
        }
    }
}

struct FanActions: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var viewModel: FanViewModel

    var body: some View {
        if !viewModel.isAuthorized {
            Button("Authorization Required") { viewModel.show(.dashboard, using: openWindow) }
        } else {
            Group {
                Toggle("Control fans with profiles", isOn: $viewModel.isRulesEngineEnabled)
                if viewModel.isRulesEngineEnabled {
                    let profile = viewModel.activeProfile.map { " · " + $0.displayName } ?? ""
                    Menu(L10n.text("Profile") + profile) {
                        Picker("Profile", selection: $viewModel.effectivePin) {
                            Text("Automatic").tag(UUID?.none)
                            Divider()
                            ForEach(viewModel.selectableProfiles) {
                                Text($0.displayName).tag(Optional($0.id))
                            }
                        }
                        .pickerStyle(.inline)
                    }
                }
                Menu("Manual") {
                    if viewModel.isRulesEngineEnabled {
                        Text("Manual changes turn profile control off.")
                        Divider()
                    }
                    ForEach([20, 40, 50, 80, 100], id: \.self) { percent in
                        Button((Double(percent) / 100).formatted(.percent)) {
                            viewModel.setAllToPercentage(Double(percent) / 100)
                        }
                    }
                }
                Button("Reset All to Auto") { viewModel.resetAll() }
            }
            .disabled(!viewModel.hasFans)
        }
    }
}

extension FanViewModel {
    @MainActor
    func show(_ page: AppPage, using openWindow: OpenWindowAction) {
        selectedPage = page
        // ⌘Q hides the Dock icon along with the window; bring it back with the window.
        if !runInAccessoryMode, NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate(ignoringOtherApps: true)
        if let window = MainWindowDelegate.shared.window {
            window.makeKeyAndOrderFront(nil)
        } else {
            // macOS does not restore the window if it was closed when the app last quit.
            openWindow(id: MainWindowDelegate.windowID)
        }
    }
}

#if DEBUG
#Preview("Fan actions") {
    FannerPreview(.dual) { model in
        MenuContent(viewModel: model, readings: model.menuReadings)
    }.frame(width: 320, height: 560).allowsHitTesting(false)
}

#Preview("No fans") {
    FannerPreview(.fanless) { model in
        MenuContent(viewModel: model, readings: model.menuReadings)
    }.frame(width: 320, height: 560).allowsHitTesting(false)
}

#endif
