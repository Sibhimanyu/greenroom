import XCTest

final class LabMachineRulesTests: XCTestCase {
    private func state(_ change: (inout LabMachineState.Input) -> Void = { _ in }) -> LabMachineState {
        var i = LabMachineState.Input()
        i.reachable = true; i.linked = true
        change(&i)
        return LabMachineState.resolve(i)
    }

    func testOneWordPerCard() {
        XCTAssertEqual(state().word, "Running", "a window that only watches leaves it Running")
        XCTAssertEqual(state { $0.controlling = true }.word, "In use by you")
        XCTAssertEqual(state { $0.updateAvailable = true }.word, "Update available")
        XCTAssertEqual(state { $0.linked = false }.word, "Connecting")
        XCTAssertEqual(state { $0.reachable = false; $0.linked = false }.word, "Offline")
        XCTAssertEqual(state { $0.facts.asleep = true; $0.reachable = false }.word, "Asleep")
        XCTAssertEqual(state { $0.facts.locked = true }.word, "Locked")
        XCTAssertEqual(state { $0.permissionNotice = "Needs Accessibility" }, .settingUp("Needs Accessibility"))
        XCTAssertEqual(state { $0.problem = "Another control room is connected." }.word, "Problem")
        XCTAssertEqual(state { $0.recordingMs = 4000 }, .recording(ms: 4000))
    }

    func testTheOrderOfStates() {
        XCTAssertEqual(state { $0.recordingMs = 1; $0.reachable = false; $0.controlling = true }.word, "Recording", "a take runs through a lost link")
        XCTAssertEqual(state { $0.reachable = false; $0.permissionNotice = "x"; $0.controlling = true }.word, "Offline")
        XCTAssertEqual(state { $0.permissionNotice = "x"; $0.controlling = true; $0.facts.locked = true }.word, "Setting up")
        XCTAssertEqual(state { $0.facts.locked = true; $0.controlling = true }.word, "Locked")
        XCTAssertEqual(state { $0.controlling = true; $0.updateAvailable = true }.word, "In use by you")
    }

    func testDotsAndRanks() {
        XCTAssertEqual(state().dot, .running)
        XCTAssertEqual(state { $0.controlling = true }.dot, .ring)
        XCTAssertEqual(state { $0.recordingMs = 0 }.dot, .recording)
        XCTAssertEqual(state { $0.reachable = false }.dot, .offline)
        XCTAssertLessThan(state { $0.recordingMs = 0 }.rank, state().rank)
        XCTAssertLessThan(state().rank, state { $0.reachable = false }.rank)
    }

    func testTheStatusLineShowsOnlyWhatIsReported() {
        XCTAssertEqual(LabMachineText.statusLine(facts: .init(), roundTripMs: nil, offlineWords: nil), "")
        XCTAssertEqual(LabMachineText.statusLine(facts: .init(), roundTripMs: 38, offlineWords: nil), "38 ms")
        XCTAssertEqual(LabMachineText.statusLine(facts: .init(batteryPercent: 82, wifi: "good"), roundTripMs: 38, offlineWords: nil),
                       "82% \u{00B7} Wi-Fi good \u{00B7} 38 ms")
        XCTAssertEqual(LabMachineText.statusLine(facts: .init(batteryPercent: 82), roundTripMs: 38, offlineWords: "last seen 2 h ago"), "last seen 2 h ago")
        XCTAssertEqual(LabMachineText.modelLine(model: nil, system: "macOS", room: "Room A"), "macOS \u{00B7} Room A")
        XCTAssertEqual(LabMachineText.modelLine(model: "MacBook Air", system: "macOS", room: nil), "MacBook Air")
        XCTAssertEqual(LabMachineText.modelLine(model: nil, system: "", room: nil), "")
    }

    func testFactsComeFromDeviceInfo() {
        var info = LabDeviceInfo()
        info.system.modelName = "MacBook Air"; info.system.batteryPercent = 80; info.system.charging = true
        info.system.wifi = WifiDetails(rssiDBm: -65); info.atLoginWindow = true
        let f = LabMachineInfoRules.facts(.init(), info: info, holder: nil)
        XCTAssertEqual(f, LabMachineFacts(model: "MacBook Air", batteryPercent: 80, charging: true, wifi: "good", locked: true))
        XCTAssertEqual(LabMachineText.statusLine(facts: f, roundTripMs: nil, offlineWords: nil), "80% \u{26A1}\u{FE0E} \u{00B7} Wi-Fi good")
        let gone = LabMachineInfoRules.facts(.init(model: "MacBook Air"), info: nil, holder: "Sam\u{2019}s Mac")
        XCTAssertEqual(gone, LabMachineFacts(model: "MacBook Air", controlledBy: "Sam\u{2019}s Mac"))
    }

    func testAsleepOrOffline() {
        func asleep(_ reachable: Bool = false, wake: Bool = true, seen: Double? = 1000, off: Bool = false) -> Bool {
            LabAwayRules.isAsleep(reachable: reachable, canWake: wake, lastSeen: seen, now: 1600, turnedOff: off)
        }
        XCTAssertTrue(asleep())
        XCTAssertFalse(asleep(true))
        XCTAssertFalse(asleep(wake: false))
        XCTAssertFalse(asleep(seen: nil))
        XCTAssertFalse(asleep(seen: 1600 - LabAwayRules.asleepWithin - 1))
        XCTAssertFalse(asleep(off: true), "shut down by this Mac: a packet cannot wake it")
    }

    func testTheNewStates() {
        XCTAssertEqual(state { $0.waking = true; $0.reachable = false; $0.facts.asleep = true }.word, "Waking")
        XCTAssertEqual(state { $0.waking = true }.word, "Running", "seen again")
        XCTAssertEqual(state { $0.linked = false; $0.facts.controlledBy = "Sam" }.word, "Controlled by Sam")
        XCTAssertEqual(state { $0.ready = true }.word, "Ready for test")
        XCTAssertEqual(state { $0.ready = true; $0.facts.locked = true }.word, "Locked")
    }

    func testPreviewQuality() {
        for q in LabPreviewQuality.allCases {
            XCTAssertLessThanOrEqual(q.preview.fps, 5)
            XCTAssertLessThanOrEqual(q.preview.maxDimension, LabStreamRules.previewCeiling)
        }
        let defaults = UserDefaults(suiteName: "lab-preview-test")!
        defer { defaults.removePersistentDomain(forName: "lab-preview-test") }
        XCTAssertEqual(LabPreviewQuality.stored(in: defaults), .auto)
        defaults.set("smooth", forKey: LabPreviewQuality.key)
        XCTAssertEqual(LabPreviewQuality.stored(in: defaults), .smooth)
    }

    func testHowMuchAMachineStreams() {
        func level(_ change: (inout LabStreamRules.Input) -> Void) -> LabStreamLevel? {
            var i = LabStreamRules.Input()
            change(&i)
            return LabStreamRules.level(i)
        }
        XCTAssertNil(level { _ in }, "nobody looks: nothing streams")
        XCTAssertEqual(level { $0.gridVisible = true }, .preview)
        XCTAssertEqual(level { $0.talking = true }, .preview)
        XCTAssertEqual(level { $0.windowOpen = true }, .full)
        XCTAssertEqual(level { $0.listening = true }, .full)
        XCTAssertEqual(level { $0.recording = true }, .full)
        XCTAssertEqual(level { $0.gaze = true }, .full, "gaze is read from the camera all the while")
        XCTAssertNil(level { $0.gridVisible = true; $0.windowOpen = true; $0.suspended = true }, "an update needs no session")
        XCTAssertEqual(level { $0.recording = true; $0.suspended = true }, .full, "a take is never stopped for it")
        XCTAssertLessThanOrEqual(LabStreamRules.previewFps, 5)
    }

    private let machines = [LabArrangement.Machine(id: "a", name: "Lab-10", rank: 2),
                            LabArrangement.Machine(id: "b", name: "Lab-2", rank: 0),
                            LabArrangement.Machine(id: "c", name: "Lab-3", rank: 9)]

    func testSorting() {
        var a = LabArrangement()
        XCTAssertEqual(a.sorted(machines).map(\.id), ["b", "c", "a"], "names in number order")
        a.sort = .status
        XCTAssertEqual(a.sorted(machines).map(\.id), ["b", "a", "c"])
        a.sort = .lastUsed
        a.lastUsed = ["c": 20, "a": 10]
        XCTAssertEqual(a.sorted(machines).map(\.id), ["c", "a", "b"])
        a.sort = .manual
        a.order = ["a", "c"]
        XCTAssertEqual(a.sorted(machines).map(\.id), ["a", "c", "b"], "one with no place goes last")
    }

    func testGroupingByRoom() {
        var a = LabArrangement()
        XCTAssertEqual(a.sections(machines), [.init(title: nil, ids: ["b", "c", "a"])])
        a.setRoom("  Room B ", for: "b")
        a.setRoom("Room A", for: "a")
        a.groupByRoom = true
        XCTAssertEqual(a.sections(machines), [.init(title: "Room A", ids: ["a"]), .init(title: "Room B", ids: ["b"]),
                                              .init(title: LabArrangement.noRoom, ids: ["c"])])
        a.setRoom("   ", for: "a")
        XCTAssertNil(a.rooms["a"])
        a.setRoom(String(repeating: "x", count: 60), for: "a")
        XCTAssertEqual(a.rooms["a"]?.count, LabArrangement.maxRoomLength)
    }

    func testDraggingKeepsTheOrderOnScreen() throws {
        var a = LabArrangement()
        a.move("a", onto: "b", shown: ["b", "c", "a"])
        XCTAssertEqual(a.order, ["a", "b", "c"])
        XCTAssertEqual(a.sort, .manual)
        a.move("a", onto: "c", shown: ["a", "b", "c"])
        XCTAssertEqual(a.order, ["b", "c", "a"])
        let before = a
        a.move("a", onto: "a", shown: a.order)
        a.move("zz", onto: "a", shown: a.order)
        XCTAssertEqual(a, before)
        let again = try JSONDecoder().decode(LabArrangement.self, from: JSONEncoder().encode(a))
        XCTAssertEqual(again, a, "kept between launches")
    }

    func testSelecting() {
        XCTAssertEqual(LabSelectionRules.click("a", command: true, in: []), ["a"])
        XCTAssertEqual(LabSelectionRules.click("b", command: true, in: ["a"]), ["a", "b"])
        XCTAssertEqual(LabSelectionRules.click("a", command: true, in: ["a", "b"]), ["b"])
        XCTAssertEqual(LabSelectionRules.click("c", command: false, in: ["a", "b"]), ["c"])
        XCTAssertEqual(LabSelectionRules.click("c", command: false, in: ["c"]), [])
    }

    func testWhyMachinesCannotBeRecorded() {
        func why(_ names: [String], _ connected: Int, running: Bool = false, saving: Bool = false) -> String? {
            LabRecordRules.blockReason(names: names, connected: connected, running: running, saving: saving)
        }
        XCTAssertNil(why(["a"], 1))
        XCTAssertNil(why(["a", "b", "c", "d", "e"], 4), "only connected ones are recorded")
        XCTAssertEqual(why(["a", "b", "c", "d", "e"], 5), LabRecordRules.tooMany)
        XCTAssertEqual(why(["Lab-1"], 0), "Lab-1 is not connected.")
        XCTAssertNotNil(why([], 0))
        XCTAssertEqual(why(["a"], 1, running: true), LabRecordRules.alreadyRunning)
        XCTAssertNotNil(why(["a"], 1, saving: true))
    }
}
