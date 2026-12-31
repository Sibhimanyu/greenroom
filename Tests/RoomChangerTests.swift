import XCTest

/// The one thing that changes a room: the settings\u{2019} presses end in the same room and tell the engine the same as
/// before they went through it, a list is done as one, and taking it back puts both right again.
@MainActor final class RoomChangerTests: XCTestCase {
    private var folder: URL!
    private var mac: ChangeMac!
    private var visit: RoomVisit!
    private var list: RoomListPresses!
    private var setup: RoomSetupPresses!
    private var actions = RoomActions()
    private var page = RoomsPage.rooms
    private var questions: [(RoomDeleteQuestion, () -> Void)] = []
    private var applied: [(RoomSetup, Bool)] = []
    private var recordings = 0, saves = 0, redraws = 0
    private var id: UUID { visit.library.rooms[0].id }
    private var room: SavedRoom { visit.library.room(id)! }

    override func setUp() async throws {
        folder = try DrawnPictures.folder()
        mac = ChangeMac()
        visit = RoomVisit(engine: mac, library: RoomLibrary(folder: folder, firstName: "Room"))
        list = RoomListPresses(engine: mac, visit: visit)
        setup = RoomSetupPresses(engine: mac, visit: visit, list: list)
        setup.page = { [unowned self] in page }
        setup.ask = { [unowned self] in questions.append(($0, $1)) }
        setup.apply = { [unowned self] in applied.append(($0, $1)) }
        setup.applyRecording = { [unowned self] _ in recordings += 1 }
        setup.publishList = { [unowned self] in saves += 1 }
        setup.redraw = { [unowned self] in redraws += 1 }
        setup.wire(&actions)
        visit.library.update(id) { $0.setup = RoomSetup() }
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    func testUnsavedWorkOfNoRoomOutlivesAVisitAndTheOpenRoomsDoesNot() {
        actions.unsaved(.layout, true)
        XCTAssertTrue(visit.draftLayout)
        XCTAssertTrue(visit.open(id))
        XCTAssertTrue(visit.unsavedWork)
        XCTAssertFalse(visit.state.unsaved, "not the open room\u{2019}s")
        actions.unsaved(.layout, false)
        XCTAssertFalse(visit.unsavedWork)
        actions.unsaved(.layout, true)
        actions.unsaved(.draft, true)
        XCTAssertTrue(visit.state.unsaved)
        XCTAssertFalse(visit.draftLayout)
        XCTAssertTrue(visit.draft)
        visit.discardDrafts()
        XCTAssertTrue(actions.setup.layoutDiscarded())
        XCTAssertFalse(actions.setup.layoutDiscarded(), "once")
    }

    func testTheBuildersEditorIsNotTheOpenRoomsUnsavedWork() {
        XCTAssertTrue(visit.open(id))
        actions.unsaved(.builderLayout, true)
        XCTAssertTrue(visit.unsavedWork)
        XCTAssertFalse(visit.state.unsaved)
        actions.unsaved(.layout, false)
        XCTAssertFalse(visit.unsavedWork, "the editor going")
    }

    private func openOnSettings() {
        XCTAssertTrue(visit.open(id))
        XCTAssertTrue(visit.start(room))
        page = .roomSettings
    }

    /// Each press, and what its closure did to the room before `RoomChanger`, written out here.
    private var presses: [(String, () -> Void, (inout SavedRoom) -> Void)] {
        func edit(_ body: @escaping (inout RoomSetup) -> Void) -> (inout SavedRoom) -> Void {
            { room in
                var setup = room.setup ?? RoomSetup()
                body(&setup)
                room.setup = setup
            }
        }
        let a = actions.setup
        return [
            ("use", { a.use(.audience, true) }, edit { RoomSetupRules.use(.audience, true, &$0) }),
            ("part", { a.part(.chat) }, edit { RoomSetupRules.press(RoomAudiencePart.chat, &$0) }),
            ("recording tile", { a.part(.recording) }, edit { RoomSetupRules.press(RoomAudiencePart.recording, &$0) }),
            ("part off", { a.part(.chat) }, edit { RoomSetupRules.press(RoomAudiencePart.chat, &$0) }),
            ("piece", { a.piece(.questions) }, edit { RoomSetupRules.press(SecondPiece.questions, &$0) }),
            ("piece off", { a.piece(.everyone) }, edit { RoomSetupRules.press(SecondPiece.everyone, &$0) }),
            ("guests", a.guests, { $0.remotePeople = $0.remotePeople == .nobody ? .askToComeIn : .nobody }),
            ("questions", a.questions, { $0.questionsOn.toggle() }),
            ("record on open", a.recordOnOpen, { $0.recordOnOpen.toggle() }),
            ("share on open", a.shareOnOpen, edit { $0.share = RoomKeptShare.switched($0.share, on: $0.share?.on != true) }),
            ("web off", a.webControl, { $0.webControl = $0.webControl == false ? nil : false }),
            ("web on", a.webControl, { $0.webControl = $0.webControl == false ? nil : false }),
            ("separate", { a.separate(true) }, edit { $0.separateRecording = true }),
            ("layout", { a.layout(.everyone) }, edit { $0.recordingLayout = .everyone }),
            ("include me", a.includeMe, edit { $0.alwaysIncludeMe.toggle() }),
            ("camera", { a.camera("cam2") }, { $0.cameraUID = "cam2"; RoomSecondCameraRules.chooseFirst("cam2", &$0.setup) }),
            ("second camera", { a.secondCamera("cam3") }, edit { $0.secondCamera = "cam3"; $0.secondCameraName = "Wide" }),
            ("call", { a.callCameras(.corner) }, edit { $0.callCameras = "corner" }),
            ("first takes second", { a.camera("cam3") }, { $0.cameraUID = "cam3"; RoomSecondCameraRules.chooseFirst("cam3", &$0.setup) }),
            ("mac camera", { a.camera(nil) }, { $0.cameraUID = nil }),
            ("mic", { a.mic("mic2") }, { $0.micUID = "mic2" }),
            ("also", { a.extraMic("mic1", true) }, edit { $0.extraMics = ExtraMicRules.toggled($0.extraMics ?? ["mic3"], uid: "mic1", on: true) }),
            ("countdown", { a.countdown(10) }, edit { $0.countdown = 10 }),
            ("blur", { a.background("blur") }, edit { $0.background = RoomBackground(kind: "blur", picture: $0.background?.picture ?? "") }),
            ("preset", { a.background("ocean") }, edit { $0.background = RoomBackground(kind: "image", picture: "ocean") }),
            ("own picture", { a.background("own") }, edit { $0.background = RoomBackground(kind: "image", picture: "custom-1") }),
            ("ask about", { a.askAbout("c") }, edit { $0.screens.removeAll { $0.identity.uuid == "c" } }),
            ("laptop", { a.laptop(true) }, edit { $0.laptop = $0.laptop ?? "" }),
            ("laptop off", { a.laptop(false) }, edit { $0.laptop = nil }),
            ("save layout", { a.own.save(RoomChangeTests.layout) }, edit { RoomOwnRules.save(RoomChangeTests.layout, in: &$0.ownLayouts) }),
            ("rename layout", { a.own.rename("one", "Talk") }, edit { RoomOwnRules.rename("one", to: "Talk", in: &$0.ownLayouts) }),
            ("swap", a.swap, edit { RoomSetupRules.swap(&$0.screens) }),
        ]
    }

    func testEveryPressGivesTheRoomItDidBefore() {
        setup.listSettingsID = id
        for (name, press, old) in presses {
            var expected = room
            old(&expected)
            press()
            XCTAssertEqual(room, expected, name)
        }
        XCTAssertEqual(mac.told, [], "a room over the list tells the engine nothing")
        XCTAssertTrue(applied.isEmpty)
    }

    func testEveryPressOnTheOpenRoomGivesTheSameRoomAndTellsTheEngine() {
        openOnSettings()
        for (name, press, old) in presses {
            var expected = room
            if name == "swap" {
                // The screens swap what is on them; nothing stored is turned round here.
                if expected.setup == nil { expected.setup = RoomSetup() }
            } else {
                old(&expected)
            }
            press()
            XCTAssertEqual(room, expected, name)
        }
        XCTAssertEqual(mac.told, ["questions true", "camera cam2", "second cam3 sideBySide", "second cam3 corner",
                                  "camera cam3", "settings camera", "mic mic2", "also mic3,mic1", "countdown 10",
                                  "background blur ", "background image ocean", "background image custom-1",
                                  "layouts Demo", "layouts Talk"].filter { $0 != "questions true" })
        XCTAssertEqual(applied.last?.1, true, "the swap")
        XCTAssertGreaterThan(recordings, 0)
    }

    func testAListIsOneSaveOneTellingOneRedraw() {
        openOnSettings()
        (saves, redraws, mac.told) = (0, 0, [])
        applied = []
        let result = setup.changer.make([.separateRecording(true), .saveLayout(RoomChangeTests.layout),
                                         .recordingLayout(.own("one")), .background("blur"), .guests(true)])
        XCTAssertEqual(result?.done.count, 5)
        XCTAssertEqual([saves, redraws, applied.count, recordings], [1, 1, 1, 1])
        XCTAssertEqual(mac.told, ["background blur ", "layouts Demo"])
    }

    func testPreviewChangesNothingAndUndoPutsItBack() {
        openOnSettings()
        visit.library.update(id) { $0.setup?.countdown = 3; $0.setup?.background = RoomBackground() }
        let before = room
        let changes: [RoomChange] = [.camera("cam2"), .countdown(10), .guests(true), .name("Class")]
        XCTAssertEqual(setup.changer.preview(changes)?.done.count, 4)
        XCTAssertEqual(room, before)
        mac.told = []
        setup.changer.make(changes)
        XCTAssertNotEqual(room, before)
        XCTAssertEqual(setup.changer.undo()?.refused, [])
        XCTAssertEqual(room, before)
        XCTAssertEqual(mac.told, ["camera cam2", "countdown 10", "name Class", "settings camera", "countdown 3", "name Room"])
        XCTAssertNil(setup.changer.undo(), "only the last set")
    }

    func testMakeRefusesWhatWantsAYes() {
        openOnSettings()
        setup.changer.make([.saveLayout(RoomChangeTests.layout)])
        let asked = setup.changer.make([.deleteLayout("one")])
        XCTAssertEqual(asked?.needsYes?.button, "Delete")
        XCTAssertEqual(room.setup?.ownLayouts.count, 1)
        setup.changer.make([.deleteLayout("one")], confirmed: true)
        XCTAssertEqual(room.setup?.ownLayouts, [])
        setup.changer.undo()
        XCTAssertEqual(room.setup?.ownLayouts, [RoomChangeTests.layout])
    }

    func testAWalkOfChangesIsTakenBackWhole() {
        openOnSettings()
        var random = RoomChangeDice()
        for _ in 0..<150 {
            let changes = (0..<Int.random(in: 1...3, using: &random)).map { _ in
                RoomChangeTests.sample(RoomChange.Kind.allCases.randomElement(using: &random)!)
            }
            let before = room
            guard setup.changer.make(changes, confirmed: true)?.done.isEmpty == false else { continue }
            setup.changer.undo(confirmed: true)
            XCTAssertEqual(room, before, "\(changes.map(\.kind))")
            // Kept, so that the next starts somewhere else.
            if Bool.random(using: &random) { setup.changer.make(changes, confirmed: true) }
        }
    }

    /// The open room on its own page: the bar, its switch and menu, the list\u{2019}s name and an invitation. What the engine
    /// is told, in what order, and nothing of the screens done again.
    func testTheRoomsOwnPressesTellTheEngineOnceAndKeepTheChoice() {
        XCTAssertTrue(visit.open(id))
        XCTAssertTrue(visit.start(room))
        mac.roomFacts.isLive = true
        mac.roomFacts.isSettled = true
        page = .room
        let bar = RoomBarPresses(engine: mac, visit: visit)
        let taking = RoomTaking(engine: mac, visit: visit)
        let door = RoomEntrance(engine: mac, visit: visit)
        door.accountReady = { true }
        let panels = RoomPanels(engine: mac, visit: visit, entrance: door)
        var a = RoomActions()
        list.wire(&a)
        bar.wire(&a)
        taking.wire(&a)
        panels.wire(&a)
        visit.library.update(id) { $0.setup?.extraMics = ["mic9"] }
        (mac.told, mac.asked, saves) = ([], [], 0)
        var nameThen: String?
        mac.onName = { [unowned self] in nameThen = room.name }

        a.chooseCamera("cam2")
        XCTAssertEqual(room.cameraUID, "cam2")
        a.chooseMic("mic2")
        XCTAssertEqual(room.micUID, "mic2")
        // From what is ticked now, whatever the room had kept.
        a.setExtraMic("mic1", true)
        XCTAssertEqual(room.setup?.extraMics, ["mic3", "mic1"])
        a.chooseCountdown(10)
        XCTAssertEqual(room.setup?.countdown, 10)
        a.switchQuestions()
        XCTAssertTrue(room.questionsOn)
        a.renameRoom(id, "Talk")
        XCTAssertEqual([room.name, nameThen], ["Talk", "Room"], "the engine is named before the save")
        door.addGuest()
        mac.adding?(nil)
        XCTAssertEqual(room.remotePeople, .askToComeIn)

        XCTAssertEqual(mac.told, ["camera cam2", "mic mic2", "also mic3,mic1", "countdown 10", "name Talk"])
        XCTAssertEqual(mac.asked.filter { $0.hasPrefix("question") }, ["questions"])
        XCTAssertTrue(applied.isEmpty)
        XCTAssertEqual([recordings, saves], [0, 0])
    }

    /// Questions waiting are still asked about before they go.
    func testQuestionsOffFromTheRoomWithSomeWaitingStillAsks() {
        XCTAssertTrue(visit.open(id))
        XCTAssertTrue(visit.start(room))
        visit.library.update(id) { $0.questionsOn = true }
        let panels = RoomPanels(engine: mac, visit: visit, entrance: RoomEntrance(engine: mac, visit: visit))
        panels.shown = { [unowned self] in RoomModel(room: room) }
        var a = RoomActions()
        panels.wire(&a)
        mac.roomQuestionsLostIfOff = 2
        a.switchQuestions()
        XCTAssertTrue(room.questionsOn)
        XCTAssertNotNil(panels.question)
    }

    func testTheRoomFileKeepsItsShape() throws {
        setup.listSettingsID = id
        actions.setup.guests()
        let text = try String(contentsOf: folder.appendingPathComponent(RoomLibrary.fileName), encoding: .utf8)
        XCTAssertFalse(text.contains("ownLayouts"))
        XCTAssertFalse(text.contains("webControl"))
    }
}

@MainActor private final class ChangeMac: FakeRoom, RoomSetupEngine, RoomListEngine, RoomBarEngine {
    var told: [String] = []
    var extraMicUIDs = ["mic3"]
    var ownBackgroundPicture: String? { "custom-1" }
    override func roomCameraName(_ uid: String) -> String? { uid == "cam3" ? "Wide" : nil }
    override func chooseRoomCountdown(_ seconds: Int) { told.append("countdown \(seconds)") }
    func takeRoomLayouts(_ layouts: [RoomOwnLayout]) { told.append("layouts \(layouts.map(\.name).joined(separator: ","))") }
    func chooseRoomBackground(_ background: RoomBackground) { told.append("background \(background.kind) \(background.picture)") }
    func chooseRoomCamera(_ uid: String) { told.append("camera \(uid)") }
    func useSettingsCamera() { told.append("settings camera") }
    func chooseRoomSecondCamera(_ uid: String?, call: RoomCallCameras) { told.append("second \(uid ?? "off") \(call.rawValue)") }
    func chooseRoomMic(_ uid: String) { told.append("mic \(uid)") }
    func useSettingsMic() { told.append("settings mic") }
    func chooseRoomSpeaker(_ uid: String) { told.append("speaker \(uid)") }
    func useSettingsSpeaker() { told.append("settings speaker") }
    func chooseRoomExtraMics(_ uids: [String]) { told.append("also \(uids.joined(separator: ","))") }
    var onName: () -> Void = {}
    func nameRoomSession(_ name: String) { onName(); told.append("name \(name)") }
    func setRoomMic(on: Bool) {}
    func setRoomCamera(on: Bool) {}
    var cameraIsOff: Bool { false }
    func applyRoomExtraMics() {}
    func startRoomShare() -> Bool { false }
    func roomLinkIsOurs(_ link: RoomGuestLink) -> Bool { false }
}
