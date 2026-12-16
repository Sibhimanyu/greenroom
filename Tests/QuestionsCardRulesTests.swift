import XCTest

// Spec: stage-questions Q1 (the flow) and Q4 (the card): piles, the On screen row, order, buttons, answered words, undo.

private func q(_ id: String, _ status: QuestionStatus = .new, votes: Int = 0, created: String? = nil, text: String? = nil,
               name: String = "", author: String = "", reply: String = "") -> AudienceQuestion {
    AudienceQuestion(id: id, text: text ?? "Question \(id)", name: name, votes: votes, status: status,
                     created: created ?? "2026-12-16T10:0\(id)", author: author, reply: reply)
}

private let now = ISO8601DateFormatter().date(from: "2026-12-16T10:30:00Z")!
private let utc = TimeZone(identifier: "UTC")!
private let us = Locale(identifier: "en_US")

private func card(_ all: [AudienceQuestion], everyone: Bool = false, choice: QuestionOrder = .top,
                  moments: QuestionMoments = QuestionMoments(), viewer: String? = "Host") -> QuestionsCardRules.Card {
    QuestionsCardRules.card(all, everyoneSees: everyone, choice: choice, moments: moments, now: now, viewer: viewer, locale: us, zone: utc)
}

final class QuestionsCardRulesTests: XCTestCase {

    // Q1.4, Q4.3: Open is new plus shown; Answered is answered; deleted is neither.
    func testPileCounts() {
        let c = card([q("1"), q("2", .shown), q("3", .answered), q("4", .hidden), q("5")])
        XCTAssertEqual(c.openCount, 3)
        XCTAssertEqual(c.answeredCount, 1)
        XCTAssertEqual(c.switchTitle(.open), "Open 3")
        XCTAssertEqual(c.switchTitle(.answered), "Answered 1")
    }

    // Q4.4: the one on screen is its own row, not among the other Open rows.
    func testOnScreenRowIsPinnedAndLeftOutOfOpen() {
        let c = card([q("1"), q("2", .shown), q("3")])
        XCTAssertEqual(c.onScreen?.id, "2")
        XCTAssertEqual(c.open.map(\.id), ["3", "1"])
        XCTAssertEqual(c.onScreen?.buttons.map(\.title), ["Answered", "Hide", "Edit"])
        XCTAssertEqual(c.onScreen?.buttons.first?.control, .action(.answered))
        XCTAssertTrue(c.onScreen?.buttons.first?.prominent == true)
        XCTAssertEqual(c.onScreen?.buttons.map(\.control), [.action(.answered), .action(.hide), .edit])
        XCTAssertTrue(c.onScreen?.menu.isEmpty == true)
    }

    func testNothingOnScreenWhenNothingIsShown() {
        XCTAssertNil(card([q("1")]).onScreen)
    }

    func testHowLongItHasBeenUp() {
        var m = QuestionMoments()
        m.shownSince["2"] = now.addingTimeInterval(-125)
        XCTAssertEqual(card([q("2", .shown)], moments: m).onScreen?.meta, "up 2 min")
        XCTAssertEqual(card([q("2", .shown)]).onScreen?.meta, "")
    }

    // Q1 table: Open row.
    func testOpenRowButtons() {
        let row = card([q("1")]).open[0]
        XCTAssertEqual(row.buttons.map(\.title), ["Show", "Reply", "Edit"])
        XCTAssertEqual(row.buttons.map(\.control), [.action(.show), .reply, .edit])
        XCTAssertTrue(row.buttons[0].prominent)
        XCTAssertEqual(row.menu.map(\.title), ["Mark answered", "Delete"])
        XCTAssertEqual(row.menu.map(\.control), [.action(.answered), .action(.remove)])
    }

    func testReplyButtonSaysEditOnceThereIsAReply() {
        let row = card([q("1", reply: "Thanks")]).open[0]
        XCTAssertEqual(row.buttons[1].title, QuestionsRules.editReplyTitle)
        XCTAssertEqual(row.reply, "Thanks")
    }

    // Q1.9: the words can be edited; a row whose words changed says so.
    func testEveryRowCanBeEditedAndShowsEditedOnlyWhenChanged() {
        XCTAssertEqual(card([q("1", .shown)]).onScreen?.buttons.last?.control, .edit)
        XCTAssertEqual(card([q("1")]).open[0].buttons.last?.title, QuestionsRules.editTitle)
        XCTAssertTrue(card([q("1", .answered)]).answered[0].menu.contains { $0.control == .edit })
        var changed = q("1"); changed.edited = true
        XCTAssertTrue(card([changed]).open[0].edited)
        XCTAssertFalse(card([q("2")]).open[0].edited)
    }

    // Q1 table: Answered row.
    func testAnsweredRowIsQuietWithReopenShowAgainDelete() {
        let row = card([q("1", .answered)]).answered[0]
        XCTAssertTrue(row.buttons.isEmpty)
        XCTAssertEqual(row.menu.map(\.title), ["Edit", "Reopen", "Show again", "Delete"])
        XCTAssertEqual(row.menu.map(\.control), [.edit, .action(.reopen), .action(.show), .action(.remove)])
    }

    // Q4.7
    func testOpenIsNewestFirstWhileVotesAreOff() {
        let all = [q("1", votes: 9, created: "2026-12-16T10:01:00Z"), q("2", votes: 0, created: "2026-12-16T10:03:00Z"), q("3", votes: 5, created: "2026-12-16T10:02:00Z")]
        let c = card(all, everyone: false, choice: .top)
        XCTAssertEqual(c.open.map(\.id), ["2", "3", "1"])
        XCTAssertFalse(c.showsSwitch)
        XCTAssertFalse(c.showsVotes)
        XCTAssertEqual(c.open[0].meta.contains("vote"), false)
    }

    func testOpenIsByVotesOnlyWhileEveryoneSeesAndTopIsChosen() {
        let all = [q("1", votes: 9, created: "2026-12-16T10:01:00Z"), q("2", votes: 0, created: "2026-12-16T10:03:00Z"), q("3", votes: 5, created: "2026-12-16T10:02:00Z")]
        let top = card(all, everyone: true, choice: .top)
        XCTAssertEqual(top.open.map(\.id), ["1", "3", "2"])
        XCTAssertTrue(top.showsSwitch)
        XCTAssertTrue(top.open[0].meta.contains("9 votes"))
        XCTAssertEqual(card(all, everyone: true, choice: .new).open.map(\.id), ["2", "3", "1"])
    }

    func testVotesTieGoesToTheNewest() {
        let all = [q("1", votes: 2, created: "2026-12-16T10:01:00Z"), q("2", votes: 2, created: "2026-12-16T10:02:00Z")]
        XCTAssertEqual(card(all, everyone: true, choice: .top).open.map(\.id), ["2", "1"])
    }

    func testAnsweredIsLatestAnsweredFirst() {
        var m = QuestionMoments()
        m.answered["1"] = AnsweredMoment(at: now.addingTimeInterval(-300), take: 10)
        m.answered["2"] = AnsweredMoment(at: now.addingTimeInterval(-60), take: 250)
        let c = card([q("1", .answered), q("2", .answered), q("3", .answered)], moments: m)
        XCTAssertEqual(c.answered.map(\.id), ["2", "1", "3"], "one the Mac did not see happen goes last")
    }

    // Q4.6
    func testAnsweredWordsUseRecordingTimeOrTimeOfDay() {
        XCTAssertEqual(QuestionsCardRules.answeredLabel(AnsweredMoment(at: now, take: 768)), "Answered 12:48")
        XCTAssertEqual(QuestionsCardRules.answeredLabel(AnsweredMoment(at: now, take: 3723)), "Answered 1:02:03")
        let tod = QuestionsCardRules.answeredLabel(AnsweredMoment(at: now, take: nil), locale: us, zone: utc)
        XCTAssertTrue(tod.hasPrefix("Answered 10:30") && tod.hasSuffix("AM"), tod)   // macOS puts a narrow space before AM
        XCTAssertEqual(QuestionsCardRules.answeredLabel(nil), "Answered")
        var m = QuestionMoments()
        m.answered["1"] = AnsweredMoment(at: now, take: 768)
        XCTAssertEqual(card([q("1", .answered, name: "Maya")], moments: m).answered[0].meta, "Maya \u{00B7} Answered 12:48")
    }

    func testClockMatchesTheQuestionLogsWords() {
        for s in [0.0, 59, 60, 768, 3600, 3723] { XCTAssertEqual(QuestionsCardRules.clock(s), QuestionWords.clock(s)) }
    }

    // Q4.2, Q4.5
    func testTheHostsOwnQuestionsSayYou() {
        let c = card([q("1", author: "Host"), q("2", author: "Ravi"), q("3", name: "Maya")])
        XCTAssertEqual(c.open.map { $0.meta.components(separatedBy: " \u{00B7} ")[0] }, ["Maya", "Ravi", "You"])
        XCTAssertTrue(card([q("1", author: "Host")], viewer: nil).open[0].meta.hasPrefix("Host"))
    }

    func testAskedAgo() {
        XCTAssertEqual(QuestionsCardRules.ago(created: "2026-12-16T10:29:40Z", now: now), "just now")
        XCTAssertEqual(QuestionsCardRules.ago(created: "2026-12-16T10:27:00Z", now: now), "3 min ago")
        XCTAssertEqual(QuestionsCardRules.ago(created: "2026-12-16T08:29:00.123Z", now: now), "2 h ago")
        XCTAssertEqual(QuestionsCardRules.ago(created: "2026-12-14T10:30:00Z", now: now), "2 d ago")
        XCTAssertEqual(QuestionsCardRules.ago(created: "nonsense", now: now), "")
    }

    func testLongTextIsMarked() {
        let long = String(repeating: "word ", count: 40)
        let c = card([q("1", text: long), q("2", text: "Short?")])
        XCTAssertTrue(c.open.first { $0.id == "1" }!.isLong)
        XCTAssertFalse(c.open.first { $0.id == "2" }!.isLong)
    }

    // Q1.1, Q1.3 and the buttons' effects, through the one `changes` rule.
    func testShowingAnotherPutsTheFirstBackInOpenNotAnswered() {
        let all = [q("1", .shown), q("2")]
        XCTAssertEqual(QuestionsRules.changes(.show, id: "2", in: all),
                       [QuestionStatusChange(id: "1", status: .new), QuestionStatusChange(id: "2", status: .shown)])
    }

    func testAnsweredOnTheOnScreenRowMovesItToAnswered() {
        XCTAssertEqual(QuestionsRules.changes(.answered, id: "1", in: [q("1", .shown)]), [QuestionStatusChange(id: "1", status: .answered)])
    }

    func testHideGoesBackToOpen() {
        XCTAssertEqual(QuestionsRules.changes(.hide, id: "1", in: [q("1", .shown)]), [QuestionStatusChange(id: "1", status: .new)])
    }

    func testReopenAndShowAgainFromAnswered() {
        let all = [q("1", .answered), q("2", .shown)]
        XCTAssertEqual(QuestionsRules.changes(.reopen, id: "1", in: all), [QuestionStatusChange(id: "1", status: .new)])
        XCTAssertEqual(QuestionsRules.changes(.show, id: "1", in: all),
                       [QuestionStatusChange(id: "2", status: .new), QuestionStatusChange(id: "1", status: .shown)])
        XCTAssertEqual(QuestionsRules.changes(.reopen, id: "2", in: all), [], "only an answered one is reopened")
    }

    func testDeleteThenRestoreBringsItBackToOpen() {
        XCTAssertEqual(QuestionsRules.changes(.remove, id: "1", in: [q("1")]), [QuestionStatusChange(id: "1", status: .hidden)])
        XCTAssertEqual(QuestionsRules.changes(.restore, id: "1", in: [q("1", .hidden)]), [QuestionStatusChange(id: "1", status: .new)])
        XCTAssertEqual(QuestionsRules.changes(.restore, id: "1", in: [q("1")]), [])
    }

    // Q1.2
    func testUndoIsOfferedForAboutFiveSeconds() {
        let u = QuestionsCardRules.undo(afterDeleting: "1", in: [q("1")], now: now)
        XCTAssertEqual(u?.id, "1")
        XCTAssertTrue(u!.isLive(at: now.addingTimeInterval(4.9)))
        XCTAssertFalse(u!.isLive(at: now.addingTimeInterval(5)))
        XCTAssertNil(QuestionsCardRules.undo(afterDeleting: "9", in: [q("1")], now: now))
    }

    func testEmptyWords() {
        XCTAssertEqual(QuestionsCardRules.emptyText(.open, total: 0), "No questions yet.")
        XCTAssertEqual(QuestionsCardRules.emptyText(.open, total: 3), "No open questions.")
        XCTAssertEqual(QuestionsCardRules.emptyText(.answered, total: 3), "Nothing answered yet.")
    }

    // The answered moment and the time on screen: what the Mac saw change.
    func testMomentsAreStampedWhenAQuestionBecomesAnswered() {
        var m = QuestionMoments()
        m.observe(from: [q("1", .shown)], to: [q("1", .answered)], take: 768, now: now)
        XCTAssertEqual(m.answered["1"], AnsweredMoment(at: now, take: 768))
        XCTAssertNil(m.shownSince["1"])
        // The same list again keeps the first moment.
        m.observe(from: [q("1", .answered)], to: [q("1", .answered)], take: 900, now: now.addingTimeInterval(60))
        XCTAssertEqual(m.answered["1"]?.take, 768)
    }

    func testAQuestionAlreadyAnsweredWhenFirstSeenHasNoMoment() {
        var m = QuestionMoments()
        m.observe(from: [], to: [q("1", .answered)], take: nil, now: now)
        XCTAssertNil(m.answered["1"])
    }

    func testReopenedThenAnsweredAgainTakesTheNewMoment() {
        var m = QuestionMoments()
        m.observe(from: [q("1")], to: [q("1", .answered)], take: nil, now: now)
        m.observe(from: [q("1", .answered)], to: [q("1")], take: nil, now: now)
        XCTAssertNil(m.answered["1"])
        m.observe(from: [q("1")], to: [q("1", .answered)], take: 5, now: now.addingTimeInterval(9))
        XCTAssertEqual(m.answered["1"], AnsweredMoment(at: now.addingTimeInterval(9), take: 5))
    }

    func testShownSinceStartsWhenSeenOnScreenAndStaysWhileItIs() {
        var m = QuestionMoments()
        m.observe(from: [q("1")], to: [q("1", .shown)], take: nil, now: now)
        m.observe(from: [q("1", .shown)], to: [q("1", .shown)], take: nil, now: now.addingTimeInterval(30))
        XCTAssertEqual(m.shownSince["1"], now)
        m.observe(from: [q("1", .shown)], to: [q("1")], take: nil, now: now.addingTimeInterval(40))
        XCTAssertTrue(m.shownSince.isEmpty)
    }

    func testGoneQuestionsLoseTheirMoments() {
        var m = QuestionMoments()
        m.observe(from: [q("1")], to: [q("1", .answered)], take: nil, now: now)
        m.observe(from: [q("1", .answered)], to: [], take: nil, now: now)
        XCTAssertTrue(m.answered.isEmpty)
    }
}
