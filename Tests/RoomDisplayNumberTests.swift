import XCTest

/// One number for each display while the room is open, the same on the display, the island and Displays (2 Jan).
final class RoomDisplayNumberTests: XCTestCase {
    private func screen(_ uuid: String, name: String? = nil, serial: UInt32? = nil, x: Double = 0) -> ScreenSeen {
        ScreenSeen(identity: ScreenIdentity(uuid: uuid, name: name ?? uuid, vendor: 1,
                                            serial: serial ?? UInt32(uuid.unicodeScalars.reduce(0) { $0 + Int($1.value) })), x: x)
    }
    private func twin(_ uuid: String, x: Double) -> ScreenSeen { screen(uuid, name: "Dell", serial: 0, x: x) }
    private let laptop = ScreenSeen(identity: ScreenIdentity(uuid: "lap", name: "Built-in", vendor: 9, serial: 9))
    private func plug(_ s: inout RoomScreens, _ extras: [ScreenSeen], at: TimeInterval, room: String = "lap") {
        s.handle(.world(ScreenWorld(screens: [laptop] + extras, roomScreen: room), at: at))
    }
    private func opened(_ extras: [ScreenSeen]) -> RoomScreens {
        var s = RoomScreens()
        s.handle(.open([]))
        plug(&s, extras, at: 0)
        return s
    }
    private let mine = DisplayShow.mine([.chat], own: nil)
    private let audience = DisplayShow.audience(layout: "room")

    func testOneDisplayIsNumberOneWhileItIsAskedAbout() {
        var s = opened([screen("a")])
        XCTAssertEqual(s.numbers, ["a": 1])
        XCTAssertEqual(s.ask?.number, 1)
        s.handle(.show("a", mine))
        XCTAssertEqual(s.numbers, [:], "gone the moment it is answered")
    }

    func testPutOffItHasNoNumberUntilItIsAskedAgain() {
        var s = opened([screen("a")])
        s.handle(.later)
        XCTAssertEqual(s.numbers, [:])
        s.handle(.askAgain)
        XCTAssertEqual(s.numbers, ["a": 1])
        s.handle(.notNow("a"))
        XCTAssertEqual(s.numbers, [:])
    }

    func testALaterOneIsTwoAndBothKeepTheirsThroughAReplug() {
        var s = opened([screen("a")])
        plug(&s, [screen("a"), screen("b")], at: 5)
        XCTAssertEqual(s.numbers, ["a": 1, "b": 2])
        plug(&s, [], at: 10)
        XCTAssertEqual(s.numbers, [:], "gone once unplugged")
        plug(&s, [screen("b")], at: 500)
        XCTAssertEqual(s.numbers, ["b": 2])
        XCTAssertEqual(s.ask?.number, 2)
        plug(&s, [screen("b"), screen("a")], at: 501)
        XCTAssertEqual(s.numbers, ["a": 1, "b": 2])
    }

    func testSeveralAtOnceAreNumberedAndAskedLeftToRight() {
        let s = opened([screen("b", x: 1920), screen("a", x: -1920)])
        XCTAssertEqual(s.numbers, ["a": 1, "b": 2])
        XCTAssertEqual(s.ask?.id, "a")
        XCTAssertEqual(s.ask?.number, 1)
    }

    func testTheRoomsOwnDisplayHasNoNumber() {
        var s = RoomScreens()
        s.handle(.open([]))
        plug(&s, [screen("a")], at: 0, room: "a")
        XCTAssertEqual(s.numbers, ["lap": 1])
    }

    func testNeverOverTheAudienceScreenOrAScreenOfYours() {
        var s = opened([screen("a"), screen("b"), screen("c")])
        s.handle(.show("a", audience))
        XCTAssertEqual(s.numbers, ["b": 2, "c": 3])
        s.handle(.show("b", mine))
        XCTAssertEqual(s.numbers, ["c": 3])
        // Two alike: the one showing something stays bare.
        var t = opened([twin("l", x: -100), twin("r", x: 100)])
        t.handle(.show("l", audience))
        XCTAssertEqual(t.numbers, ["r": 2])
    }

    func testTwoAlikeBothShowTheirsWhileOneIsAskedAbout() {
        var s = opened([twin("l", x: -100), twin("r", x: 100)])
        s.handle(.later)
        XCTAssertEqual(s.question, "r")
        XCTAssertEqual(s.numbers, ["l": 1, "r": 2])
    }

    func testNothingIsLeftAfterClosingAndTheNextVisitStartsAtOne() {
        var s = opened([screen("a")])
        plug(&s, [screen("a"), screen("b")], at: 5)
        s.handle(.close)
        XCTAssertEqual(s.numbers, [:])
        s.handle(.open([]))
        plug(&s, [screen("b")], at: 10)
        XCTAssertEqual(s.numbers, ["b": 1])
    }

    // MARK: The island

    private func card(_ s: RoomScreens) -> IslandCard? {
        s.ask.map { RoomIslandRules.display($0, picking: nil, setup: RoomSetup()) }
    }

    func testTheCardCarriesTheNumberOnTheDisplayForOne() {
        let s = opened([screen("a", name: "DELL S2725QC")])
        XCTAssertEqual(card(s)?.number, 1)
        XCTAssertEqual(card(s)?.number, s.numbers["a"])
        XCTAssertEqual(card(s)?.title, "What is this display?")
        XCTAssertEqual(card(s)?.detail, "DELL S2725QC")
    }

    func testForSeveralTheTitleAndTheMarkSayTheSameNumberAndNothingSaysOneOfTwo() {
        var s = opened([screen("a")])
        plug(&s, [screen("a"), screen("b")], at: 5)
        s.handle(.later)
        XCTAssertEqual(s.question, "b")
        XCTAssertEqual(card(s)?.number, 2)
        var t = opened([screen("a", x: 0), screen("b", x: 10)])
        XCTAssertEqual(card(t)?.title, "What is display 1?")
        XCTAssertEqual(card(t)?.detail, "a")
        t.handle(.show("a", audience))
        XCTAssertEqual(card(t)?.number, 2)
        XCTAssertEqual(card(t)?.title, "What is display 2?")
        XCTAssertEqual(card(t)?.detail, "b")
    }

    func testTwoAlikeCarryTheirNumbersAndSides() {
        var s = opened([twin("r", x: 100), twin("l", x: -100)])
        XCTAssertEqual(card(s)?.number, 1)
        XCTAssertEqual(card(s)?.detail, "Dell, the left one")
        s.handle(.show("l", audience))
        XCTAssertEqual(card(s)?.number, 2)
        XCTAssertEqual(card(s)?.detail, "Dell, the right one")
    }

    func testThreeAlikeAreToldApartWithoutASecondNumber() {
        let s = opened([twin("l", x: -100), twin("m", x: 0), twin("r", x: 100)])
        XCTAssertEqual(["l", "m", "r"].map(s.label), ["Dell, 1st from the left", "Dell, 2nd from the left",
                                                      "Dell, 3rd from the left"])
    }

    func testShowItAgainHasTheMarkToo() {
        var first = opened([screen("a")])
        first.handle(.show("a", mine))
        var s = RoomScreens()
        s.handle(.open(first.answers, uses: first.uses))
        plug(&s, [screen("a")], at: 0)
        XCTAssertNotNil(s.ask?.last)
        XCTAssertEqual(card(s)?.number, 1)
    }

    func testTheIslandsWordsKeepTheNumberAndSayItWithTheName() {
        let s = opened([screen("a", name: "DELL S2725QC")])
        let words = card(s).flatMap { RoomsIslandWords.from(.room($0)) }
        XCTAssertEqual(words?.number, 1)
        XCTAssertEqual(words?.markSpoken, "Display 1, DELL S2725QC")
        let other = RoomsIslandWords.from(.room(IslandCard(key: "k", title: "Recording paused", symbol: "pause")))
        XCTAssertNil(other?.number, "every other card keeps its symbol")
    }

    // MARK: Displays

    func testTheRowsOfDisplaysThatAreHereHaveTheNumberAndOnesAwayHaveNone() {
        let known = [DisplayKnown(id: "a", name: "A", show: audience, isHere: true),
                     DisplayKnown(id: "z", name: "Z", show: audience)]
        let lists = RoomDisplaysRules.lists(known, plugged: [RoomAudienceDisplay(id: "a", name: "A", number: 1)], asking: nil)
        XCTAssertEqual(lists.here.map(\.number), [1])
        XCTAssertEqual(lists.away.map(\.number), [nil])
    }
}
