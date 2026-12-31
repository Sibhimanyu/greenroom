import XCTest

/// Chat that anyone but you can see or keep has only what is known to have gone to everyone. Panelist-only and
/// waiting-room messages name nobody, so "no `privateWith`" is not enough, and unknown counts as private.
@MainActor final class RoomOpenChatTests: XCTestCase {

    private func line(_ id: String, _ text: String, everyone: Bool = false, name: String = "Maya",
                      quote: String? = nil) -> RoomChatLine {
        var line = RoomChatLine(id: id, name: name, text: text)
        line.toEveryone = everyone
        line.quote = quote
        return line
    }

    /// One public line, one of each kind that must stay with you, and a public reply that quotes one of those.
    private var mixed: [RoomChatLine] {
        [line("all", "Good morning", everyone: true),
         line("panel", "Panelists: start in five", name: "Co-host"),
         line("waiting", "I am still waiting to come in", name: "Ravi"),
         line("unknown", "Nobody said who this went to", name: "Omar"),
         line("reply", "Yes", everyone: true, name: "Omar", quote: "Ravi: I am still waiting to come in")]
    }

    func testTheSecondScreensListHasOnlyWhatWentToEveryone() {
        var model = RoomModel(room: SavedRoom(name: "Room"))
        model.chat = mixed
        let chat = RoomPeopleScreenContent.from(model, talking: []).chat
        XCTAssertEqual(chat.map(\.id), ["all", "reply"])
        XCTAssertNil(chat.last?.quote, "it says what the hidden line said, and who")
    }

    /// The audience screen, and through it a presenter's laptop.
    func testTheAudienceScreenHasOnlyWhatWentToEveryone() {
        let chat = RoomAudienceRules.screenLines(mixed, before: [], removed: [])
        XCTAssertEqual(chat.map(\.id), ["all", "reply"])
        XCTAssertNil(chat.last?.quote)
    }

    /// Taken off the screen, or said before the chat went up: its words do not come back inside a quote.
    func testALineKeptOffTheScreenIsNotQuotedOntoIt() {
        let lines = [line("first", "Something rude", everyone: true, name: "Ravi"),
                     line("reply", "Please stop", everyone: true, name: "Omar", quote: "Ravi: Something rude")]
        XCTAssertNil(RoomAudienceRules.screenLines(lines, before: [], removed: ["first"]).first?.quote)
        XCTAssertNil(RoomAudienceRules.screenLines(lines, before: ["first"], removed: []).first?.quote)
        XCTAssertEqual(RoomAudienceRules.screenLines(lines, before: [], removed: []).last?.quote, "Ravi: Something rude")
    }

    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("App/" + path), encoding: .utf8)
    }

    /// The other places chat leaves your panel, read from the source.
    func testEveryOtherWayOutAsksTheSame() throws {
        // A question shows the words and the name to everyone.
        let ask = try source("CoordinatorController+RoomAsk.swift")
        XCTAssertTrue(ask.contains("zoomChatBridge.messages.first(where: { $0.id == messageID })?.isPrivateForRecording == false"))
        // Guests in the browser are sent the call's chat.
        let link = try source("GuestLink/CoordinatorController+OneLink.swift")
        XCTAssertTrue(link.contains("for message in messages where message.toEveryone && GuestLinkRules.mayForward("))
        XCTAssertTrue(link.contains("return quote.open ? GuestQuote("), "and what a reply quotes")
        // Your answer goes to everyone: it never carries words that did not.
        let chat = try source("UI/Rooms/Live/LiveRoomChat+Replies.swift")
        let call = try source("UI/Rooms/Live/RoomCallChat.swift")
        XCTAssertTrue(call.contains("line.canReply = line.toEveryone || line.partner != nil"), "no way to send to panelists")
        XCTAssertTrue(chat.contains("if let target, !target.open { return false }"))
    }
}
