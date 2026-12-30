import XCTest

/// Someone to help, invited by email: the page's button, choices and lines, and the room's account row.
final class RoomHelperTests: XCTestCase {

    func testEachRoleIsTheServicesRole() {
        XCTAssertEqual(RoomHelperRules.role(canRun: false, runTaken: nil), CrewInviteRules.roleModerator)
        XCTAssertEqual(RoomHelperRules.role(canRun: true, runTaken: nil), CrewInviteRules.roleOperator)
        XCTAssertNil(RoomHelperRules.runTaken(operatorsHere: 1))
        XCTAssertNotNil(RoomHelperRules.runTaken(operatorsHere: 2))
        XCTAssertEqual(RoomHelperRules.seats, CoHostRules.maxOperators)
        XCTAssertEqual(RoomRole.allCases.map(\.word), ["Participant", "Presenter", "Moderator", "Operator"])
        XCTAssertEqual(RoomRole.allCases.map(\.runsIt), [false, false, true, true], "only these two run the room")
        XCTAssertEqual(RoomAddPanel.operatorRole.title, "Invite an operator")
        XCTAssertEqual(RoomAddPanel.choose.title, "Who do you want to add?")
    }

    private let invites = [
        RoomHelperInvite(id: "1", email: "a@x.com"),
        RoomHelperInvite(id: "2", email: "b@x.com", name: "Bea", canRun: true, state: "joined"),
        RoomHelperInvite(id: "3", email: "c@x.com", notEmailed: true, link: "https://example.com/i"),
        RoomHelperInvite(id: "4", email: "d@x.com", state: "revoked"),
        RoomHelperInvite(id: "5", email: "e@x.com", state: "expired"),
        RoomHelperInvite(id: "6", email: "f@x.com", canRun: true, notEmailed: true),
    ]

    func testSendingEmptiesTheFieldAndTheRowIsThereAtOnce() {
        var state = RoomHelperState()
        XCTAssertEqual(state.send("new@x.com", to: ["new@x.com"], invites: invites), ["new@x.com"])
        XCTAssertEqual(state.draft, "")
        let row = RoomHelperRules.rows(invites, state: state).last
        XCTAssertEqual(row?.status, "Sending\u{2026}")
        XCTAssertEqual(row?.menu, [], "nothing works until it has gone or failed")
        XCTAssertEqual(state.send("new@x.com", to: ["new@x.com"], invites: invites), [], "never twice")
    }

    func testAFailedOneKeepsItsRowAndCanBeSentAgain() {
        var state = RoomHelperState()
        _ = state.send("a1@x.com b1@x.com", to: ["a1@x.com", "b1@x.com"], invites: [])
        state.finished(asked: ["a1@x.com", "b1@x.com"], failed: ["b1@x.com"])
        let rows = RoomHelperRules.rows([], state: state)
        XCTAssertEqual(rows.map(\.who), ["b1@x.com"])
        XCTAssertEqual(rows[0].status, "Email not sent")
        XCTAssertEqual(rows[0].menu, [.sendAgain, .withdraw])
        XCTAssertTrue(rows[0].offersSendAgain)
        XCTAssertEqual(state.send("b1@x.com", to: ["b1@x.com"], invites: []), ["b1@x.com"])
    }

    func testTheSameEmailAgainOrSomeoneInTheRoom() {
        var state = RoomHelperState()
        XCTAssertEqual(state.send("A@x.com", to: ["A@x.com"], invites: invites), [])
        XCTAssertEqual(state.draft, "")
        let row = RoomHelperRules.rows(invites, state: state)[0]
        XCTAssertEqual(row.note, "Already invited")
        XCTAssertTrue(row.offersSendAgain)
        XCTAssertEqual(state.send("b@x.com", to: ["b@x.com"], invites: invites), [])
        XCTAssertEqual(state.problem, "b@x.com is already in the room.")
        XCTAssertEqual(state.draft, "b@x.com", "what was typed stays")
        XCTAssertEqual(state.send("d@x.com", to: ["d@x.com"], invites: invites), ["d@x.com"], "withdrawn may be asked again")
    }

    func testEachPendingPersonsLine() {
        var state = RoomHelperState()
        state.copied = "3"
        let rows = RoomHelperRules.rows(invites, state: state)
        XCTAssertEqual(rows.map(\.who), ["a@x.com", "c@x.com", "e@x.com", "f@x.com"], "joined and withdrawn are not pending")
        XCTAssertEqual(rows.map(\.status), ["Not joined yet", "Email not sent", "Link ran out", "Email not sent"])
        XCTAssertEqual(rows.map(\.canCopy), [false, true, false, false])
        XCTAssertTrue(rows[1].copied)
        XCTAssertEqual(rows.map(\.offersSendAgain), [false, true, true, true])
        XCTAssertEqual(rows[0].menu, [.sendAgain, .letRun, .withdraw])
        XCTAssertEqual(rows[2].menu, [.sendAgain, .remove])
        XCTAssertEqual(rows[3].menu, [.sendAgain, .onlyQuestions, .withdraw])
        XCTAssertEqual(rows.map(\.can), ["Moderator", "Moderator", "Moderator", "Operator"])
        XCTAssertEqual(RoomHelperRules.rows(invites, runTaken: "taken")[0].runTaken, "taken", "offered, and says why it can\u{2019}t")
    }

    func testAfterSendingAgainItWaitsAMinuteAndWithdrawnIsGoneAtOnce() {
        var state = RoomHelperState()
        let now = Date()
        state.sentAt["1"] = now
        state.notes["1"] = RoomHelperRules.saidSentAgain
        XCTAssertEqual(RoomHelperRules.rows(invites, state: state, now: now)[0].menu, [.withdraw])
        XCTAssertEqual(RoomHelperRules.rows(invites, state: state, now: now.addingTimeInterval(61))[0].menu,
                       [.sendAgain, .letRun, .withdraw])
        state.resending = ["3"]
        XCTAssertEqual(RoomHelperRules.rows(invites, state: state)[1].menu, [])
        state.withdrawing = ["1"]
        XCTAssertEqual(RoomHelperRules.rows(invites, state: state).first?.who, "c@x.com")
        XCTAssertTrue(RoomHelperRules.isWaiting(invites))
        XCTAssertFalse(RoomHelperRules.isWaiting([invites[1], invites[4]]))
    }

    func testOnlyTheServicesWaitIsSaidInItsWords() {
        let wait = "Sent a moment ago. You can send it again in 40 seconds."
        XCTAssertEqual(RoomHelperRules.notSentAgainWords(wait), wait)
        XCTAssertEqual(RoomHelperRules.notSentAgainWords("This session is over."), RoomHelperRules.notSentAgain)
        XCTAssertEqual(RoomHelperRules.notSentAgainWords(nil), RoomHelperRules.notSentAgain)
    }

    func testNothingSaidUsesWordsAPersonShouldNotSee() {
        let words = RoomRole.allCases.flatMap { [$0.word, $0.line, $0.invite, $0.happens] }
            + [RoomHelperRules.placeholder, RoomHelperRules.seatsTaken, RoomHelperRules.typeAnEmail,
               RoomHelperRules.alreadyInvited, RoomHelperRules.alreadyHere(["a@x.com"]), RoomHelperRules.notJoined,
               RoomHelperRules.notEmailed, RoomHelperRules.notChanged, RoomGuestMailRules.mailApp]
        // A participant joins in Zoom, and adding one says so. Nobody else's words do.
        let participant = [RoomRole.participant.word, RoomRole.participant.line,
                           RoomRole.participant.invite, RoomRole.participant.happens]
        for line in words {
            for banned in ["crew", "session", "zoom", "guest", "helper", "can run", "co-host"] {
                if banned == "zoom", participant.contains(line) { continue }
                XCTAssertFalse(line.lowercased().contains(banned), "\(line): \(banned)")
            }
        }
    }

    // MARK: Guests

    func testAGuestsRowSaysOnlyWhatIsKnown() {
        var state = RoomGuestMailState()
        XCTAssertEqual(state.send("a@x.com, b@x.com", to: ["a@x.com", "b@x.com"]), ["a@x.com", "b@x.com"])
        XCTAssertEqual(state.draft, "")
        XCTAssertEqual(RoomGuestMailRules.rows(state).map(\.status), ["Sending\u{2026}", "Sending\u{2026}"])
        let now = Date()
        state.finished("a@x.com", .sent, now: now)
        state.finished("b@x.com", .failed(nil))
        let rows = RoomGuestMailRules.rows(state, now: now)
        XCTAssertEqual(rows.map(\.status), ["Invited", "Email not sent"])
        XCTAssertEqual(rows[0].menu, [.copyLink, .remove], "it waits a minute before sending again")
        XCTAssertEqual(rows[1].menu, [.sendAgain, .copyLink, .remove])
        XCTAssertEqual(rows.map(\.canCopy), [false, true])
        XCTAssertEqual(rows.map(\.id), ["participant:a@x.com", "participant:b@x.com"])
        XCTAssertEqual(state.send("A@x.com", to: ["A@x.com"]), [])
        XCTAssertEqual(RoomGuestMailRules.rows(state, now: now)[0].note, "Already invited")
        XCTAssertEqual(state.send("b@x.com", to: ["b@x.com"]), ["b@x.com"], "a failed one goes again")
    }

    func testAPresentersMailSaysSoAndNeedsNoAccount() {
        var state = RoomGuestMailState(role: .presenter)
        XCTAssertEqual(state.send("p@x.com", to: ["p@x.com"]), ["p@x.com"])
        let row = RoomGuestMailRules.rows(state)[0]
        XCTAssertEqual(row.can, "Presenter")
        XCTAssertEqual(RoomGuestMailRules.parts(of: row.id)?.role, .presenter)
        let body = RoomGuestMailRules.body(email: "p@x.com", link: "l", title: "t", role: .presenter)
        XCTAssertTrue(String(decoding: body ?? Data(), as: UTF8.self).contains(#""role":"presenter""#))
        let url = RoomGuestMailRules.mailto(email: "p@x.com", from: "Maya", room: "Town hall", link: "l", role: .presenter)
        let items = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems }
        XCTAssertEqual(items?.first?.value, "Maya invited you to present in Town hall")
        XCTAssertTrue(items?.last?.value?.contains("No account needed") ?? false)
    }

    func testWhatTheServiceAnswers() {
        func answer(_ status: Int, _ json: String) -> RoomGuestMailRules.Answer {
            RoomGuestMailRules.answer(status: status, Data(json.utf8))
        }
        XCTAssertEqual(answer(200, #"{"mail":"sent","from":"me@x.com"}"#), .sent)
        XCTAssertEqual(answer(200, #"{"mail":"needs_mail"}"#), .mailApp)
        XCTAssertEqual(answer(200, #"{"mail":"not_set_up"}"#), .mailApp)
        XCTAssertEqual(answer(200, #"{"mail":"failed"}"#), .failed(nil))
        XCTAssertEqual(answer(404, ""), .mailApp)
        XCTAssertEqual(answer(429, #"{"retryAfter":40}"#), .failed("You can send it again in 40 seconds."))
        XCTAssertEqual(answer(500, ""), .failed(nil))
    }

    func testTheMailProgramIsGivenEverything() {
        let url = RoomGuestMailRules.mailto(email: "a@x.com", from: "Maya", room: "Town hall",
                                            link: "https://zoom.us/j/1?pwd=a&b=2")
        let parts = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        XCTAssertEqual(parts?.path, "a@x.com")
        XCTAssertEqual(parts?.queryItems?.first?.value, "Maya invited you to Town hall")
        XCTAssertEqual(parts?.queryItems?.last?.value, "Join me here:\nhttps://zoom.us/j/1?pwd=a&b=2")
    }

    // MARK: The room's account row

    func testARoomsRowIsFinishedOnlyWhenOneWasMadeOrAsked() {
        XCTAssertFalse(RoomHelperRules.finishesRow(savesVisit: false, rowMade: false, rowAsked: false), "no helper, no row")
        XCTAssertTrue(RoomHelperRules.finishesRow(savesVisit: false, rowMade: true, rowAsked: true))
        XCTAssertTrue(RoomHelperRules.finishesRow(savesVisit: false, rowMade: false, rowAsked: true), "still being made")
        XCTAssertTrue(RoomHelperRules.finishesRow(savesVisit: true, rowMade: false, rowAsked: false), "a Stage, as before")
    }
}
