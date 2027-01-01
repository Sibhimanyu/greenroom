import XCTest

/// The door, the guests and the list's links, over a stand-in engine.
@MainActor final class RoomEntranceTests: XCTestCase {
    private var home: URL!
    private var engine: FakeRoom!
    private var visit: RoomVisit!
    private var door: RoomEntrance!
    private var actions = RoomActions()
    private var model: RoomModel!
    private var asked: (question: RoomDeleteQuestion, then: () -> Void)?
    private var copied: [String] = []
    private var said: [String] = []

    override func setUp() async throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("door-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        engine = FakeRoom()
        visit = RoomVisit(engine: engine, library: RoomLibrary(folder: home, firstName: "Hall"))
        XCTAssertTrue(visit.open(visit.library.rooms[0].id))
        engine.up()
        model = RoomModel(room: visit.library.rooms[0])
        asked = nil; copied = []; said = []
        door = RoomEntrance(engine: engine, visit: visit)
        door.shown = { [unowned self] in model }
        door.accountReady = { true }
        door.copy = { [unowned self] in copied.append($0) }
        door.ask = { [unowned self] in asked = ($0, $1) }
        actions = RoomActions()
        door.wire(&actions)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: home) }

    private func knock(_ id: String, _ name: String) -> RoomKnock { RoomKnock(id: id, name: name, detail: "") }
    private var words: String? { visit.state.toast?.text }

    func testLetInAndNotNow() {
        model.knocks = [knock("zoom:7", "Maya"), knock("laptop:a", "Ravi")]
        actions.letIn("zoom:7")
        actions.notNow("laptop:a")
        XCTAssertEqual(engine.asked, ["admit 7"])
        var knocks = model.knocks
        XCTAssertEqual(visit.state.door.sort(&knocks).map(\.name), ["Ravi"])
        actions.letIn("laptop:a")
        XCTAssertEqual(engine.asked.last, "allow a")
    }

    func testAPresenterWhoCannotBeLetInIsSaidAtTheDoor() {
        model.knocks = [knock("laptop:a", "Ravi")]
        engine.laptopRefusal = true
        actions.letIn("laptop:a")
        XCTAssertEqual(words, "Four people are presenting already. Remove one first.")
        visit.state.toast = nil
        actions.letAllIn(["laptop:a"])
        XCTAssertEqual(words, RoomLetAll.presentersFull)
        visit.state.toast = nil
        engine.laptopRefusal = false
        actions.letIn("laptop:a")
        XCTAssertEqual(words, RoomLetAll.said(failed: ["Ravi"]))
    }

    func testALaptopRefusedLaterIsSaidThen() {
        model.knocks = [knock("laptop:a", "Ravi")]
        actions.letIn("laptop:a")
        XCTAssertNil(words)
        engine.laptopLater?(false)
        XCTAssertEqual(words, RoomLetAll.said(failed: ["Ravi"]))
    }

    func testLetAllInNamesTheOneWhoLeftWhileThePressWasOnItsWay() {
        model.knocks = [knock("zoom:1", "Maya"), knock("zoom:2", "Ravi"), knock("zoom:3", "Late")]
        engine.gone = [2]
        actions.letAllIn(["zoom:1", "zoom:2"])
        XCTAssertEqual(engine.asked, ["admit 1", "admit 2"])
        XCTAssertEqual(words, RoomLetAll.said(failed: ["Ravi"]))
    }

    func testOfTwoWithOneNameTheOneTurnedAwayMarksBoth() {
        model.knocks = [knock("zoom:1", "Sam"), knock("zoom:2", "Sam")]
        actions.turnAway("zoom:1")
        XCTAssertEqual(engine.asked, ["turn away 1"])
        var still = [knock("zoom:2", "Sam")]
        _ = visit.state.door.sort(&still)
        XCTAssertTrue(still[0].wasTurnedAway)
    }

    private func heard(_ id: String) -> RoomPerson {
        RoomPerson(id: id, name: id, tint: .oat, place: "Participant", isRemote: true, menu: [.mute, .remove])
    }

    func testMuteEveryoneMutesTheCallOnceAndEachDirectGuest() {
        model.callMutable = true
        model.people = [heard("zoom:1"), heard("zoom:2"), heard("direct:a")]
        actions.muteEveryone()
        XCTAssertEqual(engine.asked, ["mute everyone", "mute direct:a"])
        XCTAssertNil(words)
    }

    func testDirectGuestsAloneAreMutedWithoutAskingTheCall() {
        model.people = [heard("direct:a"), heard("direct:b")]
        actions.muteEveryone()
        XCTAssertEqual(engine.asked, ["mute direct:a", "mute direct:b"])
    }

    func testARefusalToMuteEveryoneIsSaid() {
        engine.refusesMuteAll = true
        model.callMutable = true
        model.people = [heard("zoom:1"), heard("zoom:2")]
        actions.muteEveryone()
        XCTAssertEqual(words, "Everyone couldn\u{2019}t be muted. Try again.")
    }

    func testGuestsAreAddedAndTheRoomKeepsItsLink() {
        door.addGuest()
        XCTAssertEqual(visit.state.guests, .joining(thenRecord: false))
        door.addGuest()
        XCTAssertEqual(engine.asked, ["add call"])
        engine.adding?(nil)
        XCTAssertEqual(visit.state.guests, .none)
        XCTAssertEqual(visit.library.rooms[0].remotePeople, .askToComeIn)
    }

    func testGuestsFailAndAreTriedAgain() {
        door.addGuest()
        engine.adding?("broke")
        XCTAssertEqual(visit.state.guests, .failed)
        XCTAssertNotNil(visit.state.guestsWhy)
        XCTAssertEqual(engine.asked, ["add call", "call failed"])
        actions.retryGuest()
        XCTAssertEqual(visit.state.guests, .retrying)
        XCTAssertNil(visit.state.guestsWhy)
    }

    func testAnAnswerAfterTheRoomHasGoneChangesNothing() {
        door.addGuest()
        visit.leave()
        engine.adding?("broke")
        XCTAssertNil(visit.state.guestsWhy)
    }

    func testSomeoneRemovedIsAskedAboutFirst() {
        model.people = [RoomPerson(id: "zoom:4", name: "Ravi", tint: .sage, place: "")]
        actions.personMenu("zoom:4", .remove)
        XCTAssertEqual(asked?.question.title, "Remove Ravi?")
        XCTAssertEqual(engine.asked, [])
        asked?.then()
        XCTAssertEqual(engine.asked, ["remove 4"])
    }

    func testYesForSomeoneWhoHasGoneRecordsNothing() {
        model.people = [RoomPerson(id: "zoom:4", name: "Ravi", tint: .sage, place: "")]
        actions.personMenu("zoom:4", .remove)
        model.people = []
        visit.state.person = "zoom:7"
        asked?.then()
        XCTAssertEqual(visit.state.door.turnedAway, [])
        XCTAssertEqual(visit.state.person, "zoom:7")
        XCTAssertEqual(engine.asked, [])
    }

    func testYesDoesNotRemoveWhoeverHasTakenTheirPlaceSince() {
        var removed: [Int] = []
        door.laptop = { slot, _ in removed.append(slot) }
        model.people = [RoomPerson(id: "laptop:2", name: "Sam", tint: .sage, place: "")]
        actions.personMenu("laptop:2", .remove)
        model.people = [RoomPerson(id: "laptop:2", name: "Maya", tint: .oat, place: "")]
        asked?.then()
        XCTAssertEqual(removed, [])
        actions.personMenu("laptop:2", .remove)
        asked?.then()
        XCTAssertEqual(removed, [2])
    }

    func testTheRoomLinkIsCopiedAndSaidSo() {
        model.joinLink = "page-link"
        actions.copyLink()
        XCTAssertEqual(copied, ["page-link"])
        XCTAssertTrue(visit.state.linkCopied)
    }

    private func links() -> RoomLinkPresses {
        let links = RoomLinkPresses(engine: engine, visit: visit)
        links.say = { [unowned self] in said.append($0) }
        links.copy = { [unowned self] in copied.append($0) }
        links.confirmNew = { true }
        links.later = { $0() }
        return links
    }

    func testALinkKeptAfterwardsIsSeen() async {
        let links = links(), id = visit.library.rooms[0].id
        visit.library.update(id) { $0.guestLink = RoomGuestLink(meetingID: 1, passcode: "p", joinURL: "call-link", account: "a", name: "Hall") }
        links.copyLink(id)
        await links.task?.value
        XCTAssertEqual(said.last, "New room link copied. The earlier one is no longer this room\u{2019}s.")
        XCTAssertNotEqual(said.first, "Making the room link\u{2026}")
    }

    func testALinkThatFailsIsSaidAndWorksTheNextTime() async {
        let links = links(), id = visit.library.rooms[0].id
        engine.linkFails = true
        links.copyLink(id)
        links.copyLink(id)
        await links.task?.value
        XCTAssertEqual(said.last, "No link.")
        XCTAssertEqual(copied, [])
        engine.linkFails = false
        links.copyLink(id)
        await links.task?.value
        XCTAssertEqual(copied, ["page-link"])
        XCTAssertEqual(said.last, "Room link copied.")
        XCTAssertEqual(engine.asked, ["make link", "make link"])
    }

    func testANewLinkIsOnlyMadeOnceTheOldOneIsShut() async {
        let links = links(), id = visit.library.rooms[0].id
        engine.shuts = false
        links.askForNew(id)
        await links.task?.value
        XCTAssertEqual(engine.asked, ["shut"])
        XCTAssertEqual(copied, [])
        engine.shuts = true
        links.askForNew(id)
        await links.task?.value
        XCTAssertEqual(copied, ["page-link"])
        XCTAssertEqual(said.last, "New link copied. The old one stays.")
    }

    func testALetInTheCallRefusesIsSaidByName() {
        model.knocks = [knock("zoom:7", "Maya")]
        engine.gone = [7]
        actions.letIn("zoom:7")
        XCTAssertEqual(words, "Maya couldn\u{2019}t be let in. Try again.")
        XCTAssertEqual(model.knocks.map(\.id), ["zoom:7"])
    }

    func testALetInThatWorksSaysNothing() {
        model.knocks = [knock("zoom:7", "Maya")]
        actions.letIn("zoom:7")
        XCTAssertNil(words)
    }

    func testAFullDiskRecordsNothingAndSaysSo() {
        var probe = RoomsFolderRules.Probe.real
        var free: Int64 = 599_000_000
        probe.freeBytes = { _ in free }
        let folder = home.appendingPathComponent("not made yet/Recordings")
        XCTAssertTrue(engine.refusesTakeForSpace(into: folder, probe: probe))
        XCTAssertEqual(engine.roomStoppedWords, "This Mac is full. Free up space to record.")
        XCTAssertTrue(engine.roomStoppedForSpace)
        free = 600_000_000
        XCTAssertFalse(engine.refusesTakeForSpace(into: folder, probe: probe))
        XCTAssertNil(engine.roomStoppedWords)
        XCTAssertFalse(engine.roomStoppedForSpace)
    }

    func testAnEarlierStoppedLineIsNotTakenAwayByASpaceCheck() {
        var probe = RoomsFolderRules.Probe.real
        probe.freeBytes = { _ in nil }
        engine.roomStoppedWords = "Recording stopped."
        XCTAssertFalse(engine.refusesTakeForSpace(into: home, probe: probe), "space that can\u{2019}t be read refuses nothing")
        XCTAssertEqual(engine.roomStoppedWords, "Recording stopped.")
    }

    func testLowSpaceSaysItsMinutesFromTheStart() {
        let stops: Int64 = 200_000_000
        XCTAssertNil(RoomsFolderRules.lowAtStart(freeBytes: 4_000_000_000, stopsAt: stops, bytesPerSecond: 1_000_000))
        XCTAssertEqual(RoomsFolderRules.lowAtStart(freeBytes: 3_200_000_000, stopsAt: stops, bytesPerSecond: 1_000_000), 50)
        XCTAssertEqual(RoomsFolderRules.lowAtStart(freeBytes: 600_000_000, stopsAt: stops, bytesPerSecond: 100_000_000), 1)
    }
}

/// Someone who came with the helper code, at the room's door.
extension RoomEntranceTests {
    func testTheCardGivesTheRoleAndNotNowSaysNo() async {
        let line = DoorLine()
        engine.roomHelperCode = RoomHelperCodeLink(host: line, service: line)
        actions.helperCodeWanted()
        await line.settle()
        model.knocks = RoomHelperCodeRules.knocks(engine.roomHelperCode?.page, runTaken: nil)
        XCTAssertEqual(model.knocks.map(\.id), ["door:2001:9f", "door:2002:ab"])
        actions.helperAdmit("door:2001:9f", .operatorRole)
        await line.settle()
        actions.notNow("door:2002:ab")
        await line.settle()
        XCTAssertEqual(line.answers, [["person": "2001", "ask": "9f", "role": "operator"],
                                      ["person": "2002", "ask": "ab", "role": "no"]])
        XCTAssertEqual(engine.asked, [], "nothing else is asked of the room")
        var knocks = model.knocks
        XCTAssertEqual(visit.state.door.sort(&knocks), [], "Not now is an answer, not a wait")
    }

    func testAPlainLetInNeverChoosesARole() async {
        let line = DoorLine()
        engine.roomHelperCode = RoomHelperCodeLink(host: line, service: line)
        actions.helperCodeWanted()
        await line.settle()
        model.knocks = RoomHelperCodeRules.knocks(engine.roomHelperCode?.page, runTaken: nil)
        actions.letIn("door:2001:9f")
        await line.settle()
        XCTAssertEqual(line.answers, [])
    }

    func testNewCodeAsksFirstAndCopyCopiesTheLink() async {
        let line = DoorLine()
        engine.roomHelperCode = RoomHelperCodeLink(host: line, service: line)
        actions.helperCodeWanted()
        await line.settle()
        actions.helperCodeCopy("https://x/#helper=1")
        XCTAssertEqual(copied, ["https://x/#helper=1"])
        actions.helperNewCode()
        await line.settle()
        XCTAssertEqual(line.newCodes, 0)
        XCTAssertEqual(asked?.question.button, "New code")
        asked?.then()
        await line.settle()
        XCTAssertEqual(line.newCodes, 1)
    }
}

/// Answers every call at once with two people asking.
@MainActor private final class DoorLine: RoomHelperCodeHost, RoomHelperCodeService {
    var helperFacts = RoomHelperCodeFacts(account: "token", opening: 1, room: "room-1")
    func helperConnect() async -> String? { nil }
    func helperSay(_ words: String) {}
    private(set) var answers: [[String: String]] = []
    private(set) var newCodes = 0

    func helpers(_ body: Data, account: String) async -> (status: Int, data: Data) {
        let o = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        if let answer = o["answer"] as? [String: String] { answers.append(answer) }
        if o["newCode"] as? Bool == true { newCodes += 1 }
        let done = Set(answers.compactMap { $0["person"] })
        let asks = [["person": "2001", "ask": "9f", "name": "Asha", "email": "asha@example.com", "want": "operator"],
                    ["person": "2002", "ask": "ab", "name": "Ben", "email": "ben@example.com", "want": ""]]
            .filter { !done.contains($0["person"]!) }
        let listing: [String: Any] = ["ok": true, "code": "482913", "link": "https://x.example/#helper=482913",
                                      "asks": asks, "operatorFree": true, "seen": "\(answers.count)"]
        return (200, try! JSONSerialization.data(withJSONObject: listing))
    }

    func settle() async { for _ in 0..<20 { await Task.yield() } }
}
