import SwiftUI
import AppKit

@main
struct FannerApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @StateObject private var viewModel: FanViewModel
    private let menuBar: MenuBarController

    init() {
        #if DEBUG
        if ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1" {
            let model = FanViewModel(preview: .dual)
            _viewModel = StateObject(wrappedValue: model)
            menuBar = MenuBarController(viewModel: model)
            return
        }
        #endif
        let viewModel = FanViewModel()
        _viewModel = StateObject(wrappedValue: viewModel)
        menuBar = MenuBarController(viewModel: viewModel)
        UpdateController.shared.willReplaceApp = { viewModel.releaseFansBeforeExit(replacingWith: $0) }
        appDelegate.releaseFans = { viewModel.releaseFansBeforeExit() }
        UpdateController.shared.startAutomaticChecks()
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "startAtLogin") == nil {
            defaults.set(viewModel.isAutoStart, forKey: "startAtLogin")
        }
        CloudSync.shared.prepare = { viewModel.saveProfiles() }
        CloudSync.shared.didApplySettings = {
            viewModel.loadProfiles()
            viewModel.loadResponseSettings()
            let linked = defaults.bool(forKey: "linkedFans")
            if viewModel.linkedFans != linked { viewModel.linkedFans = linked }
            let accessory = defaults.bool(forKey: "runInAccessoryMode")
            if viewModel.runInAccessoryMode != accessory { viewModel.runInAccessoryMode = accessory }
            let checks = defaults.object(forKey: "checksForUpdates") as? Bool ?? true
            if UpdateController.shared.checksAutomatically != checks { UpdateController.shared.checksAutomatically = checks }
        }
        CloudSync.shared.start()
    }

    var body: some Scene {
        WindowGroup(id: MainWindowDelegate.windowID) {
            ContentView(viewModel: viewModel)
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 980, height: 820)
        .commands {
            // The app has one window; a second one would only duplicate it.
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appInfo) {
                UpdateMenuButton(viewModel: viewModel)
            }
            CommandGroup(replacing: .appSettings) {
                MenuPageButton(viewModel: viewModel, page: .settings)
                    .keyboardShortcut(",")
            }
            CommandMenu("Fans") {
                MenuPageButton(viewModel: viewModel, page: .dashboard).keyboardShortcut("1")
                MenuPageButton(viewModel: viewModel, page: .rules).keyboardShortcut("2")
                MenuPageButton(viewModel: viewModel, page: .menuBar).keyboardShortcut("3")
                Divider()
                FanActions(viewModel: viewModel)
            }
        }

        MenuBarExtra {
            MenuContent(viewModel: viewModel, readings: viewModel.menuReadings)
        } label: {
            MenuBarLabel(controller: menuBar)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var releaseFans: () -> Bool = { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard AppQuit.quitsForReal || Self.isSystemQuit else {
            MainWindowDelegate.shared.hide()
            sender.setActivationPolicy(.accessory)
            return .terminateCancel
        }
        let reply = confirmTermination(sender)
        if reply == .terminateCancel { AppQuit.quitsForReal = false }
        return reply
    }

    /// Logging out, restarting and shutting down send a quit event with a reason.
    private static var isSystemQuit: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventClass == kCoreEventClass, event.eventID == kAEQuitApplication else { return false }
        return event.attributeDescriptor(forKeyword: kAEQuitReason) != nil
    }

    private func confirmTermination(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if releaseFans() { return .terminateNow }
        // Without a way out, a broken helper would also block logging out.
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.text("The fans could not be returned to macOS. Try again.")
        alert.addButton(withTitle: L10n.text("Cancel"))
        alert.addButton(withTitle: L10n.text("Quit Anyway"))
        sender.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Not tied to the window, which macOS may leave closed at launch.
        if UserDefaults.standard.bool(forKey: "runInAccessoryMode") {
            NSApp.setActivationPolicy(.accessory)
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { AppQuit.quitsForReal = true } }
    }

    /// A click on the Dock icon shows the hidden window instead of creating another one.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard let window = MainWindowDelegate.shared.window else { return true }
        window.makeKeyAndOrderFront(nil)
        return false
    }
}
