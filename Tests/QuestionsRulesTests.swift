import XCTest

// Spec: docs/specs/stage-mode.md S9 (audience questions): ordering, what each button does, URLs, the join link,
// reading the service's JSON, retry delays, the card proportions.
final class QuestionsRulesTests: XCTestCase {
    func testCopyTextIsDigitsOnly() {
        XCTAssertEqual(QuestionsRules.copyText(code: "143 969"), "143969")
        XCTAssertEqual(QuestionsRules.copyText(code: "143969"), "143969")
    }

    func testAudienceCopyChoices() {
        XCTAssertEqual(QuestionsRules.copyChoices(.audience, code: "143 969"), [
            .init(title: "Copy code", text: "143969"),
            .init(title: "Copy link", text: QuestionsRules.serviceOrigin + "/ask/#143969")])
    }

    func testTeamCopyChoices() {
        XCTAssertEqual(QuestionsRules.copyChoices(.team, code: "375 168"), [
            .init(title: "Copy code", text: "375168"),
            .init(title: "Copy presenter link", text: QuestionsRules.serviceOrigin + "/present/#375168")])
    }

    func testCopyLabelsAndAddress() {
        XCTAssertEqual(QuestionsRules.copyAccessibilityLabel(.audience), "Copy audience code")
        XCTAssertEqual(QuestionsRules.copyAccessibilityLabel(.team), "Copy presenter code")
        XCTAssertEqual(QuestionsRules.copyAddressChoice.text, QuestionsRules.serviceOrigin)
    }

    private func q(_ id: String, votes: Int = 0, status: QuestionStatus = .new, created: String = "2026-12-15T10:00:00.000Z") -> AudienceQuestion {
        AudienceQuestion(id: id, text: "t\(id)", name: "", votes: votes, status: status, created: created)
    }

    func testTopOrdersByVotesThenNewestAndAnsweredLastHiddenGone() {
        let list = [q("1", votes: 1, created: "2026-12-15T10:01:00.000Z"), q("2", votes: 5, created: "2026-12-15T10:00:00.000Z"),
                    q("3", votes: 5, created: "2026-12-15T10:02:00.000Z"), q("4", votes: 9, status: .answered),
                    q("5", votes: 7, status: .hidden)]
        XCTAssertEqual(QuestionsRules.ordered(list, by: .top).map(\.id), ["3", "2", "1", "4"])
    }

    func testNewOrdersNewestFirst() {
        let list = [q("1", votes: 9, created: "2026-12-15T10:01:00.000Z"), q("2", created: "2026-12-15T10:05:00.000Z"), q("3", status: .answered, created: "2026-12-15T10:09:00.000Z")]
        XCTAssertEqual(QuestionsRules.ordered(list, by: .new).map(\.id), ["2", "1", "3"])
    }

    func testSwitchAndVotesShowOnlyWhenEveryoneSeesAllQuestions() {
        let on = QuestionsRules.listView(everyoneSees: true, choice: .top)
        XCTAssertEqual(on, .init(showsSwitch: true, order: .top, showsVotes: true))
        let off = QuestionsRules.listView(everyoneSees: false, choice: .top)
        XCTAssertEqual(off, .init(showsSwitch: false, order: .new, showsVotes: false), "newest first, no votes, no switch")
        XCTAssertEqual(QuestionsRules.listView(everyoneSees: true, choice: .top).order, .top, "the last choice comes back")
    }

    func testShowingReplacesTheShownOne() {
        let list = [q("1", status: .shown), q("2")]
        XCTAssertEqual(QuestionsRules.changes(.show, id: "2", in: list),
                       [QuestionStatusChange(id: "1", status: .new), QuestionStatusChange(id: "2", status: .shown)])
        XCTAssertEqual(QuestionsRules.changes(.show, id: "1", in: list), [], "already the one on screen")
        let after = QuestionsRules.applying(QuestionsRules.changes(.show, id: "2", in: list), to: list)
        XCTAssertEqual(after.filter { $0.status == .shown }.map(\.id), ["2"])
    }

    func testHideAnsweredRemoveClear() {
        let list = [q("1", status: .shown), q("2")]
        XCTAssertEqual(QuestionsRules.changes(.hide, id: "1", in: list), [QuestionStatusChange(id: "1", status: .new)])
        XCTAssertEqual(QuestionsRules.changes(.hide, id: "2", in: list), [])
        XCTAssertEqual(QuestionsRules.changes(.answered, id: "1", in: list), [QuestionStatusChange(id: "1", status: .answered)])
        XCTAssertEqual(QuestionsRules.changes(.remove, id: "2", in: list), [QuestionStatusChange(id: "2", status: .hidden)])
        XCTAssertEqual(QuestionsRules.changes(.remove, id: "nope", in: list), [])
        XCTAssertEqual(QuestionsRules.clearChanges(in: list), [QuestionStatusChange(id: "1", status: .new)])
    }

    func testShownPicksTheNewestWhenTwoHostsRaced() {
        let list = [q("1", status: .shown, created: "2026-12-15T10:00:00.000Z"), q("2", status: .shown, created: "2026-12-15T10:03:00.000Z")]
        XCTAssertEqual(QuestionsRules.shown(in: list)?.id, "2")
        XCTAssertNil(QuestionsRules.shown(in: [q("1")]))
    }

    func testShownPrefersTheLocallyPressedOneWhenSeveralAreShown() {
        let list = [q("1", status: .shown, created: "2026-12-15T10:00:00.000Z"), q("2", status: .shown, created: "2026-12-15T10:03:00.000Z")]
        XCTAssertEqual(QuestionsRules.shown(in: list, preferring: "1")?.id, "1")
        XCTAssertEqual(QuestionsRules.shown(in: list, preferring: "9")?.id, "2")
    }

    func testButtonsPerStatus() {
        XCTAssertEqual(QuestionsRules.actions(for: .new), [.show, .answered, .remove])
        XCTAssertEqual(QuestionsRules.actions(for: .shown), [.hide, .answered, .remove])
        XCTAssertEqual(QuestionsRules.actions(for: .hidden), [])
    }

    func testServerFollowsTheBuild() {
        XCTAssertEqual(QuestionsRules.origin(isDebug: false), "https://greenroom.catalystappsail.in")
        XCTAssertEqual(QuestionsRules.origin(isDebug: true), "https://greenroom-50047860247.development.catalystappsail.in")
    }

    func testURLs() {
        XCTAssertEqual(QuestionsRules.sessionURL("483920", "questions")?.absoluteString,
                       QuestionsRules.serviceOrigin + "/api/questions/session/483920/questions")
        XCTAssertEqual(QuestionsRules.statusURL("42")?.path, "/api/questions/question/42/status")
        XCTAssertTrue(QuestionsRules.url(path: ["a/b"])?.absoluteString.hasSuffix("/api/questions/a%2Fb") == true)
        XCTAssertTrue(QuestionsRules.isValidCode("483920"))
        XCTAssertFalse(QuestionsRules.isValidCode("K7P2QM"), "letter codes are gone")
        XCTAssertFalse(QuestionsRules.isValidCode("48392"))
    }

    func testJoinLinkIsOnTheOnslatePageAndTheShortAddressIsShown() {
        XCTAssertEqual(QuestionsRules.joinLink(code: "483920"), QuestionsRules.serviceOrigin + "/ask/#483920")
        XCTAssertEqual(QuestionsRules.joinAddress(code: "483920"), QuestionsRules.shortAddress + "/ask")
        XCTAssertEqual(QuestionsRules.host(ofOrigin: "https://greenroom.catalystappsail.in"), "greenroom.catalystappsail.in")
        XCTAssertEqual(QuestionsRules.host(ofOrigin: QuestionsRules.developmentOrigin), "greenroom-50047860247.development.catalystappsail.in")
        XCTAssertEqual(QuestionsRules.shortAddress, QuestionsRules.host(ofOrigin: QuestionsRules.serviceOrigin))
    }

    func testDecoding() {
        let json = #"{"open":true,"questions":[{"id":"7","text":"Why?","name":"Ana","votes":3,"status":"shown","created":"2026-12-15T10:00:00.000Z"},{"id":8,"text":"Hi","name":"","votes":0,"status":"weird","created":"x"},{"text":"no id"}]}"#
        let l = QuestionsRules.decodeListing(Data(json.utf8))
        XCTAssertEqual(l?.questions.map(\.id), ["7", "8"])
        XCTAssertEqual(l?.questions.first?.status, .shown)
        XCTAssertEqual(l?.questions.last?.status, .new)
        XCTAssertNil(QuestionsRules.decodeListing(Data("{}".utf8)))
        XCTAssertEqual(QuestionsRules.decodeSession(Data(#"{"code":"AB","hostKey":"k"}"#.utf8))?.hostKey, "k")
        XCTAssertEqual(QuestionsRules.decodeSession(Data(#"{"code":"483920","hostKey":"k","teamCode":"481903"}"#.utf8))?.teamCode, "481903")
        XCTAssertEqual(QuestionsRules.decodeSession(Data(#"{"code":"483920","hostKey":"k"}"#.utf8))?.teamCode, "483920", "an older service: one code")
        XCTAssertNil(QuestionsRules.shownTeamCode(code: "483920", teamCode: "483920"), "one code is not shown as two")
        XCTAssertEqual(QuestionsRules.shownTeamCode(code: "483920", teamCode: "481903"), "481903")
        XCTAssertEqual(QuestionsRules.presentLink(teamCode: "481903"), QuestionsRules.serviceOrigin + "/present/#481903")
        XCTAssertEqual(QuestionsRules.TeamLinkRole.allCases, [.presenter], "the crew joins by invite: no co-host code or QR")
        XCTAssertEqual(QuestionsRules.TeamLinkRole.allCases.map(\.qrButton), ["Presenter QR"])
        XCTAssertEqual(QuestionsRules.TeamLinkRole.presenter.sheetTitle, "Invite a presenter")
        XCTAssertEqual(QuestionsRules.teamLabel, "Presenter code")
        XCTAssertNil(QuestionsRules.decodeSession(Data(#"{"code":"AB"}"#.utf8)))
    }

    func testEventLinesAndRetry() {
        XCTAssertEqual(QuestionsRules.eventName(ofLine: "event: change"), "change")
        XCTAssertNil(QuestionsRules.eventName(ofLine: "data: {}"))
        XCTAssertEqual(QuestionsRules.retryDelay(failures: 0), 4)
        XCTAssertEqual(QuestionsRules.retryDelay(failures: 1), 8)
        XCTAssertEqual(QuestionsRules.retryDelay(failures: 2), 16)
        XCTAssertEqual(QuestionsRules.retryDelay(failures: 9), 30)
        XCTAssertTrue(QuestionsRules.isFatal(status: 404))
        XCTAssertFalse(QuestionsRules.isFatal(status: 500))
        XCTAssertEqual(QuestionsRules.sessionTitle("  "), "Stage")
        XCTAssertEqual(QuestionsRules.sessionTitle(" Talk "), "Talk")
    }

    func testCardLayout() {
        let size = CGSize(width: 1920, height: 1080)
        let slot = CGRect(origin: .zero, size: size)
        let join = StageCardLayout.joinRect(in: size)
        let question = StageCardLayout.questionRect(in: size, contentHeight: 100)
        XCTAssertEqual(join.midX, size.width / 2, accuracy: 0.01, "the join card is centred both ways")
        XCTAssertEqual(join.midY, size.height / 2, accuracy: 0.01)
        XCTAssertLessThan(join.height, size.height * 0.8)
        XCTAssertTrue(slot.contains(join))
        XCTAssertTrue(slot.contains(question))
        XCTAssertEqual(question.midX, size.width / 2, accuracy: 0.01)
        XCTAssertEqual(question.width, size.width * 0.64, accuracy: 0.01)
        XCTAssertEqual(question.maxY, size.height * 0.97, accuracy: 0.01, "the question card is at the top")
    }

    func testCardMessages() {
        let m = PresenterRules.cardMessage(kind: "question", card: ["text": "Why?", "name": "Ana"])
        XCTAssertTrue(m.contains(#""kind":"question""#) && m.contains(#""text":"Why?""#))
        XCTAssertTrue(PresenterRules.cardMessage(kind: "join", card: nil).contains(#""card":null"#))
        let j = PresenterRules.joinCard(.init(address: "a", code: "C", qrPNG: Data([1, 2])))
        XCTAssertEqual(j["qr"], "data:image/png;base64,AQI=")
    }

    func testQuestionsChipValue() {
        XCTAssertEqual(QuestionsRules.chipValue([]), "None yet")
        XCTAssertEqual(QuestionsRules.chipValue([q("1", status: .new), q("2", status: .answered), q("3", status: .new)]), "2 new")
        XCTAssertEqual(QuestionsRules.chipValue([q("1", status: .answered), q("2", status: .hidden)]), "2 asked")
    }

    // MARK: the room (stage-webrtc.md S12)

    func testOpenAnswerDecidesWhatTheMacDoes() {
        XCTAssertEqual(QuestionsRules.openOutcome(status: 200), .opened)
        XCTAssertEqual(QuestionsRules.openOutcome(status: 403), .newRoom)
        XCTAssertEqual(QuestionsRules.openOutcome(status: 404), .newRoom)
        XCTAssertEqual(QuestionsRules.openOutcome(status: 500), .retry)
        XCTAssertEqual(QuestionsRules.openOutcome(status: 0), .retry)
    }

    func testStoredRoomNeedsBothHalvesAndAPlausibleCode() {
        XCTAssertNotNil(QuestionsRules.storedRoom(code: "483920", hostKey: "secret"))
        XCTAssertNil(QuestionsRules.storedRoom(code: "483920", hostKey: nil))
        XCTAssertNil(QuestionsRules.storedRoom(code: "483920", hostKey: ""))
        XCTAssertNil(QuestionsRules.storedRoom(code: nil, hostKey: "secret"))
        XCTAssertNil(QuestionsRules.storedRoom(code: "k7xq", hostKey: "secret"))
    }

    func testOpenURLAndAnswer() {
        XCTAssertEqual(QuestionsRules.sessionURL("483920", "open")?.path, "/api/questions/session/483920/open")
        XCTAssertTrue(QuestionsRules.decodeOpen(Data(#"{"open":true,"openedAt":5}"#.utf8)))
        XCTAssertFalse(QuestionsRules.decodeOpen(Data("{}".utf8)))
    }

    func testRoomKeysAreTwoDistinctNames() {
        XCTAssertNotEqual(QuestionsRules.roomCodeKey, QuestionsRules.roomHostKeyKey)
    }

    func testStartFreshWords() {
        XCTAssertEqual(QuestionsRules.startFreshTitle, "Start fresh")
        XCTAssertEqual(QuestionsRules.startFreshHelp, "Clears the list for a new talk. The code stays the same.")
    }

    // Spec: stage-mode S14.7 (no questions until the session starts)

    func testBeforeTheSessionStartsTheListAndStartFreshAreHidden() {
        XCTAssertEqual(QuestionsRules.waitingText, "Questions open when the session starts.")
        XCTAssertFalse(QuestionsRules.showsList(sessionStarted: false))
        XCTAssertFalse(QuestionsRules.showsStartFresh(sessionStarted: false))
        XCTAssertTrue(QuestionsRules.showsList(sessionStarted: true))
        XCTAssertTrue(QuestionsRules.showsStartFresh(sessionStarted: true))
    }

    func testAStoredRoomIsCheckedWithoutOpeningIt() {
        XCTAssertEqual(QuestionsRules.checkOutcome(status: 200), .usable)
        XCTAssertEqual(QuestionsRules.checkOutcome(status: 403), .newRoom)
        XCTAssertEqual(QuestionsRules.checkOutcome(status: 404), .newRoom)
        XCTAssertEqual(QuestionsRules.checkOutcome(status: 500), .retry)
        XCTAssertEqual(QuestionsRules.checkOutcome(status: 0), .retry)
    }

    // MARK: S9.10 questions the host or a co-host adds

    func testCleanQuestionIgnoresEmptyAndCollapsesSpaces() {
        XCTAssertEqual(QuestionsRules.cleanQuestion(""), .empty)
        XCTAssertEqual(QuestionsRules.cleanQuestion("  \n\t "), .empty)
        XCTAssertEqual(QuestionsRules.cleanQuestion("  What   is\u{0007} this? \n"), .ok("What is this?"))
    }

    func testCleanQuestionHasTheAudienceLimit() {
        XCTAssertEqual(QuestionsRules.maxQuestionLength, 280)
        XCTAssertEqual(QuestionsRules.cleanQuestion(String(repeating: "a", count: 280)), .ok(String(repeating: "a", count: 280)))
        XCTAssertEqual(QuestionsRules.cleanQuestion(String(repeating: "a", count: 281)), .tooLong)
    }

    func testAuthorsAndTheNameShownInTheList() {
        XCTAssertEqual(QuestionsRules.author(coHostName: nil), "Host")
        XCTAssertEqual(QuestionsRules.author(coHostName: " Ravi "), "Ravi")
        XCTAssertEqual(QuestionsRules.author(coHostName: "  "), "Co-host")
        var mine = q("1"); mine.author = "Host"
        var audience = q("2"); audience = AudienceQuestion(id: "2", text: "t", name: "Mia", votes: 0, status: .new, created: "")
        XCTAssertEqual(QuestionsRules.listName(mine), "Host")
        XCTAssertEqual(QuestionsRules.listName(audience), "Mia")
        let merged = QuestionsRules.withAuthors([q("1"), q("2")], ["1": "Ravi"])
        XCTAssertEqual(merged.map(\.author), ["Ravi", ""])
        XCTAssertEqual(merged[0].name, "", "never a name on the card")
    }

    func testAddBodyAndOutcome() {
        let id = QuestionsRules.hostDeviceId("ABCD-EF01")
        XCTAssertTrue((8...64).contains(id.count))
        let create = QuestionsRules.createBody(title: "Talk")
        XCTAssertEqual(create["teamCode"] as? Bool, true, "the service gives two codes only with this flag")
        XCTAssertEqual(create["title"] as? String, "Talk")
        XCTAssertEqual(QuestionsRules.addBody(text: "Hi", deviceId: id), ["text": "Hi", "name": "", "deviceId": id])
        XCTAssertEqual(QuestionsRules.addBody(text: "Hi", deviceId: id, name: "Mira"), ["text": "Hi", "name": "Mira", "deviceId": id])
        XCTAssertEqual(QuestionsRules.askerName("  Mira\n K  "), "Mira K")
        XCTAssertEqual(QuestionsRules.askerName(String(repeating: "a", count: 60)).count, 40)
        XCTAssertEqual(QuestionsRules.askerName(String(repeating: "\u{1F600}", count: 30)).utf16.count, 40, "whole characters, as the service counts")
        for recording in [false, true] {
            XCTAssertEqual(QuestionsRules.takesChatQuestion(sessionStarted: true, takesAnytime: false, asking: true, recording: recording), recording)
            XCTAssertTrue(QuestionsRules.takesChatQuestion(sessionStarted: true, takesAnytime: true, asking: true, recording: recording), "before Record too")
            XCTAssertFalse(QuestionsRules.takesChatQuestion(sessionStarted: false, takesAnytime: true, asking: true, recording: recording))
        }
        XCTAssertFalse(QuestionsRules.takesChatQuestion(sessionStarted: true, takesAnytime: true, asking: false, recording: false), "Questions off")
        XCTAssertFalse(QuestionsRules.takesChatQuestion(sessionStarted: true, takesAnytime: false, asking: false, recording: true), "Questions off in a take")
        XCTAssertEqual(QuestionsRules.decodeCreatedId(Data(#"{"id":"123456"}"#.utf8)), "123456")
        XCTAssertNil(QuestionsRules.decodeCreatedId(Data("{}".utf8)))
        XCTAssertNil(QuestionsRules.addOutcome(status: 201))
        XCTAssertEqual(QuestionsRules.addOutcome(status: 409), QuestionsRules.addNotOpen)
        XCTAssertEqual(QuestionsRules.addOutcome(status: 500), QuestionsRules.addFailed)
    }

    // MARK: S9.11 private questions, un-vote, private replies

    func testListingReadsTheSettingAndTheReply() {
        let json = #"{"open":true,"everyoneSees":true,"questions":[{"id":"1","text":"a","name":"","votes":0,"status":"new","created":"x","reply":"Thanks"}]}"#
        let l = QuestionsRules.decodeListing(Data(json.utf8))
        XCTAssertEqual(l?.everyoneSees, true)
        XCTAssertEqual(l?.questions.first?.reply, "Thanks")
        let old = QuestionsRules.decodeListing(Data(#"{"questions":[]}"#.utf8))
        XCTAssertEqual(old?.everyoneSees, false, "private unless the service says so")
    }

    func testCleanReplyAllowsEmptyToTakeItBack() {
        XCTAssertEqual(QuestionsRules.cleanReply("   "), .ok(""))
        XCTAssertEqual(QuestionsRules.cleanReply(" Thanks,\n  soon "), .ok("Thanks, soon"))
        XCTAssertEqual(QuestionsRules.cleanReply(String(repeating: "a", count: 501)), .tooLong)
        XCTAssertEqual(QuestionsRules.cleanReply(String(repeating: "a", count: 500)), .ok(String(repeating: "a", count: 500)))
    }

    func testEditRequestAndHelpers() {
        XCTAssertEqual(QuestionsRules.editURL("123456")?.path, "/api/questions/question/123456/edit")
        XCTAssertEqual(QuestionsRules.editBody("Hi")["text"] as? String, "Hi")
        XCTAssertEqual(QuestionsRules.cleanQuestion("  Fixed\n words "), .ok("Fixed words"))
        let old = [AudienceQuestion(id: "1", text: "Teh", name: "", votes: 0, status: .new, created: "a"),
                   AudienceQuestion(id: "2", text: "Same", name: "", votes: 0, status: .new, created: "b")]
        var new = old
        new = QuestionsRules.editing(id: "1", to: "The", in: new)
        XCTAssertEqual(new.map(\.text), ["The", "Same"])
        XCTAssertEqual(QuestionsRules.editedIDs(from: old, to: new), ["1"])
        XCTAssertEqual(QuestionsRules.markingEdited(new, ["1"]).map(\.edited), [true, false])
    }

    func testReplyAndSettingsRequests() {
        XCTAssertEqual(QuestionsRules.replyURL("123456")?.path, "/api/questions/question/123456/reply")
        XCTAssertEqual(QuestionsRules.settingsURL("483920")?.path, "/api/questions/session/483920/settings")
        XCTAssertEqual(QuestionsRules.settingsBody(everyoneSees: true)["everyoneSees"] as? Bool, true)
        XCTAssertEqual(QuestionsRules.repliedLine("Hi"), "Replied: Hi")
    }

    // MARK: question row: one main button, the rest in a menu

    func testRowShowsOneMainActionAndMovesTheRestIntoTheMenu() {
        XCTAssertEqual(QuestionsRules.rowActions(for: .new).primary, .show)
        XCTAssertEqual(QuestionsRules.rowActions(for: .new).menu, [.answered, .remove])
        XCTAssertEqual(QuestionsRules.rowActions(for: .shown).primary, .hide)
        XCTAssertEqual(QuestionsRules.rowActions(for: .shown).menu, [.answered, .remove])
        XCTAssertEqual(QuestionsRules.rowActions(for: .answered).primary, .show)
        XCTAssertEqual(QuestionsRules.rowActions(for: .answered).menu, [.remove])
        XCTAssertNil(QuestionsRules.rowActions(for: .hidden).primary)
        XCTAssertEqual(QuestionsRules.rowActions(for: .hidden).menu, [])
        for s in [QuestionStatus.new, .shown, .answered, .hidden] {
            let r = QuestionsRules.rowActions(for: s)
            XCTAssertEqual((r.primary.map { [$0] } ?? []) + r.menu, QuestionsRules.actions(for: s), "nothing lost")
        }
    }

    func testNewCodeIsTheTeamCodeOfTheSameSession() {
        XCTAssertEqual(QuestionsRules.teamCodeURL("483920")?.path, "/api/questions/session/483920/team-code")
        XCTAssertEqual(QuestionsRules.decodeTeamCode(Data(#"{"teamCode":"481903"}"#.utf8)), "481903")
        XCTAssertNil(QuestionsRules.decodeTeamCode(Data(#"{"teamCode":"x"}"#.utf8)))
        XCTAssertTrue(StageKnockRules.renewMessage.contains("stay"), "people already let in stay")
    }

    func testNewTeamCodeKeepsWhoIsAlreadyIn() {
        XCTAssertEqual(QuestionsRules.teamCodeChange(heldKey: "k", heldCode: "111111", nowKey: "k", nowCode: "222222"), .followInPlace)
        XCTAssertEqual(QuestionsRules.teamCodeChange(heldKey: "k", heldCode: "111111", nowKey: "k", nowCode: "111111"), .none)
        XCTAssertEqual(QuestionsRules.teamCodeChange(heldKey: "k", heldCode: "111111", nowKey: "other", nowCode: "222222"), .restart, "a different session")
        XCTAssertEqual(QuestionsRules.teamCodeChange(heldKey: nil, heldCode: nil, nowKey: "k", nowCode: "222222"), .restart)
    }

    func testALongAddressShrinksToTheCardAndAShortOneDoesNot() {
        XCTAssertEqual(StageCardLayout.fit(needs: 200, room: 400), 1)
        XCTAssertEqual(StageCardLayout.fit(needs: 400, room: 400), 1)
        let scale = StageCardLayout.fit(needs: 800, room: 400)
        XCTAssertLessThanOrEqual(800 * scale, 400)
        XCTAssertGreaterThan(800 * scale, 390)
        XCTAssertEqual(StageCardLayout.fit(needs: 10, room: 0), 1)
    }

    func testAQuestionDimsThePictureLikeTheJoinCardOnceAndWithNoBlinkBetweenQuestions() {
        let full = StageCardLayout.scrimAlpha
        XCTAssertEqual(StageCardLayout.scrim(cardAlphas: []), 0)
        XCTAssertEqual(StageCardLayout.scrim(cardAlphas: [1]), full)
        XCTAssertEqual(StageCardLayout.scrim(cardAlphas: [1, 1]), full, "a question and the join card together: not darker")
        XCTAssertEqual(StageCardLayout.scrim(cardAlphas: [0.5, 0.5]), full, accuracy: 0.0001, "one question crossing into the next")
        XCTAssertEqual(StageCardLayout.scrim(cardAlphas: [0.4]), full * 0.4, accuracy: 0.0001, "it comes in with the card")
    }

    // MARK: a change of network (stage-mode S18)

    func testANetworkChangeStartsTheBackoffOver() {
        XCTAssertEqual(QuestionsRules.failuresAfterNetworkChange(4, reconnects: true), 0)
        XCTAssertEqual(QuestionsRules.failuresAfterNetworkChange(4, reconnects: false), 4)
    }

    func testAHungStreamIsCutWellBeforeAnHour() {
        // The service beats every 20 s: the cut-off is above that, and far below the hour a hung stream used to cost.
        XCTAssertGreaterThan(QuestionsRules.streamIdleTimeout, 20)
        XCTAssertLessThanOrEqual(QuestionsRules.streamIdleTimeout, 60)
    }
}
