import CoreGraphics
import XCTest

/// Machine controls and "Prepare for test" over `SyntheticMachine`: nothing on this Mac is locked, quit or changed.
final class HelperPrepareRulesTests: XCTestCase {
    /// The synthetic machine plus volume, brightness and Bluetooth, as the runner sees them.
    private final class Fake: PrepareActions {
        let machine = SyntheticMachine()
        var calls: [String] = []
        var paused = 0.0
        var brightnessFailure: ControlFailure?
        func runningApps() -> [RunningApp] { machine.runningApps() }
        func terminate(pid: Int32) -> Bool { calls.append("terminate \(pid)"); return machine.terminate(pid: pid) }
        func forceTerminate(pid: Int32) -> Bool { calls.append("force \(pid)"); return true }
        func isRunning(pid: Int32) -> Bool { machine.isRunning(pid: pid) }
        func pause(_ seconds: Double) { paused += seconds }
        func emptyDownloads() -> Result<Int, ControlFailure> { calls.append("downloads"); return .success(2) }
        func clearClipboard() -> ControlFailure? { calls.append("clear clipboard"); return nil }
        func applyVolume(_ level: Double) -> ControlFailure? { calls.append("volume \(level)"); return nil }
        func applyBrightness(_ level: Double) -> ControlFailure? { calls.append("brightness \(level)"); return brightnessFailure }
        func applyBluetooth(_ on: Bool) -> ControlFailure? { calls.append("bluetooth \(on)"); return nil }
        func setDoNotDisturb(_ on: Bool) -> ControlFailure? { calls.append("dnd \(on)"); return machine.setDoNotDisturb(on) }
        func setDesktopIcons(shown: Bool) -> ControlFailure? { calls.append("icons \(shown)"); return nil }
        func openApp(bundleID: String) -> ControlFailure? { calls.append("app \(bundleID)"); return machine.openApp(bundleID: bundleID) }
        func openURL(_ url: String) -> ControlFailure? { calls.append("url \(url)"); return nil }
        func setKeepAwake(_ on: Bool) -> ControlFailure? { calls.append("awake \(on)"); return nil }
    }

    private func run(_ fake: Fake, cancelled: @escaping () -> Bool = { false }, _ work: (PrepareRunner) -> PrepareRunner.Summary) -> (PrepareRunner.Summary, [StepProgress]) {
        var lines: [StepProgress] = []
        let runner = PrepareRunner(actions: fake, requestID: "r1", phase: "prepare", cancelled: cancelled) { lines.append($0) }
        return (work(runner), lines)
    }

    func testStepsRunInOrderAndAnUnsavedAppIsSkippedNotAsked() {
        let fake = Fake()
        let preset = PreparePreset(quitApps: true, dnd: true, volume: 0.5, brightness: 0.8, hideDesktopIcons: true,
                                   openApp: "com.apple.TextEdit", openURL: "https://example.com", keepAwake: true, emptyDownloads: true)
        let (summary, lines) = run(fake) { $0.prepare(preset) }
        XCTAssertEqual(lines.map(\.step), ["quit_apps", "quit_apps", "empty_downloads", "volume", "brightness", "dnd", "hide_desktop_icons", "open_app", "open_url", "keep_awake"])
        XCTAssertEqual(fake.calls, ["terminate 101", "downloads", "volume 0.5", "brightness 0.8", "dnd true", "icons false",
                                    "app com.apple.TextEdit", "url https://example.com", "awake true"])
        let notes = lines.first { $0.app == "Notes" }
        XCTAssertEqual(notes?.status, .skipped)
        XCTAssertEqual(notes?.reason, "Skipped Notes: unsaved changes")
        XCTAssertEqual(summary, PrepareRunner.Summary(ok: 9, skipped: 1, failed: 0))
        XCTAssertEqual(lines.map(\.total), Array(repeating: 9, count: 10))
        XCTAssertEqual(lines.last?.index, 9)
    }

    func testBluetoothIsAStepOnlyWhenThePresetSaysSo() {
        let fake = Fake()
        let (_, lines) = run(fake) { $0.prepare(PreparePreset(volume: 0.5, bluetooth: false)) }
        XCTAssertEqual(lines.map(\.step), ["volume", "bluetooth"])
        XCTAssertEqual(fake.calls, ["volume 0.5", "bluetooth false"])
        XCTAssertFalse(run(Fake()) { $0.prepare(PreparePreset(volume: 0.5)) }.1.contains { $0.step == "bluetooth" })
    }

    func testAnAppThatDoesNotQuitIsSkippedAfterFiveSecondsAndNeverForced() {
        let fake = Fake()
        fake.machine.stubborn = [101, 102]
        let (summary, lines) = run(fake) { $0.prepare(PreparePreset(quitApps: true, skipUnsaved: false)) }
        XCTAssertEqual(fake.calls, ["terminate 101", "terminate 102"], "asked politely, never forced")
        XCTAssertEqual(fake.paused, 10, accuracy: 0.2)
        XCTAssertEqual(summary, PrepareRunner.Summary(ok: 0, skipped: 2, failed: 0))
        XCTAssertTrue(lines[0].reason!.hasPrefix("Skipped Safari: it did not quit"))
    }

    func testKeptAndStartAppsStayAndOnlyWantedStepsRun() {
        let fake = Fake()
        fake.machine.script(apps: [RunningApp(bundleID: "a.keep", name: "Keep", pid: 1, active: false, hidden: false, unsaved: nil),
                                   RunningApp(bundleID: "b.start", name: "Start", pid: 2, active: false, hidden: false, unsaved: nil)])
        let (_, lines) = run(fake) { $0.prepare(PreparePreset(quitApps: true, keep: ["a.keep"], openApp: "b.start")) }
        XCTAssertEqual(lines.map(\.step), ["quit_apps", "open_app"])
        XCTAssertEqual(lines[0].reason, "No apps to quit")
        XCTAssertEqual(fake.calls, ["app b.start"])
    }

    func testAFailedStepIsReportedAndTheRestStillRun() {
        let fake = Fake()
        fake.brightnessFailure = ControlFailure("unsupported", "No brightness here.")
        fake.machine.missing = ["focus.dnd"]
        let (summary, lines) = run(fake) { $0.prepare(PreparePreset(dnd: true, brightness: 0.5, openApp: "missing.app", keepAwake: true)) }
        XCTAssertEqual(lines.map(\.status), [.skipped, .skipped, .failed, .ok])
        XCTAssertEqual(summary, PrepareRunner.Summary(ok: 1, skipped: 2, failed: 1))
    }

    /// What a lab's reset sends: apps with unsaved work stay open, the clipboard is emptied, no file is touched.
    func testAResetPresetQuitsAppsAndEmptiesTheClipboardOnly() throws {
        let fake = Fake()
        let preset = try HelperJSON.decode(PreparePreset.self, from: #"{"quit_apps":true,"skip_unsaved":true,"clear_clipboard":true}"#)
        let (_, lines) = run(fake) { $0.prepare(preset) }
        XCTAssertEqual(lines.map(\.step), ["quit_apps", "quit_apps", "clear_clipboard"])
        XCTAssertEqual(lines.map(\.status), [.ok, .skipped, .ok])
        XCTAssertEqual(fake.calls, ["terminate 101", "clear clipboard"])
    }

    func testAfterTestQuitsOnlyTheListedAppsAndUndoes() {
        let fake = Fake()
        let (_, lines) = run(fake) { $0.finish(AfterTest(quitApps: ["com.apple.Safari"], dndOff: true, releaseKeepAwake: true, showDesktopIcons: true)) }
        XCTAssertEqual(fake.calls, ["terminate 101", "dnd false", "icons true", "awake false"])
        XCTAssertEqual(lines.map(\.step), ["quit_apps", "dnd", "show_desktop_icons", "keep_awake"])
    }

    func testCancelStopsBeforeTheNextStep() {
        let fake = Fake()
        let (_, lines) = run(fake, cancelled: { true }) { $0.prepare(PreparePreset(volume: 1, keepAwake: true)) }
        XCTAssertTrue(lines.isEmpty && fake.calls.isEmpty)
    }

    func testPresetsAreChecked() {
        XCTAssertNil(ControlRules.presetProblem(PreparePreset(volume: 0, brightness: 1, openURL: "http://a.test")))
        XCTAssertNotNil(ControlRules.presetProblem(PreparePreset(volume: 1.5)))
        XCTAssertNotNil(ControlRules.presetProblem(PreparePreset(brightness: .nan)))
        XCTAssertNotNil(ControlRules.presetProblem(PreparePreset(openURL: "file:///etc/hosts")))
        XCTAssertNotNil(ControlRules.presetProblem(PreparePreset(openApp: "not a bundle")))
        XCTAssertNotNil(ControlRules.presetProblem(PreparePreset(keep: ["../x"])))
        let p = try? HelperJSON.decode(PreparePreset.self, from: #"{"quit_apps":true}"#)
        XCTAssertEqual(p, PreparePreset(quitApps: true), "unsaved apps are skipped unless said otherwise")
    }

    func testTypingKeepsCharactersWholeAndSendsReturnAndTabAsKeys() {
        XCTAssertEqual(TypingRules.segments("ab\ncd\t"), [.text("ab"), .returnKey, .text("cd"), .tab])
        XCTAssertEqual(TypingRules.segments("a\u{7}b"), [.text("ab")])
        let emoji = String(repeating: "\u{1F469}\u{200D}\u{1F4BB}", count: 10)
        let runs = TypingRules.segments(emoji).compactMap { if case .text(let t) = $0 { return t } else { return nil } }
        XCTAssertGreaterThan(runs.count, 1)
        XCTAssertTrue(runs.allSatisfy { $0.utf16.count <= TypingRules.chunkUnits })
        XCTAssertEqual(runs.joined(), emoji)
    }

    func testDownloadsLeavesHiddenInProgressAndEarlierFolders() {
        XCTAssertTrue(DownloadsRules.shouldMove("report.pdf"))
        for name in [".DS_Store", "x.crdownload", "y.download", "z.part", "Before test 2026-12-22 10.00.00"] { XCTAssertFalse(DownloadsRules.shouldMove(name), name) }
        XCTAssertEqual(DownloadsRules.folderName(Date(timeIntervalSince1970: 0), timeZone: TimeZone(identifier: "UTC")!), "Before test 1970-01-01 12.00.00 AM")
        XCTAssertEqual(DownloadsRules.folderName(Date(timeIntervalSince1970: 16 * 3600 + 5), timeZone: TimeZone(identifier: "UTC")!), "Before test 1970-01-01 4.00.05 PM")
    }

    func testSmallWobblesAreNotNews() {
        var a = SystemDetails(diskFreeBytes: 10_000_000_000, batteryPercent: 50, wifi: WifiDetails(rssiDBm: -50, noiseDBm: -90, txRateMbps: 800))
        XCTAssertTrue(InfoRules.changed(from: nil, to: a))
        var b = a
        b.wifi?.rssiDBm = -52; b.diskFreeBytes = 10_100_000_000
        XCTAssertFalse(InfoRules.changed(from: a, to: b))
        b.batteryPercent = 49
        XCTAssertTrue(InfoRules.changed(from: a, to: b))
        b = a; b.wifi?.rssiDBm = -70
        XCTAssertTrue(InfoRules.changed(from: a, to: b))
        a.screenLocked = false; b = a; b.screenLocked = true
        XCTAssertTrue(InfoRules.changed(from: a, to: b))
    }
}

/// `command` in, `command.result` out, through the real controller and the synthetic platform.
final class HelperCommandTests: XCTestCase {
    private var platform: SyntheticPlatform!
    private var controller: HelperController!
    private let out = HelperControllerTests.Collector()

    override func setUp() {
        platform = SyntheticPlatform()
        let out = self.out
        controller = HelperController(platform: platform, send: { f, _ in out.add(f); return true })
        send(.serviceHello(v: 1))
    }

    override func tearDown() { controller.linkClosed() }

    private func send(_ m: ToHelper) { controller.handle(.text(HelperJSON.encode(m))) }
    private func command(_ r: CommandRequest) { send(.forward(.command(r))) }

    private var results: [CommandOutcome] { out.texts().compactMap { if case .relay(.commandResult(let r)) = $0 { return r } else { return nil } } }
    private var infos: [SystemDetails] { out.texts().compactMap { if case .relay(.deviceInfo(let i)) = $0 { return i } else { return nil } } }

    private func result(_ id: String, file: StaticString = #filePath, line: UInt = #line) -> CommandOutcome? {
        let end = Date().addingTimeInterval(8)
        while Date() < end {
            if let r = results.first(where: { $0.requestID == id }) { return r }
            Thread.sleep(forTimeInterval: 0.02)
        }
        XCTFail("no result for \(id)", file: file, line: line)
        return nil
    }

    func testConnectingSaysWhatItCanDoAndWhatItIs() {
        let end = Date().addingTimeInterval(5)
        var controls: [String] = []
        while controls.isEmpty && Date() < end {
            controls = out.texts().compactMap { if case .controls(let c) = $0 { return c } else { return nil } }.first ?? []
            Thread.sleep(forTimeInterval: 0.02)
        }
        XCTAssertTrue(controls.contains("power.lock") && controls.contains("test.prepare") && controls.contains("bluetooth"))
        XCTAssertEqual(infos.first?.modelName, "Synthetic Mac")
        XCTAssertEqual(infos.first?.capturedDisplay, 1)
        XCTAssertEqual(infos.first?.displays?.count, 2)
    }

    func testCommandsActAndAnswer() {
        command(CommandRequest(requestID: "1", name: "power.lock"))
        XCTAssertEqual(result("1")?.ok, true)
        command(CommandRequest(requestID: "2", name: "apps.list"))
        XCTAssertEqual(result("2")?.apps?.map(\.name), ["Safari", "Notes"])
        command(CommandRequest(requestID: "3", name: "apps.open_url", url: "file:///x"))
        XCTAssertEqual(result("3")?.code, "invalid")
        command(CommandRequest(requestID: "4", name: "power.log_out"))
        XCTAssertEqual(result("4")?.code, "confirm_required")
        command(CommandRequest(requestID: "5", name: "apps.quit", bundleID: "com.apple.Safari"))
        XCTAssertEqual(result("5")?.ok, true)
        platform.synthetic.stubborn = [102]
        command(CommandRequest(requestID: "6", name: "apps.quit", bundleID: "com.apple.Notes"))
        XCTAssertEqual(result("6")?.code, "still_running")
        XCTAssertFalse(platform.synthetic.log.contains { $0.hasPrefix("force") })
        command(CommandRequest(requestID: "7", name: "apps.force_quit", bundleID: "com.apple.Notes"))
        XCTAssertEqual(result("7")?.ok, true)
        XCTAssertTrue(platform.synthetic.log.contains("force 102"))
        command(CommandRequest(requestID: "8", name: "audio.list_outputs"))
        XCTAssertEqual(result("8")?.outputs?.map(\.id), ["speakers", "headset"])
        command(CommandRequest(requestID: "9", name: "nonsense"))
        XCTAssertEqual(result("9")?.code, "unsupported")
    }

    func testClipboardNeedsASessionAndTypingNeedsControl() {
        command(CommandRequest(requestID: "1", name: "clipboard.get"))
        XCTAssertEqual(result("1")?.code, "no_session")
        command(CommandRequest(requestID: "2", name: "input.type_text", text: "hi"))
        XCTAssertEqual(result("2")?.code, "no_control")
        send(.captureStart(sessionID: "s", screen: false, camera: false, mic: false, fps: nil, maxDimension: nil, agentClockUS: 0))
        command(CommandRequest(requestID: "3", name: "clipboard.set", text: "from the control room"))
        XCTAssertEqual(result("3")?.ok, true)
        command(CommandRequest(requestID: "4", name: "clipboard.get"))
        XCTAssertEqual(result("4")?.text, "from the control room")
        send(.forward(.controlStart(controlID: "c")))
        command(CommandRequest(requestID: "5", name: "input.type_text", text: "hi\n"))
        XCTAssertEqual(result("5")?.ok, true)
        platform.synthetic.secureInput = true
        command(CommandRequest(requestID: "6", name: "input.type_text", text: "secret"))
        XCTAssertEqual(result("6")?.code, "secure_input")
    }

    func testKeepAwakeIsLetGoWhenTheSessionEndsOrTheHostLeaves() {
        command(CommandRequest(requestID: "1", name: "power.keep_awake", on: true))
        XCTAssertEqual(result("1")?.ok, true)
        send(.captureStart(sessionID: "s", screen: false, camera: false, mic: false, fps: nil, maxDimension: nil, agentClockUS: 0))
        command(CommandRequest(requestID: "2", name: "apps.list"))
        _ = result("2")
        XCTAssertTrue(platform.synthetic.keepingAwake, "starting a session keeps it")
        send(.captureStop)
        command(CommandRequest(requestID: "3", name: "apps.list"))
        _ = result("3")
        XCTAssertFalse(platform.synthetic.keepingAwake)
        command(CommandRequest(requestID: "4", name: "power.keep_awake", on: true))
        _ = result("4")
        send(.hostGone)
        command(CommandRequest(requestID: "5", name: "apps.list"))
        _ = result("5")
        XCTAssertFalse(platform.synthetic.keepingAwake)
    }

    func testChoosingADisplayIsChecked() {
        command(CommandRequest(requestID: "1", name: "display.select", displayID: 9))
        XCTAssertEqual(result("1")?.code, "not_found")
        command(CommandRequest(requestID: "2", name: "display.select", displayID: 2))
        XCTAssertEqual(result("2")?.ok, true)
        XCTAssertEqual(platform.selectedDisplayID, 2)
        let end = Date().addingTimeInterval(5)
        while infos.last?.capturedDisplay != 2 && Date() < end { Thread.sleep(forTimeInterval: 0.02) }
        XCTAssertEqual(infos.last?.capturedDisplay, 2)
    }

    func testPrepareReportsEachStepThenTheResult() {
        command(CommandRequest(requestID: "p", name: "test.prepare", preset: PreparePreset(quitApps: true, volume: 0.3, keepAwake: true)))
        XCTAssertEqual(result("p")?.ok, true)
        let steps = out.texts().compactMap { if case .relay(.testProgress(let p)) = $0 { return p } else { return nil } }
        XCTAssertEqual(steps.map(\.step), ["quit_apps", "quit_apps", "volume", "keep_awake"])
        XCTAssertEqual(platform.readLevels().volume, 0.3)
        command(CommandRequest(requestID: "f", name: "test.finish", after: AfterTest(releaseKeepAwake: true)))
        XCTAssertEqual(result("f")?.ok, true)
        XCTAssertFalse(platform.synthetic.keepingAwake)
    }
}

/// A preview (PROTOCOL.md 6.3): screen only, nothing logged, nothing shown to the tester.
final class HelperPreviewTests: XCTestCase {
    private var platform: HelperControllerTests.TestPlatform!
    private var controller: HelperController!
    private let out = HelperControllerTests.Collector()

    override func setUp() {
        platform = HelperControllerTests.TestPlatform()
        let out = self.out
        controller = HelperController(platform: platform, send: { f, _ in out.add(f); return true })
    }

    override func tearDown() { controller.linkClosed() }

    private func send(_ m: ToHelper) { controller.handle(.text(HelperJSON.encode(m))) }
    private func start(_ id: String, preview: Bool) {
        send(.captureStart(sessionID: id, screen: true, camera: true, mic: true, fps: 30, maxDimension: 1920, agentClockUS: 0, preview: preview))
    }
    private func wait(_ what: String, _ cond: () -> Bool) {
        let end = Date().addingTimeInterval(8)
        while !cond() && Date() < end { Thread.sleep(forTimeInterval: 0.02) }
        XCTAssertTrue(cond(), "timed out waiting for \(what)")
    }
    private var inputs: Int { out.texts().filter { if case .relay(.inputEvent) = $0 { return true } else { return false } }.count }
    private var devices: Set<String> { Set(out.texts().compactMap { if case .captureState(let d, _, _) = $0 { return d } else { return nil } }) }

    func testAPreviewCapturesOnlyTheScreenAndTouchesNothingElse() {
        start("p1", preview: true)
        wait("screen pictures") { !out.media(.screen).isEmpty }
        send(.forward(.controlStart(controlID: "c")))
        send(.forward(.markBegin(id: "m", tool: .pen, color: "#FF3B30", points: [UnitPoint(x: 0.5, y: 0.5)])))
        Thread.sleep(forTimeInterval: 0.8)     // the synthetic input log would have clicked by now
        XCTAssertEqual(inputs, 0, "no input is logged")
        XCTAssertEqual(devices, ["screen"])
        XCTAssertTrue(out.media(.camera).isEmpty && out.media(.mic).isEmpty)
        XCTAssertEqual(platform.overlay.shown, 0)
        XCTAssertTrue(platform.overlay.boards.isEmpty)
        XCTAssertFalse(platform.fakeSetup.sessionActive)
        XCTAssertFalse(out.texts().contains { if case .relay(.controlStarted) = $0 { return true } else { return false } })
    }

    func testARealSessionReplacesAPreviewAndEndingAPreviewKeepsWhatWasSetUp() {
        send(.forward(.command(CommandRequest(requestID: "1", name: "power.keep_awake", on: true))))
        wait("keep awake") { platform.machine.keepingAwake }
        start("p1", preview: true)
        send(.captureStop)
        start("s1", preview: false)
        wait("the session") { platform.fakeSetup.sessionActive && inputs > 0 }
        XCTAssertTrue(platform.machine.keepingAwake, "ending a preview let go of nothing")
        XCTAssertEqual(platform.overlay.shown, 1)
        wait("camera and mic") { devices.isSuperset(of: ["camera", "mic"]) }
        send(.captureStop)
        wait("released") { !platform.machine.keepingAwake }
    }
}
