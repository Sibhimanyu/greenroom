import XCTest

// plans/rooms/briefs/step11-room-link.md. A stubbed service: no meeting is made, started or deleted anywhere.

private struct ZoomSays: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

@MainActor
private final class StubService: RoomMeetingService {
    var made: [NewMeetingRequest] = []
    var patches: [[String: Any]] = []
    var deleted: [Int64] = []
    var live: [Int64] = []
    var details: [String: Any] = ["settings": ["waiting_room": true, "join_before_host": false]]
    var detailsError: Error?
    var deleteError: Error?
    var personal = ZoomPersonalRoom.Lookup.failed("")

    func personalRoom() async -> ZoomPersonalRoom.Lookup { personal }
    /// Everything that changes something on the account.
    var writes: Int { made.count + patches.count + deleted.count }

    func createScheduledMeeting(_ spec: NewMeetingRequest) async throws -> ZoomServerToServerClient.CreatedScheduledMeeting {
        made.append(spec)
        let id = Int64(100 + made.count)
        return .init(id: id, topic: spec.trimmedName, joinURL: "https://example.invalid/j/\(id)", password: "p")
    }
    func meetingDetails(id: Int64) async throws -> [String: Any] {
        if let detailsError { throw detailsError }
        return details
    }
    func patchMeeting(id: Int64, body: [String: Any]) async throws { patches.append(body) }
    func deleteScheduledMeeting(id: Int64) async throws {
        if let deleteError { throw deleteError }
        deleted.append(id)
    }
    func liveMeetings() async -> [Int64] { live }
}

@MainActor
final class RoomGuestLinkTests: XCTestCase {
    private let stored = RoomGuestLink(meetingID: 7, passcode: "p", joinURL: "https://example.invalid/j/7",
                                       account: "me", name: "Hall")
    private func meetings(_ service: StubService) -> RoomMeetings { RoomMeetings(service: service, account: "me") }

    func testTheFirstLinkHasNoFixedTimeAndAWaitingRoom() async throws {
        let service = StubService()
        let (link, replaced) = try await meetings(service).link(name: "Hall", stored: nil)
        XCTAssertFalse(replaced)
        XCTAssertEqual(link.meetingID, 101)
        let body = service.made[0].body()
        XCTAssertEqual(body["type"] as? Int, 3)
        XCTAssertEqual(body["topic"] as? String, "Hall")
        let settings = body["settings"] as? [String: Any]
        XCTAssertEqual(settings?["waiting_room"] as? Bool, true)
        XCTAssertEqual(settings?["join_before_host"] as? Bool, false)
    }

    func testAStoredLinkIsUsedAgain() async throws {
        let service = StubService()
        let (link, replaced) = try await meetings(service).link(name: "Hall", stored: stored)
        XCTAssertEqual(link, stored)
        XCTAssertFalse(replaced)
        XCTAssertTrue(service.made.isEmpty)
        XCTAssertTrue(service.patches.isEmpty)
    }

    func testAWaitingRoomTurnedOffElsewhereIsTurnedOnAgain() async throws {
        let service = StubService()
        service.details = ["settings": ["waiting_room": false]]
        _ = try await meetings(service).link(name: "Big hall", stored: stored)
        XCTAssertEqual((service.patches.first?["settings"] as? [String: Bool])?["waiting_room"], true)
        XCTAssertEqual(service.patches.first?["topic"] as? String, "Big hall")
    }

    func testAGoneMeetingAndAnotherAccountMakeANewLinkAndSaySo() async throws {
        let service = StubService()
        service.detailsError = ZoomSays("Meeting does not exist: 7.")
        var result = try await meetings(service).link(name: "Hall", stored: stored)
        XCTAssertTrue(result.replaced)
        XCTAssertNotEqual(result.link.meetingID, 7)
        service.detailsError = nil
        var theirs = stored
        theirs.account = "someone else"
        result = try await meetings(service).link(name: "Hall", stored: theirs)
        XCTAssertTrue(result.replaced)
        XCTAssertEqual(result.link.account, "me")
    }

    func testANetworkFailureKeepsTheLinkAndAnUnreadableOneIsStillUsed() async throws {
        let service = StubService()
        service.detailsError = URLError(.notConnectedToInternet)
        do {
            _ = try await meetings(service).link(name: "Hall", stored: stored)
            XCTFail("a network failure is not a gone meeting")
        } catch {}
        service.detailsError = ZoomSays("Your Zoom sign-in has expired.")
        let result = try await meetings(service).link(name: "Hall", stored: stored)
        XCTAssertEqual(result.link, stored)
        XCTAssertTrue(service.made.isEmpty)
    }

    func testAnotherRunningMeetingIsNoticedAndLeftAlone() async {
        let service = StubService()
        service.live = [7]
        let own = await meetings(service).anotherIsRunning(than: 7)
        XCTAssertFalse(own)
        service.live = [7, 9]
        let other = await meetings(service).anotherIsRunning(than: 7)
        XCTAssertTrue(other)
        XCTAssertTrue(service.deleted.isEmpty)
    }

    func testDeletingWithoutPermissionKeepsTheMeetingAndNeverAnotherAccounts() async {
        let service = StubService()
        service.deleteError = ZoomSays("Invalid access token, does not contain scopes")
        var gone = await meetings(service).delete(stored)
        XCTAssertFalse(gone)
        service.deleteError = nil
        var theirs = stored
        theirs.account = "someone else"
        gone = await meetings(service).delete(theirs)
        XCTAssertFalse(gone)
        XCTAssertTrue(service.deleted.isEmpty)
    }

    func testAWaitingRoomTheAccountForcesOffIsNoticedAndNeverStopsTheRoom() async {
        let service = StubService()
        service.details = ["settings": ["waiting_room": false], "password": "", "join_url": "https://example.invalid/j/7?p"]
        var link = stored
        let open = await meetings(service).isLeftOpen(&link)
        XCTAssertTrue(open)
        XCTAssertNotNil(service.patches.last?["password"], "no passcode: one is set")
        XCTAssertEqual(link.joinURL, "https://example.invalid/j/7?p")
        XCTAssertEqual(link.passcode.count, 6)
        service.detailsError = URLError(.notConnectedToInternet)
        let unknown = await meetings(service).isLeftOpen(&link)
        XCTAssertFalse(unknown, "not known is not said")
    }

    func testAWaitingRoomThatIsOnSaysNothing() async {
        let service = StubService()
        var link = stored
        let open = await meetings(service).isLeftOpen(&link)
        XCTAssertFalse(open)
        XCTAssertTrue(service.patches.isEmpty)
    }

    func testDeletingARoomSaysOnlyWhatIsTrue() {
        XCTAssertEqual(RoomLibrary.deleteWords(linkStops: true, recordings: 3),
                       "Its room link stops working. Its 3 recordings stay in Recordings.")
        XCTAssertEqual(RoomLibrary.deleteWords(linkStops: false, recordings: 1), "Its recording stays in Recordings.")
        XCTAssertEqual(RoomLibrary.deleteWords(linkStops: false, recordings: 0), "The room\u{2019}s name and setup go.")
    }

    func testARoomKeepsItsLinkAndADuplicateStartsWithout() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("room-links-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var library = RoomLibrary(folder: folder, firstName: "Hall")
        let id = library.add(name: "Talks").id
        var changes: [String?] = []
        library.linkedRoomChanged = { _, name in changes.append(name) }
        library.update(id) { $0.guestLink = self.stored }
        XCTAssertEqual(RoomLibrary(folder: folder).room(id)?.guestLink?.meetingID, 7)
        XCTAssertNil(library.duplicate(id)?.guestLink)
        library.update(id) { $0.name = "Big hall" }
        library.delete(id)
        XCTAssertEqual(changes, ["Big hall", nil])
    }
}

// plans/rooms/briefs/day-26-personal-link.md. A fake account: nothing is asked of any service.

@MainActor private final class PersonalMac: FakeRoom, RoomSetupEngine, RoomListEngine {
    func chooseRoomSpeaker(_ uid: String) {}
    func useSettingsSpeaker() {}
    var extraMicUIDs: [String] = []
    var ownBackgroundPicture: String?
    var roomPersonalLink: RoomGuestLink?
    var roomLinkInUse: Bool { roomFacts.isCall }
    func chooseRoomCamera(_ uid: String) {}
    func useSettingsCamera() {}
    func chooseRoomMic(_ uid: String) {}
    func useSettingsMic() {}
    func chooseRoomExtraMics(_ uids: [String]) {}
    func chooseRoomBackground(_ background: RoomBackground) {}
    func roomLinkIsOurs(_ link: RoomGuestLink) -> Bool { true }
    func nameRoomSession(_ name: String) {}
}

@MainActor
final class RoomPersonalLinkTests: XCTestCase {
    private let own = RoomGuestLink(meetingID: 7, passcode: "p", joinURL: "https://example.invalid/j/7",
                                    account: "me", name: "Hall")
    private let mine = RoomGuestLink(meetingID: 5_550_001_111, passcode: "", joinURL: "https://example.invalid/j/5550001111",
                                     account: "me", name: "", personal: true)
    private let room5550 = ZoomPersonalRoom(number: 5_550_001_111, joinURL: "https://example.invalid/j/5550001111",
                                            hostName: "Me")
    private let who = ZoomPersonalRoom.Account(name: "Me", email: "me@example.invalid")

    private func meetings(_ service: StubService, protected: Set<Int64> = []) -> RoomMeetings {
        RoomMeetings(service: service, account: "me", protected: protected)
    }

    func testNothingWritesToThePersonalMeeting() async throws {
        let service = StubService()
        // Every way it could be written to, were it the room's own: waiting room off, a new name, gone.
        service.details = ["settings": ["waiting_room": false, "join_before_host": true], "password": ""]
        let unmarked = RoomGuestLink(meetingID: mine.meetingID, passcode: "", joinURL: mine.joinURL,
                                     account: "me", name: "Old")
        let cases: [(RoomGuestLink, Set<Int64>)] = [(mine, []), (unmarked, [mine.meetingID])]
        for (link, protected) in cases {
            let rules = meetings(service, protected: protected)
            _ = await rules.delete(link)
            _ = await rules.rename(link, to: "New name")
            var checked = link
            let open = await rules.isLeftOpen(&checked)
            XCTAssertFalse(open)
            XCTAssertEqual(checked, link)
            let found = try await rules.link(name: "New name", stored: link)
            XCTAssertEqual(found.link, link)
            XCTAssertFalse(found.replaced)
        }
        // Gone, or another account's: still never "make another" in its place.
        service.detailsError = ZoomSays("Meeting does not exist: 5550001111.")
        var theirs = mine
        theirs.account = "someone else"
        for link in [mine, theirs] {
            _ = try await meetings(service).link(name: "Hall", stored: link)
        }
        _ = try await meetings(service).personalState(mine)
        _ = await meetings(service).personalNow(mine)
        _ = await meetings(service).personalFound(room5550)
        XCTAssertEqual(service.writes, 0)
    }

    func testTheAccountSaysWhetherItIsStillTheLink() async {
        let service = StubService()
        let rules = meetings(service)
        var stored = mine
        stored.toldOpen = true
        service.personal = .room(ZoomPersonalRoom(number: mine.meetingID, joinURL: mine.joinURL + "?pwd=abc", hostName: "Me"), who)
        var now = await rules.personalNow(stored)
        XCTAssertEqual(now?.joinURL, mine.joinURL + "?pwd=abc", "a passcode changed elsewhere changes the link")
        XCTAssertEqual(now?.toldOpen, true)
        XCTAssertEqual(now?.personal, true)
        service.personal = .failed("offline")
        now = await rules.personalNow(stored)
        XCTAssertEqual(now, stored, "no answer is not an answer")
        // Zoom sends pmi 0 or none at times: that is no answer, not "your link is gone".
        service.personal = .noRoom(who)
        now = await rules.personalNow(stored)
        XCTAssertEqual(now, stored)
        service.personal = .room(ZoomPersonalRoom(number: 9, joinURL: "https://example.invalid/j/9", hostName: "Me"), who)
        now = await rules.personalNow(stored)
        XCTAssertNil(now, "another number is not the link people hold")
        stored.account = "someone else"
        service.personal = .room(room5550, who)
        now = await rules.personalNow(stored)
        XCTAssertNil(now)
        XCTAssertEqual(service.writes, 0)
    }

    func testRunningElsewhereAndAnOpenDoorAreSeenAndLeftAsTheyAre() async throws {
        let service = StubService()
        service.details = ["status": "waiting", "settings": ["waiting_room": true]]
        var state = try await meetings(service).personalState(mine)
        XCTAssertEqual(state.running, false)
        XCTAssertEqual(state.letsStraightIn, false)
        service.details = ["status": "started", "settings": ["waiting_room": false]]
        state = try await meetings(service).personalState(mine)
        XCTAssertEqual(state.running, true)
        XCTAssertEqual(state.letsStraightIn, true)
        service.live = [mine.meetingID]
        service.detailsError = ZoomSays("Invalid access token, does not contain scopes")
        state = try await meetings(service).personalState(mine)
        XCTAssertEqual(state.running, true)
        service.detailsError = URLError(.notConnectedToInternet)
        do {
            _ = try await meetings(service).personalState(mine)
            XCTFail("without a network it is not known")
        } catch {}
        XCTAssertEqual(service.writes, 0)
    }

    func testAStatusThatCannotBeReadIsNotFree() async throws {
        let service = StubService()
        // No status, one that means nothing here, and a read that fails: none says it is free.
        for details: [String: Any] in [[:], ["status": ""], ["status": 1], ["status": "something new"]] {
            service.details = details
            let state = try await meetings(service).personalState(mine)
            XCTAssertNil(state.running, "\(details)")
        }
        service.detailsError = ZoomSays("Too many requests")
        let state = try await meetings(service).personalState(mine)
        XCTAssertNil(state.running)
        XCTAssertNil(state.letsStraightIn)
        var opening = RoomPersonalOpening()
        XCTAssertEqual(opening.verdict(mine.meetingID, running: nil), .unknown)
        XCTAssertNotEqual(RoomAskFirst.personalBlocked(.unknown).text, RoomAskFirst.personalBlocked(.inUse).text)
    }

    // MARK: Whose meeting it is

    func testTheMeetingThisOpeningStartedIsRejoinedAfterADrop() {
        var opening = RoomPersonalOpening()
        XCTAssertEqual(opening.verdict(5, running: false), .join)
        opening.joined(5)
        // Dropped: it goes on running, and it is ours.
        XCTAssertEqual(opening.verdict(5, running: true), .join)
        XCTAssertEqual(opening.verdict(5, running: nil), .join)
        XCTAssertEqual(opening.verdict(6, running: true), .inUse, "only that number")
        XCTAssertTrue(opening.mayEnd(5))
        opening.ended()
        XCTAssertEqual(opening.verdict(5, running: true), .inUse, "ended on purpose, or the room closed")
    }

    func testAPersonalMeetingThisMacDidNotStartIsNeverEnded() {
        var opening = RoomPersonalOpening()
        XCTAssertFalse(opening.mayEnd(5))
        XCTAssertEqual(opening.verdict(5, running: true), .inUse)
        opening.joined(5)
        XCTAssertFalse(opening.mayEnd(5), "it was never seen free")
        XCTAssertEqual(opening.verdict(5, running: false), .join)
        XCTAssertFalse(opening.mayEnd(5), "asked for, not yet got into")
        XCTAssertFalse(RoomSessionRules.endsCallOnLeaving(roomIsOpen: true, inTheCall: true, notOurs: true))
        XCTAssertFalse(RoomSessionRules.endsCallOnLeaving(roomIsOpen: false, inTheCall: false, notOurs: true))
        XCTAssertTrue(RoomSessionRules.endsCallOnLeaving(roomIsOpen: true, inTheCall: true))
    }

    /// The coordinator is not built into the tests, so its two ways of ending are read.
    func testBothWaysOfEndingAskWhoseTheMeetingIs() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        for (file, start) in [("App/CoordinatorController+MeetingStart.swift", "func leaveAndEndMeeting() {"),
                              ("App/CoordinatorController.swift", "func prepareForTermination() {")] {
            let text = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
            let from = try XCTUnwrap(text.range(of: start), file)
            let body = text[from.upperBound...].prefix(1500)
            let asks = try XCTUnwrap(body.range(of: "roomMayOnlyLeaveTheMeeting"), file)
            let ends = try XCTUnwrap(body.range(of: "zoomChatClient.leave()"), file)
            XCTAssertLessThan(asks.lowerBound, ends.lowerBound, file)
        }
    }

    // MARK: The waiting room

    func testTheWaitingRoomIsReadWithTheLinkBothWays() async {
        let service = StubService()
        service.details = ["settings": ["waiting_room": false]]
        var found = await meetings(service).personalFound(room5550)
        XCTAssertEqual(found.toldOpen, true, "known before the link is copied or sent")
        service.details = ["settings": ["waiting_room": true]]
        found = await meetings(service).personalFound(room5550)
        XCTAssertEqual(found.toldOpen, false)
        var stored = mine
        stored.toldOpen = true
        XCTAssertEqual(RoomMeetings.kept(stored, now: found).toldOpen, false, "turned on again")
        service.detailsError = ZoomSays("Too many requests")
        found = await meetings(service).personalFound(room5550)
        XCTAssertNil(found.toldOpen)
        XCTAssertEqual(RoomMeetings.kept(stored, now: found).toldOpen, true, "no answer changes nothing")
        stored.toldOpen = nil
        service.detailsError = nil
        service.details = ["settings": ["waiting_room": false]]
        found = await meetings(service).personalFound(room5550)
        XCTAssertNil(RoomMeetings.kept(stored, now: found).toldOpen, "still to be said when the call starts")
        XCTAssertEqual(service.writes, 0)
    }

    // MARK: The room keeps both

    private func library() -> (RoomLibrary, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("personal-\(UUID().uuidString)")
        var made = RoomLibrary(folder: folder, firstName: "Mine")
        made.add(name: "Hall")
        return (made, folder)
    }

    func testARoomKeepsItsOwnLinkBesideItAndOnlyThatOneIsRenamedOrDeleted() {
        var (library, folder) = library()
        defer { try? FileManager.default.removeItem(at: folder) }
        let id = library.rooms[1].id
        var changed: [Int64] = []
        library.linkedRoomChanged = { link, _ in changed.append(link.meetingID) }
        library.update(id) { $0.personalLink = self.mine }
        XCTAssertEqual(library.room(id)?.linkGiven, mine)
        library.update(id) { $0.name = "Big hall" }
        XCTAssertEqual(changed, [], "a room with no link of its own has nothing to rename")
        library.update(id) { $0.guestLink = self.own }
        XCTAssertEqual(RoomLibrary(folder: folder).room(id)?.personalLink, mine)
        XCTAssertEqual(RoomLibrary(folder: folder).room(id)?.guestLink?.meetingID, 7)
        XCTAssertNil(library.duplicate(id)?.personalLink, "off for every new room")
        library.update(id) { $0.name = "Hall" }
        library.delete(id)
        XCTAssertEqual(changed, [7, 7])
    }

    // MARK: The switch

    private struct Desk {
        let mac: PersonalMac
        let visit: RoomVisit
        let presses: RoomSetupPresses
        var actions = RoomActions()
        let id: UUID
        let folder: URL
    }

    private final class Asked { var questions: [RoomDeleteQuestion] = []; var yes: () -> Void = {} }

    private func desk(open: Bool, ownLink: Bool = true) -> (Desk, Asked) {
        let (made, folder) = library()
        let mac = PersonalMac()
        let visit = RoomVisit(engine: mac, library: made)
        let id = visit.library.rooms[1].id
        if ownLink { visit.library.update(id) { $0.guestLink = self.own } }
        let list = RoomListPresses(engine: mac, visit: visit)
        let presses = RoomSetupPresses(engine: mac, visit: visit, list: list)
        let asked = Asked()
        presses.ask = { asked.questions.append($0); asked.yes = $1 }
        mac.roomPersonalLink = mine
        if open {
            _ = visit.open(id)
            presses.page = { .roomSettings }
        } else {
            presses.listSettingsID = id
        }
        var desk = Desk(mac: mac, visit: visit, presses: presses, id: id, folder: folder)
        presses.wire(&desk.actions)
        return (desk, asked)
    }

    func testSwitchingAsksFirstAndSwitchingBackBringsTheOwnLink() {
        let (desk, asked) = desk(open: false)
        defer { try? FileManager.default.removeItem(at: desk.folder) }
        desk.actions.setup.personalLink()
        XCTAssertEqual(asked.questions.count, 1)
        XCTAssertNil(desk.visit.library.room(desk.id)?.personalLink, "nothing changes without a yes")
        asked.yes()
        XCTAssertEqual(desk.visit.library.room(desk.id)?.linkGiven, mine)
        desk.actions.setup.personalLink()
        XCTAssertEqual(asked.questions.count, 2)
        XCTAssertEqual(desk.visit.library.room(desk.id)?.linkGiven, mine)
        asked.yes()
        XCTAssertEqual(desk.visit.library.room(desk.id)?.linkGiven, own, "the old one, not a new one")
        XCTAssertFalse(desk.mac.asked.contains("make link"))
    }

    func testARoomWithNoLinkYetHasNobodyToLoseAndNoAccountMeansNoSwitch() {
        let (desk, asked) = desk(open: false, ownLink: false)
        defer { try? FileManager.default.removeItem(at: desk.folder) }
        desk.mac.roomPersonalLink = nil
        desk.actions.setup.personalLink()
        XCTAssertNil(desk.visit.library.room(desk.id)?.personalLink)
        desk.mac.roomPersonalLink = mine
        desk.actions.setup.personalLink()
        XCTAssertTrue(asked.questions.isEmpty)
        XCTAssertEqual(desk.visit.library.room(desk.id)?.personalLink, mine)
    }

    func testWhileACallIsUpTheRoomKeepsTheLinkPeopleCameBy() {
        let (desk, asked) = desk(open: true)
        defer { try? FileManager.default.removeItem(at: desk.folder) }
        desk.mac.roomFacts.isCall = true
        desk.actions.setup.personalLink()
        XCTAssertTrue(asked.questions.last?.text.hasPrefix("From the next time") == true)
        asked.yes()
        var room = desk.visit.library.room(desk.id)!
        XCTAssertEqual(room.personalLink, mine, "kept at once")
        XCTAssertEqual(desk.visit.state.linkInForce(room), own, "nobody is moved")
        XCTAssertEqual(RoomSetupRules.personalRow(room, found: mine, held: desk.visit.state.linkHeld.map(\.personal))?.line,
                       RoomSetupRules.personalWaits)
        // Back again while the call is still up: nothing is waiting.
        desk.actions.setup.personalLink()
        asked.yes()
        room = desk.visit.library.room(desk.id)!
        XCTAssertNil(desk.visit.state.linkHeld)
        XCTAssertEqual(desk.visit.state.linkInForce(room), own)
    }

    func testWithoutACallTheSwitchActsAtOnce() {
        let (desk, asked) = desk(open: true)
        defer { try? FileManager.default.removeItem(at: desk.folder) }
        desk.actions.setup.personalLink()
        asked.yes()
        XCTAssertNil(desk.visit.state.linkHeld)
        XCTAssertEqual(desk.visit.state.linkInForce(desk.visit.library.room(desk.id)!), mine)
    }

    func testGetANewLinkPassesARoomOnThePersonalOneBy() {
        let (desk, _) = desk(open: false)
        defer { try? FileManager.default.removeItem(at: desk.folder) }
        desk.visit.library.update(desk.id) { $0.personalLink = self.mine }
        let links = RoomLinkPresses(engine: desk.mac, visit: desk.visit)
        links.later = { $0() }
        links.confirmNew = { XCTFail("not asked"); return true }
        links.askForNew(desk.id)
        XCTAssertNil(links.task)
        XCTAssertFalse(desk.mac.asked.contains("new link"))
    }

    func testDeletingTheRoomDoesNotSayThePersonalLinkStops() {
        let (desk, _) = desk(open: false)
        defer { try? FileManager.default.removeItem(at: desk.folder) }
        desk.visit.library.update(desk.id) { $0.personalLink = self.mine }
        let list = RoomListPresses(engine: desk.mac, visit: desk.visit)
        var said = ""
        list.ask = { question, _ in said = question.text }
        list.askToDelete(desk.id)
        XCTAssertFalse(said.isEmpty)
        XCTAssertFalse(said.contains("link stops working"))
    }

    // MARK: What is said

    func testTheSettingsRow() {
        var room = SavedRoom(name: "Hall")
        XCTAssertNil(RoomSetupRules.personalRow(room, found: nil, held: nil), "nothing without an account that has one")
        room.guestLink = own
        var row = RoomSetupRules.personalRow(room, found: mine, held: nil)
        XCTAssertEqual(row?.isOn, false)
        XCTAssertEqual(row?.link, own.joinURL)
        XCTAssertNil(row?.line)
        room.personalLink = mine
        row = RoomSetupRules.personalRow(room, found: mine, held: nil)
        XCTAssertEqual(row?.link, mine.joinURL)
        XCTAssertEqual(row?.line, RoomSetupRules.personalOnLine)
        var open = mine
        open.toldOpen = true
        XCTAssertEqual(RoomSetupRules.personalRow(room, found: open, held: nil)?.line, RoomSetupRules.personalOpenLine)
        row = RoomSetupRules.personalRow(room, found: mine, held: .some(nil), fellBack: true)
        XCTAssertEqual(row?.link, own.joinURL)
        XCTAssertEqual(row?.line, RoomSetupRules.personalFellBack)
    }

    func testAnInvitationSentWithTheEarlierLinkSaysSoAndOffersToSendAgain() {
        var state = RoomGuestMailState()
        _ = state.send("a@example.invalid", to: ["a@example.invalid"])
        state.invites[0].link = own.joinURL
        state.finished("a@example.invalid", .sent, now: Date(timeIntervalSince1970: 0))
        var row = RoomGuestMailRules.rows(state, link: own.joinURL)[0]
        XCTAssertNil(row.note)
        XCTAssertFalse(row.offersSendAgain)
        row = RoomGuestMailRules.rows(state, link: mine.joinURL)[0]
        XCTAssertEqual(row.note, RoomGuestMailRules.earlierLink)
        XCTAssertTrue(row.offersSendAgain)
        XCTAssertTrue(RoomGuestLink.isSame("https://zoom.us/j/5550001111?pwd=a", "https://us02web.zoom.us/j/5550001111"))
    }
}
