import XCTest

/// Crew invites on the Mac (.context/plans/crew-invites.md): reading the service forgivingly, today's plans, emails, state and cap words.
@MainActor
final class CrewInviteRulesTests: XCTestCase {
    private typealias R = CrewInviteRules
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func plan(_ id: String, at hours: Double, state: String = "scheduled") -> R.Plan {
        R.Plan(id: id, title: id, plannedAt: now.addingTimeInterval(hours * 3600), state: state, sessionCode: nil)
    }

    // MARK: Today's plans

    func testTodayPlansTakesMinus12HoursToPlus24() {
        let plans = [plan("late", at: 23.9), plan("old", at: -11.9), plan("tooOld", at: -12.1), plan("tooFar", at: 24.1), plan("now", at: 0)]
        XCTAssertEqual(R.todayPlans(plans, now: now).map(\.id), ["old", "now", "late"])
    }

    func testTodayPlansIgnoresPlansThatAreNotPlanned() {
        let plans = [plan("a", at: 1, state: "live"), plan("b", at: 1, state: "canceled"), plan("c", at: 1, state: "ended"), plan("d", at: 1)]
        XCTAssertEqual(R.todayPlans(plans, now: now).map(\.id), ["d"])
    }

    func testOnePlanIsPreselectedSeveralAreNot() {
        XCTAssertEqual(R.preselected([plan("a", at: 1)]), "a")
        XCTAssertNil(R.preselected([plan("a", at: 1), plan("b", at: 2)]))
        XCTAssertNil(R.preselected([]))
    }

    func testAMeetingSessionIsFoundByItsZoomIdWithinTwelveHours() {
        var p = plan("a", at: 2); p.mode = R.modeMeeting; p.zoomMeetingId = "123"
        XCTAssertEqual(R.meetingSession([p], zoomID: "123", now: now, me: nil)?.id, "a")
        XCTAssertNil(R.meetingSession([p], zoomID: "456", now: now, me: nil))
        XCTAssertNil(R.meetingSession([p], zoomID: "", now: now, me: nil))
        XCTAssertNil(R.meetingSession([p], zoomID: "123", now: now.addingTimeInterval(-11 * 3600), me: nil))
        var stage = p; stage.mode = R.modeStage
        XCTAssertNil(R.meetingSession([stage], zoomID: "123", now: now, me: nil))
    }

    func testEarlyStartAsksOnlyMoreThanFifteenMinutesBefore() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let loc = Locale(identifier: "en_US")
        let at = Date(timeIntervalSince1970: Double(1_800_000_000 - 1_800_000_000 % 86400 + 15 * 3600 + 30 * 60))   // 3:30 PM
        func q(_ minutesBefore: Double) -> String? { R.earlyStartQuestion(plannedAt: at, now: at.addingTimeInterval(-minutesBefore * 60), calendar: cal, locale: loc) }
        XCTAssertNil(q(15)); XCTAssertNil(q(1)); XCTAssertNil(q(-30))
        XCTAssertEqual(q(16)?.replacingOccurrences(of: "\u{202F}", with: " "), "This is scheduled for 3:30 PM. Start now?")
        XCTAssertTrue(q(26 * 60)!.contains("Tomorrow"), "another day says which")
    }

    func testRowTags() {
        XCTAssertEqual(R.tag(mode: "stage", zoomMeetingId: ""), "Stage")
        XCTAssertEqual(R.tag(mode: "meeting", zoomMeetingId: "1"), "Meeting \u{00B7} Zoom")
        XCTAssertEqual(R.tag(mode: "meeting", zoomMeetingId: ""), "Meeting")
    }

    // MARK: Emails

    func testEmailsSplitOnCommasSpacesAndNewLines() {
        let r = R.parseEmails("Meera@Zoho.com, ravi@zoho.com\nasha@zoho.com;  lee@zoho.com")
        XCTAssertEqual(r.good, ["meera@zoho.com", "ravi@zoho.com", "asha@zoho.com", "lee@zoho.com"])
        XCTAssertTrue(r.bad.isEmpty)
    }

    func testBadAddressesAreNamedAndTheRestKept() {
        let r = R.parseEmails("meera@zoho.com ravi@ nobody asha@zoho")
        XCTAssertEqual(r.good, ["meera@zoho.com"])
        XCTAssertEqual(r.bad, ["ravi@", "nobody", "asha@zoho"])
        XCTAssertEqual(R.badEmailsLine(["ravi@"]), "ravi@ is not an email address.")
        XCTAssertEqual(R.badEmailsLine(["a", "b", "c", "d", "e"]), "a, b, c and 2 more are not email addresses.")
        XCTAssertNil(R.badEmailsLine([]))
    }

    func testDuplicatesAndAlreadyInvitedAreListedOnce() {
        let r = R.parseEmails("a@x.com A@X.com b@x.com", existing: ["B@x.com"])
        XCTAssertEqual(r.good, ["a@x.com"])
    }

    func testANamedAddressIsReadAsItsAddress() {
        let r = R.parseEmails("Meera Rao <meera@zoho.com>")
        XCTAssertEqual(r.good, ["meera@zoho.com"])
        XCTAssertTrue(r.bad.isEmpty)
    }

    func testEmptyTextIsNothing() {
        XCTAssertEqual(R.parseEmails("  \n , "), R.ParsedEmails())
        XCTAssertFalse(R.isEmail("a@@b.com")); XCTAssertFalse(R.isEmail("a@b..com")); XCTAssertFalse(R.isEmail("@b.com"))
    }

    // MARK: Words

    func testInviteStateWords() {
        func i(_ state: String, mail: String? = nil) -> R.Invite { R.Invite(id: "1", email: "a@x.com", role: "moderator", state: state, mail: mail) }
        XCTAssertEqual(R.stateWords(i("pending", mail: "sent")), "Invited \u{00B7} not joined yet")
        XCTAssertEqual(R.stateWords(i("pending", mail: "not_set_up")), "Email not sent")
        XCTAssertEqual(R.stateWords(i("pending", mail: "failed")), "Email not sent")
        XCTAssertEqual(R.stateWords(i("pending", mail: "needs_mail")), "Email not sent")
        XCTAssertEqual(R.stateWords(i("pending")), "Invited \u{00B7} not joined yet")
        XCTAssertEqual(R.stateWords(i("joined", mail: "sent")), "Joined")
        XCTAssertEqual(R.stateWords(i("revoked")), "Revoked")
        XCTAssertEqual(R.stateWords(i("expired")), "Expired")
        XCTAssertTrue(R.needsHandOver(i("pending", mail: "not_set_up")))
        XCTAssertFalse(R.needsHandOver(i("joined", mail: "not_set_up")))
    }

    func testWhichButtonsEachStateGets() {
        var i = R.Invite(id: "1", email: "a@x.com", role: "operator", state: "pending", mail: "sent", link: "https://g/join/#i=t")
        XCTAssertTrue(R.canCopyLink(i)); XCTAssertTrue(R.canResend(i)); XCTAssertTrue(R.canRevoke(i))
        i.link = nil; XCTAssertFalse(R.canCopyLink(i))
        i.state = "joined"; XCTAssertFalse(R.canResend(i)); XCTAssertTrue(R.canRevoke(i))
        i.state = "revoked"; XCTAssertFalse(R.canRevoke(i)); XCTAssertFalse(R.canResend(i))
        i.state = "expired"; XCTAssertTrue(R.canResend(i))
    }

    func testConsoleLineNamesThePersonAndTheState() {
        XCTAssertEqual(R.consoleLine(R.Invite(id: "1", email: "ravi@zoho.com", role: "moderator", state: "joined", mail: "sent", name: "Ravi")), "Ravi \u{00B7} joined")
        XCTAssertEqual(R.consoleLine(R.Invite(id: "1", email: "meera@zoho.com", role: "moderator", state: "pending", mail: "sent")), "meera \u{00B7} invited \u{00B7} not joined yet")
    }

    func testCapWordsOnlyWhenMoreThanTwoOperatorsAreInvited() {
        func op(_ n: Int, _ state: String = "pending") -> R.Invite { R.Invite(id: "\(n)", email: "\(n)@x.com", role: "operator", state: state) }
        XCTAssertNil(R.capWords([op(1), op(2)]))
        XCTAssertNotNil(R.capWords([op(1), op(2), op(3)]))
        XCTAssertNil(R.capWords([op(1), op(2), op(3, "revoked")]))
        XCTAssertTrue(R.capWords([op(1), op(2), op(3)])!.contains("2 operators"))
        XCTAssertEqual(R.seatsFullLine, "Operator seats are full. They join as a moderator.")
    }

    func testSentSummary() {
        XCTAssertEqual(R.sentSummary(sent: 2, handOver: 1, failed: 0), "2 invites sent. 1 needs its link copied.")
        XCTAssertEqual(R.sentSummary(sent: 1, handOver: 0, failed: 2), "1 invite sent. 2 did not go through.")
    }

    func testNeedsMailOffersAllowAndSentFromNamesTheAddress() {
        func i(_ state: String, mail: String?, from: String? = nil) -> R.Invite { R.Invite(id: "1", email: "a@x.com", role: "moderator", state: state, mail: mail, mailFrom: from) }
        XCTAssertTrue(R.needsHandOver(i("pending", mail: "needs_mail")))
        XCTAssertEqual(R.resendFromMine([i("pending", mail: "needs_mail"), i("pending", mail: "sent"), i("joined", mail: "needs_mail"), i("pending", mail: "not_set_up")]).count, 2)
        XCTAssertEqual(R.sentFromLine([i("pending", mail: "sent", from: "ada@x.org"), i("pending", mail: "sent", from: "ada@x.org")]), "Sent from ada@x.org")
        XCTAssertNil(R.sentFromLine([i("pending", mail: "sent"), i("pending", mail: "needs_mail", from: "ada@x.org")]))
        XCTAssertEqual(R.sentSummary(sent: 1, handOver: 0, failed: 0, from: "Sent from ada@x.org"), "1 invite sent. Sent from ada@x.org.")
        let data = Data(#"{"invite":{"id":"9","email":"m@z.com","role":"operator","state":"pending","mail":"sent","mailFrom":"ada@x.org"}}"#.utf8)
        XCTAssertEqual(R.decodeInvite(data)?.mailFrom, "ada@x.org")
    }

    func testDateLineSaysTodayAndTomorrow() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let loc = Locale(identifier: "en_US")
        let noon = Date(timeIntervalSince1970: Double(1_800_000_000 - 1_800_000_000 % 86400 + 12 * 3600))
        XCTAssertEqual(R.dateLine(noon, now: noon, calendar: cal, locale: loc).prefix(6), "Today,")
        XCTAssertEqual(R.dateLine(noon.addingTimeInterval(86400), now: noon, calendar: cal, locale: loc).prefix(9), "Tomorrow,")
        XCTAssertTrue(R.dateLine(noon.addingTimeInterval(5 * 86400), now: noon, calendar: cal, locale: loc).contains(","))
    }

    // MARK: Reading the service

    func testPlansAreReadForgivingly() {
        let json = #"""
        {"items":[{"kind":"session","relation":"owner","id":"p1","title":"Review","plannedAt":1800000000000,"state":"scheduled","invites":[
          {"id":"i1","email":"a@x.com","role":"operator","state":"joined","mail":"sent","name":"Asha"},
          {"id":2,"email":"b@x.com","role":"weird","mail_state":"not_set_up","link":"https://g/join/#i=t"},
          {"email":"no-id@x.com"}]},
         {"kind":"session","relation":"owner","title":"no id"},
         {"kind":"session","relation":"owner","id":"p2","plannedAt":"2027-01-15T09:00:00Z","session_code":"ABC","state":"live"}]}
        """#
        let plans = R.decodeUpcoming(Data(json.utf8))!.sessions
        XCTAssertEqual(plans.map(\.id), ["p1", "p2"])
        XCTAssertEqual(plans[0].plannedAt, Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(plans[0].invites.count, 2)
        XCTAssertEqual(plans[0].invites[0].name, "Asha")
        XCTAssertEqual(plans[0].invites[1].id, "2")
        XCTAssertEqual(plans[0].invites[1].role, "moderator")
        XCTAssertEqual(plans[0].invites[1].mail, "not_set_up")
        XCTAssertEqual(plans[0].invites[1].link, "https://g/join/#i=t")
        XCTAssertEqual(plans[1].sessionCode, "ABC")
        XCTAssertEqual(plans[1].plannedAt, ISO8601DateFormatter().date(from: "2027-01-15T09:00:00Z"))
    }

    func testSecondsAndNotAnUpcomingAnswer() {
        XCTAssertEqual(R.date(NSNumber(value: 1_800_000_000)), Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(R.decodeUpcoming(Data(#"{"items":[]}"#.utf8))?.sessions.count, 0)
        XCTAssertNil(R.decodeUpcoming(Data("{}".utf8)))
        XCTAssertNil(R.decodeUpcoming(Data("[]".utf8)))
        XCTAssertNil(R.decodeUpcoming(Data("nope".utf8)))
    }

    func testOneSessionAndOneInviteAreReadWrappedOrBare() {
        XCTAssertEqual(R.decodePlan(Data(#"{"session":{"id":"p"}}"#.utf8))?.id, "p")
        XCTAssertEqual(R.decodePlan(Data(#"{"id":"p"}"#.utf8))?.id, "p")
        XCTAssertEqual(R.decodeInvite(Data(#"{"invite":{"id":"i","email":"a@x.com","role":"operator","mail":"sent","link":"L"}}"#.utf8))?.link, "L")
        XCTAssertNil(R.decodeInvite(Data(#"{"invite":{"id":"i"}}"#.utf8)))
    }

    func testStatesModeAndSpellingsAreRead() {
        XCTAssertEqual(R.plan(from: ["id": "1"])?.state, "scheduled")
        XCTAssertEqual(R.plan(from: ["id": "1", "state": "canceled"])?.state, "cancelled")
        XCTAssertEqual(R.plan(from: ["id": "1", "state": "missed"])?.state, "missed")
        let m = R.plan(from: ["id": "1", "mode": "meeting", "zoomMeetingId": "42"])
        XCTAssertEqual(m?.mode, "meeting"); XCTAssertEqual(m?.zoomMeetingId, "42")
        XCTAssertFalse(R.canInvite(m!), "a Meeting has no crew")
    }

    func testDidNotJoinAndPresentersCanBeSentTheRecording() {
        let r = R.Recording(available: true, canShare: true)
        func i(_ role: String, _ state: String, shared: Bool = false) -> R.Invite { var x = R.Invite(id: "1", email: "a@x.com", role: role, state: state); x.recordingShared = shared; return x }
        XCTAssertTrue(R.canShareRecording(i("moderator", "missed"), r))
        XCTAssertTrue(R.canShareRecording(i("presenter", "joined"), r))
        XCTAssertFalse(R.canShareRecording(i("operator", "joined"), r), "crew got access at join")
        XCTAssertFalse(R.canShareRecording(i("presenter", "joined", shared: true), r))
        XCTAssertFalse(R.canShareRecording(i("presenter", "joined"), nil))
        XCTAssertEqual(R.stateWords(i("presenter", "joined", shared: true)), "Recording shared")
        XCTAssertEqual(R.stateWords(i("moderator", "missed")), "Didn\u{2019}t join")
        XCTAssertEqual(R.stateWords(i("moderator", "cancelled")), "Cancelled")
    }

    // MARK: What is sent

    private func object(_ d: Data?) -> [String: Any] { (try! JSONSerialization.jsonObject(with: d!)) as! [String: Any] }

    func testBodies() {
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(object(R.scheduleBody(title: "  Review ", at: at))["plannedAt"] as? Int, 1_800_000_000_000)
        XCTAssertEqual(object(R.scheduleBody(title: "  Review ", at: at))["title"] as? String, "Review")
        XCTAssertEqual(object(R.scheduleBody(title: "T", at: at))["mode"] as? String, "stage")
        XCTAssertEqual(object(R.editBody(title: "T", at: at, baseRev: 3))["baseRev"] as? Int, 3)
        XCTAssertNil(object(R.editBody(title: "T", at: at))["baseRev"])
        let inv = object(R.inviteBody(email: "a@x.com", role: "operator"))
        XCTAssertEqual(inv["role"] as? String, "operator"); XCTAssertEqual(inv["send"] as? Bool, true)
        XCTAssertEqual(object(R.inviteBody(email: "a@x.com", role: "anything"))["role"] as? String, "moderator")
        XCTAssertEqual(R.invitePath("p 1", "i1", "resend"), "/api/library/sessions/p%201/invites/i1/resend")
    }

    func testPresenterRoleIsKeptAndIsNotCrew() {
        XCTAssertEqual(R.roles, ["moderator", "operator"], "the Crew invite never offers a presenter")
        XCTAssertEqual(R.planRoles, ["moderator", "operator", "presenter"])
        let mixed = [R.Invite(id: "1", email: "a@x.com", role: "operator", state: "pending"), R.Invite(id: "2", email: "b@x.com", role: "presenter", state: "pending")]
        XCTAssertEqual(R.crewInvites(mixed).map(\.id), ["1"]); XCTAssertEqual(R.presenterInvites(mixed).map(\.id), ["2"])
        XCTAssertEqual(object(R.inviteBody(email: "a@x.com", role: "presenter"))["role"] as? String, "presenter")
        XCTAssertEqual(R.invite(from: ["id": "1", "email": "a@x.com", "role": "presenter"])?.role, "presenter")
        XCTAssertEqual(R.roleTitle("presenter"), "Presenter")
        XCTAssertFalse(R.isCrew("presenter")); XCTAssertTrue(R.isCrew("operator")); XCTAssertTrue(R.isCrew("moderator"))
        let plans = R.decodeUpcoming(Data(#"{"items":[{"kind":"session","relation":"invited","id":"i","title":"T","plannedAt":1800000000000,"ownerName":"Ada","role":"presenter","state":"scheduled"}]}"#.utf8))?.sessions
        XCTAssertEqual(plans?.first?.invitedTo?.role, "presenter")
        let presenters = (1...3).map { R.Invite(id: "\($0)", email: "\($0)@x.com", role: "presenter", state: "pending") }
        XCTAssertNil(R.capWords(presenters), "presenters do not take operator seats")
    }

    // MARK: Pending invites (I46, I48)

    func testSentLineSaysWhenAndByWhom() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        var inv = CrewInviteRules.Invite(id: "1", email: "a@x.org", role: "moderator", state: "pending", mail: "sent", link: nil, name: nil)
        XCTAssertNil(R.sentLine(inv, now: now))
        inv.sentAt = now.addingTimeInterval(-300); inv.by = "Ravi"
        XCTAssertEqual(R.sentLine(inv, now: now), "sent 5 min ago \u{00B7} by Ravi")
        inv.by = nil
        XCTAssertEqual(R.sentLine(inv, now: now), "sent 5 min ago")
        XCTAssertEqual(R.ago(now.addingTimeInterval(-10), now: now), "just now")
        XCTAssertEqual(R.ago(now.addingTimeInterval(-3600), now: now), "1 hour ago")
        XCTAssertEqual(R.ago(now.addingTimeInterval(-3 * 86400), now: now), "3 days ago")
    }

    func testResendWaitIsAMinuteFromTheLastMail() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        var inv = CrewInviteRules.Invite(id: "1", email: "a@x.org", role: "moderator", state: "pending", mail: "sent", link: nil, name: nil)
        XCTAssertEqual(R.resendWait(inv, now: now), 0)
        inv.sentAt = now.addingTimeInterval(-20)
        XCTAssertEqual(R.resendWait(inv, now: now), 40)
        inv.sentAt = now.addingTimeInterval(-61)
        XCTAssertEqual(R.resendWait(inv, now: now), 0)
    }

    func testDecodesSentAtAndBy() {
        let data = Data(#"{"invite":{"id":"9","email":"a@x.org","role":"moderator","state":"pending","mail":"sent","sentAt":1700000000000,"by":"Ravi"}}"#.utf8)
        let i = R.decodeInvite(data)
        XCTAssertEqual(i?.by, "Ravi")
        XCTAssertEqual(i?.sentAt, Date(timeIntervalSince1970: 1_700_000_000))
    }

    func testSendResultIsTheWebSentence() {
        func inv(_ mail: String) -> CrewInviteRules.Invite { .init(id: "1", email: "a@x.org", role: "moderator", state: "pending", mail: mail, link: nil, name: nil) }
        XCTAssertEqual(R.sendResult([inv("sent")], failed: 0), "Invite sent to a@x.org")
        XCTAssertEqual(R.sendResult([inv("needs_mail")], failed: 0), "Invite added. Email not sent: your Zoho Mail is not allowed yet")
        XCTAssertEqual(R.sendResult([inv("failed")], failed: 0), "Invite added. Email not sent: the email did not go out")
        XCTAssertNil(R.sendResult([inv("sent"), inv("sent")], failed: 0))
        XCTAssertEqual(R.errorText(Data(#"{"error":"Sent a moment ago."}"#.utf8)), "Sent a moment ago.")
    }

    func testMissedInvitesAreTheServersWordWithNoResend() {
        let data = Data(#"{"id":"p","title":"T","plannedAt":1700000000000,"state":"ended","invites":[{"id":"1","email":"a@x.org","role":"operator","state":"missed"},{"id":"2","email":"b@x.org","role":"moderator","state":"missed","recordingShared":true},{"id":"3","email":"c@x.org","role":"moderator","state":"joined"}],"recording":{"available":true,"canShare":true}}"#.utf8)
        let p = R.plan(from: (try! JSONSerialization.jsonObject(with: data)) as! [String: Any])!
        let a = p.invites[0], b = p.invites[1], c = p.invites[2]
        XCTAssertEqual(R.stateWords(a), "Didn\u{2019}t join")
        XCTAssertEqual(R.stateWords(b), "Recording shared")
        XCTAssertFalse(R.canResend(a))
        XCTAssertEqual(R.missedInvites(p.invites).count, 2)
        XCTAssertEqual(R.pendingInvites(p.invites).map(\.id), ["3"])
        XCTAssertTrue(R.active(p.invites).map(\.id) == ["3"])
        XCTAssertTrue(R.canShareRecording(a, p.recording))
        XCTAssertFalse(R.canShareRecording(b, p.recording))   // already shared
        XCTAssertFalse(R.canShareRecording(c, p.recording))   // joined
        XCTAssertFalse(R.canShareRecording(a, R.Recording(available: false, canShare: true)))   // not recorded
        XCTAssertFalse(R.canShareRecording(a, R.Recording(available: true, canShare: false)))   // not the owner
        XCTAssertFalse(R.canShareRecording(a, nil))
    }
}
