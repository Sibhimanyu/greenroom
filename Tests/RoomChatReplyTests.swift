import XCTest

// plans/rooms/briefs/day-29-replies.md. Made-up messages and a stand-in call; nothing is sent anywhere.

/// The call's chat: takes what it is told to, refuses threads when asked, and echoes what went.
private struct StandInCall {
    var refusesThreads = false
    var refusesAll = false
    var known: [ChatReplyRules.Known] = []
    var sent: [ChatReplyRules.Attempt] = []

    mutating func send(_ words: String, answering: ChatReplyRules.Answered?, to receiver: UInt32 = 0) -> Bool {
        ChatReplyRules.send(ChatReplyRules.attempts(words, answering: answering, to: receiver)) { attempt in
            if refusesAll || (refusesThreads && attempt.threadID != nil) { return false }
            sent.append(attempt)
            return true
        } != nil
    }

    /// The last one sent, as it comes back.
    func read(open: Bool = true, partner: UInt32 = 0) -> ChatReplyRules.Read {
        let last = sent.last!
        return ChatReplyRules.read(last.body, of: ChatReplyRules.Known(id: "echo", name: "Asha", says: [], threadID: last.threadID,
                                                                      open: open, partner: partner, mine: true), known: known)
    }
}

final class RoomChatReplyTests: XCTestCase {
    private func said(_ id: String, _ name: String, _ words: String, thread: String? = nil, open: Bool = true,
                      partner: UInt32 = 0, mine: Bool = false) -> ChatReplyRules.Known {
        ChatReplyRules.Known(id: id, name: name, says: [words], threadID: thread, open: open, partner: partner, mine: mine)
    }

    private func line(_ id: String, _ name: String, _ text: String, mine: Bool = false, call: String? = nil,
                      partner: String? = nil, open: Bool = true) -> RoomChatLine {
        var line = RoomChatLine(id: id, name: mine ? "You" : name, text: text)
        line.mine = mine
        line.callID = call
        line.partner = partner
        line.privateWith = partner == nil ? nil : name
        line.toEveryone = open && partner == nil
        return line
    }

    private func picture(_ id: String, _ name: String, call: String?) -> RoomChatLine {
        var picture = line(id, name, "", call: call)
        var file = RoomChatFile(name: "photo.jpg", size: "1 KB", state: .sent)
        file.media = RoomChatMedia(id: "m", name: "photo.jpg", kind: .picture, type: "image/jpeg", bytes: 1)
        picture.file = file
        return picture
    }

    // MARK: Into the call

    func testAnAnswerToACallMessageIsItsThreadAndTheWordsAsTyped() {
        var call = StandInCall()
        call.known = [said("a", "Priya", "Can you see them?")]
        XCTAssertTrue(call.send("Yes", answering: call.known[0].answered))
        XCTAssertEqual(call.sent, [ChatReplyRules.Attempt(body: "Yes", threadID: "a", quoteEnd: nil)])
        XCTAssertEqual(call.read().words, "Yes")
        XCTAssertEqual(call.read().answered?.id, "a")
    }

    func testARefusedThreadIsSentAgainWithTheQuotedLine() {
        var call = StandInCall(refusesThreads: true)
        call.known = [said("a", "Priya", "Can you see them?")]
        XCTAssertTrue(call.send("Yes", answering: call.known[0].answered))
        XCTAssertEqual(call.sent.map(\.body), ["Priya: Can you see them?\nYes"])
        XCTAssertNil(call.sent[0].threadID)
        XCTAssertEqual(call.sent[0].quoteEnd, "Priya: Can you see them?".utf16.count, "the newline is left out")
        XCTAssertEqual(call.read().words, "Yes")
        XCTAssertEqual(call.read().answered?.id, "a")
        call.refusesAll = true
        XCTAssertFalse(call.send("Again", answering: call.known[0].answered), "said as not sent, so it stays in the box")
    }

    func testALineThatWasNeverInTheCallIsQuoted() {
        var call = StandInCall()
        let gone = ChatReplyRules.Answered(name: "Ravi \u{1F44B}", snippet: "one\ntwo", open: true)
        XCTAssertTrue(call.send("ok", answering: gone))
        XCTAssertEqual(call.sent[0].body, "Ravi \u{1F44B}: one two\nok")
        XCTAssertEqual(call.sent[0].quoteEnd, "Ravi \u{1F44B}: one two".utf16.count)
    }

    func testAnAnswerToAnAnswerNamesTheOneAnswered() {
        var call = StandInCall()
        call.known = [said("a", "Priya", "Lunch?"), said("b", "Ravi", "At one", thread: "a")]
        XCTAssertTrue(call.send("Fine", answering: call.known[1].answered))
        XCTAssertEqual(call.sent, [ChatReplyRules.Attempt(body: "Ravi: At one\nFine", threadID: "a",
                                                          quoteEnd: "Ravi: At one".utf16.count)])
        XCTAssertEqual(call.read().answered?.id, "b", "not the thread's first")
        XCTAssertEqual(call.read().words, "Fine")
    }

    func testPrivateWordsGoToTheirPersonAloneOrNotAtAll() {
        let secret = said("p", "Omar", "Between us", open: false, partner: 7)
        for thread in [nil, "root"] {
            var one = secret.answered
            one.threadID = thread
            for receiver: UInt32 in [0, 8] {
                XCTAssertEqual(ChatReplyRules.attempts("hi", answering: one, to: receiver), [], "never quoted to \(receiver)")
            }
            XCTAssertFalse(ChatReplyRules.attempts("hi", answering: one, to: 7).isEmpty)
        }
        var call = StandInCall(refusesThreads: true)
        call.known = [secret]
        XCTAssertTrue(call.send("Sure", answering: secret.answered, to: 7))
        XCTAssertEqual(call.read(open: false, partner: 7).answered?.id, "p")
        // Somebody's message to everyone that quotes it, however it got there, shows no private line.
        let forged = ChatReplyRules.read("Omar: Between us\nsee?", of: said("x", "Asha", "", thread: "p", mine: true), known: [secret])
        XCTAssertNil(forged.answered)
        XCTAssertTrue(forged.earlier)
        let inner = ChatReplyRules.read("yes", of: said("y", "Ravi", "", thread: "p"), known: [secret])
        XCTAssertNil(inner.answered, "a public answer in a private message's thread")
    }

    // MARK: Out of the call

    func testAThreadNobodyHereSawSaysSoAndKeepsTheWords() {
        let read = ChatReplyRules.read("Note: one\ntwo", of: said("b", "Ravi", "", thread: "old"), known: [])
        XCTAssertNil(read.answered)
        XCTAssertTrue(read.earlier)
        XCTAssertEqual(read.words, "Note: one\ntwo", "no line is taken for a quote that isn't one")
        let marked = ChatReplyRules.read(ChatReplyRules.earlier + "\nPriya: hi", of: said("c", "Asha", "", mine: true), known: [])
        XCTAssertTrue(marked.earlier)
        XCTAssertEqual(marked.words, "Priya: hi")
        let plain = ChatReplyRules.read("Agenda: today\nrooms", of: said("d", "Ravi", ""), known: [said("a", "Priya", "today")])
        XCTAssertEqual(plain, ChatReplyRules.Read(words: "Agenda: today\nrooms"))
    }

    func testAPictureAnsweredFromZoomIsNamed() {
        let file = ChatReplyRules.Known(id: "f", name: "Priya", says: ["Picture", "photo.jpg", "a picture"], open: true, isFile: true)
        let read = ChatReplyRules.read("Lovely", of: said("b", "Ravi", "", thread: "f"), known: [file])
        XCTAssertEqual(read.answered?.id, "f")
        XCTAssertEqual(read.answered?.says.first, "Picture")
        XCTAssertEqual(ChatReplyRules.read("Priya: Picture\nMine", of: said("c", "Asha", "", mine: true), known: [file]).words, "Mine")
    }

    // MARK: In the room

    func testAnswersAreFoundAmongEveryLineAndMarkedAsYours() {
        var lines = [picture("file:call-f", "Priya", call: "f"), line("m", "Asha", "Hello", mine: true, call: "m"),
                     line("r1", "Ravi", "Lovely", call: "r1"), line("r2", "Ravi", "Hi", call: "r2")]
        lines[2].answersCall = "f"
        lines[2].quote = "Priya: photo.jpg"
        lines[3].answersCall = "m"
        lines[3].quote = "You: Hello"
        RoomChatEchoes().resolve(&lines)
        XCTAssertEqual(lines[2].answersID, "file:call-f")
        XCTAssertEqual(lines[2].quote, "Priya: Picture")
        XCTAssertEqual(lines[3].quote, "You: Hello")
        XCTAssertEqual(lines[3].answersID, "m")
        XCTAssertEqual(RoomChatReplies.answered(lines[1], myName: "Asha K").name, "Asha K", "your name in the call")
    }

    /// The line a file or a guest's words came as is answered as that call message.
    func testEveryKindOfLineKnowsItsCallMessage() {
        var echoes = RoomChatEchoes()
        echoes.expect("Priya: hi", for: "direct:k:1")
        echoes.expect("Sent a picture", for: "file:a")
        // Two quick answers with the same words, each its own.
        echoes.expect("Omar: ok", for: "direct:o:1")
        echoes.expect("Omar: ok", for: "direct:o:2")
        var call = [("c1", "Priya: hi"), ("c2", "Sent a picture"), ("c3", "Omar: ok"), ("c4", "Omar: ok")].map { id, body in
            var one = line(id, "", body, mine: true, call: id)
            one.callBody = body
            return one
        }
        echoes.follow(Array(call.prefix(3)))
        echoes.follow(call)
        var lines = [line("direct:k:1", "Priya", "hi"), picture("file:a", "You", call: "t9"), line("direct:o:1", "Omar", "ok"),
                     line("direct:o:2", "Omar", "ok"), line("z", "Ravi", "me too", call: "z")]
        lines[4].answersCall = "c1"
        lines[4].quote = "You: Priya: hi"
        echoes.resolve(&lines)
        XCTAssertEqual(lines.map(\.callID), ["c1", "t9", "c3", "c4", "z"], "a file keeps its transfer's id")
        XCTAssertEqual(lines[4].answersID, "direct:k:1")
        XCTAssertEqual(lines[4].quote, "Priya: hi")
        // An answer to the words that went before a file is an answer to the file.
        var file = [picture("file:a", "Priya", call: "t9"), line("y", "Ravi", "nice", call: "y")]
        file[1].answersCall = "c2"
        call = []
        echoes.resolve(&file)
        XCTAssertEqual(file[1].answersID, "file:a")
    }

    func testAGuestsAnswerIsFoundByWhatTheirPageShowed() {
        let long = String(repeating: "word ", count: 40)
        let lines = [line("a", "Asha", "Hello", mine: true, call: "a"), line("b", "Priya", long, call: "b"),
                     picture("file:call-f", "Ravi", call: "f"), line("p", "Omar", "Between us", partner: "zoom:7")]
        XCTAssertEqual(RoomChatReplies.find(name: "Host", text: "Hello", in: lines)?.id, "a")
        XCTAssertEqual(RoomChatReplies.find(name: "Priya", text: String(long.prefix(120)), in: lines)?.id, "b")
        XCTAssertEqual(RoomChatReplies.find(name: "Ravi", text: "a picture", in: lines)?.id, "file:call-f")
        XCTAssertNil(RoomChatReplies.find(name: "Omar", text: "Between us", in: lines), "a private line is found by nobody else")
        XCTAssertEqual(RoomChatReplies.find(name: "Omar", text: "Between us", in: lines, partner: "zoom:7")?.id, "p")
        XCTAssertNil(RoomChatReplies.find(name: "Priya", text: "Never said", in: lines))
    }

    func testNoScreenForOthersShowsAPrivateQuoteAndTheEarlierWordsStay() {
        var open = line("o", "Ravi", "Yes", call: "o")
        open.answersCall = "p"
        open.quote = ChatReplyRules.earlier
        var lines = [line("p", "Omar", "Between us", call: "p", partner: "zoom:7"), open]
        RoomChatEchoes().resolve(&lines)
        XCTAssertNil(lines[1].answersID)
        XCTAssertEqual(RoomOpenChat.lines(lines).map(\.quote), [ChatReplyRules.earlier])
        // A quote of a line that is not on that screen goes, and the press with it.
        var two = [line("a", "Priya", "Lunch?", call: "a"), line("b", "Ravi", "Yes", call: "b")]
        two[1].answersCall = "a"
        two[1].quote = "Priya: Lunch?"
        RoomChatEchoes().resolve(&two)
        XCTAssertEqual(RoomOpenChat.lines(two)[1].answersID, "a")
        XCTAssertNil(RoomOpenChat.lines([two[1]])[0].quote)
        XCTAssertNil(RoomOpenChat.lines([two[1]])[0].answersID)
    }
}
