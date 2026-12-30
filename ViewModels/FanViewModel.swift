import SwiftUI
import os
import AppKit
import Combine
import ServiceManagement

// MARK: - View Model
@MainActor
final class FanViewModel: ObservableObject {
    // Navigation, application commands and profile editors do not need every
    // RPM change. Only the visible live pages subscribe to this object.
    // RPM changes should not cause layout of the scroll view or history chart.
    final class FanPanelReadings: ObservableObject {
        @Published fileprivate(set) var fans: [FanJSON] = []
    }

    final class DashboardReadings: ObservableObject {
        let panel = FanPanelReadings()
        var fans: [FanJSON] { panel.fans }
        @Published private(set) var state = FanAvailability.loading
        @Published private(set) var timeBucket = Int(Date().timeIntervalSince1970 / 30)
        @Published private(set) var sensors: Set<TriggerRule.SensorType> = []
        @Published private(set) var history: [TempRecord] = []

        func update(_ reading: Reading, records: [TempRecord], now: Date = Date()) {
            let bucket = Int(now.timeIntervalSince1970 / 30)
            if timeBucket != bucket { timeBucket = bucket }
            if panel.fans != reading.fans { panel.fans = reading.fans }
            if state != reading.availability { state = reading.availability }
            if !sensors.isSuperset(of: reading.temperatures.keys) { sensors.formUnion(reading.temperatures.keys) }
            if history != records { history = records }
        }
    }

    enum FanAvailability {
        case loading, unavailable, fanless, available
    }

    final class WindowReadings: ObservableObject {
        let dashboard = DashboardReadings()
        let objectWillChange = ObservableObjectPublisher()
        private(set) var value = Reading()
        private(set) var history: [TempRecord] = []
        private(set) var power = PowerConditions()

        func update(_ reading: Reading, history records: [TempRecord], power conditions: PowerConditions) {
            dashboard.update(reading, records: records)
            guard value != reading || history != records || power != conditions else { return }
            objectWillChange.send()
            value = reading
            history = records
            power = conditions
        }
    }

    let windowReadings = WindowReadings()
    @Published private(set) var hasFans = false
    private var lastDisplayUpdate: TimeInterval = 0

    /// The latest reading, used by the rules and the menu bar label.
    struct Reading: Equatable {
        var fans: [FanJSON] = []
        var availability = FanAvailability.loading
        var temperatures: [TriggerRule.SensorType: Double] = [:]
    }
    private(set) var live = Reading()
    let liveDidChange = PassthroughSubject<Void, Never>()
    private let history = TempHistoryStore()
    private var tempHistory: [TempRecord] { history.tempHistory }

    var isLoadingProfiles = false
    @Published var isAuthorized: Bool = false {
        didSet {
            if !isAuthorized {
                pendingUserAction = nil
                clearModeFeedback()
            }
            restartPollingIfNeeded()
        }
    }
    @Published var linkedFans = UserDefaults.standard.bool(forKey: "linkedFans") {
        didSet { UserDefaults.standard.set(linkedFans, forKey: "linkedFans") }
    }
    @Published var selectedPage: AppPage = .dashboard {
        didSet { interfaceVisibilityChanged() }
    }
    @Published var errorMessage: String? = nil
    @Published var loginChangeFailed = false
    @Published var isAutoStart: Bool = false
    @Published var runInAccessoryMode: Bool = UserDefaults.standard.bool(forKey: "runInAccessoryMode") {
        didSet {
            UserDefaults.standard.set(runInAccessoryMode, forKey: "runInAccessoryMode")
            applyActivationPolicy()
        }
    }

    private func applyActivationPolicy() {
        let policy: NSApplication.ActivationPolicy = runInAccessoryMode ? .accessory : .regular
        NSApplication.shared.setActivationPolicy(policy)
    }
    
    /// In order of priority; the default profile is always last.
    @Published var profiles: [FanProfile] = [] {
        didSet {
            if !isLoadingProfiles {
                if let pin = pinnedProfileID, !profiles.contains(where: { $0.id == pin && $0.isEnabled }) {
                    pinnedProfileID = nil
                }
                if profiles != oldValue { saveProfiles() }
            }
        }
    }
    /// The profile shown in the editor, which is not necessarily the active one.
    @Published var editedProfileID = FanProfile.defaultID
    /// A profile chosen by hand, or nil to choose by conditions.
    @Published var pinnedProfileID: UUID? = UserDefaults.standard.string(forKey: "pinnedProfile")
        .flatMap(UUID.init(uuidString:)) {
        didSet {
            if !isLoadingProfiles { UserDefaults.standard.set(pinnedProfileID?.uuidString, forKey: "pinnedProfile") }
            updateActiveProfile()
        }
    }
    @Published var activeProfileID: UUID?
    let contextMonitor = ProfileContextMonitor()
    private(set) var powerConditions = PowerConditions()

    /// The rule currently deciding the fan speed, for highlighting it in the list.
    @Published private(set) var activeRuleID: UUID? = nil
    @Published var isRulesEngineEnabled: Bool = false {
        didSet {
            if !isLoadingProfiles { UserDefaults.standard.set(isRulesEngineEnabled, forKey: "isRulesEngineEnabled") }
            restartPollingIfNeeded()
            if isRulesEngineEnabled { pendingUserAction = nil; clearModeFeedback() }
            if !isRulesEngineEnabled {
                if !isHandingOverToManual { releaseRuleControl() }
                activeRuleID = nil
                response.resetRuleResponse()
            }
        }
    }
    @Published var maximumCommandRiseRatePercentPerSecond: Double = 6.0 {
        didSet {
            guard !isLoadingProfiles else { return }
            UserDefaults.standard.set(
                maximumCommandRiseRatePercentPerSecond,
                forKey: "maximumCommandRiseRatePercentPerSecond"
            )
        }
    }
    @Published var maximumCommandFallRatePercentPerSecond: Double = 3.0 {
        didSet {
            guard !isLoadingProfiles else { return }
            UserDefaults.standard.set(
                maximumCommandFallRatePercentPerSecond,
                forKey: "maximumCommandFallRatePercentPerSecond"
            )
        }
    }
    @Published var coolingTemperatureHysteresis: Double = 5.0 {
        didSet {
            guard !isLoadingProfiles else { return }
            UserDefaults.standard.set(coolingTemperatureHysteresis, forKey: "coolingTemperatureHysteresis")
        }
    }
    @Published var minimumCommandChangePercent: Double = 4.0 {
        didSet {
            guard !isLoadingProfiles else { return }
            UserDefaults.standard.set(minimumCommandChangePercent, forKey: "minimumCommandChangePercent")
        }
    }
    @Published var coolingConfirmationSeconds: Double = 8.0 {
        didSet {
            guard !isLoadingProfiles else { return }
            UserDefaults.standard.set(coolingConfirmationSeconds, forKey: "coolingConfirmationSeconds")
        }
    }
    private var profileControl = ProfileControl()
    private var manualControl = ManualControl()
    private var sleepState = SleepState()
    /// Kept while the fans slow down after its rule has cleared.
    var drivingSensor: TriggerRule.SensorType?
    var response = ThermalController()
    private var sanitizer = TemperatureSanitizer()
    private var userControlPending = 0
    @Published private(set) var modeFeedback = FanModeFeedback.empty

    private func clearModeFeedback() {
        if modeFeedback != FanModeFeedback.empty { modeFeedback = .empty }
    }
    private var pendingUserAction: (() -> Void)?
    private var isHandingOverToManual = false
    private let emergencyBypassPercent = RuleEvaluator.emergencyPercent
    private let releaseToAutoPercent = 0.5
    
    private var timer: Timer? = nil
    private var isStatusUpdateInProgress = false
    private var readingGeneration = 0
    
    private let helper: FanHelper
    /// Runs on `smcQueue`.
    nonisolated private let readStatus: @Sendable () -> SystemStatusJSON?
    var isProfileControlRunning: Bool { isRulesEngineEnabled && isAuthorized }
    private var isAuthorizing = false
    private var hasPublishedReading = false
    private var hasCheckedForAbandonedControl = false

    private func terminate() {
        history.saveHistory()
    }

    /// Blocks until macOS controls the fans again, including fans set by hand: without this
    /// app nothing would raise a manual speed when the Mac gets hot. This must not wait for
    /// the main queue, since an update quits the app from there.
    /// Fans stay at their speed when the app quits, until it starts again. On Apple
    /// Silicon, macOS stops them at moderate temperatures once it gets them back.
    static let keepsFanSpeedsOnQuitKey = "keepsFanSpeedsOnQuit"
    private var keepsFanSpeedsOnQuit: Bool { UserDefaults.standard.bool(forKey: Self.keepsFanSpeedsOnQuitKey) }

    /// While the Mac sleeps nothing here can respond to its temperature, so the fans go
    /// back to macOS, which sets their speed automatically. Wake restores them.
    static let autoFansDuringSleepKey = "autoFansDuringSleep"
    private var autoFansDuringSleep: Bool {
        UserDefaults.standard.object(forKey: Self.autoFansDuringSleepKey) as? Bool ?? true
    }
    /// Fanner set the fans or a command for them is under way.
    private var holdsFans: Bool { profileControl.isApplied || profileControl.isCommandPending || manualControl.isRequested }

    private func returnFansForSleep() {
        guard autoFansDuringSleep else { return }
        sleepState.system = true
        guard isAuthorized, holdsFans || live.fans.contains(where: \.isManual) else { return }
        // macOS waits for this observer before sleeping. Ownership is kept, so that the
        // speeds come back on wake as after a reset by the firmware.
        let success = helper.resetAllSync(timeout: 3)
        Self.controlLog.notice("Returning the fans to macOS for sleep: \(success ? "done" : "failed", privacy: .public)")
        profileControl.lastSetPercent = nil
        // A profile then hands the fans back on wake before it applies them again.
        if !success && profileControl.isApplied { profileControl.needsReset = true }
    }

    /// `replacement` is the app that an update installs. Its helper has to be the one
    /// installed now, or the kept fans could not be changed until it is authorized.
    func releaseFansBeforeExit(replacingWith replacement: URL? = nil) -> Bool {
        guard holdsFans || (isAuthorized && live.fans.contains(where: \.isManual)) else { return true }
        let helperStays = replacement.map(HelperClient.installedHelperMatches(app:)) ?? true
        // Commands that already started finish first, so that linked fans do not end up
        // half manual. If they do not finish in time, macOS gets the fans back instead.
        if keepsFanSpeedsOnQuit, helperStays, isAuthorized, helper.waitUntilIdle(timeout: 8) {
            Self.controlLog.notice("Quitting without returning the fans to macOS, as set")
            return true
        }
        pendingUserAction = nil
        // Normally a fraction of a second. The limit covers the handover that an
        // interrupted speed change can leave behind on Apple Silicon.
        guard isAuthorized, helper.resetAllSync(timeout: 8) else { return false }
        // The command that was running is gone with the reset.
        profileControl = ProfileControl()
        manualControl.isRequested = false
        response.resetRuleResponse()
        return true
    }

    /// Takes ownership of manual fans that no manual setting of this session explains, so
    /// that the rules, or the release to macOS, apply to them. These are fans left behind
    /// by a crash, and manual speeds that were set before profile control was turned on.
    private func adoptManualFans(_ fans: [FanJSON]) {
        guard isAuthorized, !profileControl.isCommandPending, !fans.isEmpty else { return }
        let isFirstReading = !hasCheckedForAbandonedControl
        hasCheckedForAbandonedControl = true
        if isFirstReading, !isRulesEngineEnabled, keepsFanSpeedsOnQuit, fans.contains(where: \.isManual) {
            // Kept on purpose when the app last quit: they are the user's manual speeds.
            manualControl.isRequested = true
            for fan in fans where fan.isManual { manualControl.targets[fan.id] = fan.targetSpeed }
            return
        }
        if isRulesEngineEnabled || isFirstReading, fans.contains(where: \.isManual) { profileControl.isApplied = true }
    }

    /// Tests pass a stand-in helper and readings, and start no timer.
    #if DEBUG
    private(set) var isPreview = false

    init(preview scenario: PreviewScenario) {
        isPreview = true
        helper = PreviewHelper()
        readStatus = { nil }
        isLoadingProfiles = true // Keep interactive edits in memory.
        let hot = scenario == .hot
        let cpu = hot ? 94.0 : 62.0
        let state: FanAvailability
        switch scenario {
        case .loading: state = .loading
        case .offline: state = .unavailable
        case .fanless: state = .fanless
        default: state = .available
        }
        let fans = state == .available ? [
            FanJSON(id: 0, name: "Left", currentSpeed: hot ? 5600 : 2240, minSpeed: 1200,
                    maxSpeed: 6000, targetSpeed: hot ? 5800 : 2300, mode: 0),
            FanJSON(id: 1, name: "Right", currentSpeed: hot ? 5400 : 3100, minSpeed: 1100,
                    maxSpeed: 5800, targetSpeed: hot ? 5600 : 3200, mode: 1)
        ] : []
        let empty = scenario == .loading || scenario == .offline
        let now = Date()
        var records: [TempRecord] = []
        if !empty {
            for minute in 0...60 {
                let value = cpu + 7 * sin(Double(minute) / 5)
                records.append(TempRecord(timestamp: now.addingTimeInterval(Double(minute - 60) * 60),
                    cpu: value, gpu: value - 9, battery: 33, fanTargetPercent: fans.isEmpty ? nil : value - 20))
            }
        }
        let rules = [TriggerRule(ruleType: .curve), TriggerRule(sensor: .gpu, thresholdTemp: 70),
                     TriggerRule(isEnabled: false, sensor: .battery)]
        let profile = FanProfile(name: "Video editing", rules: rules)
        _profiles = Published(initialValue: [profile, FanProfile(id: FanProfile.defaultID, name: "Default")])
        _editedProfileID = Published(initialValue: profile.id)
        _activeProfileID = Published(initialValue: profile.id)
        _pinnedProfileID = Published(initialValue: nil)
        _isRulesEngineEnabled = Published(initialValue: hot)
        _activeRuleID = Published(initialValue: hot ? rules.first?.id : nil)
        _isAuthorized = Published(initialValue: scenario != .locked)
        _hasFans = Published(initialValue: !fans.isEmpty)
        _linkedFans = Published(initialValue: false)
        _runInAccessoryMode = Published(initialValue: false)
        live = Reading(fans: fans, availability: state,
                       temperatures: empty ? [:] : [.cpu: cpu, .gpu: cpu - 9, .battery: 33])
        contextMonitor.simulateDeniedAccess()
        windowReadings.update(live, history: records, power: PowerConditions())
        menuReadings.update(live)
    }
    #endif

    init(helper: FanHelper = HelperClient(), readStatus: (@Sendable () -> SystemStatusJSON?)? = nil, startsPolling: Bool = true) {
        self.helper = helper
        isAutoStart = SMAppService.mainApp.status == .enabled
        powerConditions = .current()
        let smc = SMC.shared
        self.readStatus = readStatus ?? { SystemStatusReader.read(from: smc, allowSensorOnly: true) }
        contextMonitor.changed = { [weak self] in self?.updateActiveProfile() }
        checkAuthorization()
        loadProfiles()
        loadResponseSettings()
        history.loadHistory()
        observeMenus()
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.interfaceVisibilityChanged() }
            }
        }
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.sleepState.displays else { return }
                self.smcQueue.async { self.powerNeedsRefresh = true }
                self.updateStatus()
            }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.returnFansForSleep() }
        }
        workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.didWake() }
        }
        workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setScreensSleeping(true) }
        }
        workspace.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.setScreensSleeping(false)
                self.menuReadings.update(self.live)
                self.interfaceVisibilityChanged()
            }
        }
        // Posted on the main thread, which waits for it before the app ends.
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: nil
        ) { [weak self] _ in MainActor.assumeIsolated { self?.terminate() } }
        if startsPolling { startPolling() }
    }

    private func didWake() {
        sleepState.system = false
        // screensDidWake can arrive later. Until then a profile for awake displays
        // would not match, and the fans would go to macOS for a moment.
        setScreensSleeping(CGDisplayIsAsleep(CGMainDisplayID()) != 0)
        profileControl.lastSetPercent = nil
        readingGeneration += 1
        live.temperatures.removeAll()
        response.resetRuleResponse()
        sanitizer = TemperatureSanitizer()
        contextMonitor.reset()
        smcQueue.async { [smc] in smc.refreshAfterWake(); self.powerNeedsRefresh = true }
        // Firmware may return manual fans to macOS during sleep; restore them.
        if !manualControl.targets.isEmpty { manualControl.beginTakeover() }
        profileControl.modeMismatchCounts.removeAll()
        updateStatus()
    }
    
    private func setScreensSleeping(_ asleep: Bool) {
        // Firmware may have returned manual fans to macOS while the displays slept.
        if sleepState.displays && !asleep && !manualControl.targets.isEmpty { manualControl.beginTakeover() }
        sleepState.displays = asleep
        if powerConditions.isAsleep != asleep {
            powerConditions.isAsleep = asleep
            updateActiveProfile()
        }
        restartPollingIfNeeded()
    }

    func checkAuthorization() { isAuthorized = HelperClient.isAuthorized }

    func authorize() {
        guard !isAuthorizing else { return }
        let command: String
        do {
            command = try HelperClient.installCommand()
        } catch is CodeSignature.Failure {
            errorMessage = L10n.text("The helper tool in this copy of Fanner is not signed by its developer. Download Fanner again.")
            return
        } catch {
            errorMessage = L10n.text("Helper tool ‘smc-helper’ not found. Please verify project compilation.")
            return
        }
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let appleScriptSource = "do shell script \"\(escaped)\" with administrator privileges"

        guard let appleScript = NSAppleScript(source: appleScriptSource) else {
            self.errorMessage = L10n.text("Failed to compile authorization script.")
            return
        }
        
        isAuthorizing = true
        // The script is used on this one queue only, after it was made here.
        nonisolated(unsafe) let script = appleScript
        DispatchQueue.global(qos: .userInitiated).async {
            var error: NSDictionary? = nil
            script.executeAndReturnError(&error)
            
            DispatchQueue.main.async {
                self.isAuthorizing = false
                if let err = error {
                    let desc = err[NSAppleScript.errorMessage] as? String ?? L10n.text("Authorization rejected or failed.")
                    self.errorMessage = desc
                    self.checkAuthorization()
                } else {
                    self.errorMessage = nil
                    self.checkAuthorization()
                    self.updateStatus()
                }
            }
        }
    }
    
    // MARK: - Polling

    nonisolated private let smcQueue = DispatchQueue(label: "Fanner.smc", qos: .utility)
    nonisolated private var smc: SMC { SMC.shared }

    func startPolling(readImmediately: Bool = true) {
        timer?.invalidate()
        guard let interval = refreshPolicy.sensorInterval else { timer = nil; return }
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            // Scheduled on the main run loop.
            MainActor.assumeIsolated { self?.updateStatus() }
        }
        // A generous tolerance lets macOS combine this with other wake-ups.
        timer.tolerance = interval * 0.2
        // Common modes keep the rules running while a menu is open or a slider is dragged.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        if readImmediately { updateStatus() }
    }

    private func restartPollingIfNeeded() {
        #if DEBUG
        guard !isPreview else { return }
        #endif
        let interval = refreshPolicy.sensorInterval
        guard timer?.timeInterval != interval else { return }
        let faster = interval.map { $0 < (timer?.timeInterval ?? .infinity) } ?? false
        startPolling(readImmediately: faster)
    }

    private var refreshPolicy: RefreshPolicy {
        RefreshPolicy(power: powerConditions, visible: isInterfaceVisible, active: NSApp?.isActive == true,
                      asleep: sleepState.displays, profileEnabled: isProfileControlRunning && live.availability != .fanless,
                      controlling: isProfileControlRunning && live.availability != .fanless && activeProfile?.mode != .system,
                      manual: manualControl.isRequested || live.fans.contains(where: \.isManual),
                      pending: modeFeedback.isSettling || profileControl.isApplied || profileControl.isCommandPending || userControlPending > 0 ||
                          pendingUserAction != nil || profileControl.needsReset)
    }

    /// An open menu shows a snapshot, so it need not accelerate background polling.
    private var isInterfaceVisible: Bool { isWindowVisible && selectedPage != .settings }
    @Published private(set) var isWindowVisible = false
    // A submenu can finish tracking before its parent. Keep the original rows
    // until the last menu closes, even when the dashboard is also visible.
    var isMenuOpen: Bool { menuReadings.isTracking }
    let menuTrackingChanged = PassthroughSubject<Bool, Never>()
    let menuReadings = MenuReadings()

    final class MenuReadings: ObservableObject {
        @Published private(set) var value = Reading()
        private var trackingMenus = Set<ObjectIdentifier>()
        var isTracking: Bool { !trackingMenus.isEmpty }

        func update(_ reading: Reading) {
            if !isTracking && value != reading { value = reading }
        }

        func track(_ menu: NSMenu, open: Bool) {
            let id = ObjectIdentifier(menu)
            if open { trackingMenus.insert(id) }
            else { trackingMenus.remove(id) }
        }
    }

    func setWindowVisible(_ visible: Bool) {
        guard visible != isWindowVisible else { return }
        isWindowVisible = visible
        interfaceVisibilityChanged()
    }

    private func observeMenus() {
        for (name, isOpen) in [
            (NSMenu.didBeginTrackingNotification, true),
            (NSMenu.didEndTrackingNotification, false)
        ] {
            // Menus track on the main thread, so this runs there without a hop.
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] notification in
                let menu = notification.object as? NSMenu
                MainActor.assumeIsolated { self?.menuTracking(menu, isOpen: isOpen) }
            }
        }
    }

    private func menuTracking(_ menu: NSMenu?, isOpen: Bool) {
        guard let menu else { return }
        let wasOpen = isMenuOpen
        menuReadings.track(menu, open: isOpen)
        guard wasOpen != isMenuOpen else { return }
        menuTrackingChanged.send(isMenuOpen)
        if !isMenuOpen {
            menuReadings.update(live)
            if isInterfaceVisible { publishLiveReading() }
        }
    }

    private func interfaceVisibilityChanged() {
        if isInterfaceVisible { publishLiveReading() }
        restartPollingIfNeeded()
    }

    private func publishLiveReading(force: Bool = true) {
        guard !isMenuOpen, !sleepState.displays else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard force || refreshPolicy.shouldPublish(elapsed: now - lastDisplayUpdate,
                                                   old: windowReadings.value.fans, new: live.fans) else { return }
        lastDisplayUpdate = now
        windowReadings.update(live, history: tempHistory, power: powerConditions)
    }

    /// Power source and lid state change rarely, and reading them costs IOKit and
    /// registry lookups. Only on `smcQueue`.
    nonisolated(unsafe) private var cachedPower: (conditions: PowerConditions, time: TimeInterval)?
    nonisolated(unsafe) private var powerNeedsRefresh = false
    nonisolated private func currentPowerConditions() -> PowerConditions {
        let now = ProcessInfo.processInfo.systemUptime
        if !powerNeedsRefresh, let cachedPower, now - cachedPower.time < 10 { return cachedPower.conditions }
        let conditions = PowerConditions.current()
        cachedPower = (conditions, now)
        powerNeedsRefresh = false
        return conditions
    }

    func updateStatus() {
        guard !isStatusUpdateInProgress else { return }
        isStatusUpdateInProgress = true
        let generation = readingGeneration

        // Sensors are read in this process. Starting the helper for every reading cost
        // far more energy than the reading itself; it is needed only to change speeds.
        smcQueue.async { [weak self, readStatus] in
            let status = readStatus()
            var conditions = self?.currentPowerConditions() ?? PowerConditions.current()
            DispatchQueue.main.async {
                guard let self else { return }
                self.isStatusUpdateInProgress = false
                conditions.isAsleep = self.sleepState.displays
                guard generation == self.readingGeneration else { self.updateStatus(); return }
                let powerChanged = conditions != self.powerConditions
                if powerChanged {
                    self.powerConditions = conditions
                    self.updateActiveProfile()
                }
                self.accept(status ?? SystemStatusJSON(fans: [], cpuTemp: nil, gpuTemp: nil, batteryTemp: nil),
                            powerChanged: powerChanged)
            }
        }
    }

    private func accept(_ status: SystemStatusJSON, powerChanged: Bool) {
        var reading = Reading(fans: status.fans)
        reading.availability = !status.fans.isEmpty ? .available :
            (status.reportedFanCount == 0 ? .fanless : .unavailable)
        for (sensor, value) in [
            (TriggerRule.SensorType.cpu, status.cpuTemp), (.gpu, status.gpuTemp), (.battery, status.batteryTemp)
        ] {
            if sensor == .battery && powerConditions.batteryLevel == nil { continue }
            reading.temperatures[sensor] = sanitizer.acceptTemperature(value, previous: live.temperatures[sensor], sensor: sensor)
        }
        var feedback = modeFeedback
        if userControlPending == 0 { feedback.confirm(reading.fans) }
        let confirmed = feedback != modeFeedback
        if confirmed { modeFeedback = feedback }
        let changed = reading != live
        if changed {
            live = reading
            let available = !reading.fans.isEmpty
            if hasFans != available { hasFans = available }
            if !sleepState.displays { menuReadings.update(reading) }
        }
        if !sleepState.displays && (changed || powerChanged) { liveDidChange.send() }
        if profileControl.isApplied {
            profileControl.recordModes(of: reading.fans, duringTakeover: manualControl.isTakingOver())
        }
        let reasserted = reassertManualFans(status.fans)
        if !reasserted, userControlPending == 0, !status.fans.isEmpty, !status.fans.contains(where: \.isManual) {
            manualControl.isRequested = false
        }
        adoptManualFans(status.fans)
        contextMonitor.refresh(profiles: profiles, automatic: isProfileControlRunning && effectivePin == nil && hasFans)
        evaluateRules()
        restartPollingIfNeeded()
        history.recordHistoryIfNeeded(temperatures: live.temperatures, fans: live.fans)
        if isInterfaceVisible || (!hasPublishedReading && (!reading.fans.isEmpty || !reading.temperatures.isEmpty)) {
            publishLiveReading(force: !hasPublishedReading || confirmed || powerChanged)
            hasPublishedReading = true
        }
    }

    private func setFanMode(fanId: Int, mode: Int, speed: Int? = nil, request: UUID? = nil,
                            reassertion: Bool = false) {
        guard isAuthorized else {
            if let request { modeFeedback.completed(fanId, request: request, success: false) }
            return
        }
        if mode == 1 { manualControl.isRequested = true }
        userControlPending += 1
        readingGeneration += 1
        restartPollingIfNeeded()
        let generation = manualControl.generation
        helper.set(fan: fanId, mode: mode, speed: speed) { [weak self] success in
            guard let self else { return }
            self.userControlPending -= 1
            if generation != self.manualControl.generation {
                // The fans went back to macOS after this command was sent.
            } else if success, mode == 1, let speed {
                // Every change from automatic to manual is a new takeover, also for a fan
                // that was manual before and that macOS took back since.
                let wasManual = self.live.fans.first { $0.id == fanId }?.isManual ?? false
                // A reassertion stays inside its window, so its limit holds.
                if !reassertion, self.manualControl.targets[fanId] == nil || !wasManual { self.manualControl.beginTakeover() }
                self.manualControl.targets[fanId] = speed
            } else if mode == 0 {
                self.manualControl.targets[fanId] = nil
            }
            self.readingGeneration += 1
            if let request {
                self.modeFeedback.completed(fanId, request: request, success: success)
            }
            // Linked writes finish serially. Read once after the final completion.
            if self.userControlPending == 0 { self.updateStatus() }
        }
    }

    /// Finish releasing profile ownership before applying an explicit command. If a
    /// reset fails, the next poll retries it and retains the latest user action.
    private func performUserAction(feedback: FanModeFeedback = .empty, keepsManual: Bool = false,
                                   _ action: @escaping () -> Void) {
        if modeFeedback != feedback { modeFeedback = feedback }
        pendingUserAction = action
        hasCheckedForAbandonedControl = true
        // The helper coalesces writes by fan. Only a global action or the start
        // of a profile handoff should discard pending writes for other fans.
        let handsOver = keepsManual && profileControl.isApplied && !profileControl.isCommandPending
        if feedback == .empty || isRulesEngineEnabled { helper.cancelPending() }
        isHandingOverToManual = handsOver
        if isRulesEngineEnabled { isRulesEngineEnabled = false }
        isHandingOverToManual = false
        if handsOver {
            // The fans stay manual, so the profile hands them over directly. A reset
            // in between stopped them, and they need about 12 seconds to spin up again.
            Self.controlLog.notice("Handing profile control to a manual command without a reset")
            forgetRuleControl()
            pendingUserAction = nil
            action()
        } else if profileControl.isApplied || profileControl.isCommandPending {
            releaseRuleControl()
        } else {
            pendingUserAction = nil
            action()
        }
    }

    func changeFanMode(fanId: Int, mode: Int) {
        guard isAuthorized, live.fans.contains(where: { $0.id == fanId }) else { return }
        let ids = linkedFans ? live.fans.map(\.id) : [fanId]
        guard !ids.allSatisfy({ modeFeedback[$0] == mode }) else { return }
        let linked = linkedFans
        var feedback = modeFeedback
        _ = feedback.begin(ids: ids, mode: mode)
        // A direct handover only when every fan stays manual; otherwise the profile's
        // other fans would keep its last speed with nothing controlling them.
        let coversAll = Set(ids) == Set(live.fans.map(\.id))
        performUserAction(feedback: feedback, keepsManual: mode == 1 && coversAll) { [weak self] in
            guard let self else { return }
            let queued = self.modeFeedback.takeQueued()
            let start = linked ? FanJSON.linkedStart(self.live.fans) : nil
            for (id, mode, request) in queued {
                guard let fan = self.live.fans.first(where: { $0.id == id }) else {
                    self.modeFeedback.completed(id, request: request, success: false)
                    continue
                }
                let speed = mode == 1 ? (start.map { fan.rpm(forFraction: $0) } ?? self.manualStartSpeed(of: fan)) : nil
                self.setFanMode(fanId: id, mode: mode, speed: speed, request: request)
            }
        }
    }

    /// Manual control starts where the fan is now, so that switching does not stop
    /// cooling that macOS had already started.
    private func manualStartSpeed(of fan: FanJSON) -> Int {
        fan.currentSpeed.clamped(to: fan.minSpeed...max(fan.maxSpeed, fan.minSpeed))
    }

    /// Only a local click can align existing manual targets. Loading synced
    /// preferences must not issue a fan command or disable a profile.
    func setFanLink(_ enabled: Bool) {
        guard linkedFans != enabled else { return }
        linkedFans = enabled
        guard enabled, isAuthorized, !isRulesEngineEnabled, userControlPending == 0,
              pendingUserAction == nil, !modeFeedback.isSettling,
              let target = FanJSON.linkedTarget(live.fans),
              live.fans.contains(where: { $0.rpm(forFraction: target) != $0.targetSpeed }) else { return }
        setAllToPercentage(target)
    }

    func changeFanSpeed(fanId: Int, fraction: Double) {
        guard let request = FanSpeedRequest(fanID: fanId, fraction: fraction, linked: linkedFans,
                                            authorized: isAuthorized, fans: live.fans) else { return }
        performUserAction(keepsManual: request.keepsManual) { [weak self] in
            guard let self else { return }
            request.apply(to: self.live.fans) { id, rpm in
                self.setFanMode(fanId: id, mode: 1, speed: rpm)
            }
        }
    }

    func resetAll() {
        performUserAction { [weak self] in self?.resetUserFans() }
    }

    private func resetUserFans() {
        manualControl.end()
        helper.reset { [weak self] success in
            DispatchQueue.main.async {
                if success {
                    self?.manualControl.end()
                    self?.manualControl.isRequested = false
                    self?.restartPollingIfNeeded()
                    self?.updateStatus()
                }
            }
        }
    }

    func setAllToPercentage(_ pct: Double) {
        performUserAction(keepsManual: true) { [weak self] in self?.applyUserPercentage(pct) }
    }

    private func applyUserPercentage(_ pct: Double) {
        for fan in live.fans {
            let speed = fan.rpm(forFraction: pct)
            setFanMode(fanId: fan.id, mode: 1, speed: speed)
        }
    }

    /// `line` names the caller in the log, to explain why macOS got the fans back.
    private func releaseRuleControl(line: Int = #line) {
        guard profileControl.isApplied, !profileControl.isCommandPending else { return }
        Self.controlLog.notice("Releasing fans to macOS from line \(line, privacy: .public)")
        profileControl.isCommandPending = true
        helper.reset { [weak self] success in
            DispatchQueue.main.async {
                guard let self else { return }
                self.profileControl.isCommandPending = false
                if success {
                    self.forgetRuleControl()
                    self.manualControl.isRequested = false
                    self.manualControl.end()
                    let action = self.pendingUserAction
                    self.pendingUserAction = nil
                    action?()
                    self.restartPollingIfNeeded()
                }
            }
        }
    }

    static let controlLog = Logger(subsystem: "us.myong.Fanner", category: "control")

    /// Profile ownership ends; the fans keep whatever mode they have.
    private func forgetRuleControl() {
        profileControl.forget()
        drivingSensor = nil
        response.resetRuleResponse()
    }

    /// Average actual speed of the fans, as a percentage of their range.
    private func currentFanPercent() -> Double? {
        let values = live.fans.compactMap { fan -> Double? in
            let range = Double(fan.maxSpeed - fan.minSpeed)
            guard range > 0 else { return nil }
            return min(max(Double(fan.currentSpeed - fan.minSpeed) / range * 100, 0), 100)
        }
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }


    /// Sends a manual command again when macOS took the fan back during a takeover.
    /// Returns whether it did, so the manual request is not given up meanwhile.
    private func reassertManualFans(_ fans: [FanJSON]) -> Bool {
        guard isAuthorized, !sleepState.system, !isRulesEngineEnabled, !profileControl.isApplied, userControlPending == 0,
              pendingUserAction == nil else { return false }
        let lost = manualControl.reassertion(for: fans)
        guard !lost.isEmpty else { return false }
        Self.controlLog.notice("macOS took back \(lost.count, privacy: .public) fan(s) during a takeover; sending manual again")
        for (fan, speed) in lost { setFanMode(fanId: fan, mode: 1, speed: speed, reassertion: true) }
        return true
    }

    private func applyRuleControl(_ percent: Double) {
        guard !profileControl.isCommandPending, !live.fans.isEmpty else { return }
        profileControl.isCommandPending = true
        if !profileControl.isApplied { manualControl.beginTakeover() }
        // Keep ownership even after a partial failure, so a later tick can reset it.
        profileControl.isApplied = true
        var remaining = live.fans.count
        var allSucceeded = true
        for fan in live.fans {
            let speed = Int(Double(fan.minSpeed) + Double(fan.maxSpeed - fan.minSpeed) * min(max(percent, 0), 100) / 100)
            helper.set(fan: fan.id, mode: 1, speed: speed) { [weak self] success in
                DispatchQueue.main.async {
                    guard let self else { return }
                    allSucceeded = allSucceeded && success
                    remaining -= 1
                    if remaining == 0 {
                        self.profileControl.isCommandPending = false
                        self.profileControl.lastSetPercent = allSucceeded && self.isRulesEngineEnabled ? percent : nil
                        if allSucceeded { self.profileControl.modeMismatchCounts.removeAll() }
                        else {
                            Self.controlLog.error("A fan command of the profile failed")
                            self.profileControl.needsReset = true
                            self.releaseRuleControl()
                        }
                    }
                }
            }
        }
    }

    func evaluateRules() {
        guard isAuthorized, !sleepState.system else { return }
        if profileControl.needsReset { releaseRuleControl(); return }
        guard isRulesEngineEnabled else {
            if activeRuleID != nil { activeRuleID = nil }
            releaseRuleControl()
            return
        }
        guard !profileControl.isCommandPending else { return }
        if activeProfile?.mode == .system {
            if activeRuleID != nil { activeRuleID = nil }
            releaseRuleControl()
            return
        }
        response.maximumCommandRiseRatePercentPerSecond = maximumCommandRiseRatePercentPerSecond
        response.maximumCommandFallRatePercentPerSecond = maximumCommandFallRatePercentPerSecond
        response.coolingTemperatureHysteresis = coolingTemperatureHysteresis
        response.minimumCommandChangePercent = minimumCommandChangePercent
        response.coolingConfirmationSeconds = coolingConfirmationSeconds
        response.heldControlTemperatures = response.heldControlTemperatures.filter { live.temperatures[$0.key] != nil }

        // Update the hysteresis state of every sensor on every pass. With the
        // first-match policy a later rule may be skipped for a long time, and it must
        // not resume from a temperature that was held back then.
        var controlTemperatures: [TriggerRule.SensorType: Double] = [:]
        for (sensor, measured) in live.temperatures {
            controlTemperatures[sensor] = response.temperatureForFanControl(measured, sensor: sensor)
        }
        let decision = activeProfile.flatMap {
            RuleEvaluator.decide(profile: $0, temperatures: controlTemperatures)
        }
        // A constant speed depends on the temperature of the chip for its protection.
        let mustRelease = drivingSensor.map {
            RuleEvaluator.mustRelease(drivingSensor: $0, temperatures: live.temperatures,
                                      hasDemand: decision != nil)
        } ?? (activeProfile?.mode == .fixed && live.temperatures.hottest == nil)
        if profileControl.isApplied, mustRelease {
            releaseRuleControl()
            return
        }
        if activeRuleID != decision?.ruleID {
            activeRuleID = decision?.ruleID
        }

        if let decision {
            drivingSensor = activeProfile?.rules.first { $0.id == decision.ruleID }?.sensor
        }

        var desiredPercent = decision?.percent ?? 0.0
        // Also while the fans slow down after the last rule has cleared.
        if profileControl.isApplied, let hottest = live.temperatures.hottest {
            if hottest >= RuleEvaluator.fixedSpeedProtectionTemperature { desiredPercent = 100 }
            desiredPercent = max(desiredPercent, RuleEvaluator.minimumPercent(hottest: hottest))
        }
        if desiredPercent == 0, !profileControl.isApplied {
            // macOS is in control. Starting the rate limiter from 0% at the first request
            // would slow down fans that macOS has already sped up.
            response.resetRuleResponse()
            return
        }
        let now = Date()
        if !profileControl.isApplied, response.filteredRuleTargetPercent == nil,
           let current = currentFanPercent(), current > desiredPercent {
            // Taking over fans that run faster than the profile asks: slow them down at
            // the configured rate instead of at once. A higher demand still applies at once.
            response.filteredRuleTargetPercent = current
            response.lastRuleEvaluationDate = now
        }
        let stabilizedPercent = response.deadbandedRuleTarget(toward: desiredPercent, now: now)
        let minimum = RuleEvaluator.minimumPercent(hottest: live.temperatures.hottest)
        let filteredPercent = response.filteredRuleTarget(toward: stabilizedPercent, now: now, minimumPercent: minimum)

        // When all rules clear, ramp down to the physical fan minimum first, then
        // yield control back to macOS instead of switching to Auto abruptly.
        if desiredPercent > 0.0 || filteredPercent > releaseToAutoPercent {
            let requiresEmergencyIncrease = stabilizedPercent >= emergencyBypassPercent
                && (profileControl.lastSetPercent == nil || filteredPercent > profileControl.lastSetPercent!)
            if !profileControl.isApplied ||
                profileControl.lastSetPercent == nil ||
                profileControl.lastSetPercent! < minimum ||
                requiresEmergencyIncrease ||
                abs(filteredPercent - profileControl.lastSetPercent!) >= 0.1 {
                applyRuleControl(filteredPercent)
            }
        } else if profileControl.isApplied {
            releaseRuleControl()
        }
    }
    
    func toggleAutoStart(_ newValue: Bool) {
        do {
            if (newValue) {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch { }
        isAutoStart = SMAppService.mainApp.status == .enabled
        loginChangeFailed = isAutoStart != newValue
        if !loginChangeFailed { UserDefaults.standard.set(newValue, forKey: "startAtLogin") }
    }
    
    // MARK: - Temperature History Management
}

#if DEBUG
// MARK: - Canvas fixtures. Edit the values here to change every preview.
enum PreviewScenario {
    case dual, hot, locked, fanless, loading, offline
}

private final class PreviewHelper: FanHelper {
    func set(fan: Int, mode: Int, speed: Int?, completion: @escaping (Bool) -> Void) { completion(true) }
    func reset(completion: @escaping (Bool) -> Void) { completion(true) }
    func resetAllSync(timeout: TimeInterval) -> Bool { true }
    func waitUntilIdle(timeout: TimeInterval) -> Bool { true }
    func cancelPending() {}
}

@MainActor
struct FannerPreview<Content: View>: View {
    @StateObject private var model: FanViewModel
    private let content: (FanViewModel) -> Content

    init(_ scenario: PreviewScenario = .dual, @ViewBuilder content: @escaping (FanViewModel) -> Content) {
        _model = StateObject(wrappedValue: FanViewModel(preview: scenario))
        self.content = content
    }

    var body: some View {
        content(model)
            .defaultAppStorage(CanvasStorage.defaults)
    }

}

private enum CanvasStorage {
    static let defaults = UserDefaults(suiteName: "Fanner.Canvas")!
}
#endif
