import AppKit
import XCTest

/// Records commands instead of running the helper, so that no real fan changes.
private final class RecordingHelper: FanHelper {
    private(set) var commands: [String] = []
    var resetAllSucceeds = true

    func set(fan: Int, mode: Int, speed: Int?, completion: @escaping (Bool) -> Void) {
        commands.append(mode == 1 ? "set \(fan) manual \(speed ?? -1)" : "set \(fan) auto")
        DispatchQueue.main.async { completion(true) }
    }
    func reset(completion: @escaping (Bool) -> Void) {
        commands.append("reset")
        DispatchQueue.main.async { completion(true) }
    }
    func resetAllSync(timeout: TimeInterval) -> Bool {
        commands.append("resetAllSync")
        return resetAllSucceeds
    }
    func waitUntilIdle(timeout: TimeInterval) -> Bool {
        commands.append("waitUntilIdle")
        return true
    }
    func cancelPending() {}
    func clear() { commands.removeAll() }
    var manualCommands: [String] { commands.filter { $0.contains("manual") } }
}

/// Readings that a test changes; read on the view model's SMC queue.
private final class FakeSensors: @unchecked Sendable {
    private let lock = NSLock()
    private var value: SystemStatusJSON

    init(mode: Int, target: Int = 1200, cpu: Double = 60) {
        value = Self.status(mode: mode, target: target, cpu: cpu)
    }
    var status: SystemStatusJSON {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set { lock.lock(); value = newValue; lock.unlock() }
    }
    func set(mode: Int, target: Int = 1200, cpu: Double = 60) { status = Self.status(mode: mode, target: target, cpu: cpu) }

    static func status(mode: Int, target: Int, cpu: Double) -> SystemStatusJSON {
        let fan = FanJSON(id: 0, name: "Fan", currentSpeed: target, minSpeed: 1000, maxSpeed: 6000,
                          targetSpeed: target, mode: mode)
        return SystemStatusJSON(fans: [fan], cpuTemp: cpu, gpuTemp: nil, batteryTemp: nil, reportedFanCount: 1)
    }
}

@MainActor
final class SleepWakeTests: XCTestCase {
    private let keys = ["fanProfiles", "triggerRules", "isRulesEngineEnabled", "pinnedProfile", "linkedFans",
                        FanViewModel.autoFansDuringSleepKey, FanViewModel.keepsFanSpeedsOnQuitKey, "tempHistory"]
    private var saved: [String: Any] = [:]
    private var helper: RecordingHelper!
    private var sensors: FakeSensors!

    override func setUp() {
        super.setUp()
        for key in keys {
            if let value = UserDefaults.standard.object(forKey: key) { saved[key] = value }
            UserDefaults.standard.removeObject(forKey: key)
        }
        helper = RecordingHelper()
    }

    override func tearDown() {
        for key in keys { UserDefaults.standard.removeObject(forKey: key) }
        for (key, value) in saved { UserDefaults.standard.set(value, forKey: key) }
        super.tearDown()
    }

    private func makeViewModel(sensors: FakeSensors) -> FanViewModel {
        self.sensors = sensors
        let viewModel = FanViewModel(helper: helper, readStatus: { sensors.status }, startsPolling: false)
        viewModel.isAuthorized = true
        return viewModel
    }

    /// A profile that keeps the fans at a constant speed whatever the temperature.
    private func startFixedProfile(_ viewModel: FanViewModel, percent: Double = 60) {
        guard let index = viewModel.profiles.firstIndex(where: \.isDefault) else { return XCTFail("no default profile") }
        viewModel.profiles[index].mode = .fixed
        viewModel.profiles[index].fixedSpeedPercent = percent
        viewModel.isRulesEngineEnabled = true
    }

    private func wait(until condition: @autoclosure () -> Bool, timeout: TimeInterval = 3,
                      file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(condition(), "timed out", file: file, line: line)
    }

    private func settle(_ seconds: TimeInterval = 0.3) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func post(_ name: Notification.Name) {
        NSWorkspace.shared.notificationCenter.post(name: name, object: NSWorkspace.shared)
    }

    /// Reads once and waits until the reading has been handled on the main queue.
    private func read(_ viewModel: FanViewModel) {
        viewModel.updateStatus()
        settle(0.2)
    }

    func testFixedProfileHonorsMinimumAfterFiltering() {
        let viewModel = makeViewModel(sensors: FakeSensors(mode: 3, cpu: 79))
        startFixedProfile(viewModel, percent: 20)
        read(viewModel)
        wait(until: self.helper.manualCommands.last == "set 0 manual 2000")
        sensors.set(mode: 1, target: 2000, cpu: 80)
        read(viewModel)
        wait(until: self.helper.manualCommands.last == "set 0 manual 3500")
        sensors.set(mode: 1, target: 3500, cpu: 80.5)
        read(viewModel)
        wait(until: self.helper.manualCommands.last == "set 0 manual 3625")
    }

    func testProfileReturnsFansForSleepAndResumesOnWake() {
        let viewModel = makeViewModel(sensors: FakeSensors(mode: 3))
        startFixedProfile(viewModel)
        viewModel.updateStatus()
        wait(until: !self.helper.manualCommands.isEmpty)
        sensors.set(mode: 1, target: 4000)
        read(viewModel)

        helper.clear()
        post(NSWorkspace.willSleepNotification)
        XCTAssertEqual(helper.commands, ["resetAllSync"], "the fans go to macOS before sleep")

        // A dark wake reads the sensors without a wake notification.
        sensors.set(mode: 3)
        helper.clear()
        read(viewModel)
        read(viewModel)
        XCTAssertTrue(helper.manualCommands.isEmpty, "nothing takes the fans during sleep: \(helper.commands)")

        post(NSWorkspace.didWakeNotification)
        wait(until: !self.helper.manualCommands.isEmpty)
        XCTAssertFalse(helper.commands.contains("resetAllSync"))
    }

    func testSleepSettingOffKeepsFans() {
        UserDefaults.standard.set(false, forKey: FanViewModel.autoFansDuringSleepKey)
        let viewModel = makeViewModel(sensors: FakeSensors(mode: 3))
        startFixedProfile(viewModel)
        viewModel.updateStatus()
        wait(until: !self.helper.manualCommands.isEmpty)

        helper.clear()
        post(NSWorkspace.willSleepNotification)
        XCTAssertFalse(helper.commands.contains("resetAllSync"))
        post(NSWorkspace.didWakeNotification)
        settle()
    }

    func testNothingToReturnWhenMacOSControlsTheFans() {
        let viewModel = makeViewModel(sensors: FakeSensors(mode: 3))
        read(viewModel)
        post(NSWorkspace.willSleepNotification)
        XCTAssertFalse(helper.commands.contains("resetAllSync"), "\(helper.commands)")
        post(NSWorkspace.didWakeNotification)
        settle()
    }

    func testFailedSleepResetIsRepeatedOnWake() {
        let viewModel = makeViewModel(sensors: FakeSensors(mode: 3))
        startFixedProfile(viewModel)
        viewModel.updateStatus()
        wait(until: !self.helper.manualCommands.isEmpty)
        sensors.set(mode: 1, target: 4000)
        read(viewModel)

        helper.resetAllSucceeds = false
        helper.clear()
        post(NSWorkspace.willSleepNotification)
        XCTAssertEqual(helper.commands, ["resetAllSync"])

        helper.clear()
        post(NSWorkspace.didWakeNotification)
        wait(until: !self.helper.manualCommands.isEmpty)
        let reset = helper.commands.firstIndex(of: "reset")
        let manual = helper.commands.firstIndex { $0.contains("manual") }
        XCTAssertNotNil(reset, "the profile releases the fans first: \(helper.commands)")
        if let reset, let manual { XCTAssertLessThan(reset, manual) }
    }

    func testManualSpeedComesBackAfterSleep() {
        let viewModel = makeViewModel(sensors: FakeSensors(mode: 3))
        read(viewModel)
        viewModel.changeFanSpeed(fanId: 0, fraction: 0.5)
        wait(until: !self.helper.manualCommands.isEmpty)
        guard let command = helper.manualCommands.last else { return }
        let speed = Int(command.split(separator: " ").last!)!
        sensors.set(mode: 1, target: speed)
        read(viewModel)

        helper.clear()
        post(NSWorkspace.willSleepNotification)
        XCTAssertEqual(helper.commands, ["resetAllSync"])

        // macOS has the fan while the Mac sleeps.
        sensors.set(mode: 3)
        read(viewModel)
        XCTAssertTrue(helper.manualCommands.isEmpty, "\(helper.commands)")

        post(NSWorkspace.didWakeNotification)
        wait(until: !self.helper.manualCommands.isEmpty)
        XCTAssertEqual(helper.manualCommands.last, "set 0 manual \(speed)")
    }

    func testDisplaySleepProfile() {
        let viewModel = makeViewModel(sensors: FakeSensors(mode: 3))
        let night = FanProfile(name: "Night", conditions: .init(sleep: .asleep), mode: .system)
        viewModel.profiles.insert(night, at: 0)
        viewModel.updateActiveProfile()
        XCTAssertNotEqual(viewModel.activeProfileID, night.id)

        post(NSWorkspace.screensDidSleepNotification)
        XCTAssertEqual(viewModel.activeProfileID, night.id)
        read(viewModel)
        XCTAssertEqual(viewModel.activeProfileID, night.id, "a reading keeps the display state")

        post(NSWorkspace.screensDidWakeNotification)
        XCTAssertEqual(viewModel.activeProfileID, FanProfile.defaultID)
    }

    func testPinForAnotherMacIsAutomaticHere() {
        let viewModel = makeViewModel(sensors: FakeSensors(mode: 3))
        let other = MacIdentity.current == "0123456789abcdef" ? "fedcba9876543210" : "0123456789abcdef"
        let elsewhere = FanProfile(name: "Elsewhere", conditions: .init(device: other), mode: .fixed)
        let here = FanProfile(name: "Here", conditions: .init(device: MacIdentity.current), mode: .system)
        viewModel.profiles.insert(contentsOf: [elsewhere, here], at: 0)
        viewModel.pinnedProfileID = elsewhere.id
        XCTAssertNil(viewModel.effectivePin)
        XCTAssertFalse(viewModel.selectableProfiles.contains { $0.id == elsewhere.id })
        XCTAssertEqual(viewModel.activeProfileID, here.id, "conditions decide here")
        viewModel.pinnedProfileID = here.id
        XCTAssertEqual(viewModel.effectivePin, here.id)
    }

    func testQuittingReturnsFansUnlessKept() {
        let viewModel = makeViewModel(sensors: FakeSensors(mode: 3))
        startFixedProfile(viewModel)
        viewModel.updateStatus()
        wait(until: !self.helper.manualCommands.isEmpty)
        settle()

        helper.clear()
        XCTAssertTrue(viewModel.releaseFansBeforeExit())
        XCTAssertEqual(helper.commands, ["resetAllSync"])
    }

    func testQuittingKeepsFansWhenSet() {
        UserDefaults.standard.set(true, forKey: FanViewModel.keepsFanSpeedsOnQuitKey)
        let viewModel = makeViewModel(sensors: FakeSensors(mode: 3))
        startFixedProfile(viewModel)
        viewModel.updateStatus()
        wait(until: !self.helper.manualCommands.isEmpty)
        settle()

        helper.clear()
        XCTAssertTrue(viewModel.releaseFansBeforeExit())
        XCTAssertEqual(helper.commands, ["waitUntilIdle"])
    }
}
