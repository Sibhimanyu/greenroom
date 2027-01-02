import XCTest

/// The one session of the website and the Mac: what is read from the server, and what follows from it.
final class LabLiveModelsTests: XCTestCase {
    private func snapshot(role: LabLiveRole, connected: [String: Bool]) -> LabLiveSnapshot {
        LabLiveSnapshot(session: "s", place: "p", lab: "Lab", name: "n", website: nil, started: 0,
                        you: .init(email: "me@example.com", role: role), host: .init(email: "me@example.com", name: "Me"), crew: [], knocks: nil,
                        laptops: connected.sorted { $0.key < $1.key }.map { LabLiveLaptop(laptop: $0.key, name: $0.key, connected: $0.value) }, left: nil)
    }

    func testWhatIsDoneToTheConnections() {
        let c = LabLiveRules.change(snapshot(role: .operating, connected: ["a": true, "b": true, "c": false, "d": true]),
                                    linked: ["b": .host, "d": .operating, "gone": .operating], away: [])
        XCTAssertEqual(c.join, ["a"])
        XCTAssertEqual(c.rejoin, ["b"], "the laptop closed it when the role changed")
        XCTAssertEqual(c.drop, ["gone"])
        XCTAssertEqual(LabLiveRules.change(snapshot(role: .host, connected: ["a": true]), linked: [:], away: ["a"]), .init())
        XCTAssertEqual(LabLiveRules.change(nil, linked: ["a": .host], away: []).drop, ["a"])
    }

    func testRoles() {
        XCTAssertEqual(LabLiveRole.operating.rawValue, "operator")
        XCTAssertEqual(LabLiveRole.allCases.map(\.mayDrive), [true, true, false])
        XCTAssertEqual(LabLiveRole.allCases.map(\.isHost), [true, false, false])
    }

    func testAChoiceTooOldForAMacIsNotReady() {
        let row = LabLiveRules.laptops([.init(laptop: "a", name: "A", kind: nil, online: true, ready: true, why: "", until: nil, bonjour: "bb", mac: false)],
                                       place: "p", lab: "Lab")[0]
        XCTAssertFalse(row.ready)
        XCTAssertEqual(row.why, "old_agent")
    }

    func testMessagesOnceInOrderAndUnread() {
        func m(_ n: Int, _ kind: String = "chat", from: String = "a@example.com") -> LabLiveMessage {
            LabLiveMessage(n: n, kind: kind, text: "", email: from, name: "", at: 0)
        }
        let all = LabLiveRules.merge([m(2), m(5)], [m(3), m(5)])
        XCTAssertEqual(all.map(\.n), [2, 3, 5])
        XCTAssertEqual(LabLiveRules.unread(all + [m(6, "note"), m(7, from: "me@example.com")], after: 2, me: "me@example.com"), 2)
    }

    func testWhatEachRoleSeesAndMayChange() {
        XCTAssertEqual(LabLiveRules.panels(.moderator), [.crew, .heatmap])
        XCTAssertEqual(LabLiveRules.panels(.operating), LabPanelTab.allCases)
        XCTAssertEqual(LabLiveRules.panels(nil), LabPanelTab.allCases)
        let host = LabLiveSnapshot.You(email: "me@example.com", role: .host)
        func crew(_ email: String, starter: Bool = false) -> LabLiveCrew { LabLiveCrew(email: email, name: "n", role: .moderator, starter: starter) }
        XCTAssertTrue(LabLiveRules.mayChange(crew("a@example.com"), you: host))
        XCTAssertFalse(LabLiveRules.mayChange(crew("me@example.com"), you: host))
        XCTAssertFalse(LabLiveRules.mayChange(crew("a@example.com", starter: true), you: host))
        XCTAssertFalse(LabLiveRules.mayChange(crew("a@example.com"), you: .init(email: "me@example.com", role: .operating)))
    }

    func testChatAndNotesAreWorded() {
        XCTAssertEqual(LabLiveRules.sayNote(chat: true, private: true, recording: true), "Private. Not saved, gone when the session ends.")
        XCTAssertEqual(LabLiveRules.sayNote(chat: true, private: false, recording: true), "The crew sees this. Saved with the recording. The tester never sees it.")
        XCTAssertEqual(LabLiveRules.sayNote(chat: false, private: false, recording: true), "The tester never sees it.")
        XCTAssertEqual(LabLiveRules.sayNote(chat: false, private: false, recording: false), "Notes written now are not saved with a recording. The tester never sees them.")
        XCTAssertEqual(LabLiveRules.sayNote(chat: true, private: false, recording: false), "The crew sees this. Not recording, so it is not saved. The tester never sees it.")
        XCTAssertEqual(LabLiveRules.note("missed it", tag: "Bug"), "Bug: missed it")
        XCTAssertEqual(LabLiveRules.note("", tag: "Bug"), "Bug")
        var m = LabLiveMessage(n: 1, kind: "chat", text: "", email: "a@example.com", name: "Ravi", laptopName: "Lab-01", at: 0)
        XCTAssertEqual(LabLiveRules.meta(m, me: "me@example.com", time: "2:00 PM").rest, "2:00 PM \u{00B7} Lab-01")
        m.private = true
        m.to = LabLivePerson(email: "me@example.com", name: "Me")
        XCTAssertEqual(LabLiveRules.meta(m, me: "me@example.com", time: "2:00 PM").lead, "Ravi to you")
        XCTAssertEqual(LabLiveRules.meta(m, me: "a@example.com", time: "2:00 PM").lead, "You to Me")
        XCTAssertEqual(LabLiveRules.meta(m, me: "a@example.com", time: "2:00 PM").rest, "2:00 PM, private")
        let note = LabLiveMessage(n: 2, kind: "note", text: "", email: "a@example.com", name: "Ravi", laptopName: "Lab-01", tester: "Tester 1", t: 12, at: 0)
        XCTAssertEqual(LabLiveRules.meta(note, me: "me@example.com", time: "2:00 PM").lead, "0:12")
    }

    func testAvatarsHaveTheWebsitesLetters() {
        XCTAssertEqual(LabAdminRules.initials("Ada", "ada@example.com"), "AD")
        XCTAssertEqual(LabAdminRules.initials("Ada Byron King", "ada@example.com"), "AK")
        XCTAssertEqual(LabAdminRules.initials(nil, "ada@example.com"), "A")
        XCTAssertEqual(LabAdminRules.initials("", ""), "?")
    }

    func testASnapshotAsTheServerSendsIt() throws {
        let text = """
        {"session":"a1","place":"0f","lab":"Northside Lab","name":"Checkout test","website":"https://shop.example.com","started":1798700000000,
         "you":{"email":"arun@example.com","role":"operator","starter":false,"mayTakeOver":false,"mayTakeBack":false},
         "host":{"email":"meera@example.com","name":"Meera","away":false},
         "crew":[{"email":"meera@example.com","name":"Meera","role":"host","here":true,"starter":true}],
         "laptops":[{"laptop":"1a","name":"Lab-01","kind":"MacBook Air","key":"MF","connected":true,"lostAt":0,"tester":"Tester 3","round":3,
           "rec":{"state":"on","take":2,"since":1798700100000,"problem":""},"sections":[{"id":41,"n":1,"name":"Find a tin","from":26.4}],
           "control":{"email":"meera@example.com","name":"Meera","until":1798700900000},"ask":null,"talk":null,"finishing":""}],
         "left":[{"laptop":"2b","name":"Lab-02","reason":"freed","by":"Priya","at":1}]}
        """
        let s = try JSONDecoder().decode(LabLiveSnapshot.self, from: Data(text.utf8))
        XCTAssertEqual(s.you.role, .operating)
        XCTAssertEqual(s.laptops.first?.rec?.state, "on")
        XCTAssertEqual(s.laptops.first?.control?.name, "Meera")
        XCTAssertEqual(LabLiveRules.problem(left: s.left?.first?.reason ?? ""), .accessTaken)
        XCTAssertNil(LabLiveRules.problem(left: "host"))
        XCTAssertFalse(LabLiveRules.isID("../x"))
    }
}
