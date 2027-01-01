import XCTest

/// Somebody in the call made a Moderator or an Operator (day-27-make-a-helper).
final class RoomPickRulesTests: XCTestCase {
    private func guest(_ id: UInt32, _ name: String = "Suresh") -> RoomPerson {
        RoomPerson(id: "zoom:\(id)", name: name, tint: .oat, place: "Participant", isRemote: true,
                   menu: [.mute, .message, .remove])
    }

    private func seat(_ id: String, connected: Bool = true, operates: Bool = false) -> RoomPickSeat {
        RoomPickSeat(id: id, connected: connected, isOperator: operates)
    }

    private func crewRow(_ id: String) -> RoomPerson {
        RoomPerson(id: "crew:\(id)", name: "Suresh", tint: .oat, pass: .crew, place: "Moderator",
                   menu: [.message, .makeOperator, .remove])
    }

    private func applied(_ people: [RoomPerson], picks: [RoomPick] = [], crew: [RoomPickSeat] = [],
                         refs: [String: String] = ["zoom:1": "a", "zoom:2": "b"], offers: Set<String> = ["zoom:1", "zoom:2"],
                         runTaken: String? = nil) -> [RoomPerson] {
        var people = people
        RoomPickRules.apply(&people, picks: picks, seats: crew, refs: refs, offers: offers, runTaken: runTaken)
        return people
    }

    private func pick(_ ref: String = "a", _ role: RoomRole = .moderator, as other: RoomRole? = nil, isIn: Bool = false, crew: String? = nil) -> RoomPick {
        RoomPick(ref: ref, name: "Suresh", role: other ?? role, isIn: isIn, crewID: crew)
    }

    func testAPersonIsKnownByTheMeetingNotByTheUserID() {
        let ref = RoomPickRules.ref(persistentID: "ABC-123", userID: 16778240)
        XCTAssertEqual(ref, RoomPickRules.ref(persistentID: "ABC-123", userID: 33555456), "a rejoin is the same person")
        XCTAssertNotEqual(ref, RoomPickRules.ref(persistentID: "ABC-124", userID: 16778240))
        XCTAssertEqual(RoomPickRules.ref(persistentID: nil, userID: 7), "u7")
        XCTAssertEqual(RoomPickRules.ref(persistentID: "", userID: 7), "u7")
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789:._-")
        for made in [ref, RoomPickRules.ref(direct: "direct:key/with+odd=letters")] {
            XCTAssertTrue(made.count <= 64 && made.unicodeScalars.allSatisfy(allowed.contains))
        }
    }

    func testBothRolesAreOfferedOnlyWhereAMessageCanGo() {
        let people = applied([guest(1), guest(2)], offers: ["zoom:1"], runTaken: "Both operator places are taken.")
        XCTAssertEqual(people[0].menu, [.mute, .message, .makeModerator, .makeOperator, .remove])
        XCTAssertEqual(people[0].unavailable(.makeOperator), "Both operator places are taken.")
        XCTAssertEqual(people[0].cardEntries, people[0].menu)
        XCTAssertFalse(people[0].canRun)
        XCTAssertNil(people[0].helperRole)
        XCTAssertEqual(people[1].menu, [.mute, .message, .remove])
    }

    func testYourOwnPhoneIsNeverOfferedARole() {
        let phone = RoomPerson(id: "direct:k", name: "iPhone", tint: .oat, place: "Second camera", isYourDevice: true,
                               menu: [.turnMicOn, .stopCamera, .message])
        let people = applied([phone], refs: ["direct:k": "a"], offers: ["direct:k"])
        XCTAssertEqual(people[0].menu, [.turnMicOn, .stopCamera, .message])
        XCTAssertNil(people[0].presence)
    }

    func testTwoWithOneNameAreNeverMerged() {
        let people = applied([guest(1), guest(2), crewRow("c1")], picks: [pick(isIn: true, crew: "c1")], crew: [seat("c1")])
        XCTAssertEqual(people.map(\.id), ["zoom:1", "zoom:2"])
        XCTAssertEqual(people[0].helperRole, .moderator)
        XCTAssertNil(people[1].helperRole)
        XCTAssertEqual(people[1].place, "Participant")
        XCTAssertEqual(people[1].menu, [.mute, .message, .makeModerator, .makeOperator, .remove])
        // A helper who was invited, with the same name, keeps their own row.
        let other = applied([guest(1), crewRow("c9")], crew: [seat("c9")])
        XCTAssertEqual(other.map(\.id), ["zoom:1", "crew:c9"])
        XCTAssertNil(other[1].presence)
    }

    func testALinkThatIsOut() {
        let person = applied([guest(1)], picks: [pick(as: .operatorRole)])[0]
        XCTAssertEqual(person.place, "Operator link sent")
        XCTAssertEqual(person.menu, [.mute, .message, .sendLinkAgain, .takeBack, .remove])
        XCTAssertEqual(person.presence?.sent, .operatorRole)
        XCTAssertNil(person.helperRole)
    }

    func testOnTheCallAndThePageTheyAreOneRow() {
        let people = applied([guest(1), crewRow("c1")], picks: [pick(isIn: true, crew: "c1")],
                             crew: [seat("c1", operates: true)])
        XCTAssertEqual(people.map(\.id), ["zoom:1"])
        let person = people[0]
        XCTAssertEqual(person.place, "Operator")
        XCTAssertEqual(person.menu, [.mute, .message, .makeModerator, .makeParticipant, .remove])
        XCTAssertEqual(person.cardEntries, [.mute, .message, .makeParticipant, .remove])
        XCTAssertTrue(person.canRun)
        XCTAssertEqual(person.presence?.place, .both)
        XCTAssertFalse(person.isCrew, "still somebody in the call, with a microphone and a camera")
    }

    func testAClosedPageIsAParticipantAgain() {
        let people = applied([guest(1), crewRow("c1")], picks: [pick(isIn: true, crew: "c1")],
                             crew: [seat("c1", connected: false)])
        XCTAssertEqual(people.map(\.id), ["zoom:1"])
        XCTAssertEqual(people[0].place, "Participant")
        XCTAssertEqual(people[0].menu, [.mute, .message, .takeBack, .remove])
        XCTAssertEqual(people[0].presence?.place, .call)
    }

    func testOutOfTheCallWithThePageOpenTheRowStays() {
        let people = applied([crewRow("c1")], picks: [pick(isIn: true, crew: "c1")], crew: [seat("c1")], refs: [:])
        XCTAssertEqual(people.map(\.id), ["crew:c1"])
        XCTAssertEqual(people[0].presence?.place, .page)
        XCTAssertEqual(people[0].helperRole, .moderator)
        XCTAssertEqual(RoomPickRules.alsoInCall([pick(isIn: true, crew: "c1")], refs: ["a"]), ["c1"])
        XCTAssertEqual(RoomPickRules.alsoInCall([pick(isIn: true, crew: "c1")], refs: ["b"]), [])
        // Nobody picked has a seat: the call\u{2019}s refs are never worked out.
        var asked = 0
        func refs() -> Set<String> { asked += 1; return ["a"] }
        XCTAssertEqual(RoomPickRules.alsoInCall([], refs: refs()), [])
        XCTAssertEqual(RoomPickRules.alsoInCall([pick(isIn: false, crew: nil)], refs: refs()), [])
        XCTAssertEqual(asked, 0)
        XCTAssertEqual(RoomPickRules.alsoInCall([pick(isIn: true, crew: "c1")], refs: refs()), ["c1"])
        XCTAssertEqual(asked, 1)
    }

    func testTheWords() {
        XCTAssertEqual(RoomPickRules.message(role: .moderator, room: "Book reading", link: "https://x/#in=1"),
                       "You\u{2019}re now a Moderator in Book reading. Open this link to help: https://x/#in=1 It works only for you.")
        XCTAssertTrue(RoomPickRules.message(role: .operatorRole, room: "R", link: "l").hasPrefix("You\u{2019}re now an Operator in R."))
        XCTAssertEqual(RoomPickRules.joined("Suresh", .moderator), "Suresh joined as a Moderator")
    }

    /// The line with the link is a private one: never on the audience screen, a share or a recording.
    func testTheMessageWithTheLinkIsNotForEverybody() {
        var line = RoomChatLine(id: "1", name: "You", text: RoomPickRules.message(role: .moderator, room: "R", link: "l"))
        line.mine = true
        line.privateWith = "Suresh"
        line.partner = "zoom:1"
        XCTAssertFalse(RoomOpenChat.isOpen(line))
        XCTAssertTrue(ChatIntakeRules.isPrivateForRecording(privateTo: "Suresh", toEveryone: false))
        XCTAssertFalse(RoomPrivateLines.mayKeep(isPrivate: true, inRoom: true))
    }

    func testTheServiceAnswer() throws {
        let data = try JSONSerialization.data(withJSONObject: [
            "ok": true, "code": "1", "link": "https://x/#helper=1", "seen": "s",
            "picks": [["ref": "a", "name": "Suresh", "role": "operator", "state": "in", "crewId": "c1"],
                      ["ref": "b", "name": "Maya", "role": "moderator", "state": "sent"]],
            "picked": ["ref": "b", "link": "https://x/rooms/helper/#in=ab"]])
        let read = try XCTUnwrap(RoomHelperCodeRules.listing(data))
        XCTAssertEqual(read.picks, [RoomPick(ref: "a", name: "Suresh", role: .operatorRole, isIn: true, crewID: "c1"),
                                    RoomPick(ref: "b", name: "Maya", role: .moderator)])
        XCTAssertEqual(read.picked, RoomPickedLink(ref: "b", link: "https://x/rooms/helper/#in=ab"))
        func sent(_ command: RoomHelperCodeRules.Command) -> String {
            String(decoding: RoomHelperCodeRules.body(room: "r", seen: "s", command: command), as: UTF8.self)
        }
        XCTAssertEqual(sent(.pick(ref: "a", name: "Suresh", role: .operatorRole)),
                       #"{"pick":{"name":"Suresh","ref":"a","role":"operator"},"room":"r"}"#)
        XCTAssertEqual(sent(.unpick("a")), #"{"room":"r","unpick":"a"}"#)
    }
}

/// The presses, over the stand-in room and a stand-in service.
@MainActor final class RoomPickPressTests: XCTestCase {
    private var home: URL!
    private var engine: FakeRoom!
    private var visit: RoomVisit!
    private var door: RoomEntrance!
    private var actions = RoomActions()
    private var model: RoomModel!
    private var line: PickLine!
    private var told: [String] = []
    private var toPage: [String] = []
    private var copied: [String] = []
    private var tellWorks = true
    private var asked: (() -> Void)?

    override func setUp() async throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("pick-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        engine = FakeRoom()
        visit = RoomVisit(engine: engine, library: RoomLibrary(folder: home, firstName: "Hall"))
        XCTAssertTrue(visit.open(visit.library.rooms[0].id))
        engine.up()
        model = RoomModel(room: visit.library.rooms[0])
        line = PickLine()
        engine.roomHelperCode = RoomHelperCodeLink(host: line, service: line)
        (told, toPage, copied, tellWorks, asked) = ([], [], [], true, nil)
        door = RoomEntrance(engine: engine, visit: visit)
        door.shown = { [unowned self] in model }
        door.copy = { [unowned self] in copied.append($0) }
        door.ask = { [unowned self] in asked = $1 }
        door.tell = { [unowned self] in told.append($0 + " " + $1); return tellWorks }
        door.tellPage = { [unowned self] in toPage.append($0 + " " + $1) }
        actions = RoomActions()
        door.wire(&actions)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: home) }

    private func person(_ presence: RoomPersonPresence, id: String = "zoom:1") -> RoomPerson {
        var person = RoomPerson(id: id, name: "Suresh", tint: .oat, place: "Participant", isRemote: true,
                                menu: [.makeModerator, .makeOperator, .remove])
        person.presence = presence
        return person
    }

    func testMakingSomebodyAModeratorSendsThemTheLink() async {
        model.people = [person(RoomPersonPresence(ref: "a", callID: "zoom:1"))]
        actions.personMenu("zoom:1", .makeModerator)
        await line.settle()
        XCTAssertEqual(line.picked, [["ref": "a", "name": "Suresh", "role": "moderator"]])
        XCTAssertEqual(told, ["zoom:1 " + RoomPickRules.message(role: .moderator, room: model.room.name, link: line.link)])
        XCTAssertEqual(copied, [])
        XCTAssertNil(visit.state.toast)
        XCTAssertEqual(engine.asked, [])
    }

    func testARefusedMessageLeavesTheLinkOnTheClipboard() async {
        tellWorks = false
        model.people = [person(RoomPersonPresence(ref: "a", callID: "zoom:1"))]
        actions.personMenu("zoom:1", .makeOperator)
        await line.settle()
        XCTAssertEqual(copied, [line.link])
        XCTAssertEqual(visit.state.toast?.text, RoomPickRules.notSent)
    }

    func testNoServiceSendsNothing() async {
        line.status = 0
        model.people = [person(RoomPersonPresence(ref: "a", callID: "zoom:1"))]
        actions.personMenu("zoom:1", .makeModerator)
        await line.settle()
        XCTAssertEqual(told, [])
        XCTAssertEqual(visit.state.toast?.text, RoomWaitKind.moderator.failed("Suresh"))
        engine.roomHelperCode?.beat()
        await line.settle()
        XCTAssertEqual(line.picked.count, 1, "not tried again by itself")
    }

    func testTakeItBackStopsTheLinkAndEndsTheSeat() async {
        var presence = RoomPersonPresence(ref: "a", callID: "zoom:1", picked: true)
        presence.crewID = "c1"
        model.people = [person(presence)]
        actions.personMenu("zoom:1", .makeParticipant)
        await line.settle()
        XCTAssertEqual(line.unpicked, ["a"])
        XCTAssertEqual(engine.asked, [], "the service ends the seat with the link")
    }

    func testRemovingThemTakesBoth() async {
        var presence = RoomPersonPresence(ref: "a", callID: "zoom:1", picked: true)
        presence.crewID = "c1"
        model.people = [person(presence)]
        actions.personMenu("zoom:1", .remove)
        asked?()
        await line.settle()
        XCTAssertEqual(line.unpicked, ["a"])
        XCTAssertEqual(engine.asked, ["remove 1"])
    }

    func testRemovingSomebodyOnlyOnThePageSendsOnlyTheUnpick() async {
        var presence = RoomPersonPresence(ref: "a", picked: true)
        presence.crewID = "c1"
        var row = person(presence, id: "crew:c1")
        row.pass = .crew
        model.people = [row]
        actions.personMenu("crew:c1", .remove)
        asked?()
        await line.settle()
        XCTAssertEqual(line.unpicked, ["a"])
        XCTAssertEqual(engine.asked, [])
    }

    func testSomebodyWhoLeftIsAParticipantAgainNotALinkWaiting() async {
        let link = engine.roomHelperCode!
        line.picks = [["ref": "a", "name": "Suresh", "role": "moderator", "state": "in", "crewId": "c1"]]
        link.want()
        await line.settle()
        line.picks = [["ref": "a", "name": "Suresh", "role": "moderator", "state": "sent"]]
        link.wake()
        await line.settle()
        XCTAssertEqual(link.page?.picks.first?.wasIn, true)
        var people = [person(RoomPersonPresence(ref: "a", callID: "zoom:1"))]
        people[0].menu = [.remove]
        RoomPickRules.apply(&people, picks: link.page?.picks ?? [], seats: [], refs: ["zoom:1": "a"],
                            offers: ["zoom:1"], runTaken: nil)
        XCTAssertEqual(people[0].place, "Participant")
        XCTAssertEqual(people[0].menu, [.takeBack, .remove])
    }

    func testTooManyLinksSaysSo() async {
        (line.status, line.error) = (409, "Too many links are waiting. Take one back first.")
        model.people = [person(RoomPersonPresence(ref: "a", callID: "zoom:1"))]
        actions.personMenu("zoom:1", .makeModerator)
        await line.settle()
        XCTAssertEqual(visit.state.toast?.text, line.error)
    }

    func testARoleChangeIsSaidOnTheirPageOnceItIsIn() {
        var presence = RoomPersonPresence(ref: "a", callID: "zoom:1", picked: true)
        (presence.crewID, presence.pageOpen, presence.role) = ("c1", true, .moderator)
        model.people = [person(presence)]
        actions.personMenu("zoom:1", .makeOperator)
        XCTAssertEqual(engine.asked, ["role c1 true"])
        door.carryOnWaiting(model.room)
        XCTAssertEqual(toPage, [], "not before it is so")
        presence.role = .operatorRole
        var changed = person(presence)
        changed.menu = [.makeModerator, .remove]
        model.people = [changed]
        door.carryOnWaiting(model.room)
        door.carryOnWaiting(model.room)
        XCTAssertEqual(toPage, ["c1 " + RoomPickRules.roleNote(.operatorRole)])
    }

    func testJoiningIsSaidOnceAndALinkOutConnectsTheRoom() async {
        let link = engine.roomHelperCode!
        line.picks = [["ref": "a", "name": "Suresh", "role": "moderator", "state": "sent"]]
        link.want()
        await line.settle()
        XCTAssertEqual(line.connects, 1)
        XCTAssertEqual(line.said, [])
        line.picks = [["ref": "a", "name": "Suresh", "role": "moderator", "state": "in", "crewId": "c1"]]
        link.wake()
        await line.settle()
        link.wake()
        await line.settle()
        XCTAssertEqual(line.said, ["Suresh joined as a Moderator"])
    }
}

@MainActor private final class PickLine: RoomHelperCodeHost, RoomHelperCodeService {
    var helperFacts = RoomHelperCodeFacts(account: "token", opening: 1, room: "room-1")
    let link = "https://x.example/rooms/helper/#in=0123456789abcdef0123456789abcdef"
    var status = 200
    var error = ""
    var picks: [[String: String]] = []
    private(set) var picked: [[String: String]] = []
    private(set) var unpicked: [String] = []
    private(set) var said: [String] = []
    private(set) var connects = 0

    func helperConnect() async -> String? { connects += 1; return nil }
    func helperSay(_ words: String) { said.append(words) }

    func helpers(_ body: Data, account: String) async -> (status: Int, data: Data) {
        let o = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        var listing: [String: Any] = ["ok": true, "code": "482913", "link": "https://x.example/#helper=482913", "seen": "s"]
        if let pick = o["pick"] as? [String: String] {
            picked.append(pick)
            listing["picked"] = ["ref": pick["ref"]!, "link": link]
        }
        if let ref = o["unpick"] as? String { unpicked.append(ref) }
        listing["picks"] = picks
        if status != 200 { listing = ["error": error] }
        return (status, try! JSONSerialization.data(withJSONObject: listing))
    }

    func settle() async { for _ in 0..<40 { await Task.yield() } }
}

/// Where a private line goes. A line in the wrong place would be serious.
final class RoomPickChatTests: XCTestCase {
    private var chat = RoomPickChat()
    private var people: [RoomPerson] = []
    private var present: [RoomChatPerson] = []
    private var known: [String: RoomChatPerson] = [:]

    private func guest(_ id: UInt32) -> RoomPerson {
        RoomPerson(id: "zoom:\(id)", name: "Suresh", tint: .oat, place: "Participant", isRemote: true, menu: [.message, .remove])
    }

    /// The list as the room makes it: two called Suresh, "a" picked, "b" not.
    private func read(a: UInt32? = 1, page: Bool?, picked: Bool = true) {
        var rows: [RoomPerson] = []
        var refs = ["zoom:2": "b"]
        if let a {
            rows.append(guest(a))
            refs["zoom:\(a)"] = "a"
        }
        rows.append(guest(2))
        if page != nil {
            rows.append(RoomPerson(id: "crew:c1", name: "Suresh", tint: .oat, pass: .crew, place: "Moderator",
                                   menu: [.message, .remove]))
        }
        let pick = RoomPick(ref: "a", name: "Suresh", role: .moderator, isIn: page != nil, crewID: page != nil ? "c1" : nil)
        RoomPickRules.apply(&rows, picks: picked ? [pick] : [],
                            seats: page.map { [RoomPickSeat(id: "c1", connected: $0)] } ?? [],
                            refs: refs, offers: [], runTaken: nil)
        people = rows
        _ = chat.follow(rows)
        present = rows.map { RoomChatPerson(id: chat.one($0.id), name: $0.name) }
        for person in present { known[person.id] = person }
    }

    private func way(_ open: String?) -> RoomChatWay { chat.way(open: open, known: known, present: present) }

    func testAnOpenPageTakesIt() {
        read(page: true)
        XCTAssertEqual(way(chat.one("zoom:1")), .page("crew:c1"))
    }

    func testAClosedPageLeavesItToTheirRowAsItIsNow() {
        read(page: false)
        XCTAssertEqual(way("pick:a"), .call(1))
        read(a: 9, page: false)
        XCTAssertEqual(chat.one("zoom:9"), "pick:a")
        XCTAssertEqual(way("pick:a"), .call(9), "the row they rejoined as, not the one they left")
    }

    func testOutOfTheCallWithThePageOpenItGoesToThePage() {
        read(page: true)
        read(a: nil, page: true)
        XCTAssertEqual(way("pick:a"), .page("crew:c1"))
    }

    func testTwoWithOneNameEachHaveTheirOwn() {
        read(page: true)
        XCTAssertEqual(chat.one("zoom:2"), "zoom:2")
        XCTAssertEqual(way("zoom:2"), .call(2))
        XCTAssertEqual(way("pick:a"), .page("crew:c1"))
        read(page: false)
        XCTAssertEqual(way("zoom:2"), .call(2))
        XCTAssertEqual(way("pick:a"), .call(1))
    }

    func testAPrivateConversationNeverGoesToEveryone() {
        read(page: true)
        XCTAssertEqual(way(nil), .everyone)
        read(a: nil, page: nil)
        XCTAssertEqual(way("pick:a"), .refused(RoomChatRules.leftWords("Suresh")), "gone from the call and the page")
        XCTAssertEqual(way("pick:nobody"), .refused(RoomChatRules.notSentWords))
        read(page: nil, picked: false)
        XCTAssertEqual(way("pick:a"), .call(1), "taken back: still their one conversation, in the call")
    }

    func testARowThatIsSomebodyElseDoesNotKeepTheOldConversation() {
        read(page: false)
        var other = guest(1)
        other.presence = RoomPersonPresence(ref: "z", callID: "zoom:1")
        _ = chat.follow([other])
        XCTAssertEqual(chat.one("zoom:1"), "zoom:1")
    }

    func testTheCallAndThePageAreOneConversation() {
        read(page: false)
        read(a: 9, page: true)
        func line(_ id: String, _ partner: String) -> RoomChatLine {
            var line = RoomChatLine(id: id, name: "Suresh", text: id)
            line.partner = partner
            line.privateWith = "Suresh"
            return line
        }
        let lines = chat.gathered([line("before", "zoom:1"), line("page", "crew:c1"), line("after", "zoom:9"),
                                   line("other", "zoom:2")])
        XCTAssertEqual(RoomChatRules.lines(lines, with: "pick:a").map(\.id), ["before", "page", "after"])
        XCTAssertEqual(RoomChatRules.lines(lines, with: "zoom:2").map(\.id), ["other"])
        XCTAssertEqual(RoomChatRules.lines(lines, with: nil), [])
    }

    /// The link\u{2019}s line, with its person\u{2019}s name and as Zoom gives one that names nobody.
    func testTheLineWithTheLinkIsPrivateEverywhereItIsRead() {
        let link = "https://x.example/rooms/helper/#in=0123456789abcdef0123456789abcdef"
        let words = RoomPickRules.message(role: .moderator, room: "R", link: link)
        for name in ["Suresh", nil] {
            var line = RoomChatLine(id: "1", name: "You", text: words)
            line.mine = true
            line.privateWith = name
            line.partner = name == nil ? nil : "pick:a"
            line.toEveryone = false
            line.at = Date()
            var open = RoomChatLine(id: "2", name: "Maya", text: "Hello")
            open.toEveryone = true
            open.quote = "You: " + words
            let lines = [line, open]
            // The audience screen.
            let screen = RoomAudienceRules.screenLines(lines, before: [], removed: [])
            XCTAssertEqual(screen.map(\.id), ["2"])
            XCTAssertNil(screen.first?.quote, "not quoted back either")
            // A share: what the chat window shows there, and what a screen or a picture of it is given.
            XCTAssertEqual(RoomChatRules.lines(lines, with: nil).map(\.id), ["2"])
            XCTAssertEqual(RoomOpenChat.lines(lines).map(\.id), ["2"])
            // The web\u{2019}s chat.
            var model = RoomModel(room: SavedRoom(name: "R"))
            model.phase = .live
            model.chat = lines
            let web = RoomWebControls.make(model, hostName: "H", share: nil).chat ?? []
            XCTAssertEqual(web.map(\.text), ["Hello"])
        }
        // A recording: the take\u{2019}s chat file and the chat drawn on the picture.
        for to in ["Suresh", nil] {
            let isPrivate = ChatIntakeRules.isPrivateForRecording(privateTo: to, toEveryone: false)
            XCTAssertTrue(isPrivate)
            XCTAssertFalse(RoomPrivateLines.mayKeep(isPrivate: isPrivate, inRoom: true))
            XCTAssertNil(OverlayRules.admit(content: words, isPrivate: isPrivate))
        }
    }

    func testAPhoneThatIsTheCameraCanBeWrittenTo() {
        var model = RoomModel(room: SavedRoom(name: "R"))
        model.phase = .live
        model.people = [RoomPerson(id: "you", name: "You", tint: .sage, place: "This Mac", isYou: true)]
        XCTAssertFalse(model.hasPhoneToWriteTo)
        model.people.append(RoomPerson(id: "direct:1", name: "iPhone", tint: .oat, place: "Second camera", isYourDevice: true,
                                       isSecondCamera: true, menu: [.turnMicOn, .message, .stopCamera]))
        XCTAssertTrue(model.hasPhoneToWriteTo)
        XCTAssertTrue(model.offers(.chat))
    }
}
