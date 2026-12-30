import XCTest

// plans/rooms/briefs/step20-parallel.md, part C. Made-up messages; nothing is sent anywhere.

final class RoomChatTests: XCTestCase {
    private func line(_ id: String, _ name: String = "Maya", _ text: String = "Hello", at: Double = 0,
                      mine: Bool = false, to: String? = nil, quiet: Bool = false) -> RoomChatLine {
        var line = RoomChatLine(id: id, name: mine ? "You" : name, text: text)
        line.at = Date(timeIntervalSince1970: at)
        line.mine = mine
        line.privateWith = to
        line.toEveryone = to == nil
        line.quiet = quiet
        return line
    }

    func testOnePersonsMessagesInARowAreOneGroup() {
        let groups = RoomChatRules.groups([
            line("1", at: 0), line("2", at: 60), line("3", at: 90, mine: true), line("4", at: 100),
            line("5", at: 1000), line("6", at: 1010, to: "Maya"),
        ])
        XCTAssertEqual(groups.map { $0.lines.map(\.id) }, [["1", "2"], ["3"], ["4"], ["5"], ["6"]])
        XCTAssertEqual(groups[1].heading, "You")
        XCTAssertEqual(groups[4].heading, "Maya, to you only")
        XCTAssertEqual(RoomChatRules.groups([line("7", mine: true, to: "Omar")])[0].heading, "You, to Omar only")
        var own = line("8", mine: true, quiet: true)
        own.name = "The app"
        XCTAssertEqual(RoomChatRules.groups([own])[0].heading, "The app")
    }

    func testUnreadIsOthersMessagesAfterTheMark() {
        let lines = [line("1"), line("2", mine: true), line("3"), line("4", mine: true, quiet: true)]
        XCTAssertEqual(RoomChatRules.unread(lines, readID: nil).map(\.id), ["1", "3"])
        XCTAssertEqual(RoomChatRules.unread(lines, readID: "1").map(\.id), ["3"])
        XCTAssertEqual(RoomChatRules.unread(lines, readID: "4").map(\.id), [])
        XCTAssertEqual(RoomChatRules.unread(lines, readID: "gone").map(\.id), ["1", "3"])
    }

    func testThePillSaysWhoAndWhat() {
        XCTAssertEqual(RoomChatRules.preview(line("1", "Maya", "Can you see\nmy slides?")), "Maya: Can you see my slides?")
        XCTAssertEqual(RoomChatRules.preview(line("1", to: "Maya")), "Maya, to you: Hello")
        var file = line("2")
        file.file = RoomChatFile(name: "slides.pdf", size: "2 MB", state: .offered)
        XCTAssertEqual(RoomChatRules.preview(file), "Maya sent slides.pdf")
    }

    func testAPrivateMessageNeverGoesToEveryone() {
        let maya = RoomChatPerson(id: "zoom:1", name: "Maya")
        XCTAssertEqual(RoomChatRules.route(to: nil, present: [maya]), .everyone)
        XCTAssertEqual(RoomChatRules.route(to: maya, present: [maya]), .only(maya))
        XCTAssertEqual(RoomChatRules.route(to: maya, present: []), .refused("Not sent. Maya has left."))
        // The same number given to somebody else is not Maya.
        XCTAssertEqual(RoomChatRules.route(to: maya, present: [RoomChatPerson(id: "zoom:1", name: "Omar")]),
                       .refused("Not sent. Maya has left."))
    }

    func testNoFileWhileAPrivateMessageIsBeingWritten() {
        var panel = RoomChatPanel()
        XCTAssertFalse(RoomChatRules.takesFiles(panel))
        panel.sendsFiles = true
        XCTAssertTrue(RoomChatRules.takesFiles(panel))
        panel.to = RoomChatPerson(id: "zoom:1", name: "Maya")
        XCTAssertFalse(RoomChatRules.takesFiles(panel))
    }

    func testOnlyEmojiAreShownLarger() {
        XCTAssertTrue(RoomChatRules.isEmojiOnly("\u{1F44D}"))
        XCTAssertTrue(RoomChatRules.isEmojiOnly("\u{1F389} \u{1F389} \u{2764}\u{FE0F}"))
        XCTAssertFalse(RoomChatRules.isEmojiOnly("ok \u{1F44D}"))
        XCTAssertFalse(RoomChatRules.isEmojiOnly("12"))
        XCTAssertFalse(RoomChatRules.isEmojiOnly(""))
    }

    func testOnlyWebAndMailAddressesCanBePressed() {
        let text = RoomChatRules.linked("See https://example.com and maya@example.com, not file:///etc/hosts or zoommtg://x")
        let links = text.runs.compactMap { $0.link?.scheme }
        XCTAssertEqual(Set(links), ["https", "mailto"])
    }

    func testWhatLooksLikeAQuestion() {
        let yes = [
            "Why?", "Is this recorded?", "slides later?", "can you share the deck", "What is the deadline", "how do I join",
            "When does part two start", "Where can I find it", "Who is the second speaker", "Which version should we use",
            "Could you repeat that", "Would this work offline", "Does it cost anything", "Did you test it", "Are we taking a break",
            "What's next for you", "Isn't that risky here", "Won\u{2019}t this slow down", "Should I restart now",
            "Any chance of a recording ?", "Have you seen this", "May I ask something",
        ]
        let no = [
            "Hello", "Thanks everyone", "Great talk!", "I can hear you now", "that was a great session", "how nice", "Will do", "can't hear",
            "The slides are clear", "Yes", "No it is not", "+1", "See you next week.", "My question is about pricing",
            "Sorry, joining late", "https://example.com/a?b=1", "That answers why we did it", "Whatever works for you",
            "Island time is fine", "do it", "", "?!",
        ]
        XCTAssertGreaterThanOrEqual(yes.count, 20)
        XCTAssertGreaterThanOrEqual(no.count, 20)
        for text in yes { XCTAssertTrue(RoomChatRules.looksLikeQuestion(text), text) }
        for text in no { XCTAssertFalse(RoomChatRules.looksLikeQuestion(text), text) }
    }

    /// The same presses under the pointer, the keyboard and VoiceOver; the buttons are made only for the line in use.
    func testWhatALineCanBePressedFor() throws {
        var line = RoomChatLine(id: "c1", name: "Guest", text: "Slides are shared.")
        XCTAssertEqual(RoomChatRules.lineButtons(line), [])
        line.canReply = true; line.canAsk = true
        XCTAssertEqual(RoomChatRules.lineButtons(line), [.reply, .ask])
        XCTAssertEqual(RoomChatRules.lineButtons(line).map { $0.words(line) }, ["Reply to Guest", "Make it a question"])
        line.text = "Where do the clips go?"
        XCTAssertEqual(RoomChatRules.lineButtons(line), [.reply], "it offers that in words")
        line.quiet = true
        XCTAssertEqual(RoomChatRules.lineButtons(line), [])

        let view = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/UI/Rooms/Chat/ChatMessageView.swift"), encoding: .utf8)
        XCTAssertTrue(view.contains("if hovered || key != nil || pointed == line.id {"))
        XCTAssertTrue(view.contains(".focusable(interactions: .activate)"), "the keyboard has somewhere to stop")
        XCTAssertTrue(view.contains("RoomChatLineMenu(line: line, actions: actions, screen: screen, press: press)"),
                      "VoiceOver and a right click have them on the line")
        XCTAssertFalse(view.contains("0.02"))
    }

    func testAQuoteIsReadAsItsNameAndWords() {
        XCTAssertEqual(RoomChatQuoted("Priya: Why: now?"), RoomChatQuoted(name: "Priya", words: "Why: now?"))
        XCTAssertNil(RoomChatQuoted(ChatReplyRules.earlier).name)
        XCTAssertEqual(RoomChatQuoted("Priya: Hello").spoken, "Reply to Priya, who said: Hello")
        XCTAssertEqual(RoomChatQuoted("You: Hi").spoken, "Reply to you, who said: Hi")
    }

    func testWhatALineOffersAboutTheAudienceScreen() {
        var line = RoomChatLine(id: "c1", name: "Priya", text: "Hello")
        line.canReply = true
        var audience = RoomAudience()
        audience.chatLines = [line]
        XCTAssertNil(audience.chatScreen, "off")
        audience.isOn = true
        XCTAssertNil(audience.chatScreen, "no chat on it")
        audience.chatShown = true
        XCTAssertEqual(audience.chatScreen?.state("c1"), .shown)
        XCTAssertNil(audience.chatScreen?.state("older"), "no longer fits")
        audience.chatRemoved = ["c1"]; audience.chatLines = []
        XCTAssertEqual(audience.chatScreen?.state("c1"), .takenOff)
        XCTAssertEqual(RoomChatRules.lineButtons(line), [.reply])
        XCTAssertEqual(RoomChatRules.lineButtons(line, screen: .shown), [.reply, .takeOff])
        XCTAssertEqual(RoomChatRules.lineButtons(line, screen: .takenOff), [.reply, .putBack])
        line.quiet = true
        XCTAssertEqual(RoomChatRules.lineButtons(line, screen: .shown), [])
    }

    func testALinePutBackKeepsItsPlace() {
        let chat = ["a", "b", "c"].map { id in
            var line = RoomChatLine(id: id, name: "Priya", text: id)
            line.toEveryone = true
            return line
        }
        let off = RoomAudienceRules.screenLines(chat, before: [], removed: ["b"])
        XCTAssertEqual(off.map(\.id), ["a", "c"])
        XCTAssertEqual(RoomAudienceRules.screenLines(chat, before: [], removed: []).map(\.id), ["a", "b", "c"])
    }

    func testGreenroomsOwnLinesAreKnown() {
        XCTAssertTrue(RoomAskPosts.isOurOwnLine(RoomAskPosts.askWords("greenroom.app/x")))
        XCTAssertTrue(RoomAskPosts.isOurOwnLine(RoomAskPosts.answeringWords("Why?")))
        XCTAssertFalse(RoomAskPosts.isOurOwnLine("Ask me anything"))
    }

    func testThePeopleScreenKeepsPrivateWordsOffIt() {
        var model = RoomModel(room: SavedRoom(name: "Hall"))
        var secret = line("1", "Maya", "My number is 12345", to: "Maya")
        secret.file = RoomChatFile(name: "private.pdf", size: "1 MB", state: .offered)
        model.chat = [secret, line("2", "Omar", "Hi")]
        let shown = RoomPeopleScreenContent.from(model, talking: []).chat
        XCTAssertEqual(shown.map(\.text), ["Hi"])
    }

    func testTheWindowOpensWhereItWasLeftAndStaysOnTheScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 940)
        let first = RoomChatPlacement.frame(saved: nil, screen: screen)
        XCTAssertEqual(first.size, CGSize(width: 370, height: 640))
        XCTAssertEqual(first.maxX, screen.maxX - 24)
        let moved = CGRect(x: 100, y: 80, width: 400, height: 600)
        XCTAssertEqual(RoomChatPlacement.frame(saved: RoomChatPlacement.saved(moved, screen: screen), screen: screen), moved)
        let off = RoomChatPlacement.frame(saved: [2, 2, 5000, 100], screen: screen)
        XCTAssertTrue(screen.contains(off))
    }

    func testTheChatWindowIsNeverLetIntoAShare() throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/UI/Rooms/Live/RoomChatWindow.swift")
        let text = try String(contentsOf: path, encoding: .utf8)
        XCTAssertFalse(text.contains("ShareVisibleWindows.add"))
        XCTAssertFalse(text.contains("sharingType"))
        XCTAssertTrue(text.contains("ShareVisibleWindows.remove"))
    }

    // MARK: Day 4: the floating windows

    @MainActor func testThePeopleWindowPutsGuestsFirstAndYouLast() {
        var model = SampleRoomStore(state: "room-remote-people").current!
        model.micOn = false
        let people = RoomPeopleWindowRules.people(model, talking: [])
        XCTAssertTrue(people.count > 1)
        XCTAssertEqual(people.last?.name, "You")
        XCTAssertEqual(people.last?.isMuted, true)
        XCTAssertFalse(people.dropLast().contains(where: \.isYou))
    }

    func testTilesStayReadableAndThenScroll() {
        let size = CGSize(width: 684, height: 360)
        let six = RoomPeopleWindowRules.grid(6, in: size)
        XCTAssertFalse(six.scrolls)
        XCTAssertGreaterThanOrEqual(six.width, 150)
        let forty = RoomPeopleWindowRules.grid(40, in: size)
        XCTAssertTrue(forty.scrolls)
        XCTAssertGreaterThanOrEqual(forty.width, 150)
        XCTAssertEqual(RoomPeopleWindowRules.grid(12, in: CGSize(width: 154, height: 260)).columns, 1, "one narrow column")
    }

    func testWritingAloneKeepsTheLine() {
        XCTAssertTrue(RoomChatRules.keepsOwnLine(alone: true, callThere: false, directGuests: 0), "no call, nobody")
        XCTAssertTrue(RoomChatRules.keepsOwnLine(alone: true, callThere: true, directGuests: 0), "a call took nothing")
        XCTAssertTrue(RoomChatRules.keepsOwnLine(alone: false, callThere: false, directGuests: 1), "direct guests only")
        XCTAssertFalse(RoomChatRules.keepsOwnLine(alone: false, callThere: true, directGuests: 1), "a call that failed says so")
        XCTAssertEqual(RoomChatRules.route(to: nil, present: []), .everyone)
    }

    func testALineWrittenAloneIsOnTheScreensOnce() {
        var own = RoomChatLine(id: "own:1", name: "You", text: "We start at ten.")
        own.toEveryone = true
        own.mine = true
        XCTAssertEqual(RoomAudienceRules.screenLines([own], before: [], removed: []).map(\.id), ["own:1"])
        var room = RoomModel(room: SavedRoom(name: "Hall"))
        room.chat = [own]
        XCTAssertEqual(RoomPeopleScreenContent.from(room, talking: []).chat.map(\.id), ["own:1"], "my second display")
    }
}
