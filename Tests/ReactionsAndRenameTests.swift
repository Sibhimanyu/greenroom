import XCTest

/// docs/specs/crew-catalyst-sync.md K8 (crew question authors), K9.3/K9.4 (the Mac saves reactions), K10 (the Mac renames the
/// session) and stage-webrtc.md S27 (presenter status lines in the console).
final class ReactionsAndRenameTests: XCTestCase {
    private typealias R = ReactionsRules

    // MARK: K10, the Mac renames

    func testTitleToSendOnlyWhenItChanged() {
        XCTAssertNil(CoHostRules.titleToSend(name: "Stage", synced: "Stage"))
        XCTAssertNil(CoHostRules.titleToSend(name: "  Stage  ", synced: "Stage"))
        XCTAssertNil(CoHostRules.titleToSend(name: "   ", synced: "Stage"), "a blank name is not sent")
        XCTAssertEqual(CoHostRules.titleToSend(name: " Part 3 ", synced: "Stage"), "Part 3")
        XCTAssertEqual(CoHostRules.titleToSend(name: String(repeating: "a", count: 100), synced: "x")?.count, 80)
    }

    func testTitleEventNamesWhoDidIt() {
        let crew = #"{"seq":0,"type":"title","data":{"title":"Part 3","by":{"id":"c1","name":"Ravi K"}}}"#
        let c = CoHostRules.decodeHostEvent(Data(crew.utf8))?.title
        XCTAssertEqual(c, CoHostRules.TitleChange(title: "Part 3", by: "Ravi K", byHost: false))
        let mac = #"{"seq":0,"type":"title","data":{"title":"Part 3","by":{"id":"host","name":"Host"}}}"#
        XCTAssertEqual(CoHostRules.decodeHostEvent(Data(mac.utf8))?.title?.byHost, true, "the echo of the Mac's own rename is recognised")
    }

    // MARK: K9, reactions

    private let answer = #"{"buckets":[{"t":1000,"take":2.5,"counts":{"👍":3,"❤️":1}},{"t":2000,"take":null,"counts":{"👍":1}},{"t":0,"counts":{}}],"last":2000,"more":false,"open":{"t":3000,"take":12,"counts":{"🎉":2}}}"#

    func testDecodeAnswer() {
        let a = R.decodeAnswer(Data(answer.utf8))
        XCTAssertEqual(a?.buckets.map(\.t), [1000, 2000], "a bucket with no time is dropped")
        XCTAssertEqual(a?.buckets.first?.counts["👍"], 3)
        XCTAssertNil(a?.buckets.last?.take)
        XCTAssertEqual(a?.last, 2000)
        XCTAssertEqual(a?.open?.t, 3000)
        XCTAssertNil(R.decodeAnswer(Data("{}".utf8)))
    }

    func testMergeUpsertsByTAndKeepsLastTGrowing() {
        let a = R.decodeAnswer(Data(answer.utf8))!
        var f = R.merge(R.File(), buckets: a.buckets, last: a.last)
        XCTAssertEqual(f.lastT, 2000)
        f = R.merge(f, buckets: [R.Bucket(t: 1000, take: 2.5, counts: ["👍": 9])], last: 500)
        XCTAssertEqual(f.buckets.count, 2)
        XCTAssertEqual(f.buckets.first?.counts["👍"], 9, "the same t is replaced, not doubled")
        XCTAssertEqual(f.lastT, 2000, "lastT never goes back")
        f = R.merge(f, buckets: [], last: nil, open: a.open)
        XCTAssertEqual(f.buckets.map(\.t), [1000, 2000, 3000])
        XCTAssertEqual(f.lastT, 2000, "the open bucket does not move lastT")
    }

    func testFileRoundTripAndTolerance() {
        var f = R.merge(R.File(), buckets: R.decodeAnswer(Data(answer.utf8))!.buckets, last: 2000)
        f.set = R.decodeSet(["enabled": true, "emoji": ["👍", "❤️", "🎉", "😮", "👏"]])
        XCTAssertEqual(R.decode(R.encode(f)), f)
        XCTAssertEqual(R.decode(nil), R.File())
        XCTAssertEqual(R.decode(Data("{half".utf8)), R.File())
        XCTAssertNil(R.decodeSet(["enabled": true, "emoji": ["👍"]]), "exactly five emoji")
    }

    func testSummary() {
        XCTAssertNil(R.summary(R.File()))
        let f = R.merge(R.File(), buckets: R.decodeAnswer(Data(answer.utf8))!.buckets, last: 2000)
        let s = R.summary(f)
        XCTAssertEqual(s?.total, 5)
        XCTAssertEqual(s?.totals.map(\.emoji), ["👍", "❤️"])
        XCTAssertEqual(s?.totals.first?.count, 4)
        XCTAssertEqual(s?.busiestAt, 2.5)
    }

    func testReactionNudgesDecodeWithNoSeq() {
        let n = CoHostRules.decodeHostEvent(Data(#"{"seq":0,"type":"reactions","data":{}}"#.utf8))
        XCTAssertEqual(n?.payload, .reactions)
        let set = CoHostRules.decodeHostEvent(Data(#"{"seq":0,"type":"reactionSet","data":{"enabled":false,"emoji":["a","b","c","d","e"]}}"#.utf8))
        XCTAssertEqual(set?.payload, .reactionSet(R.ChosenSet(enabled: false, emoji: ["a", "b", "c", "d", "e"])))
    }

    // MARK: K8, who added a question

    func testCrewQuestionCarriesItsAuthor() {
        let json = #"{"open":true,"questions":[{"id":"1","text":"From crew","name":"","votes":0,"status":"new","created":"x","author":{"id":"c1","name":"Meera S","role":"moderator"}},{"id":"2","text":"From room","name":"Zed","votes":0,"status":"new","created":"y"}]}"#
        let l = QuestionsRules.decodeListing(Data(json.utf8))!
        XCTAssertEqual(l.questions[0].addedBy, "Meera S \u{00B7} Moderator")
        XCTAssertEqual(QuestionsRules.listName(l.questions[0]), "Added by Meera S \u{00B7} Moderator")
        XCTAssertEqual(QuestionsRules.listName(l.questions[1]), "Zed")
        let op = QuestionsRules.addedByLabel(["name": "Ravi", "role": "operator"])
        XCTAssertEqual(op, "Ravi \u{00B7} Operator")
        XCTAssertEqual(QuestionsRules.addedByLabel(["name": " "]), "")
    }

    func testCrewAuthorSurvivesTheServerForgettingIt() {
        let first = AudienceQuestion(id: "1", text: "q", name: "", votes: 0, status: .new, created: "x", addedBy: "Meera S \u{00B7} Moderator")
        let a = QuestionsRules.withCrewAuthors([first], known: [:])
        XCTAssertEqual(a.known["1"], "Meera S \u{00B7} Moderator")
        var later = first; later.addedBy = ""
        XCTAssertEqual(QuestionsRules.withCrewAuthors([later], known: a.known).list.first?.addedBy, "Meera S \u{00B7} Moderator")
    }

    // MARK: S27, console lines

    func testPresenterStatusLines() {
        XCTAssertEqual(StageConsoleRules.presenterStatusLines(projector: nil, quiet: nil), [])
        XCTAssertEqual(StageConsoleRules.presenterStatusLines(projector: ProjectorStateRules.offLine, quiet: ProjectorStateRules.quietLine),
                       [ProjectorStateRules.offLine, ProjectorStateRules.quietLine])
        XCTAssertEqual(StageConsoleRules.presenterStatusLines(projector: nil, quiet: ProjectorStateRules.quietLine), ["No new picture from the presenter for 10 s"])
    }
}
