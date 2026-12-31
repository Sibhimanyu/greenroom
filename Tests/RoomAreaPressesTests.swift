import XCTest

/// The presses of the rooms list, Room settings, the bar, what is said, and questions: every one is named here and
/// driven on a stand-in, and fails when it does nothing.
@MainActor final class RoomAreaPressesTests: XCTestCase {

    private final class Engine: RoomEngine, RoomListEngine, RoomSetupEngine, RoomBarEngine, RoomSayingEngine, RoomQuestionEngine {
        func chooseRoomSpeaker(_ uid: String) {}
        func useSettingsSpeaker() {}
        var roomFacts = RoomEngineFacts(isOpen: true, isLive: true, isSettled: true, isRecording: true)
        var roomPeopleHere = RoomPeopleHere()
        var roomMeetingIsOpen = false
        var roomQuestionsLostIfOff = 0
        var onScreen: Set<String> = []
        var asked: [String] = []
        var posts = true
        var saves = true

        func openRoom(_ opening: RoomOpening) -> Bool { true }
        func closeRoom() {}
        func hushRoom() {}
        var isSavingRecording: Bool { false }
        func recordTake() {}
        func forgetTakeFailure() {}
        func takeStartFailure() -> String? { nil }
        func retireLink(_ room: UUID) { asked.append("retire") }
        func nameRoomSession(_ name: String) { asked.append("name \(name)") }
        func roomLinkIsOurs(_ link: RoomGuestLink) -> Bool { false }
        func chooseRoomCamera(_ uid: String) { asked.append("camera \(uid)") }
        func useSettingsCamera() { asked.append("settings camera") }
        func chooseRoomMic(_ uid: String) { asked.append("mic \(uid)") }
        func useSettingsMic() { asked.append("settings mic") }
        var cameraIsOff = false
        var extraMicUIDs: [String] = []
        func chooseRoomExtraMics(_ uids: [String]) { extraMicUIDs = uids; asked.append("extras \(uids)") }
        func applyRoomExtraMics() { asked.append("extras again") }
        var appCountdown = 3
        var appBackground = RoomBackground()
        var ownBackgroundPicture: String?
        func chooseRoomCountdown(_ seconds: Int) { asked.append("countdown \(seconds)") }
        func chooseRoomBackground(_ background: RoomBackground) { asked.append("background \(background.kind)") }
        func setRoomMic(on: Bool) { asked.append("mic on \(on)") }
        func setRoomCamera(on: Bool) { asked.append("camera on \(on)") }
        func setRoomPhoneMic(_ uid: String, on: Bool) { asked.append("phone \(uid) \(on)") }
        func startRoomShare() -> Bool { asked.append("share"); return true }
        func stopRoomShare() { asked.append("stop share") }
        func retryRoomOff() { asked.append("off again") }
        func retryRoomSound() { asked.append("sound again") }
        func log(_ message: String) {}
        func roomTakeElapsed() -> TimeInterval? { 65 }
        func putRoomQuestion(_ id: String) { asked.append("put \(id)") }
        func takeRoomQuestionDown() { asked.append("down") }
        func removeRoomQuestion(_ id: String) { asked.append("remove \(id)") }
        func answerRoomQuestion(_ id: String) { asked.append("answered \(id)") }
        func roomQuestionIsOnScreen(_ id: String) -> Bool { onScreen.contains(id) }
        func reopenRoomQuestion(_ id: String, onScreen: Bool) { asked.append("reopen \(id) \(onScreen)") }
        func askFromRoomChat(_ messageID: String) { asked.append("ask \(messageID)") }
        var addRefusal: String?
        func addRoomQuestion(_ text: String, name: String) async -> String? { asked.append("add \(text)|\(name)"); return addRefusal }
        func retryRoomServices() { asked.append("services") }
        func postRoomNote(_ text: String, take: Double?) async -> Bool { asked.append("post \(text)"); return posts }
        func saveRoomNote(_ text: String) -> Bool { asked.append("save \(text)"); return saves }
        func changeRoomNote(_ id: String, text: String?) async -> Bool { asked.append("change \(id) \(text ?? "-")"); return posts }
    }

    private var home: URL!
    private var engine: Engine!
    private var visit: RoomVisit!
    private var room: UUID!

    override func setUp() async throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("presses-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        engine = Engine()
        let library = RoomLibrary(folder: home, firstName: "Room A")
        room = library.rooms[0].id
        visit = RoomVisit(engine: engine, library: library)
        XCTAssertTrue(visit.open(room))
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: home) }

    private var here: SavedRoom { visit.library.room(room)! }

    /// Each press changes something: the engine is asked, the room or the visit changes, or the store is told.
    private func everyPressDoesSomething(_ presses: [(String, () -> Void)], told: @escaping () -> [String],
                                         before: () -> Void = {}) {
        for (name, press) in presses {
            before()
            let was = world(told())
            press()
            XCTAssertNotEqual(world(told()), was, "\(name) did nothing")
        }
    }

    private func world(_ told: [String]) -> String {
        let s = visit.state
        return "\(engine.asked)|\(told)|\(visit.library.rooms)|\(visit.library.deleted.count)|\(s.menuOpen)|\(String(describing: s.toast))"
            + "|\(String(describing: s.notice))|\(s.largestFirst)|\(s.keptNotes.count)"
    }

    func testEveryPressOfTheRoomsList() {
        var told: [String] = []
        let list = RoomListPresses(engine: engine, visit: visit)
        list.open = { _ in told.append("open") }
        list.redraw = { told.append("redraw") }
        list.publishList = { told.append("list") }
        list.ask = { question, _ in told.append(question.title) }
        var a = RoomActions()
        list.wire(&a)
        let other = visit.library.add(name: "Room B").id
        let gone = visit.library.add(name: "Room C").id
        visit.library.delete(gone)
        everyPressDoesSomething([("openRoom", { a.openRoom(other) }),
                                 ("renameRoom", { a.renameRoom(self.room, "Hall") }),
                                 ("duplicateRoom", { a.duplicateRoom(other) }),
                                 ("deleteRoom", { a.deleteRoom(other) }),
                                 ("restoreRoom", { a.restoreRoom(gone) })], told: { told })
        XCTAssertEqual(engine.asked, ["name Hall"])
        // Start is pressed on the list, with no room open.
        visit.leave()
        everyPressDoesSomething([("startRoom", { a.startRoom("  Choir ") })], told: { told })
        XCTAssertNotNil(visit.library.rooms.first { $0.name == "Choir" })
    }

    /// One question deletes one room, whatever is pressed after it, and the note names that room.
    func testADeletedRoomIsNamedAndComesBack() {
        let list = RoomListPresses(engine: engine, visit: visit)
        visit.leave()
        let first = visit.library.add(name: "Choir").id, second = visit.library.add(name: "Hall").id
        var answer: (() -> Void)?
        list.ask = { _, then in answer = then }
        var a = RoomActions()
        list.wire(&a)
        a.deleteRoom(first)
        XCTAssertNil(visit.justDeleted)
        answer?(); answer?()
        XCTAssertNil(visit.library.room(first))
        XCTAssertNotNil(visit.library.room(second))
        XCTAssertEqual(visit.justDeleted, first)
        a.restoreRoom(first)
        XCTAssertNotNil(visit.library.room(first))
        XCTAssertNil(visit.justDeleted)
    }

    func testEveryPressOfRoomSettings() {
        var told: [String] = []
        var page = RoomsPage.roomSettings
        let list = RoomListPresses(engine: engine, visit: visit)
        list.publishList = { told.append("list") }
        list.ask = { question, _ in told.append(question.title) }
        let setup = RoomSetupPresses(engine: engine, visit: visit, list: list)
        setup.page = { page }
        setup.open = { _ in told.append("open") }
        setup.showRoomSettings = { told.append("settings") }
        setup.publishList = { told.append("list") }
        setup.redraw = { told.append("redraw") }
        setup.apply = { _, _ in told.append("apply") }
        var a = RoomActions()
        setup.wire(&a)
        everyPressDoesSomething([("openFor", { a.setup.openFor(self.room) }),
                                 ("use", { a.setup.use(.audience, true) }),
                                 ("part", { a.setup.part(.questions) }),
                                 ("piece", { a.setup.piece(.chat) }),
                                 ("swap", { a.setup.swap() }),
                                 ("guests", { a.setup.guests() }),
                                 ("questions", { a.setup.questions() }),
                                 ("recordOnOpen", { a.setup.recordOnOpen() }),
                                 ("webControl", { a.setup.webControl() }),
                                 ("separate", { a.setup.separate(true) }),
                                 ("layout", { a.setup.layout(.everyone) }),
                                 ("includeMe", { a.setup.includeMe() }),
                                 ("camera", { a.setup.camera("cam") }),
                                 ("mic", { a.setup.mic(nil) }),
                                 ("extraMic", { a.setup.extraMic("x", true) }),
                                 ("duplicate", { a.setup.duplicate() }),
                                 ("startOver", { a.setup.startOver() })], told: { told })
        XCTAssertEqual(engine.asked, ["camera cam", "settings mic", "extras [\"x\"]"])
        XCTAssertEqual(here.cameraUID, "cam")
        // Over the list: the chosen room changes, the open one's camera is left alone, and X puts it away.
        page = .rooms
        let other = visit.library.add(name: "Room B").id
        a.setup.openFor(other)
        XCTAssertEqual(setup.listSettingsID, other)
        a.setup.camera("theirs")
        XCTAssertEqual(visit.library.room(other)?.cameraUID, "theirs")
        XCTAssertEqual(engine.asked, ["camera cam", "settings mic", "extras [\"x\"]"])
        a.setup.close()
        XCTAssertNil(setup.listSettingsID)
        // An ordinary room has Delete where your own has Start over.
        everyPressDoesSomething([("delete", { a.setup.delete() })], told: { told }, before: { a.setup.openFor(other) })
    }

    /// From Displays in the open room, Room settings is not the page: a screen of yours was changed for no room.
    func testYourScreensAreChangedFromInsideTheRoomToo() {
        for page in [RoomsPage.room, .folded, .roomSettings] {
            let setup = RoomSetupPresses(engine: engine, visit: visit, list: RoomListPresses(engine: engine, visit: visit))
            setup.page = { page }
            var a = RoomActions()
            setup.wire(&a)
            let had = visit.library.room(room)?.setup?.myScreens.count ?? 1
            a.audience.editScreen(.add)
            XCTAssertEqual(visit.library.room(room)?.setup?.myScreens.count, had + 1, "\(page)")
        }
    }

    func testEveryPressOfTheBar() {
        var told: [String] = []
        let bar = RoomBarPresses(engine: engine, visit: visit)
        bar.redraw = { told.append("redraw") }
        bar.turnCameraOn = { told.append("camera on") }
        bar.saveClip = { told.append("clip \($0)") }
        bar.fold = { told.append("fold") }
        bar.unfold = { told.append("unfold") }
        var a = RoomActions()
        bar.wire(&a)
        everyPressDoesSomething([("setMic", { a.setMic(false) }),
                                 ("setPhoneMic", { a.setPhoneMic("p", true) }),
                                 ("setCamera on", { a.setCamera(true) }),
                                 ("setCamera off", { a.setCamera(false) }),
                                 ("chooseCamera", { a.chooseCamera("c") }),
                                 ("chooseMic", { a.chooseMic("m") }),
                                 ("setExtraMic", { a.setExtraMic("x", true) }),
                                 ("saveClip", { a.saveClip(5) }),
                                 ("share", { a.share() }),
                                 ("stopShare", { a.stopShare() }),
                                 ("fold", { a.fold() }),
                                 ("unfold", { a.unfold() })], told: { told })
        XCTAssertEqual(here.lastShared, true)
        a.chooseMic("")
        XCTAssertEqual(here.micUID, "", "Same as the Mac is the room\u{2019}s own choice")
    }

    func testDeletingARoomSaysWhichDriveIsNotConnected() {
        let id = visit.library.add(name: "Choir").id
        let list = RoomListPresses(engine: engine, visit: visit)
        var asked: [String] = []
        list.ask = { question, _ in asked.append(question.text) }
        list.away = { _ in ["T7"] }
        list.askToDelete(id)
        XCTAssertTrue(asked.last?.hasSuffix("\n\n" + RoomRecordingRules.awayDeleteLine(["T7"])) == true, "\(asked)")
        XCTAssertEqual(RoomRecordingRules.awayDeleteLine(["T7"]),
                       "T7 isn\u{2019}t connected, so recordings on it are not counted here. Links you shared to them keep working.")
        list.away = { _ in [] }
        list.askToDelete(id)
        XCTAssertFalse(asked.last?.contains("connected, so") == true)
    }

    func testDeletingToFreeSpaceOffersTheTrash() {
        let saying = RoomSaying(engine: engine, visit: visit)
        var opened = 0, actions = RoomActions()
        saying.later = { _, _ in }
        saying.wire(&actions)
        saying.offerTrash { opened += 1 }
        XCTAssertNil(visit.state.toast, "only for Free up space")
        visit.state.largestFirst = true
        saying.offerTrash { opened += 1 }
        XCTAssertEqual(visit.state.toast?.button, "Open Trash")
        actions.toastButton()
        XCTAssertEqual(opened, 1)
    }

    func testEveryPressOnWhatIsSaid() {
        var told: [String] = []
        let saying = RoomSaying(engine: engine, visit: visit)
        saying.redraw = { told.append("redraw") }
        saying.shown = { [room] in
            var model = RoomModel(room: SavedRoom(id: room!, name: "Room A"))
            model.problem = RoomProblem(kind: .stillHeard, text: "", button: "Try again")
            return model
        }
        saying.startEngine = { told.append("start") }
        saying.openCameraSettings = { told.append("camera settings") }
        saying.carryOnWithoutCamera = { told.append("carry on") }
        saying.swapScreens = { told.append("swap") }
        saying.later = { _, _ in }
        var a = RoomActions()
        saying.wire(&a)
        everyPressDoesSomething([("fixProblem", { a.fixProblem() }),
                                 ("carryOnWithoutCamera", { a.carryOnWithoutCamera() }),
                                 ("retryOpen", { a.retryOpen() }),
                                 ("openCameraSettings", { a.openCameraSettings() }),
                                 ("toastButton", { a.toastButton() }),
                                 ("toastSecondButton", { a.toastSecondButton() })], told: { told }, before: {
            self.visit.state.notice = RoomPictureNotice(kind: .failed, title: "", text: "")
            self.visit.state.toast = RoomToast(text: "t", button: "OK", second: "Swap")
        })
    }

    func testTurningQuestionsOffInSettingsAsksWhenSomeWait() {
        visit.library.update(room) { $0.questionsOn = true }
        var asked: [String] = []
        var yes: (() -> Void)?
        let setup = RoomSetupPresses(engine: engine, visit: visit, list: RoomListPresses(engine: engine, visit: visit))
        setup.page = { .roomSettings }
        setup.ask = { question, then in asked.append(question.title); yes = then }
        var told: [Bool] = []
        setup.takeQuestions = { told.append($0) }
        var a = RoomActions()
        setup.wire(&a)
        engine.roomQuestionsLostIfOff = 2
        a.setup.questions()
        XCTAssertEqual(asked, ["Turn questions off?"])
        XCTAssertTrue(here.questionsOn, "nothing is lost without a yes")
        XCTAssertEqual(told, [])
        yes?()
        XCTAssertFalse(here.questionsOn)
        XCTAssertEqual(told, [false])
        a.setup.questions()
        XCTAssertTrue(here.questionsOn, "turning them on is never asked")
        engine.roomQuestionsLostIfOff = 0
        a.setup.questions()
        XCTAssertFalse(here.questionsOn)
        XCTAssertEqual(asked.count, 1)
    }

    func testUndoTakesBackTheLastThingOnceAndGoesByItself() {
        let saying = RoomSaying(engine: engine, visit: visit)
        var later: [@MainActor () -> Void] = []
        saying.later = { _, work in later.append(work) }
        var actions = RoomActions()
        saying.wire(&actions)
        var undone: [Int] = []
        saying.sayUndo("Marked answered.") { undone.append(1) }
        saying.sayUndo("Marked answered.") { undone.append(2) }
        XCTAssertEqual(visit.state.toast?.button, "Undo")
        later[0]()
        XCTAssertNotNil(visit.state.toast, "the newer one has its own time")
        actions.toastButton()
        actions.toastButton()
        XCTAssertEqual(undone, [2])
        saying.sayUndo("Marked answered.") { undone.append(3) }
        later[2]()
        XCTAssertNil(visit.state.toast)
        actions.toastButton()
        XCTAssertEqual(undone, [2])
    }

    func testMarkAnsweredCanBeUndone() {
        let questions = RoomQuestionPresses(engine: engine, visit: visit)
        var undo: (() -> Void)?
        questions.sayUndo = { words, run in XCTAssertEqual(words, "Marked answered."); undo = run }
        var a = RoomActions()
        questions.wire(&a)
        engine.onScreen = ["q"]
        a.markAnswered("q")
        undo?()
        XCTAssertEqual(engine.asked.suffix(2), ["answered q", "reopen q true"])
    }

    func testEveryPressOfQuestionsAndNotes() async {
        var told: [String] = []
        let questions = RoomQuestionPresses(engine: engine, visit: visit)
        questions.redraw = { told.append("redraw") }
        questions.say = { told.append($0) }
        var a = RoomActions()
        questions.wire(&a)
        everyPressDoesSomething([("putOnScreen", { a.putOnScreen("q") }),
                                 ("takeDown", { a.takeDown() }),
                                 ("hideQuestion", { a.hideQuestion("q") }),
                                 ("markAnswered", { a.markAnswered("q") }),
                                 ("askFromChat", { a.askFromChat("line") }),
                                 ("retryServices", { a.retryServices() })], told: { told })
        a.leaveNote("good")
        await questions.task?.value
        XCTAssertEqual(engine.asked.last, "post good")
        // Not taken by the service: kept on this Mac, and listed.
        engine.posts = false
        a.leaveNote("slow down")
        await questions.task?.value
        XCTAssertEqual(visit.state.keptNotes.map(\.text), ["slow down"])
        XCTAssertEqual(visit.state.keptNotes.first?.byline, "You, at 1:05")
        engine.saves = false
        a.leaveNote("lost")
        await questions.task?.value
        XCTAssertEqual(visit.state.toast?.text, "Your feedback wasn\u{2019}t saved. Write it again: lost")
        // The room closed meanwhile: nothing is written into another room's folder.
        a.leaveNote("late")
        visit.leave()
        await questions.task?.value
        XCTAssertEqual(told.last { $0 != "redraw" }, "Your feedback wasn\u{2019}t saved. Write it again: late")
        XCTAssertEqual(engine.asked.last, "post late")
        // A line the service has: changed and taken off there, and said when it did not go through.
        a.editFeedback("n1", "better")
        await questions.task?.value
        XCTAssertEqual(engine.asked.last, "change n1 better")
        XCTAssertEqual(told.last { $0 != "redraw" }, "Your change wasn\u{2019}t saved. Write it again: better")
        a.deleteFeedback("n1")
        await questions.task?.value
        XCTAssertEqual(engine.asked.last, "change n1 -")
        XCTAssertEqual(told.last { $0 != "redraw" }, "That feedback wasn\u{2019}t deleted. Try again.")
        a.sawFeedback(["n1", "n2"])
        XCTAssertEqual(visit.state.seenFeedback, ["n1", "n2"])
    }
}
