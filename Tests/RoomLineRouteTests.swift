import XCTest

/// Day 29: where a private line to somebody picked to help goes. In view: the page. Hidden or silent: the call, and the
/// page quietly. Closed: the call. Not in the call: the page. A page that does not say counts as in view.
final class RoomLineRouteTests: XCTestCase {
    /// How their page is: connected, and what it last said (nil: an older page, which says nothing).
    private enum Page: CaseIterable {
        case inView, hidden, silent, closed, oldBuild

        var connected: Bool { self != .closed }
        /// What the service\u{2019}s list carries. Silence is answered there, as "not in view".
        var said: Bool? {
            switch self {
            case .inView: return true
            case .hidden, .silent: return false
            case .closed, .oldBuild: return nil
            }
        }
    }

    private func plan(_ page: Page, inCall: Bool) -> RoomChatPlan {
        var rows: [RoomPerson] = []
        var refs: [String: String] = [:]
        if inCall {
            rows.append(RoomPerson(id: "zoom:1", name: "Suresh", tint: .oat, place: "Participant", isRemote: true,
                                   menu: [.message, .remove]))
            refs["zoom:1"] = "a"
        }
        rows.append(RoomPerson(id: "crew:c1", name: "Suresh", tint: .oat, pass: .crew, place: "Moderator",
                               menu: [.message, .remove]))
        RoomPickRules.apply(&rows, picks: [RoomPick(ref: "a", name: "Suresh", role: .moderator, isIn: true, crewID: "c1")],
                            seats: [RoomPickSeat(id: "c1", connected: page.connected, inView: page.said ?? true)],
                            refs: refs, offers: [], runTaken: nil)
        var chat = RoomPickChat()
        _ = chat.follow(rows)
        let present = rows.map { RoomChatPerson(id: chat.one($0.id), name: $0.name) }
        let known = Dictionary(present.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // Out of the call with the page open, their row is the seat\u{2019}s: the conversation is found the same way.
        return chat.plan(open: chat.one(inCall ? "zoom:1" : "crew:c1"), known: known, present: present)
    }

    func testInViewAndAnOlderPageTakeItAlone() {
        for page in [Page.inView, .oldBuild] {
            XCTAssertEqual(plan(page, inCall: true),
                           RoomChatPlan(way: .page("crew:c1"), other: .call(1), marks: true), "\(page)")
        }
    }

    func testHiddenOrSilentItGoesByTheCallAndIsOnThePageQuietly() {
        for page in [Page.hidden, .silent] {
            XCTAssertEqual(plan(page, inCall: true),
                           RoomChatPlan(way: .call(1), quiet: "crew:c1", other: .page("crew:c1"), marks: true), "\(page)")
        }
    }

    func testClosedItGoesByTheCallAlone() {
        XCTAssertEqual(plan(.closed, inCall: true), RoomChatPlan(way: .call(1), other: .page("crew:c1"), marks: true))
    }

    func testOutOfTheCallThePageWhateverItSays() {
        for page in Page.allCases where page.connected {
            XCTAssertEqual(plan(page, inCall: false).way, .page("crew:c1"), "\(page)")
            XCTAssertNil(plan(page, inCall: false).quiet)
            XCTAssertNil(plan(page, inCall: false).other, "no second way to try")
        }
    }

    func testNeverEveryone() {
        for page in Page.allCases {
            for inCall in [true, false] {
                let plan = plan(page, inCall: inCall)
                XCTAssertNotEqual(plan.way, .everyone)
                XCTAssertNotEqual(plan.other, .everyone)
            }
        }
    }

    func testSomebodyByOurOwnLinkIsNotTheCall() {
        let open = RoomChatPlan.picked(call: "direct:k", seat: "crew:c1", pageOpen: true, inView: false, name: "Suresh")
        XCTAssertEqual(open.way, .page("crew:c1"))
        XCTAssertNil(open.quiet)
    }

    /// Every pair, with the chosen way failing, then both: what was tried, and whether it came back.
    func testAWayThatFailsIsFollowedByTheOtherOnceAndThenTheWordsComeBack() {
        for page in Page.allCases {
            for inCall in [true, false] {
                let plan = plan(page, inCall: inCall)
                for works in [Set<String>(), ["call"], ["page"], ["call", "page"]] {
                    var tried: [String] = [], quiet = 0, back = 0
                    plan.carry(
                        say: { _ in tried.append("call"); return works.contains("call") },
                        page: { _, failed in
                            tried.append("page")
                            if !works.contains("page") { failed("Not sent.") }
                        },
                        quietly: { _ in quiet += 1 }, back: { _ in back += 1 })
                    let name = "\(page) inCall:\(inCall) works:\(works.sorted())"
                    var ways: [String] = []
                    if case .page = plan.way { ways = ["page"] } else { ways = ["call"] }
                    if let other = plan.other { if case .page = other { ways.append("page") } else { ways.append("call") } }
                    let want = ways.firstIndex(where: works.contains).map { Array(ways.prefix($0 + 1)) } ?? ways
                    XCTAssertEqual(tried, want, name)
                    XCTAssertEqual(back, ways.contains(where: works.contains) ? 0 : 1, name)
                    XCTAssertEqual(quiet, plan.quiet != nil && tried.first == "call" && works.contains("call") ? 1 : 0, name)
                }
            }
        }
    }

    func testOnlyALineThatWentByTheCallSaysSo() {
        var marks = RoomZoomMarks()
        func line(_ id: String, _ text: String, to partner: String, mine: Bool = true) -> RoomChatLine {
            var line = RoomChatLine(id: id, name: mine ? "You" : "Suresh", text: text)
            (line.mine, line.partner) = (mine, partner)
            return line
        }
        marks.expect("Ready?", to: "zoom:1")
        var lines = [line("1", "Ready?", to: "zoom:2"), line("2", "Ready?", to: "zoom:1", mine: false),
                     line("3", "Ready?", to: "zoom:1"), line("4", "Ready?", to: "zoom:1")]
        marks.mark(&lines)
        XCTAssertEqual(lines.map(\.sentInZoom), [false, false, true, false])
        var again = [line("3", "Ready?", to: "zoom:1")]
        marks.mark(&again)
        XCTAssertTrue(again[0].sentInZoom, "and stays so")
    }
}

/// What the service is told and what its list says.
final class RoomLineWireTests: XCTestCase {
    func testTheWireCarriesIt() throws {
        let body = try XCTUnwrap(CrewRules.messageBody(cid: "c", to: "s", text: "Hi", inZoom: true))
        XCTAssertEqual((try JSONSerialization.jsonObject(with: body) as? [String: Any])?["inZoom"] as? Bool, true)
        let plain = try XCTUnwrap(CrewRules.messageBody(cid: "c", to: "s", text: "Hi"))
        XCTAssertNil((try JSONSerialization.jsonObject(with: plain) as? [String: Any])?["inZoom"])
        let list = Data(#"{"cohosts":[{"id":"a","name":"A","connected":true,"inView":false},{"id":"b","name":"B","connected":true}]}"#.utf8)
        XCTAssertEqual(CoHostRules.decodeListing(list)?.people.map(\.inView), [false, nil])
    }
}
