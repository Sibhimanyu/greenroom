import XCTest

/// Planned sessions as "Upcoming": the countdown words (the server's fixtures, line for line), which plans are listed, the menu bar line,
/// the 10-minute notice, plans the account is invited to.
final class PlanCountdownTests: XCTestCase {
    private typealias U = CrewUpcomingRules
    private let now = Date(timeIntervalSince1970: 1_797_760_800)
    private func plan(_ id: String, at minutes: Double, state: String = "scheduled", invited: CrewInviteRules.InvitedTo? = nil) -> CrewInviteRules.Plan {
        CrewInviteRules.Plan(id: id, title: id, plannedAt: now.addingTimeInterval(minutes * 60), state: state, sessionCode: nil, invitedTo: invited)
    }

    /// server/questions/test/session-countdown-fixtures.json: the server and the browser run the same cases.
    func testEveryServerFixtureGivesTheSameWords() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("server/questions/test/session-countdown-fixtures.json")
        guard let data = try? Data(contentsOf: file) else { return XCTFail("fixtures not found at \(file.path)") }
        let cases = (try JSONSerialization.jsonObject(with: data) as! [String: Any])["cases"] as! [[String: Any]]
        XCTAssertGreaterThanOrEqual(cases.count, 20)
        for c in cases {
            let words = PlanCountdown.words(plannedAt: Date(timeIntervalSince1970: (c["plannedAt"] as! Double) / 1000), now: Date(timeIntervalSince1970: (c["now"] as! Double) / 1000),
                                            state: c["state"] as! String, tzOffsetMin: c["tzOffsetMin"] as? Int, expired: (c["expired"] as? Bool) == true)
            XCTAssertEqual(words, c["expect"] as? String, c["name"] as? String ?? "")
        }
    }

    func testTheOwnersRulesInOrder() {
        func w(_ minutes: Double, _ state: String = "scheduled") -> String { PlanCountdown.words(plannedAt: now.addingTimeInterval(minutes * 60), now: now, state: state, tzOffsetMin: 0) }
        XCTAssertEqual(w(0, "live"), "Live now"); XCTAssertEqual(w(0, "ended"), "Ended"); XCTAssertEqual(w(0, "canceled"), "Cancelled")
        XCTAssertEqual(w(10), "Starting soon"); XCTAssertEqual(w(25), "In 25 min"); XCTAssertEqual(w(180), "In 3 hours")
        XCTAssertEqual(w(-20), "Due 20 min ago"); XCTAssertEqual(w(-721), "Due 12 hours ago", "overdue is not missed: only the service's expired flag says Missed")
        XCTAssertEqual(PlanCountdown.words(plannedAt: now.addingTimeInterval(-721 * 60), now: now, state: "scheduled", tzOffsetMin: 0, expired: true), "Missed")
        XCTAssertEqual(w(0, "notEnded"), "Not ended")
    }

    func testLateAndSoonDrawn() {
        XCTAssertTrue(PlanCountdown.isLate(plannedAt: now.addingTimeInterval(-60), now: now, state: "scheduled"))
        XCTAssertFalse(PlanCountdown.isLate(plannedAt: now.addingTimeInterval(-60), now: now, state: "live"))
        XCTAssertTrue(PlanCountdown.isSoon(plannedAt: now.addingTimeInterval(300), now: now, state: "scheduled"))
        XCTAssertFalse(PlanCountdown.isSoon(plannedAt: now.addingTimeInterval(3600), now: now, state: "scheduled"))
    }

    func testUpcomingListsLiveFirstThenByTimeAndLeavesTheRestOut() {
        let plans = [plan("later", at: 300), plan("sooner", at: 30), plan("missed", at: -800), plan("ended", at: 10, state: "ended"),
                     plan("gone", at: 10, state: "canceled"), plan("on", at: -20, state: "live")]
        XCTAssertEqual(U.upcoming(plans, now: now).map(\.id), ["on", "sooner", "later"])
        XCTAssertEqual(U.upcoming(plans, now: now, includeMissed: true).map(\.id), ["on", "missed", "sooner", "later"])
        let past = [plan("m", at: -200, state: "missed"), plan("x", at: -100, state: "cancelled")]
        XCTAssertEqual(U.upcoming(past, now: now).map(\.id), [])
        XCTAssertEqual(U.upcoming(past, now: now, includeMissed: true).map(\.id), ["m", "x"])
    }

    func testOnlyOwnPlannedPlansCanStart() {
        XCTAssertTrue(U.canStart(plan("a", at: 5), me: nil))
        XCTAssertFalse(U.canStart(plan("a", at: 5, state: "live"), me: nil))
        XCTAssertFalse(U.canStart(plan("a", at: 5, invited: .init(role: "operator", ownerName: "Meera")), me: nil))
    }

    func testInvitedToLinesAndTheCrewPageLink() {
        let p = plan("a", at: 5, invited: .init(role: "operator", ownerName: "Meera"))
        XCTAssertEqual(U.invitedLine(p), "Invited \u{00B7} Operator \u{00B7} Meera")
        XCTAssertEqual(U.invitedLine(plan("b", at: 5, invited: .init(role: "moderator", ownerName: ""))), "Invited \u{00B7} Moderator")
        XCTAssertNil(U.invitedLine(plan("c", at: 5)))
        XCTAssertFalse(U.canOpenCrewPage(p))
        var live = p; live.state = "live"
        XCTAssertTrue(U.canOpenCrewPage(live))
    }

    func testInvitedToArrivesAsItsOwnList() {
        let json = #"{"items":[{"kind":"session","relation":"owner","id":"p1","title":"Mine","plannedAt":1797764400000,"state":"scheduled"},{"kind":"session","relation":"invited","id":"i9","title":"Theirs","plannedAt":1797764400000,"ownerName":"Meera","role":"operator","state":"live","inviteState":"joined"}]}"#
        let plans = CrewInviteRules.decodeUpcoming(Data(json.utf8))!.sessions
        XCTAssertEqual(plans.map(\.id), ["p1", "i9"])
        XCTAssertNil(plans[0].invitedTo)
        XCTAssertEqual(plans[1].invitedTo, .init(role: "operator", ownerName: "Meera", inviteState: "joined"))
        XCTAssertEqual(CrewInviteRules.ownPlans(plans).map(\.id), ["p1"])
        XCTAssertEqual(CrewInviteRules.todayPlans(plans, now: now).map(\.id), ["p1"])   // an invited-to plan is never offered to start
    }

    func testMenuLineIsNextThenStartableFromTenMinutes() {
        let far = U.menuLine([plan("Friday review", at: 120)], now: now)
        XCTAssertEqual(far?.text, "Next: Friday review \u{00B7} In 2 hours"); XCTAssertEqual(far?.startable, false)
        let soon = U.menuLine([plan("Friday review", at: 8), plan("Later", at: 500)], now: now)
        XCTAssertEqual(soon?.text, "Starting soon \u{00B7} Friday review"); XCTAssertEqual(soon?.startable, true); XCTAssertEqual(soon?.planID, "Friday review")
        XCTAssertNil(U.menuLine([plan("x", at: 5, invited: .init(role: "operator", ownerName: "M"))], now: now))
        XCTAssertNil(U.menuLine([], now: now))
    }

    func testNoticeOncePerPlanFromTenMinutesBefore() {
        let plans = [plan("a", at: 9), plan("b", at: 30), plan("c", at: 5, invited: .init(role: "operator", ownerName: "M")), plan("d", at: 3)]
        XCTAssertEqual(U.dueForNotice(plans, now: now, told: ["d"]).map(\.id), ["a"])
        XCTAssertEqual(U.noticeTitle(plan("Friday review", at: 9)), "Friday review starts in 10 minutes")
    }

    func testHomeCardHeightFollowsItsRows() {
        XCTAssertEqual(U.homeHeight(rows: 0), 0)
        XCTAssertEqual(U.homeHeight(rows: 5), U.homeHeight(rows: 2))
        XCTAssertGreaterThan(U.homeHeight(rows: 2), U.homeHeight(rows: 1))
    }

    // MARK: Hosts

    private func hosted(_ id: String, at minutes: Double, host: String?, by: String? = nil, canStart: Bool? = nil) -> CrewInviteRules.Plan {
        var p = plan(id, at: minutes)
        p.host = host.map { CrewInviteRules.Host(email: $0, name: "Meera") }
        p.hostingFor = by; p.serviceCanStart = canStart
        return p
    }

    func testWhoMayStart() {
        let R = CrewInviteRules.self
        XCTAssertTrue(R.canStart(hosted("a", at: 5, host: nil), me: "me@x.com"))            // no host: the planner
        XCTAssertTrue(R.canStart(hosted("a", at: 5, host: "ME@x.com"), me: "me@x.com"))     // the host is this account
        XCTAssertFalse(R.canStart(hosted("a", at: 5, host: "meera@x.com"), me: "me@x.com")) // someone else hosts
        XCTAssertFalse(R.canStart(hosted("a", at: 5, host: "meera@x.com"), me: nil))
        XCTAssertTrue(R.canStart(hosted("a", at: 5, host: nil, by: "Asha"), me: "me@x.com"))      // I host it
        XCTAssertFalse(R.canStart(hosted("a", at: 5, host: nil, by: "Asha", canStart: false), me: "me@x.com"))
        var live = hosted("a", at: 5, host: nil); live.state = "live"
        XCTAssertFalse(R.canStart(live, me: "me@x.com"))
    }

    func testWhoMayEditAndInvite() {
        let R = CrewInviteRules.self
        XCTAssertTrue(R.canEdit(hosted("a", at: 5, host: nil)))
        XCTAssertFalse(R.canEdit(hosted("a", at: 5, host: nil, by: "Asha")))   // the host cannot edit or cancel
        XCTAssertTrue(R.canInvite(hosted("a", at: 5, host: nil, by: "Asha"))) // but can invite
        XCTAssertFalse(R.canInvite(plan("a", at: 5, invited: .init(role: "operator", ownerName: "M"))))
    }

    func testHostWords() {
        let R = CrewInviteRules.self
        XCTAssertEqual(R.hostingLine(hosted("a", at: 5, host: nil, by: "Asha")), "You\u{2019}re hosting \u{00B7} scheduled by Asha")
        XCTAssertEqual(R.hostLine(hosted("a", at: 5, host: "meera@x.com"), me: "me@x.com"), "Host: Meera")
        XCTAssertNil(R.hostLine(hosted("a", at: 5, host: "me@x.com"), me: "me@x.com"))
        XCTAssertEqual(R.startsElsewhere(hosted("a", at: 5, host: "meera@x.com"), me: "me@x.com"), "Meera starts this on their own Mac")
        XCTAssertNil(R.startsElsewhere(hosted("a", at: 5, host: nil), me: "me@x.com"))
    }

    func testHostSeenWords() {
        let R = CrewInviteRules.self
        let now = Date(timeIntervalSince1970: 1_000_000)
        var p = hosted("a", at: 5, host: "meera@x.com")
        XCTAssertEqual(R.hostSeenLine(p, now: now), "Not opened yet")
        p.hostSeenAt = now.addingTimeInterval(-5 * 60)
        XCTAssertEqual(R.hostSeenLine(p, now: now), "Opened 5 min ago")
        p.hostSeenAt = now.addingTimeInterval(-3 * 3600)
        XCTAssertEqual(R.hostSeenLine(p, now: now), "Opened 3 hours ago")
        XCTAssertNil(R.hostSeenLine(hosted("a", at: 5, host: nil), now: now))                      // the planner hosts: nothing to say
        XCTAssertNil(R.hostSeenLine(hosted("a", at: 5, host: nil, by: "Asha"), now: now))          // the host's own card
    }

    func testHostingPlansAndHostsAreRead() {
        let json = #"{"items":[{"kind":"session","relation":"hosting","id":"h1","title":"Theirs","plannedAt":1797764400000,"state":"scheduled","ownerName":"Asha","canStart":true,"invites":[{"id":"i","email":"a@x.com","role":"operator","state":"pending"}]},{"kind":"session","relation":"owner","id":"p1","title":"Mine","plannedAt":1797764400000,"state":"scheduled","host":{"email":"Meera@x.com","name":"Meera"}},{"kind":"session","relation":"owner","id":"p2","title":"Solo","plannedAt":1797764400000,"state":"scheduled","host":null}]}"#
        let plans = CrewInviteRules.decodeUpcoming(Data(json.utf8))!.sessions
        XCTAssertEqual(plans.map(\.id), ["h1", "p1", "p2"])
        XCTAssertEqual(plans[0].hostingFor, "Asha"); XCTAssertEqual(plans[0].serviceCanStart, true); XCTAssertEqual(plans[0].invites.count, 1)
        XCTAssertEqual(plans[1].host, CrewInviteRules.Host(email: "meera@x.com", name: "Meera"))
        XCTAssertNil(plans[2].host)
        XCTAssertEqual(CrewInviteRules.startable(plans, me: "me@x.com").map(\.id), ["h1", "p2"])
        XCTAssertEqual(U.menuLine(plans, now: now, me: "me@x.com")?.planID, "h1")
    }

    func testPlanBodyCarriesAValidHostOnly() {
        func o(_ d: Data?) -> [String: Any] { try! JSONSerialization.jsonObject(with: d!) as! [String: Any] }
        XCTAssertNil(o(CrewInviteRules.scheduleBody(title: "T", at: now))["host"])
        XCTAssertNil(o(CrewInviteRules.scheduleBody(title: "T", at: now, host: "nope"))["host"])
        XCTAssertEqual((o(CrewInviteRules.scheduleBody(title: "T", at: now, host: "Meera@X.com"))["host"] as? [String: String])?["email"], "meera@x.com")
    }
}

/// Upcoming stays true: what is left out of the list for a session this Mac hosts or just ended.
final class UpcomingShownTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_797_760_800)
    private func plan(_ id: String, _ state: String, code: String? = nil) -> CrewInviteRules.Plan {
        CrewInviteRules.Plan(id: id, title: id, plannedAt: now, state: state, sessionCode: code)
    }

    func testTheLivePlanOfTheSessionThisMacHostsIsLeftOut() {
        let list = [plan("a", "live", code: "ROOM1"), plan("b", "scheduled")]
        XCTAssertEqual(CrewUpcomingRules.shown(list, hostingCode: "ROOM1").map(\.id), ["b"])
    }

    func testALivePlanHostedElsewhereStays() {
        let list = [plan("a", "live", code: "OTHER"), plan("b", "live")]
        XCTAssertEqual(CrewUpcomingRules.shown(list, hostingCode: "ROOM1").map(\.id), ["a", "b"])
    }

    func testPlannedPlansAreNeverTouched() {
        let list = [plan("a", "scheduled", code: "ROOM1")]
        XCTAssertEqual(CrewUpcomingRules.shown(list, hostingCode: "ROOM1").count, 1)
    }
}
