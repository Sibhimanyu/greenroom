//
//  LabMenuItemsTests.swift
//
//  A card's ⋯ menu: which rows a connected, a recording and a disconnected machine get, and the reason said once.
//
import XCTest

final class LabMenuItemsTests: XCTestCase {
    private let away = "Mac 1 is not connected."

    private func facts(connected: Bool = true, recorded: Bool = false) -> LabMachineMenuFacts {
        let why = connected ? nil : away
        var f = LabMachineMenuFacts(name: "Mac 1", target: LabCommandTarget(blocked: { _ in why }, send: { _ in }),
                                    update: .none, setupTitle: "Show setup on Mac 1")
        f.away = why
        f.recorded = recorded
        f.recordWhy = why
        f.gazeWhy = why
        f.newbieWhy = why
        f.wakeWhy = connected ? "Mac 1 is already awake." : nil
        f.websiteWhy = why
        f.setupWhy = why
        f.prepareWhy = why
        f.afterWhy = why
        f.levelsWhy = why
        // What it last reported stays after it drops.
        f.levels = LabDeviceLevels(volume: 0.5, muted: false, brightness: 0.8)
        f.bluetooth = connected ? true : nil
        f.outputs = []
        f.apps = []
        f.agentVersion = "0.1.12"
        return f
    }

    private func rows(_ f: LabMachineMenuFacts) -> [LabMenuRow] { LabMachineMenu.rows(f) { _ in } }
    private func titles(_ rows: [LabMenuRow]) -> [String] { rows.map(\.title) }

    /// Every word on the card and its pages.
    private func words(_ rows: [LabMenuRow]) -> [String] {
        rows.flatMap { [$0.title, $0.unavailable].compactMap { $0 } + words($0.page?() ?? []) }
    }

    func testConnected() {
        let out = rows(facts())
        XCTAssertEqual(titles(out), ["Open", "Control", "Record", "Calibrate Gaze (Experimental)", "Newbie: AI tester\u{2026} (Experimental)", "Sound", "Display", "Turn Bluetooth Off",
                                     "Focus", "Power", "Wake", "Open Website\u{2026}", "Apps", "Input", "Identity", "Agent",
                                     "Prepare for test\u{2026}", "After test: turn things back"])
        XCTAssertEqual(out.compactMap(\.unavailable), ["Mac 1 is already awake."])
    }

    func testDisconnectedSaysWhyOnceAndShowsOnlyWhatWorks() {
        let out = rows(facts(connected: false))
        XCTAssertEqual(titles(out), [away, "Open", "Wake", "Identity", "Agent"])
        XCTAssertTrue(out[0].note)
        XCTAssertEqual(words(out).filter { $0 == away }.count, 1)
        XCTAssertEqual(out.first { $0.title == "Identity" }?.page?().map(\.title), ["Rename\u{2026}", "Room\u{2026}"])
        XCTAssertEqual(out.first { $0.title == "Agent" }?.page?().map(\.title), ["Agent 0.1.12", "Check for Updates", "Remove\u{2026}"])
    }

    func testDisconnectedKeepsWakeWithItsOwnReason() {
        var f = facts(connected: false)
        f.wakeWhy = "Mac 1 has not told this Mac its network address yet."
        XCTAssertEqual(rows(f).first { $0.title == "Wake" }?.unavailable, f.wakeWhy)
    }

    func testRecording() {
        let out = rows(facts(recorded: true))
        XCTAssertTrue(titles(out).contains("Stop Recording"))
        XCTAssertFalse(titles(out).contains("Record"))
        let remove = out.first { $0.title == "Agent" }?.page?().first { $0.title == "Remove\u{2026}" }
        XCTAssertEqual(remove?.pressable, false)
        // A machine that dropped during a take can still be stopped.
        XCTAssertTrue(titles(rows(facts(connected: false, recorded: true))).contains("Stop Recording"))
    }

    func testAGroupWaitingForOneThingSaysItOnce() {
        var f = facts()
        f.prepareWhy = "Too old."
        f.afterWhy = "Too old."
        XCTAssertEqual(words(rows(f)).filter { $0 == "Too old." }.count, 1)
    }

    func testPowerPageWhenNothingCanRun() {
        let target = LabCommandTarget(blocked: { _ in "No." }, send: { _ in })
        let out = LabMenuItems.power(target, keepAwake: false)
        XCTAssertEqual(out.filter { $0.title == "No." }.count, 1)
        XCTAssertTrue(out.allSatisfy { !$0.pressable })
    }

    func testAppsPageKeepsEachAppsPage() {
        let target = LabCommandTarget(blocked: { _ in nil }, send: { _ in })
        let apps = [LabAppInfo(bundleID: "com.apple.Safari", name: "Safari", pid: 1, active: true, hidden: false),
                    LabAppInfo(bundleID: "x", name: "Safari", pid: 2, active: false, hidden: false)]
        let out = LabMenuItems.apps(target, apps: apps, openApp: {}, openURL: {}, refresh: {})
        XCTAssertEqual(titles(out), ["Open app\u{2026}", "Open URL\u{2026}", "Hide other apps", "Safari", "Safari", "Refresh list"])
        XCTAssertEqual(Set(out.map(\.id)).count, out.count, "two apps of one name keep their own places")
        XCTAssertEqual(out[3].page?().map(\.title), ["Quit", "Force quit\u{2026}"])
        XCTAssertTrue(out[5].isStaying)
    }

    func testHiddenCommandsAreLeftOut() {
        let target = LabCommandTarget(blocked: { _ in nil }, send: { _ in }, hidden: { $0 == .logOut })
        XCTAssertFalse(titles(LabMenuItems.power(target, keepAwake: false)).contains("Log out\u{2026}"))
    }
}
