import XCTest

final class FanControlStateTests: XCTestCase {
    private func fan(_ id: Int, manual: Bool) -> FanJSON {
        FanJSON(id: id, name: "Fan", currentSpeed: 2000, minSpeed: 1000, maxSpeed: 6000, targetSpeed: 2000,
                mode: manual ? 1 : 3)
    }

    func testForgettingKeepsARunningCommand() {
        var control = ProfileControl(isApplied: true, needsReset: true, isCommandPending: true, lastSetPercent: 40,
                                     modeMismatchCounts: [0: 2])
        control.forget()
        XCTAssertEqual(control, ProfileControl(isCommandPending: true))
    }

    func testAutomaticFanResendsAfterThreeReadingsOrOneDuringTakeover() {
        var control = ProfileControl(isApplied: true, lastSetPercent: 40)
        control.recordModes(of: [fan(0, manual: false)], duringTakeover: false)
        control.recordModes(of: [fan(0, manual: false)], duringTakeover: false)
        XCTAssertEqual(control.lastSetPercent, 40)
        control.recordModes(of: [fan(0, manual: false)], duringTakeover: false)
        XCTAssertNil(control.lastSetPercent)

        control.lastSetPercent = 40
        control.recordModes(of: [fan(0, manual: true)], duringTakeover: false)
        XCTAssertEqual(control.modeMismatchCounts[0], 0, "a manual reading resets the count")
        control.recordModes(of: [fan(0, manual: false)], duringTakeover: true)
        XCTAssertNil(control.lastSetPercent)
    }

    func testReassertionOnlyInsideTheWindowAndLimit() {
        let start = Date(timeIntervalSince1970: 1000)
        var manual = ManualControl()
        manual.targets = [0: 3000, 1: 3500]
        XCTAssertTrue(manual.reassertion(for: [fan(0, manual: false)], at: start).isEmpty, "no window yet")

        manual.beginTakeover(at: start)
        let lost = manual.reassertion(for: [fan(0, manual: false), fan(1, manual: true), fan(2, manual: false)], at: start)
        XCTAssertEqual(lost.map(\.fan), [0], "only fans with a target that macOS took back")
        XCTAssertEqual(lost.map(\.speed), [3000])
        XCTAssertEqual(manual.reassertions, 1)
        XCTAssertTrue(manual.reassertion(for: [fan(1, manual: true)], at: start).isEmpty)
        XCTAssertEqual(manual.reassertions, 1, "nothing lost is not counted")

        for _ in 1..<ManualControl.maximumReassertions {
            XCTAssertFalse(manual.reassertion(for: [fan(0, manual: false)], at: start).isEmpty)
        }
        XCTAssertTrue(manual.reassertion(for: [fan(0, manual: false)], at: start).isEmpty, "limit reached")

        manual.beginTakeover(at: start)
        XCTAssertTrue(manual.reassertion(for: [fan(0, manual: false)],
                                         at: start.addingTimeInterval(ManualControl.takeoverWindow)).isEmpty,
                      "window closed")
    }

    func testEndingForgetsTargetsAndOutdatesCommands() {
        var manual = ManualControl(isRequested: true, targets: [0: 3000])
        manual.beginTakeover()
        let generation = manual.generation
        manual.end()
        XCTAssertTrue(manual.targets.isEmpty)
        XCTAssertFalse(manual.isTakingOver())
        XCTAssertNotEqual(manual.generation, generation)
        XCTAssertTrue(manual.isRequested, "the caller decides about the request")
    }

    func testMacIdentityIsStableAndValid() {
        XCTAssertTrue(FanProfile.Conditions.validDevice(MacIdentity.current))
        XCTAssertEqual(MacIdentity.current, MacIdentity.current)
        XCTAssertTrue(MacIdentity.validName(MacIdentity.currentName))
        XCTAssertEqual(MacIdentity.knownMacs()[MacIdentity.current], MacIdentity.currentName)
        XCTAssertFalse(FanProfile.Conditions.validDevice("0123456789ABCDEF"), "uppercase is not produced")
        XCTAssertFalse(FanProfile.Conditions.validDevice("0123456789abcde"))
    }

    func testMacNamesFromOtherMacsCannotDisguiseThemselves() {
        XCTAssertTrue(MacIdentity.validName("Studio’s MacBook Pro"))
        XCTAssertFalse(MacIdentity.validName("Desk\u{202E}orP kooBcaM"), "text direction override")
        XCTAssertFalse(MacIdentity.validName("Desk\nMac"))
        XCTAssertFalse(MacIdentity.validName(String(repeating: "M", count: 65)))
    }
}
