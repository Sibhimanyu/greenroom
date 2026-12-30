//
//  LabThisMacTests.swift
//
//  This Mac (spec R54): its rules, the launcher of its two programs (with stand-in scripts for them), its entry in the hub
//  and the control room, and that it is never played here. Nothing real is started and no permission is asked.
//
import XCTest

final class LabThisMacTests: XCTestCase {
    private var dir: URL!
    private static var identity: LabHostIdentity?

    override func setUpWithError() throws {
        dir = URL(fileURLWithPath: "/private/tmp/labthis-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: dir)
        super.tearDown()
    }

    // MARK: Rules

    func testOnlyThisMacLosesWhatItCannotDo() {
        for feature in LabMachineFeature.allCases {
            let newbie = feature == .newbie
            XCTAssertEqual(LabThisMac.offers(feature, "this-mac"), newbie, "\(feature)")
            XCTAssertEqual(LabThisMac.offers(feature, "d1", capabilities: ["this_mac"]), newbie, "by capability: \(feature)")
            XCTAssertTrue(LabThisMac.offers(feature, "d1", capabilities: ["apps.list"]), "\(feature)")
        }
    }

    func testTheCommandsAreAnAllowList() {
        for command: LabCommand in [.listApps, .openApp(bundleID: "a"), .openURL("u"), .askPermission(.screen)] {
            XCTAssertTrue(LabThisMac.allows(command), command.name)
        }
        for command: LabCommand in [.lock, .displaySleep, .sleep, .restart, .shutDown, .logOut, .keepAwake(true), .quitApp(bundleID: "a"),
                                    .forceQuitApp(bundleID: "a"), .hideOtherApps(), .nightShift(true), .appearance(.dark),
                                    .selectDisplay(id: 1), .listAudioOutputs, .setAudioOutput(id: "a"), .setInputVolume(1),
                                    .doNotDisturb(true), .typeText("a"), .setClipboard("a"), .getClipboard,
                                    .prepare(LabPreset()), .finish(LabAfterTest())] {
            XCTAssertFalse(LabThisMac.allows(command), command.name)
        }
    }

    func testItsOwnSoundAndAllActions() {
        XCTAssertTrue(LabThisMac.isOwnAudio("this-mac"))
        XCTAssertTrue(LabThisMac.isOwnAudio(LabMonitorMix.soundKey("this-mac")))
        XCTAssertFalse(LabThisMac.isOwnAudio("d1"))
        XCTAssertFalse(LabThisMac.isOwnAudio(LabMonitorMix.soundKey("d1")))
        XCTAssertEqual(LabThisMac.forAll(["this-mac", "a", "b"]), ["a", "b"])
    }

    func testAnyUseKeepsItRunning() {
        XCTAssertFalse(LabThisMac.Use().needed)
        for use in [LabThisMac.Use(windowOpen: true), .init(previewing: true), .init(recording: true), .init(gaze: true),
                    .init(website: true), .init(newbie: true)] {
            XCTAssertTrue(use.needed)
        }
    }

    func testTheCardsStateComesFromTheLauncher() {
        func state(_ host: LabThisMacState?, reachable: Bool = false, linked: Bool = false) -> LabMachineState {
            var i = LabMachineState.Input()
            i.thisMac = host; i.reachable = reachable; i.linked = linked
            return LabMachineState.resolve(i)
        }
        XCTAssertEqual(state(.off), .notStarted)
        XCTAssertEqual(state(.notIncluded), .notIncluded)
        XCTAssertEqual(state(.starting), .turningOn)
        XCTAssertEqual(state(.failed("No.")), .problem("No."))
        XCTAssertEqual(state(.running), .connecting)
        XCTAssertEqual(state(.running, reachable: true, linked: true), .running)
        XCTAssertEqual(state(nil), .offline, "any other machine as before")
    }

    // MARK: Menu

    private func titles(_ rows: [LabMenuRow]) -> [String] {
        rows.flatMap { row -> [String] in [row.title] }
    }

    private func menu(_ state: LabThisMacState, previewing: Bool = false, recorded: Bool = false) -> [LabMenuRow] {
        var facts = LabMachineMenuFacts(name: "This Mac",
                                        target: LabCommandTarget(blocked: { _ in nil }, send: { _ in }, hidden: { !LabThisMac.allows($0) }),
                                        update: .none, setupTitle: "Show setup on This Mac")
        facts.thisMac = LabThisMacMenuState(state: state, previewing: previewing)
        facts.recorded = recorded
        return LabMachineMenu.rows(facts) { _ in }
    }

    func testItsMenuHasOnlyWhatItCanDo() {
        let rows = menu(.running, previewing: true)
        let words = titles(rows)
        for wanted in ["Turn off", "Open", "Record", "Calibrate Gaze (Experimental)", "Open Website\u{2026}", "Apps",
                       "Show setup on This Mac", "Newbie: AI tester\u{2026} (Experimental)", LabThisMac.why] {
            XCTAssertTrue(words.contains(wanted), "\(wanted) in \(words)")
        }
        for gone in ["Control", "Sound", "Display", "Power", "Wake", "Input", "Identity", "Agent", "Focus", "Wi-Fi",
                     "Prepare for test\u{2026}"] {
            XCTAssertFalse(words.contains(gone), "\(gone) in \(words)")
        }
        XCTAssertEqual(titles(menu(.off)), ["Start", "Open", LabThisMac.why])
        XCTAssertEqual(titles(menu(.failed("No."))), ["Try again", "Open", LabThisMac.why])
        XCTAssertEqual(titles(menu(.notIncluded)), [LabThisMac.notIncluded])
        XCTAssertFalse(titles(menu(.running, previewing: true, recorded: true)).contains("Turn off"), "not while recording")
    }

    func testAppsListsNoRunningAppsWhenTheyCannotBeQuit() {
        let target = LabCommandTarget(blocked: { _ in nil }, send: { _ in }, hidden: { !LabThisMac.allows($0) })
        let app = LabAppInfo(bundleID: "com.apple.Safari", name: "Safari", pid: 1, active: false, hidden: false)
        let rows = LabMenuItems.apps(target, apps: [app], openApp: {}, openURL: {}, refresh: {})
        XCTAssertEqual(rows.map(\.title), ["Open app\u{2026}", "Open URL\u{2026}"])
    }

    // MARK: Monitor

    func testItsMicAndSoundAreNeverPlayedHere() {
        let mix = LabMonitorMix()
        mix.outputVolume = 0
        for device in ["this-mac", "d1"] { mix.setMuted(false, device: device) }
        let block = [Float](repeating: 0.1, count: 480)
        mix.play(block, device: "this-mac")
        mix.play(block, device: LabMonitorMix.soundKey("this-mac"))
        XCTAssertEqual(mix.scheduled, 0, "not even with the machine unmuted")
        mix.stop()
    }

    // MARK: The ready line

    func testOnlyAWholeReadyLineIsBelieved() {
        let print = String(repeating: "a", count: 64)
        func parse(_ s: String) -> LabThisMacHost.Ready? { LabThisMacHost.Ready.parse(Data(s.utf8)) }
        XCTAssertEqual(parse(#"{"event":"ready","port":4567,"device_id":"x","fingerprint":"\#(print)","helper_socket":"/tmp/s"}"#),
                       LabThisMacHost.Ready(port: 4567, deviceID: "x", fingerprint: print, helperSocket: "/tmp/s"))
        XCTAssertNil(parse(#"{"event":"ready","port":0,"device_id":"x","fingerprint":"\#(print)","helper_socket":"/tmp/s"}"#))
        XCTAssertNil(parse(#"{"event":"ready","port":70000,"device_id":"x","fingerprint":"\#(print)","helper_socket":"/tmp/s"}"#))
        XCTAssertNil(parse(#"{"event":"ready","port":1,"device_id":"x","fingerprint":"abc","helper_socket":"/tmp/s"}"#))
        XCTAssertNil(parse(#"{"event":"starting","port":1}"#))
        XCTAssertNil(parse("not json"))
    }

    func testBothProgramsMustBeInTheApp() throws {
        let app = dir.appendingPathComponent("Lab.app")
        let helpers = app.appendingPathComponent("Contents/Helpers")
        try FileManager.default.createDirectory(at: helpers.appendingPathComponent("GreenroomLabHelper.app"), withIntermediateDirectories: true)
        XCTAssertNil(LabThisMacHost.Programs.bundled(in: app))
        _ = try script("Lab.app/Contents/Helpers/grlab", "exit 0")
        XCTAssertNotNil(LabThisMacHost.Programs.bundled(in: app))
    }

    // MARK: The launcher

    private func script(_ name: String, _ body: String) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "#!/bin/sh\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    private static let readyLine = #"echo '{"event":"ready","port":4567,"device_id":"x","fingerprint":"\#(String(repeating: "a", count: 64))","helper_socket":"/tmp/h.sock"}'"#

    /// A grlab that says ready, counts its starts and runs until its stdin closes.
    private func goodAgent() throws -> URL {
        try script("grlab", "printf '%s\\n' \"$@\" > '\(dir.path)/args'\necho x >> '\(dir.path)/starts'\n\(Self.readyLine)\ncat > /dev/null\ntouch '\(dir.path)/ended'")
    }

    private var starts: Int { (try? String(contentsOf: dir.appendingPathComponent("starts"), encoding: .utf8))?.split(separator: "\n").count ?? 0 }

    @MainActor
    private final class FakeHelper {
        var launches: [[String]] = []
        var running = false
        var fails = false

        func launch(_ app: URL, _ arguments: [String]) async throws -> LabHelperHandle {
            if fails { throw CocoaError(.fileNoSuchFile) }
            launches.append(arguments)
            running = true
            return LabHelperHandle(isRunning: { self.running }, stop: { self.running = false })
        }
    }

    private func testIdentity() throws -> LabHostIdentity {
        if let made = Self.identity { return made }
        let folder = dir.appendingPathComponent("identity")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "labthis-\(UUID().uuidString)"))
        let made = try LabHostIdentity.load(directory: folder, secrets: .memory(), defaults: defaults)
        Self.identity = made
        return made
    }

    @MainActor
    private func host(_ agent: URL?, helper: FakeHelper, timing: LabThisMacHost.Timing? = nil) throws -> LabThisMacHost {
        let identity = try testIdentity()
        var quick = LabThisMacHost.Timing()
        quick.ready = 10; quick.pause = 0.05; quick.idle = 0.2; quick.poll = 0.05; quick.helperAway = 0.5
        return LabThisMacHost(programs: agent.map { .init(agent: $0, helper: dir.appendingPathComponent("Helper.app")) },
                              directory: dir.appendingPathComponent("this-mac"), identity: { identity }, hostName: "Control room",
                              timing: timing ?? quick, launchHelper: helper.launch)
    }

    /// It opens itself again after a permission is allowed: Lab leaves the agent up and does not start a second one.
    @MainActor
    func testAHelperThatStartsItselfAgainIsNotACrash() async throws {
        let helper = FakeHelper()
        let host = try host(goodAgent(), helper: helper)
        host.setNeeded(true)
        await wait("running") { host.state == .running }
        helper.running = false
        try await Task.sleep(nanoseconds: 200_000_000)
        helper.running = true
        try await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertEqual(host.state, .running)
        XCTAssertEqual(helper.launches.count, 1)
        host.stop()
    }

    @MainActor
    private func wait(_ what: String, file: StaticString = #filePath, line: UInt = #line, _ done: () -> Bool) async {
        let end = Date().addingTimeInterval(30)
        while Date() < end { if done() { return }; try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTFail("timed out: \(what)", file: file, line: line)
    }

    @MainActor
    func testWithoutItsProgramsItSaysSo() async throws {
        let helper = FakeHelper()
        let host = try host(nil, helper: helper)
        XCTAssertEqual(host.state, .notIncluded)
        host.setNeeded(true)
        XCTAssertEqual(host.state, .notIncluded)
        host.stop()
        XCTAssertEqual(host.state, .notIncluded)
    }

    @MainActor
    func testStartsOnlyWhenNeededAndStopsBothWhenNot() async throws {
        let helper = FakeHelper()
        let host = try host(try goodAgent(), helper: helper)
        var downs = 0, ready: LabThisMacHost.Ready?
        host.onReady = { ready = $0 }
        host.onDown = { downs += 1 }
        XCTAssertEqual(host.state, .off)
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(starts, 0, "nothing runs before it is used")

        host.setNeeded(true)
        await wait("running") { host.state == .running }
        XCTAssertEqual(ready?.port, 4567)
        let args = try String(contentsOf: dir.appendingPathComponent("args"), encoding: .utf8).split(separator: "\n").map(String.init)
        XCTAssertEqual(args, ["--state-dir", host.trustFile.deletingLastPathComponent().path, "run", "--this-mac", "--port", "0",
                              "--name", "This Mac", "--trust-host", host.trustFile.path])
        XCTAssertEqual(helper.launches, [["--socket", "/tmp/h.sock", "--this-mac", "--leave-out-pid",
                                          String(ProcessInfo.processInfo.processIdentifier)]])
        let identity = try testIdentity()
        let trust = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: host.trustFile)) as? [String: String])
        XCTAssertEqual(trust, ["fingerprint": identity.fingerprint, "id": identity.hostID, "name": "Control room"], "public values only")
        func mode(_ url: URL) throws -> Int { try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int) }
        XCTAssertEqual(try mode(host.trustFile), 0o600)
        XCTAssertEqual(try mode(host.trustFile.deletingLastPathComponent()), 0o700)

        // A moment without use does not restart it.
        host.setNeeded(false)
        host.setNeeded(true)
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(host.state, .running)
        XCTAssertEqual(starts, 1)

        host.setNeeded(false)
        await wait("off") { host.state == .off }
        XCTAssertFalse(helper.running)
        XCTAssertEqual(downs, 1)
    }

    @MainActor
    func testTheAgentEndsWhenItsStdinCloses() async throws {
        // Without the SIGTERM that follows: a Lab that crashed sends none.
        let helper = FakeHelper()
        let agent = try script("grlab", "trap '' TERM\n\(Self.readyLine)\ncat > /dev/null\ntouch '\(dir.path)/ended'")
        let host = try host(agent, helper: helper)
        host.setNeeded(true)
        await wait("running") { host.state == .running }
        host.stop()
        XCTAssertEqual(host.state, .off)
        await wait("the agent saw its stdin close") { FileManager.default.fileExists(atPath: dir.appendingPathComponent("ended").path) }
    }

    @MainActor
    func testAnAgentThatKeepsDyingIsRestartedAFewTimesThenSaid() async throws {
        let helper = FakeHelper()
        let agent = try script("grlab", "echo x >> '\(dir.path)/starts'\n\(Self.readyLine)\nsleep 0.2")
        let host = try host(agent, helper: helper)
        host.setNeeded(true)
        await wait("failed") { host.state == .failed("This Mac stopped.") }
        XCTAssertEqual(starts, 4, "the first start and three more")
        XCTAssertFalse(helper.running)
        host.retry()
        XCTAssertEqual(host.state, .starting, "there is always a way on")
        host.stop()
    }

    @MainActor
    func testAHelperThatGoesIsBroughtBack() async throws {
        let helper = FakeHelper()
        let host = try host(try goodAgent(), helper: helper)
        host.setNeeded(true)
        await wait("running") { host.state == .running }
        helper.running = false
        await wait("running again") { helper.launches.count == 2 && host.state == .running }
        XCTAssertEqual(starts, 2)
        host.stop()
    }

    @MainActor
    func testAStartThatCannotHappenIsSaidInPlainWords() async throws {
        let helper = FakeHelper()
        let silent = try script("silent", "echo x >> '\(dir.path)/starts'\nexit 1")
        let first = try host(silent, helper: helper)
        first.setNeeded(true)
        await wait("failed") { first.state == .failed("This Mac did not start.") }
        XCTAssertEqual(starts, 4)
        // Not needed any more: the reason does not stay.
        first.setNeeded(false)
        XCTAssertEqual(first.state, .off)

        helper.fails = true
        let second = try host(try goodAgent(), helper: helper)
        second.setNeeded(true)
        await wait("failed") { second.state == .failed("This Mac\u{2019}s helper could not be opened.") }
        second.stop()
    }

    @MainActor
    func testAnAgentThatNeverSaysReadyTimesOut() async throws {
        let helper = FakeHelper()
        var timing = LabThisMacHost.Timing()
        timing.ready = 0.3; timing.restarts = 0; timing.poll = 0.05
        let host = try host(try script("mute", "sleep 20"), helper: helper, timing: timing)
        host.setNeeded(true)
        await wait("failed") { host.state == .failed("This Mac did not start.") }
        XCTAssertTrue(helper.launches.isEmpty)
    }

    // MARK: The hub and the control room

    @MainActor
    private func room(paired: [LabPairedDevice] = [LabPairedDevice(id: "d1", name: "Priya", pairedAt: 0)],
                      helper: FakeHelper) throws -> (hub: LabDeviceHub, fleet: LabControlRoomModel, host: LabThisMacHost, store: LabDeviceStore) {
        let store = LabDeviceStore(directory: dir.appendingPathComponent("support"))
        store.save(paired)
        let mac = try host(try goodAgent(), helper: helper)
        let identity = try testIdentity()
        let hub = LabDeviceHub(store: store, trust: LabTrustStore(keychain: LabMemoryKeychain()), network: false,
                               identity: { identity }, thisMac: mac)
        let fleet = LabControlRoomModel(hub: hub, store: LabSessionStore(root: dir.appendingPathComponent("sessions")),
                                        freeBytes: { 100_000_000_000 })
        return (hub, fleet, mac, store)
    }

    @MainActor
    func testItIsFirstAndNeverSaved() throws {
        let (hub, fleet, _, store) = try room(helper: FakeHelper())
        XCTAssertEqual(hub.machines.map(\.id), ["this-mac", "d1"])
        XCTAssertEqual(hub.paired.map(\.id), ["d1"])
        XCTAssertEqual(fleet.tiles.map(\.id), ["this-mac", "d1"])
        XCTAssertEqual(fleet.recordAllIDs, ["d1"])
        XCTAssertEqual(hub.family(for: "this-mac"), .mac)

        hub.statusOverride["this-mac"] = LabAgentStatus(reachable: true, linked: true, system: "macOS 15", capabilities: ["this_mac"])
        hub.refreshStatuses()
        XCTAssertEqual(store.load().map(\.id), ["d1"], "nothing about it is written")
        hub.remove(id: "this-mac")
        XCTAssertNotNil(hub.rename(id: "this-mac", to: "Mine"))
        XCTAssertEqual(hub.machines.map(\.name), ["This Mac", "Priya"])
        XCTAssertNotNil(hub.rename(id: "d1", to: "This Mac"), "a laptop cannot take its name")
        XCTAssertEqual(hub.updateDisplay(for: "this-mac"), .none)
        XCTAssertFalse(hub.canWake("this-mac"))
        XCTAssertFalse(hub.identify(id: "this-mac"))
        XCTAssertEqual(hub.networkBlockReason(for: "this-mac"), LabThisMac.why)
        XCTAssertTrue(hub.hides(.lock, on: "this-mac"))
        XCTAssertFalse(hub.hides(.openURL(""), on: "this-mac"))
    }

    @MainActor
    func testWhatItCannotDoIsNeverSent() async throws {
        let (hub, fleet, _, _) = try room(helper: FakeHelper())
        hub.statusOverride["this-mac"] = LabAgentStatus(reachable: true, linked: true, system: "", capabilities: ["this_mac", "power.lock"])
        hub.refreshStatuses()
        var sent: [String] = []
        hub.commandLog = { command, _ in sent.append(command.name); return { _ in } }
        let result = await hub.run(.lock, on: "this-mac")
        XCTAssertEqual(result.code, "this_mac")
        XCTAssertEqual(sent, [])

        let tile = try XCTUnwrap(fleet.tile("this-mac"))
        fleet.setMuted(false, on: tile)
        fleet.setControl(true, on: tile)
        fleet.setDrawing(true, on: tile)
        fleet.setPointing(true, on: tile)
        fleet.takeControl(of: tile, fullScreen: false)
        fleet.beginTalk(to: "this-mac")
        XCTAssertTrue(tile.muted)
        XCTAssertFalse(tile.controlPending || tile.inControl || tile.drawing || tile.pointing)
        XCTAssertNil(fleet.talkTarget)
    }

    /// Control is Newbie's alone there, and a run keeps it on though its window is hidden.
    @MainActor
    func testControlPassesOnlyWhileNewbieHoldsIt() async throws {
        let (hub, fleet, mac, _) = try room(helper: FakeHelper())
        defer { mac.stop() }
        hub.statusOverride["this-mac"] = LabAgentStatus(reachable: true, linked: true, system: "", capabilities: ["this_mac"])
        hub.refreshStatuses()
        let tile = try XCTUnwrap(fleet.tile("this-mac"))
        tile.link = .connected
        fleet.setControl(true, on: tile)
        XCTAssertFalse(tile.controlPending, "not for the person")
        fleet.newbieHolding.insert("this-mac")
        fleet.takeControl(of: tile, fullScreen: false)
        XCTAssertFalse(tile.controlPending, "their Control button stays away")
        fleet.setControl(true, on: tile)
        XCTAssertTrue(tile.controlPending)
        fleet.setControl(false, on: tile)
        fleet.newbieHolding.remove("this-mac")

        fleet.setNewbieRunning(true, on: tile)
        await wait("a run keeps it on") { mac.state == .running }
        fleet.setNewbieRunning(false, on: tile)
        await wait("and lets it go") { mac.state == .off }
    }

    @MainActor
    func testRecordAllLeavesItOut() throws {
        let (hub, fleet, _, _) = try room(helper: FakeHelper())
        for id in ["this-mac", "d1"] { hub.statusOverride[id] = LabAgentStatus(reachable: true, linked: true, system: "") }
        hub.refreshStatuses()
        for tile in fleet.tiles { tile.link = .connected }
        XCTAssertNil(fleet.recordAllBlockReason)
        XCTAssertEqual(fleet.recordAllIDs, ["d1"])
        XCTAssertNil(fleet.recordBlockReason(["this-mac"]), "picked itself, it records")
        let (_, alone, _, _) = try room(paired: [], helper: FakeHelper())
        XCTAssertEqual(alone.recordAllIDs, [])
    }

    @MainActor
    func testItRunsWhileSomethingUsesIt() async throws {
        let helper = FakeHelper()
        let (_, fleet, mac, _) = try room(helper: helper)
        defer { mac.stop() }
        fleet.setGridVisible(true)
        XCTAssertEqual(mac.state, .off, "the grid being up does not start it")

        fleet.windowOpened("this-mac")
        await wait("open window") { mac.state == .running }
        fleet.windowClosed("this-mac")
        await wait("closed") { mac.state == .off }

        fleet.startThisMac()
        await wait("its card's Start") { mac.state == .running }
        fleet.stopThisMac()
        await wait("Turn off") { mac.state == .off }
    }
}
