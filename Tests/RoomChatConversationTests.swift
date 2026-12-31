import XCTest

// plans/rooms/briefs/day-27-one-chat.md, part M2. Made-up messages; nothing is sent anywhere.

final class RoomChatConversationTests: XCTestCase {
    private let maya = "crew:1", omar = "zoom:2", other = "direct:3"

    private func line(_ id: String, _ partner: String? = nil, mine: Bool = false, everyone: Bool? = nil,
                      quiet: Bool = false) -> RoomChatLine {
        var line = RoomChatLine(id: id, name: mine ? "You" : "Maya", text: id)
        line.partner = partner
        line.privateWith = partner == nil ? nil : "Maya"
        line.toEveryone = everyone ?? (partner == nil)
        line.mine = mine
        line.quiet = quiet
        return line
    }

    private var talk: [RoomChatLine] {
        [line("all"), line("m1", maya), line("o1", omar), line("panel", everyone: false),
         line("ours", mine: true, everyone: false, quiet: true), line("oursM", maya, mine: true, quiet: true),
         line("m2", maya, mine: true)]
    }

    func testEveryoneNeverHoldsAPrivateLine() {
        XCTAssertEqual(RoomChatRules.lines(talk, with: nil).map(\.id), ["all", "ours"])
        XCTAssertEqual(RoomChatRules.lines(talk, with: maya).map(\.id), ["m1", "oursM", "m2"])
        XCTAssertEqual(RoomChatRules.lines(talk, with: omar).map(\.id), ["o1"])
        XCTAssertEqual(RoomChatRules.lines(talk, with: other), [])
        // A line that only says who it is with, or only names them, is private all the same.
        var named = line("n")
        named.privateWith = "Maya"
        var partnered = line("p", everyone: true)
        partnered.partner = maya
        XCTAssertEqual(RoomChatRules.lines([named, partnered], with: nil), [])
        XCTAssertEqual(RoomOpenChat.lines([named, partnered]), [], "and on no screen or web page")
    }

    func testTheNewestConversationIsFirstAndAnEmptyOpenOneBeforeIt() {
        XCTAssertEqual(RoomChatRules.partners(talk, open: nil), [maya, omar])
        XCTAssertEqual(RoomChatRules.partners(talk, open: omar), [maya, omar], "opening one moves nothing")
        XCTAssertEqual(RoomChatRules.partners(talk, open: other), [other, maya, omar])
    }

    func testEachConversationIsReadByItself() {
        var book = RoomChatBook()
        func unread(_ partner: String?) -> Int {
            RoomChatRules.unread(RoomChatRules.lines(talk, with: partner), readID: book.readID(partner)).count
        }
        XCTAssertEqual([unread(nil), unread(maya), unread(omar)], [1, 1, 1])
        book.read(maya, upTo: "m2")
        XCTAssertEqual([unread(nil), unread(maya), unread(omar)], [1, 0, 1])
    }

    func testWhatIsHalfTypedStaysWithItsConversation() {
        var book = RoomChatBook()
        var box = "for all"
        book.go(to: maya, box: &box)
        XCTAssertEqual(box, "")
        box = "between us"
        book.replyingTo = RoomChatReply(id: "m1", name: "Maya", snippet: "m1")
        book.go(to: nil, box: &box)
        XCTAssertEqual(box, "for all")
        XCTAssertNil(book.replyingTo)
        book.go(to: omar, box: &box)
        XCTAssertEqual(box, "")
        book.go(to: maya, box: &box)
        XCTAssertEqual(box, "between us")
        XCTAssertEqual(book.replyingTo?.id, "m1")
    }

    func testWordsThatDidNotGoGoBackToTheirOwnBox() {
        var book = RoomChatBook()
        var box = "for all"
        book.returned("secret", to: maya, why: "Not sent. Try again.", name: "Maya", box: &box)
        XCTAssertEqual(box, "for all", "never into Everyone\u{2019}s")
        XCTAssertEqual(book.problem, "Maya: Not sent. Try again.")
        book.go(to: maya, box: &box)
        XCTAssertEqual(box, "secret")
        XCTAssertEqual(book.problem, "Not sent. Try again.")
        box = "more"
        book.returned("secret", to: maya, why: "Not sent. Try again.", name: "Maya", box: &box)
        XCTAssertEqual(box, "secret more", "nothing typed since is lost")
    }

    func testSomebodyWhoLeftStaysNamedAndComesBackAsTheSamePersonOnly() {
        var known = RoomChatKnown()
        let person = RoomChatPerson(id: maya, name: "Maya", role: "Moderator")
        known.follow(present: [person])
        known.follow(present: [])
        XCTAssertEqual(known.people[maya], person)
        var panel = RoomChatPanel(to: person)
        XCTAssertTrue(RoomChatRules.hasLeft(panel))
        XCTAssertEqual(RoomChatRules.route(to: person, present: []), .refused("Not sent. Maya has left."))
        // Somebody else given the same id is not Maya.
        known.follow(present: [RoomChatPerson(id: maya, name: "Omar")])
        XCTAssertEqual(known.people[maya]?.name, "Maya")
        known.follow(present: [person])
        panel.people = [person]
        XCTAssertFalse(RoomChatRules.hasLeft(panel))
        // A name changed while they stay is theirs.
        known.follow(present: [RoomChatPerson(id: maya, name: "Maya Raman")])
        XCTAssertEqual(known.people[maya]?.name, "Maya Raman")
    }

    func testARoleDoesNotDecideWhoAPersonIs() {
        let was = RoomChatPerson(id: maya, name: "Maya", role: "Moderator")
        let now = RoomChatPerson(id: maya, name: "Maya", role: "Operator")
        XCTAssertEqual(RoomChatRules.route(to: was, present: [now]), .only(was))
    }

    func testTheBoxSaysWhoItWritesTo() {
        XCTAssertEqual(RoomChatRules.boxWords(nil), "Message everyone")
        XCTAssertEqual(RoomChatRules.boxWords(RoomChatPerson(id: maya, name: "Maya Raman")), "Message Maya")
        XCTAssertEqual(RoomChatRules.onlyYouWords("Maya"), "Only you and Maya see this.")
        XCTAssertEqual(RoomChatRules.leftBoxWords("Maya"), "Maya has left")
    }

    @MainActor func testAWindowOthersSeeHasEveryoneAloneAndNoChips() {
        var model = SampleRoomStore(state: "room-chat").current!
        model.chat = talk
        model.chatPanel = RoomChatPanel(unread: 3, to: RoomChatPerson(id: maya, name: "Maya"),
                                        conversations: [RoomChatConversation(person: RoomChatPerson(id: omar, name: "Omar"), unread: 2)],
                                        unreadEveryone: 1, previewWith: omar)
        let shown = RoomSeenRules.forEveryone(model)
        XCTAssertEqual(shown.chat.map(\.id), ["all"])
        XCTAssertNil(shown.chatPanel.to)
        XCTAssertEqual(shown.chatPanel.conversations, [])
        XCTAssertNil(shown.chatPanel.previewWith)
        XCTAssertEqual(shown.chatPanel.unread, 1)
    }
}
