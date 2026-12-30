import XCTest

private let listingJSON: [String: Any] = [
    "ok": true, "code": "482913", "link": "https://greenroom.example/rooms/control/#helper=482913",
    "asks": [["person": "2001", "ask": "9f", "name": "Asha Rao", "email": "asha@example.com", "want": "operator", "at": 1]],
    "removed": [["person": "2002", "name": "Kiran", "email": "kiran@example.com"]],
    "operatorFree": true, "seen": "s1"]

private func json(_ o: [String: Any]) -> Data { try! JSONSerialization.data(withJSONObject: o) }

/// A made-up Mac and service: what was sent, and the answers given when the test says.
/// Asha has had a yes and has no seat yet.
private var joinedJSON: [String: Any] {
    var o = listingJSON
    o["asks"] = [[String: Any]]()
    o["joining"] = [["person": "2001", "ask": "9f", "name": "Asha Rao", "email": "asha@example.com", "role": "moderator"]]
    o["seen"] = "s2"
    return o
}

@MainActor private final class Line: RoomHelperCodeHost, RoomHelperCodeService {
    var helperFacts = RoomHelperCodeFacts(account: "token", opening: 1, room: "room-1")
    var admitted = 0
    var connectWhy: String?
    func helperConnect() async -> String? { admitted += 1; return connectWhy }
    private(set) var said: [String] = []
    func helperSay(_ words: String) { said.append(words) }

    private(set) var sent: [[String: Any]] = []
    private var waiting: [CheckedContinuation<(status: Int, data: Data), Never>?] = []

    func helpers(_ body: Data, account: String) async -> (status: Int, data: Data) {
        sent.append((try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:])
        return await withCheckedContinuation { waiting.append($0) }
    }

    /// Answers call number `call` (the last by default).
    func answer(_ status: Int, _ o: [String: Any] = [:], call: Int? = nil) async {
        await settle()
        let at = call ?? waiting.count - 1
        guard waiting.indices.contains(at), let held = waiting[at] else { return XCTFail("no call \(at)") }
        waiting[at] = nil
        held.resume(returning: (status, json(o)))
        await settle()
    }

    func settle() async { for _ in 0..<20 { await Task.yield() } }

    /// Whatever is still held is let go, so no task is left hanging.
    func drain() { for i in waiting.indices { waiting[i]?.resume(returning: (0, Data())); waiting[i] = nil } }
}

@MainActor final class RoomHelperCodeLinkTests: XCTestCase {
    private var line: Line!
    private var link: RoomHelperCodeLink!
    private var clock: TimeInterval = 0

    override func setUp() async throws {
        line = Line()
        clock = 0
        link = RoomHelperCodeLink(host: line, service: line, now: { [unowned self] in clock })
    }

    override func tearDown() async throws { line.drain() }

    private func open(_ listing: [String: Any] = listingJSON) async {
        link.want()
        await line.answer(200, listing)
    }

    private func beat(after seconds: TimeInterval = 2) async {
        clock += seconds
        link.beat()
        await line.settle()
    }

    func testNothingIsAskedUntilAPageThatShowsTheCodeOpens() async {
        await beat()
        await beat()
        XCTAssertTrue(line.sent.isEmpty)
        link.want()
        await line.settle()
        XCTAssertEqual(line.sent.count, 1)
        XCTAssertEqual(line.sent[0]["room"] as? String, "room-1")
        XCTAssertNil(line.sent[0]["seen"])
    }

    func testThenOneCallIsHeldWithWhatWasSeen() async {
        await open()
        XCTAssertEqual(link.page?.code, "482913")
        await beat()
        await beat()
        XCTAssertEqual(line.sent.count, 2)
        XCTAssertEqual(line.sent[1]["seen"] as? String, "s1")
    }

    func testSignedOutOfflineAndAnOlderServiceShowNothing() async {
        line.helperFacts.account = nil
        link.want()
        await line.settle()
        XCTAssertTrue(line.sent.isEmpty)
        XCTAssertNil(link.page)
        line.helperFacts.account = "token"
        line.helperFacts.room = nil
        await beat()
        XCTAssertTrue(line.sent.isEmpty, "the web has not been told of the room")
        line.helperFacts.room = "room-1"
        await beat()
        await line.answer(0)
        XCTAssertNil(link.page)
        await beat(after: 60)
        await line.answer(404, ["error": "Not found"])
        XCTAssertNil(link.page)
        XCTAssertEqual(link.missing, RoomHelperCodeRules.notNow, "no answer a moment ago")
        for _ in 0..<RoomHelperCodeLink.soonTries {
            let before = line.sent.count
            await beat(after: RoomHelperCodeLink.soon)
            XCTAssertEqual(line.sent.count, before + 1, "a room only just opened is asked for again soon")
            await line.answer(404, ["error": "That room is not open."])
        }
        XCTAssertEqual(link.missing, RoomHelperCodeRules.notNow)
        let calls = line.sent.count
        await beat(after: 5)
        XCTAssertEqual(line.sent.count, calls, "a route that is not there is not asked for every beat")
    }

    func testTryAgainAsksAtOnceAfterNoAnswer() async {
        link.want()
        await line.answer(500, [:])
        XCTAssertEqual(link.missing, RoomHelperCodeRules.notNow)
        let calls = line.sent.count
        link.askAgain()
        await line.settle()
        XCTAssertEqual(line.sent.count, calls + 1, "no waiting out the pause")
    }

    func testThePageSaysWhyThereIsNoCode() async {
        line.helperFacts.room = nil
        link.want()
        await line.settle()
        XCTAssertEqual(link.missing, RoomHelperCodeRules.getting)
        line.helperFacts.off = true
        await beat()
        XCTAssertEqual(link.missing, RoomHelperCodeRules.webIsOff)
        line.helperFacts.off = false
        line.helperFacts.room = "room-1"
        await beat()
        await line.answer(404, ["error": "That room is not open."])
        XCTAssertEqual(link.missing, RoomHelperCodeRules.getting)
        await beat(after: 3)
        await line.answer(200, listingJSON)
        XCTAssertNotNil(link.page)
        XCTAssertNil(link.missing)
    }

    func testAPressGivesUpTheHeldCallAndTheCardGoesAtOnce() async {
        await open()
        await beat()
        link.answer(person: "2001", ask: "9f", role: .moderator)
        XCTAssertEqual(link.page?.asks.count, 0)
        await line.settle()
        XCTAssertEqual(line.sent.count, 3)
        XCTAssertEqual(line.sent[2]["answer"] as? [String: String], ["person": "2001", "ask": "9f", "role": "moderator"])
        // The held one answering late changes nothing.
        await line.answer(200, listingJSON, call: 1)
        XCTAssertEqual(link.page?.asks.count, 0)
        XCTAssertEqual(line.admitted, 0)
        await line.answer(200, joinedJSON)
        XCTAssertEqual(line.admitted, 1, "the room is connected for them")
    }

    func testNotNowSaysNoAndConnectsNothing() async {
        await open()
        link.answer(person: "2001", ask: "9f", role: nil)
        await line.settle()
        XCTAssertEqual((line.sent[1]["answer"] as? [String: String])?["role"], "no")
        await line.answer(200, listingJSON)
        XCTAssertEqual(line.admitted, 0)
    }

    func testAnAnswerGivenOnTheWebSettlesQuietly() async {
        await open()
        await beat()
        var gone = listingJSON
        gone["asks"] = [[String: Any]](); gone["seen"] = "s2"
        await line.answer(200, gone)
        XCTAssertEqual(link.page?.asks.count, 0)
        let calls = line.sent.count
        link.answer(person: "2001", ask: "9f", role: .moderator)
        await line.settle()
        XCTAssertEqual(line.sent.count, calls, "nothing is sent for a card that has gone")
    }

    func testALateAnswerIsReadAgain() async {
        await open()
        link.answer(person: "2001", ask: "9f", role: .operatorRole)
        await line.answer(409, ["error": "That request is gone."])
        XCTAssertEqual(line.admitted, 0)
        await beat()
        XCTAssertNil(line.sent.last?["seen"], "read again from the start")
    }

    func testNewCodeAndLetBack() async {
        await open()
        link.newCode()
        await line.settle()
        XCTAssertEqual(line.sent.last?["newCode"] as? Bool, true)
        var next = listingJSON
        next["code"] = "111222"
        await line.answer(200, next)
        XCTAssertEqual(link.page?.code, "111222")
        link.letBack("2002")
        XCTAssertEqual(link.page?.removed.count, 0)
        await line.settle()
        XCTAssertEqual(line.sent.last?["letBack"] as? String, "2002")
    }

    func testTheRoomClosingEndsTheCallsAndTheNextRoomAsksOnlyWhenAPageOpens() async {
        await open()
        await beat()
        line.helperFacts = RoomHelperCodeFacts(account: "token", opening: nil, room: nil)
        await beat()
        XCTAssertNil(link.page)
        await line.answer(200, listingJSON)
        XCTAssertNil(link.page, "a late answer for a closed room is dropped")
        let calls = line.sent.count
        line.helperFacts = RoomHelperCodeFacts(account: "token", opening: 2, room: "room-2")
        await beat()
        XCTAssertEqual(line.sent.count, calls)
    }
}

/// What the review found (reports/n2-V16.md, 2, 4, 5 and 7): a yes can be taken back, nothing waits for ever, and
/// no press is dropped without a word.
@MainActor final class RoomHelperCodeRetryTests: XCTestCase {
    private var line: Line!
    private var link: RoomHelperCodeLink!
    private var clock: TimeInterval = 0
    private let couldNot = "Greenroom could not reach the service."

    override func setUp() async throws {
        line = Line()
        clock = 0
        link = RoomHelperCodeLink(host: line, service: line, now: { [unowned self] in clock })
    }

    override func tearDown() async throws { line.drain() }

    private func open(_ listing: [String: Any] = listingJSON) async {
        link.want()
        await line.answer(200, listing)
    }

    private func beat(after seconds: TimeInterval = 60) async {
        clock += seconds
        link.beat()
        await line.settle()
    }

    private var lastRole: String? { (line.sent.last?["answer"] as? [String: String])?["role"] }

    func testSomeoneStillJoiningConnectsTheRoomThoughNoAnswerWasHeard() async {
        await open(joinedJSON)
        XCTAssertEqual(link.page?.joining.map(\.name), ["Asha Rao"])
        XCTAssertEqual(line.admitted, 1)
    }

    func testAFailedConnectionIsTriedAgainAndThenTheCardComesBack() async throws {
        line.connectWhy = couldNot
        await open(joinedJSON)
        XCTAssertEqual(line.admitted, 1)
        await beat(after: 6)
        XCTAssertEqual(line.admitted, 2)
        XCTAssertEqual(RoomHelperCodeRules.knocks(link.page, runTaken: nil).count, 0)
        await beat(after: 11)
        XCTAssertEqual(line.admitted, 3)
        let knock = try XCTUnwrap(RoomHelperCodeRules.knocks(link.page, runTaken: nil).first)
        XCTAssertEqual(knock.helper?.failed, true)
        XCTAssertEqual(knock.detail, "Couldn\u{2019}t be let in. Try again.")
        XCTAssertEqual(link.page?.shownJoining.count, 0, "the card, not the row as well")
        XCTAssertEqual(line.said, [couldNot])
        await beat()
        await beat()
        XCTAssertEqual(line.admitted, 3, "no more until they press")
        line.connectWhy = nil
        link.answer(person: "2001", ask: "9f", role: .moderator)
        await line.settle()
        XCTAssertEqual(lastRole, "moderator")
        await line.answer(200, joinedJSON)
        XCTAssertEqual(line.admitted, 4)
        XCTAssertEqual(link.page?.shownJoining.count, 1)
    }

    func testAYesWhoseAnswerWasLostIsSentAgainAndTheCodeStays() async {
        await open()
        link.answer(person: "2001", ask: "9f", role: .moderator)
        await line.answer(0)
        XCTAssertEqual(link.page?.code, "482913")
        XCTAssertEqual(link.page?.asks.count, 0)
        await beat()
        XCTAssertEqual(lastRole, "moderator")
        await line.answer(200, joinedJSON)
        XCTAssertEqual(line.admitted, 1)
    }

    func testAYesThatNeverGetsThroughBringsTheCardBack() async {
        await open()
        link.answer(person: "2001", ask: "9f", role: .moderator)
        for _ in 0..<3 {
            await line.answer(0)
            await beat()
        }
        XCTAssertEqual(link.page?.asks.map(\.ask), ["9f"])
        XCTAssertEqual(RoomHelperCodeRules.knocks(link.page, runTaken: nil).first?.helper?.failed, true)
        XCTAssertNil(line.sent.last?["answer"])
    }

    func testNewCodeIsSentUntilItIsTakenAndUntilThenThePageSaysTheOldOneWorks() async {
        await open()
        link.newCode()
        XCTAssertEqual(link.page?.changing, true)
        for status in [0, 503, 500, 0] {
            await line.settle()
            XCTAssertEqual(line.sent.last?["newCode"] as? Bool, true)
            await line.answer(status)
            XCTAssertEqual(link.page?.code, "482913")
            XCTAssertEqual(link.page?.changing, true)
            await beat()
        }
        var next = listingJSON
        next["code"] = "111222"
        await line.answer(200, next)
        XCTAssertEqual(link.page?.code, "111222")
        XCTAssertEqual(link.page?.changing, false)
    }

    func testARefusedPressDropsOnlyItself() async {
        await open()
        link.answer(person: "2001", ask: "9f", role: .operatorRole)
        link.letBack("2002")
        await line.answer(409, ["error": "Both places are taken."], call: 1)
        XCTAssertEqual(line.said, ["Both places are taken."])
        XCTAssertEqual(line.sent.last?["letBack"] as? String, "2002")
        await line.answer(0)
        await beat()
        XCTAssertEqual(line.sent.last?["letBack"] as? String, "2002")
    }

    func testRemoveOnSomeoneJoiningCancelsTheirYes() async {
        await open(joinedJSON)
        link.cancel("2001")
        XCTAssertEqual(link.page?.joining.count, 0)
        await line.settle()
        XCTAssertEqual(line.sent.last?["cancel"] as? String, "2001")
        await line.answer(0)
        await beat()
        XCTAssertEqual(line.sent.last?["cancel"] as? String, "2001")
    }

    func testNewCodeOvertakesTheAnswersStillWaiting() async {
        await open()
        link.answer(person: "2001", ask: "9f", role: .moderator)
        await line.answer(0)
        link.newCode()
        await line.settle()
        XCTAssertEqual(line.sent.last?["newCode"] as? Bool, true)
        await line.answer(200, listingJSON)
        await beat()
        XCTAssertNil(line.sent.last?["answer"])
    }

    func testTheNetworkComingBackAsksAtOnce() async {
        await open()
        await beat()
        let calls = line.sent.count
        link.wake()
        await line.settle()
        XCTAssertEqual(line.sent.count, calls + 1, "the held call is let go")
        await line.answer(503, ["retryMs": 100_000])
        link.wake()
        await line.settle()
        XCTAssertEqual(line.sent.count, calls + 2)
    }

    func testSomeoneJoiningIsInPeopleWithRemoveAndCountsAsThere() {
        var f = RoomScreenFacts()
        f.helperCode = RoomHelperCodeRules.listing(json(joinedJSON))
        var colours = RoomPersonColours()
        let row = RoomModel.people(f, shownHold: RoomShownHold(), colours: &colours).last
        XCTAssertEqual(row?.id, "joining:2001")
        XCTAssertEqual(row?.place, "Joining\u{2026}")
        XCTAssertEqual(row?.menu, [.remove])
    }

    func testSwitchingOffControlFromTheWebTakesCodeHelpersOffTheList() throws {
        let people = try XCTUnwrap(CoHostRules.decodeListing(json(["cohosts": [
            ["id": "c1", "name": "Asha", "role": "operator", "door": true],
            ["id": "c2", "name": "Ben", "role": "moderator"]]]))).people
        XCTAssertEqual(CoHostRules.withoutDoor(people).map(\.id), ["c2"])
    }
}

final class RoomHelperCodeRulesTests: XCTestCase {
    private var code: RoomHelperCode { RoomHelperCodeRules.listing(json(listingJSON))! }

    func testTheOperatorPageMarksWhichRoleWithTheSameCode() {
        XCTAssertEqual(code.address, "greenroom.example")
        XCTAssertEqual(code.link(for: .moderator), "https://greenroom.example/rooms/control/#helper=482913")
        XCTAssertEqual(code.link(for: .operatorRole), "https://greenroom.example/rooms/control/#helper=482913&as=operator")
    }

    func testTheAskedForRoleComesFirstAndNoOperatorWhenBothPlacesAreTaken() {
        XCTAssertEqual(RoomKnockHelper(want: .operatorRole).roles, [.moderator, .operatorRole])
        XCTAssertEqual(RoomKnockHelper(want: .moderator).roles, [.moderator, .operatorRole])
        XCTAssertEqual(RoomKnockHelper(want: nil).roles, [.moderator, .operatorRole])
        XCTAssertEqual(RoomKnockHelper(want: .operatorRole, operatorFree: false).roles, [.moderator])
    }

    func testAnAskIsAtTheDoorWithTheOthersButNotLetInWithThem() {
        var f = RoomScreenFacts()
        f.helperCode = code
        f.laptopAsked = true
        f.laptopKnocks = [Knock(id: "a", label: "Ravi")]
        let knocks = RoomModel.knocks(f)
        XCTAssertEqual(knocks.map(\.id), ["laptop:a", "door:2001:9f"])
        XCTAssertEqual(knocks[1].name, "Asha Rao")
        XCTAssertEqual(knocks[1].detail, "asha@example.com")
        XCTAssertEqual(knocks[1].helper?.roles, [.moderator, .operatorRole])
        XCTAssertEqual(RoomLetAll.guests(knocks).map(\.id), ["laptop:a"])
        f.runTaken = RoomHelperRules.seatsTaken
        XCTAssertEqual(RoomModel.knocks(f)[1].helper?.roles, [.moderator])
    }

    func testVoiceOverAndTheKeyboardDoNotLetAHelperIn() {
        var old = RoomModel(room: SavedRoom(name: "Hall"))
        var new = old
        new.knocks = RoomHelperCodeRules.knocks(code, runTaken: nil)
        XCTAssertEqual(RoomNewsRules.news(from: old, to: new), ["Asha Rao wants to help"])
        old = new
        XCTAssertNil(RoomKeyRules.press(.letIn, in: old, actions: RoomActions()))
    }

    // MARK: door people get live control only

    /// The Mac reads no email from the room's list of who is in, so nothing kept from it can hold one.
    func testTheRoomsListOfWhoIsInKeepsNoEmail() throws {
        let listing = try XCTUnwrap(CoHostRules.decodeListing(json(["cohosts": [
            ["id": "c1", "name": "Asha Rao", "role": "operator", "email": "asha@example.com", "door": true]]])))
        let kept = String(describing: listing)
        XCTAssertTrue(kept.contains("Asha Rao"))
        XCTAssertFalse(kept.contains("@"))
        // What the session saved at close is made from that list: names and roles.
        let body = try XCTUnwrap(AccountRules.saveBody(
            code: "1", title: "Hall", started: Date(), ended: Date(), youtubeID: nil,
            crew: listing.people.map { AccountRules.CrewName(name: $0.name, role: $0.role) }))
        XCTAssertFalse(String(decoding: body, as: UTF8.self).contains("@"))
    }

    /// The door's files name nothing that invites, shares, uploads, looks a person up or writes a file.
    func testTheDoorsOwnFilesReachNothingThatInvitesSharesOrKeeps() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let never = ["CrewInviteClient", "ShareController", "ShareEngine", "LibraryClient", "WorkDrive", "DirectoryClient",
                     "ProfilePhotoStore", "CrewStore", "UserDefaults", "FileManager", "write(to", "print(", "log("]
        for path in ["App/UI/Rooms/Store/RoomHelperCodeRules.swift", "App/UI/Rooms/Live/RoomHelperCodeLink.swift",
                     "App/CoordinatorController+RoomHelperCode.swift"] {
            let source = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
            for word in never { XCTAssertFalse(source.contains(word), "\(path) names \(word)") }
        }
    }
}

/// The host is on the page with the code, waiting for them.
@MainActor final class RoomHelperCodeBeatTests: XCTestCase {
    func testAnAskBringsTheDoorForwardFromThePageThatShowsTheCode() async throws {
        let world = try RoomWorld()
        defer { world.remove() }
        let id = try XCTUnwrap(world.visit.library.rooms.first { $0.name == "Hall" }).id
        XCTAssertTrue(world.visit.open(id))
        XCTAssertTrue(world.visit.start(try XCTUnwrap(world.visit.library.room(id))))
        world.engine.roomFacts.isLive = true
        world.engine.roomFacts.isSettled = true
        let line = Line()
        defer { line.drain() }
        let link = RoomHelperCodeLink(host: line, service: line)
        world.engine.roomHelperCode = link
        world.visit.state.add = .moderator
        link.want()
        world.beat.run()
        XCTAssertEqual(world.visit.state.add, .moderator, "nobody has asked")
        await line.answer(200, listingJSON)
        world.beat.run()
        XCTAssertNil(world.visit.state.add)
        XCTAssertEqual(world.visit.state.tab, .people)
    }
}

final class RoomHelperGuestTests: XCTestCase {
    private func code(_ rows: String) -> RoomHelperCode {
        let json = #"{"ok":true,"code":"123456","link":"https://x.example/h?c=123456","operatorFree":true,"asks":[\#(rows)]}"#
        return RoomHelperCodeRules.listing(Data(json.utf8))!
    }

    func testSomeoneNotSignedInIsOfferedBothRolesLikeAnybody() {
        let code = code(#"{"person":"g_1","ask":"a","name":"Maya","email":"","want":"operator","guest":true}"#)
        let knock = RoomHelperCodeRules.knocks(code, runTaken: nil)[0]
        XCTAssertEqual(knock.detail, "Not signed in")
        XCTAssertEqual(knock.helper?.roles, [.moderator, .operatorRole])
        XCTAssertEqual(RoomHelperCodeRules.knocks(code, runTaken: RoomHelperRules.seatsTaken)[0].helper?.roles, [.moderator])
        let prompt = RoomAskFirst.helper(knock.name, roles: [.moderator, .operatorRole], titles: ["Moderator", "Operator"])
        XCTAssertEqual(prompt.presses.map(\.words), ["Moderator", "Operator", "Not now"])
    }

    func testSomeoneSignedInKeepsBothRolesAndTheirEmail() {
        let code = code(#"{"person":"u1","ask":"a","name":"Ravi","email":"ravi@example.com"}"#)
        let knock = RoomHelperCodeRules.knocks(code, runTaken: nil)[0]
        XCTAssertEqual(knock.detail, "ravi@example.com")
        XCTAssertEqual(knock.helper?.roles, [.moderator, .operatorRole])
    }

    func testBothPagesSayTheSameAndNeitherAsksAnyoneToSignIn() {
        let line = RoomHelperCodeRules.line(address: "x.example")
        XCTAssertEqual(line, "They type the code at x.example or scan it. No account needed.")
        XCTAssertEqual(RoomRole.moderator.happens, RoomRole.operatorRole.happens)
        for words in [line, RoomRole.operatorRole.happens] { XCTAssertFalse(words.lowercased().contains("sign")) }
    }
}

final class RoomHelperGuestRowTests: XCTestCase {
    func testSomeoneWithoutAnAccountIsListedAndChangedLikeAnybody() {
        var f = RoomScreenFacts()
        f.crewAsked = true
        func person(_ id: String, _ role: String) -> CoHostRules.Person {
            CoHostRules.Person(id: id, name: id, kind: "phone", label: id, connected: true, role: role, isDoor: true)
        }
        f.crew = [person("g_1", CoHostRules.roleModerator), person("g_2", CoHostRules.roleOperator)]
        var colours = RoomPersonColours()
        let crew = RoomModel.people(f, shownHold: RoomShownHold(), colours: &colours).filter(\.isCrew)
        XCTAssertEqual(crew.map(\.place), ["Moderator", "Operator"])
        XCTAssertEqual(crew.map { $0.menu ?? [] }, [[.message, .makeOperator, .remove], [.message, .makeModerator, .remove]])
    }
}
