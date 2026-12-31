import XCTest

final class PeopleFieldRulesTests: XCTestCase {
    private func p(_ email: String, _ name: String? = nil, recent: Bool = false) -> PersonSuggestion { PersonSuggestion(email: email, name: name, recent: recent) }

    // MARK: when to look

    func testUnderTwoCharactersIsRecentAtOnceAndTypingWaits200ms() {
        XCTAssertEqual(PeopleFieldRules.lookup(token: ""), .recent)
        XCTAssertEqual(PeopleFieldRules.lookup(token: " m "), .recent)
        XCTAssertEqual(PeopleFieldRules.lookup(token: "me"), .search("me"))
        XCTAssertEqual(PeopleFieldRules.delay(for: .recent), 0)
        XCTAssertEqual(PeopleFieldRules.delay(for: .search("me")), 0.2, accuracy: 0.0001)
    }

    func testTheTokenIsThePieceAfterTheLastSeparatorInASeveralBox() {
        XCTAssertEqual(PeopleFieldRules.token(of: "a@b.co, mee", several: true), "mee")
        XCTAssertEqual(PeopleFieldRules.token(of: "a@b.co; c@d.co,\n", several: true), "")
        XCTAssertEqual(PeopleFieldRules.token(of: "  meera rao ", several: false), "meera rao")
        XCTAssertEqual(PeopleFieldRules.token(of: "a, b", several: false), "a, b")
    }

    // MARK: the list

    func testRecentFirstThenOrgWithoutDuplicatesYouOrAnyoneAlreadyChosen() {
        let a = DirectoryAnswer(people: [p("org1@z.com", "Org One"), p("me@z.com", "Me"), p("Rec@z.com", "Rec", recent: true), p("rec@z.com", nil, recent: true),
                                         p("org2@z.com"), p("chosen@z.com", recent: true)], org: .ok)
        let rows = PeopleFieldRules.rows(answer: a, token: "", exclude: ["Chosen@z.com"], own: "ME@z.com")
        XCTAssertEqual(rows, [.person(p("Rec@z.com", "Rec", recent: true)), .person(p("org1@z.com", "Org One")), .person(p("org2@z.com"))])
    }

    func testAtMostEightPeople() {
        let a = DirectoryAnswer(people: (1...12).map { p("p\($0)@z.com", recent: $0 > 9) }, org: .ok)
        let rows = PeopleFieldRules.rows(answer: a, token: "", exclude: [], own: nil)
        XCTAssertEqual(rows.count, 8)
        XCTAssertEqual(rows.first, .person(p("p10@z.com", recent: true)))
    }

    func testAWholeAddressNobodySuggestedGetsAnAddRow() {
        let a = DirectoryAnswer(people: [p("meera@z.com", "Meera")], org: .ok)
        XCTAssertEqual(PeopleFieldRules.rows(answer: a, token: "new@x.org", exclude: [], own: nil).last, .add("new@x.org"))
        XCTAssertEqual(PeopleFieldRules.rows(answer: a, token: "Meera@z.com", exclude: [], own: nil), [.person(p("meera@z.com", "Meera"))])
        XCTAssertEqual(PeopleFieldRules.rows(answer: a, token: "meera", exclude: [], own: nil).count, 1)
        XCTAssertFalse(PeopleFieldRules.rows(answer: a, token: "me@z.com", exclude: ["me@z.com"], own: nil).contains(.add("me@z.com")))
        XCTAssertFalse(PeopleFieldRules.rows(answer: a, token: "me@z.com", exclude: [], own: "ME@z.com").contains(.add("me@z.com")))
    }

    func testAddWorksWithNoAnswerAtAll() {
        XCTAssertEqual(PeopleFieldRules.rows(answer: DirectoryAnswer.empty, token: "a@b.co", exclude: [], own: nil), [.add("a@b.co")])
        XCTAssertEqual(PeopleFieldRules.rows(answer: nil, token: "a@b.co", exclude: [], own: nil), [])
        XCTAssertEqual(PeopleFieldRules.rows(answer: .empty, token: "mee", exclude: [], own: nil), [])
    }

    func testTheConnectRowIsLastAndOnlyWhenTheOrgNeedsConnecting() {
        for org in [DirectoryOrg.needsConnect, .needsReconnect] {
            let rows = PeopleFieldRules.rows(answer: DirectoryAnswer(people: [p("a@z.com", recent: true)], org: org), token: "x@y.co", exclude: [], own: nil)
            XCTAssertEqual(rows.last, .connect)
            XCTAssertEqual(rows.count, 3)
        }
        XCTAssertEqual(PeopleFieldRules.rows(answer: DirectoryAnswer(people: [], org: .needsConnect), token: "", exclude: [], own: nil), [.connect])
        for org in [DirectoryOrg.ok, .refused, .unavailable] {
            XCTAssertFalse(PeopleFieldRules.rows(answer: DirectoryAnswer(people: [p("a@z.com")], org: org), token: "", exclude: [], own: nil).contains(.connect))
        }
    }

    func testAHintShowsWhenFocusedEmptyWithNobodyRecentAndTheOrgSearchable() {
        let hint = PeopleFieldRules.Row.hint(PeopleFieldRules.typeANameHint)
        XCTAssertEqual(PeopleFieldRules.rows(answer: DirectoryAnswer(people: [], org: .ok), token: "", exclude: [], own: nil), [hint])
        XCTAssertEqual(PeopleFieldRules.rows(answer: DirectoryAnswer(people: [], org: .ok), token: "m", exclude: [], own: nil), [hint])
        // Not when someone is recent, the connect row says it instead, the org is unreachable, nothing was answered, or text is typed.
        XCTAssertFalse(PeopleFieldRules.rows(answer: DirectoryAnswer(people: [p("a@z.com", recent: true)], org: .ok), token: "", exclude: [], own: nil).contains(hint))
        XCTAssertEqual(PeopleFieldRules.rows(answer: DirectoryAnswer(people: [], org: .needsConnect), token: "", exclude: [], own: nil), [.connect])
        XCTAssertEqual(PeopleFieldRules.rows(answer: DirectoryAnswer(people: [], org: .unavailable), token: "", exclude: [], own: nil), [])
        XCTAssertEqual(PeopleFieldRules.rows(answer: .empty, token: "", exclude: [], own: nil), [])
        XCTAssertEqual(PeopleFieldRules.rows(answer: DirectoryAnswer(people: [], org: .ok), token: "mee", exclude: [], own: nil), [])
        // The only person is you: nobody to show, so the hint.
        XCTAssertEqual(PeopleFieldRules.rows(answer: DirectoryAnswer(people: [p("me@z.com", recent: true)], org: .ok), token: "", exclude: [], own: "me@z.com"), [hint])
        XCTAssertTrue(PeopleFieldRules.shows(rows: [hint], focused: true))
    }

    func testAHintIsNeverPickedByAKey() {
        let hint = PeopleFieldRules.Row.hint("help")
        XCTAssertFalse(hint.isPickable)
        XCTAssertNil(PeopleFieldRules.moved(nil, by: 1, rows: [hint]))
        XCTAssertNil(PeopleFieldRules.moved(0, by: -1, rows: [hint]))
        XCTAssertEqual(PeopleFieldRules.activation(key: .returnKey, rows: [hint], highlighted: 0), .takeTyped)
        XCTAssertEqual(PeopleFieldRules.activation(key: .tab, rows: [hint], highlighted: 0), .passThrough)
        // Arrows skip a hint among real rows.
        let rows: [PeopleFieldRules.Row] = [hint, .person(p("a@z.com")), .add("b@z.com")]
        XCTAssertEqual(PeopleFieldRules.moved(nil, by: 1, rows: rows), 1)
        XCTAssertEqual(PeopleFieldRules.moved(nil, by: -1, rows: rows), 2)
        XCTAssertEqual(PeopleFieldRules.moved(2, by: 1, rows: rows), 1)
        XCTAssertEqual(PeopleFieldRules.spoken(hint), "help")
    }

    func testTheListShowsOnlyFocusedWithRows() {
        XCTAssertTrue(PeopleFieldRules.shows(rows: [.connect], focused: true))
        XCTAssertFalse(PeopleFieldRules.shows(rows: [.connect], focused: false))
        XCTAssertFalse(PeopleFieldRules.shows(rows: [], focused: true))
    }

    // MARK: keys

    func testArrowsWrapAndStartFromTheEnds() {
        XCTAssertEqual(PeopleFieldRules.moved(nil, by: 1, count: 3), 0)
        XCTAssertEqual(PeopleFieldRules.moved(nil, by: -1, count: 3), 2)
        XCTAssertEqual(PeopleFieldRules.moved(2, by: 1, count: 3), 0)
        XCTAssertEqual(PeopleFieldRules.moved(0, by: -1, count: 3), 2)
        XCTAssertEqual(PeopleFieldRules.moved(1, by: 1, count: 3), 2)
        XCTAssertNil(PeopleFieldRules.moved(0, by: 1, count: 0))
        XCTAssertEqual(PeopleFieldRules.clamped(5, count: 3), 2)
        XCTAssertNil(PeopleFieldRules.clamped(1, count: 0))
        XCTAssertNil(PeopleFieldRules.clamped(nil, count: 3))
    }

    func testReturnAndTabPickTheHighlightedRowElseTakeTypedOrPassThrough() {
        let rows: [PeopleFieldRules.Row] = [.person(p("a@z.com")), .add("b@z.com")]
        XCTAssertEqual(PeopleFieldRules.activation(key: .returnKey, rows: rows, highlighted: 1), .pick(.add("b@z.com")))
        XCTAssertEqual(PeopleFieldRules.activation(key: .tab, rows: rows, highlighted: 0), .pick(.person(p("a@z.com"))))
        XCTAssertEqual(PeopleFieldRules.activation(key: .returnKey, rows: rows, highlighted: nil), .takeTyped)
        XCTAssertEqual(PeopleFieldRules.activation(key: .tab, rows: rows, highlighted: nil), .passThrough)
        XCTAssertEqual(PeopleFieldRules.activation(key: .returnKey, rows: rows, highlighted: 7), .takeTyped)
    }

    func testBackspaceTakesBackTheLastChipOnlyFromAnEmptyBox() {
        XCTAssertTrue(PeopleFieldRules.backspaceRemovesChip(text: "", chips: ["a@b.co"]))
        XCTAssertFalse(PeopleFieldRules.backspaceRemovesChip(text: "x", chips: ["a@b.co"]))
        XCTAssertFalse(PeopleFieldRules.backspaceRemovesChip(text: "", chips: []))
    }

    // MARK: chips and pasted lists

    func testACommaClosesAChipAndTheRestStaysTyped() {
        let c = PeopleFieldRules.commit("Meera@Zoho.com, rav", existing: [], own: nil, final: false)
        XCTAssertEqual(c.added, ["meera@zoho.com"]); XCTAssertEqual(c.leftover, "rav"); XCTAssertNil(c.message)
    }

    func testTheFirstPieceIsNotTakenWhileTypingWithoutASeparator() {
        let c = PeopleFieldRules.commit("meera@zoho.com", existing: [], own: nil, final: false)
        XCTAssertTrue(c.added.isEmpty); XCTAssertEqual(c.leftover, "meera@zoho.com")
        let f = PeopleFieldRules.commit("meera@zoho.com", existing: [], own: nil, final: true)
        XCTAssertEqual(f.added, ["meera@zoho.com"]); XCTAssertEqual(f.leftover, "")
    }

    func testATrailingSpaceWhileTypingANameIsKept() {
        XCTAssertEqual(PeopleFieldRules.commit("Meera ", existing: [], own: nil, final: false).leftover, "Meera ")
    }

    func testAPastedListInAnyMixOfSeparators() {
        let c = PeopleFieldRules.commit("a@x.co, b@x.co;c@x.co\nd@x.co e@x.co", existing: [], own: nil, final: false)
        XCTAssertEqual(c.added, ["a@x.co", "b@x.co", "c@x.co", "d@x.co", "e@x.co"]); XCTAssertEqual(c.leftover, "")
    }

    func testNameAndAngleBracketAddressesAreAddresses() {
        let c = PeopleFieldRules.commit("Meera Rao <Meera@Zoho.com>, \"Ravi K\" <ravi@zoho.com>", existing: [], own: nil, final: false)
        XCTAssertEqual(c.added, ["meera@zoho.com", "ravi@zoho.com"]); XCTAssertNil(c.message)
        XCTAssertEqual(PeopleFieldRules.commit("Meera Rao <meera@zoho.com>", existing: [], own: nil, final: false).added, ["meera@zoho.com"])
    }

    func testRepeatedAlreadyChosenAndYourOwnAddressAreSkipped() {
        let c = PeopleFieldRules.commit("a@x.co, A@x.co, b@x.co, me@x.co, c@x.co,", existing: ["B@x.co"], own: "ME@x.co", final: false)
        XCTAssertEqual(c.added, ["a@x.co", "c@x.co"])
        XCTAssertEqual(c.message, "me@x.co is you.")
    }

    func testWhatIsNotAnAddressStaysWithAReason() {
        let c = PeopleFieldRules.commit("a@x.co, ravi@, b@x.co", existing: [], own: nil, final: true)
        XCTAssertEqual(c.added, ["a@x.co", "b@x.co"]); XCTAssertEqual(c.leftover, "ravi@")
        XCTAssertEqual(c.message, "\u{201C}ravi@\u{201D} is not an email address.")
        let two = PeopleFieldRules.commit("x, y", existing: [], own: nil, final: true)
        XCTAssertEqual(two.message, "These are not email addresses: x, y."); XCTAssertEqual(two.leftover, "x, y")
    }

    func testAddressRules() {
        XCTAssertTrue(PeopleFieldRules.isEmail("a@b.co"))
        XCTAssertFalse(PeopleFieldRules.isEmail("a@b"))
        XCTAssertFalse(PeopleFieldRules.isEmail("a b@c.co"))
        XCTAssertFalse(PeopleFieldRules.isEmail("meera"))
        XCTAssertTrue(PeopleFieldRules.isComplete("a@b.co c@d.co"))
        XCTAssertFalse(PeopleFieldRules.isComplete("a@b.co"))
        XCTAssertFalse(PeopleFieldRules.isComplete("Meera <meera@z"))
    }

    // MARK: words

    func testInitialsAndSpokenRows() {
        XCTAssertEqual(PeopleFieldRules.initials(name: "Meera Rao", email: "x@y.co"), "MR")
        XCTAssertEqual(PeopleFieldRules.initials(name: "Meera", email: "x@y.co"), "ME")
        XCTAssertEqual(PeopleFieldRules.initials(name: nil, email: "meera.iyer@x.com"), "MI")
        XCTAssertEqual(PeopleFieldRules.initials(name: nil, email: "ravi@x.com"), "RA")
        XCTAssertEqual(PeopleFieldRules.spoken(.person(p("a@z.com", "Asha", recent: true))), "Asha, a@z.com, Recent")
        XCTAssertEqual(PeopleFieldRules.spoken(.add("a@z.com")), "Add a@z.com")
        XCTAssertEqual(PeopleFieldRules.spoken(.connect), "Connect WorkDrive to search your organisation")
    }
}

@MainActor
final class DirectoryClientTests: XCTestCase {
    private func make(_ t: FakeServiceTransport, signedIn: Bool = true) -> DirectoryClient {
        DirectoryClient(service: ServiceClient(origin: "https://svc.example", transport: t, token: { "T" }, onSignedOut: {}), isSignedIn: { signedIn })
    }

    func testSearchReadsPeopleAndOrg() async {
        let t = FakeServiceTransport()
        t.script = [.reply(200, #"{"people":[{"email":"a@z.com","name":"Asha Rao","source":"recent"},{"email":"b@z.com","name":"","source":"org"}],"org":"needs_connect"}"#)]
        let a = await make(t).search("as h&x")
        XCTAssertEqual(a.people, [PersonSuggestion(email: "a@z.com", name: "Asha Rao", recent: true), PersonSuggestion(email: "b@z.com", name: nil, recent: false)])
        XCTAssertEqual(a.org, .needsConnect)
        XCTAssertEqual(t.requests[0].url?.absoluteString, "https://svc.example/api/directory/search?q=as%20h%26x")
        XCTAssertEqual(t.requests[0].value(forHTTPHeaderField: "Authorization"), "Bearer T")
    }

    func testTheReplyIsReadForgivingly() {
        let a = DirectoryRules.decode(Data(#"{"people":[{"mail":"A@z.com","displayName":"A","recent":true},{"name":"no address"},"junk",{"email":"a@z.com"}],"org":"Needs-Reconnect"}"#.utf8))
        XCTAssertEqual(a.people.map(\.email), ["A@z.com"]); XCTAssertTrue(a.people[0].recent); XCTAssertEqual(a.org, .needsReconnect)
        XCTAssertEqual(DirectoryRules.decode(Data(#"{"org":"something new"}"#.utf8)), DirectoryAnswer(people: [], org: nil))
        XCTAssertEqual(DirectoryRules.decode(Data("not json".utf8)), .empty)
        XCTAssertEqual(DirectoryRules.decode(Data(#"[{"email":"x@y.co"}]"#.utf8)).people.count, 1)
        XCTAssertEqual(DirectoryRules.decode(Data(#"{"people":null,"org":7}"#.utf8)), .empty)
    }

    func testFailuresAndSignedOutAreAnEmptyAnswerAndSignedOutSendsNothing() async {
        let t = FakeServiceTransport(); t.script = [.reply(429, "{}"), .fail(URLError(.timedOut)), .reply(500, "x")]
        let c = make(t)
        let r1 = await c.search("me"), r2 = await c.search("me"), r3 = await c.search("me")
        XCTAssertEqual(r1, .empty); XCTAssertEqual(r2, .empty); XCTAssertEqual(r3, .empty)
        let off = FakeServiceTransport()
        let r4 = await make(off, signedIn: false).search("me")
        XCTAssertEqual(r4, .empty); XCTAssertTrue(off.requests.isEmpty)
    }

    func testPeopleLookupAsksWithEncodedAddressesAndReadsZuidsAndPhotoHost() async {
        let t = FakeServiceTransport()
        t.script = [.reply(200, #"{"photoHost":"contacts.zoho.in","people":{"A@z.com":{"zuid":"123","name":"Asha Rao"},"b@z.com":{"zuid":456},"c@z.com":{"name":"No id"}}}"#)]
        let a = await make(t).people(emails: ["a@z.com", "b+x@z.com"])
        XCTAssertEqual(t.requests[0].url?.absoluteString, "https://svc.example/api/directory/people?emails=a@z.com,b%2Bx@z.com")
        XCTAssertEqual(a?.photoHost, "contacts.zoho.in")
        XCTAssertEqual(a?.people, ["a@z.com": .init(zuid: "123", name: "Asha Rao"), "b@z.com": .init(zuid: "456", name: nil)])
    }

    func testPeopleLookupIsNilWhenSignedOutEmptyOrFailing() async {
        let t = FakeServiceTransport(); t.script = [.reply(500, "x"), .reply(200, "not json")]
        let c = make(t)
        let r1 = await c.people(emails: ["a@z.com"]), r2 = await c.people(emails: ["a@z.com"]), r3 = await c.people(emails: [])
        XCTAssertNil(r1); XCTAssertNil(r2); XCTAssertNil(r3)
        let off = FakeServiceTransport()
        let r4 = await make(off, signedIn: false).people(emails: ["a@z.com"])
        XCTAssertNil(r4); XCTAssertTrue(off.requests.isEmpty)
    }

    func testSearchAnswersCarryZuidAndPhotoHost() {
        let a = DirectoryRules.decode(Data(#"{"photoHost":"contacts.zoho.in","people":[{"email":"a@z.com","zuid":"99"},{"email":"b@z.com","zuid":77},{"email":"c@z.com"}],"org":"ok"}"#.utf8))
        XCTAssertEqual(a.people.map(\.zuid), ["99", "77", nil])
        XCTAssertEqual(a.photoHost, "contacts.zoho.in")
        XCTAssertNil(DirectoryRules.decode(Data(#"{"photoHost":"evil.com/x","people":[]}"#.utf8)).photoHost)
    }

    func testAServerWithoutSearchFallsBackToRecent() async {
        let t = FakeServiceTransport(); t.script = [.reply(404, "{}"), .reply(200, #"{"people":[{"email":"a@z.com"}]}"#)]
        let a = await make(t).search("")
        XCTAssertEqual(t.requests.map { $0.url?.path }, ["/api/directory/search", "/api/directory/recent"])
        XCTAssertEqual(a.people, [PersonSuggestion(email: "a@z.com", name: nil, recent: true)])
    }
}
