import XCTest

/// Day 28: which reactions the screens draw, what the panel lists, and the host\u{2019}s own.
final class RoomShownReactionTests: XCTestCase {
    func testTheDefaultIsFiveAndSkinTonesAndTheHeartAreTheSameEmoji() {
        let shown = RoomShownReactions.standard
        XCTAssertEqual(shown.list, ["👏", "👍", "❤️", "😂", "🎉"])
        XCTAssertTrue(shown.shows("👍🏽"))
        XCTAssertTrue(shown.shows("❤"))
        XCTAssertTrue(shown.shows("❤️"))
        XCTAssertFalse(shown.shows("😮"))
        XCTAssertFalse(RoomShownReactions(list: []).shows("👏"))
        XCTAssertTrue(RoomShownReactions(list: [], everything: true).shows("😮"))
    }

    func testLettingOneInAndOut() {
        let shown = RoomShownReactions.standard.with("🔥", true).with("👍🏿", false)
        XCTAssertEqual(shown.list, ["👏", "❤️", "😂", "🎉", "🔥"])
        XCTAssertEqual(shown.with("❤", true), shown)
        let odd = RoomShownReactions(list: ["👏", "👏🏽", "ab", "", "🔥"]).cleaned
        XCTAssertEqual(odd.list, ["👏", "🔥"])
        XCTAssertEqual(RoomShownReactions(list: RoomShownReactions.picker).cleaned.list.count, RoomShownReactions.most)
    }

    func testARoomFromBeforeHasTheDefaultAndAChoiceIsKept() throws {
        var setup = RoomSetup()
        XCTAssertEqual(setup.shownReactions, .standard)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(setup), as: UTF8.self).contains("shownReactions"))
        setup.shownReactions = RoomShownReactions(list: [], everything: false)
        let back = try JSONDecoder().decode(RoomSetup.self, from: JSONEncoder().encode(setup))
        XCTAssertEqual(back.shownReactions, setup.shownReactions)
    }

    func testComingInJoinsTheSameWithinTenSecondsNewestFirst() {
        var feed = RoomReactionFeed()
        let start = Date(timeIntervalSince1970: 0)
        feed.add("👏", count: 1, person: "zoom:1", at: start, shown: true)
        feed.add("👏", count: 4, person: nil, at: start, shown: true)
        feed.add("👏", count: 1, person: "zoom:1", at: start + 9, shown: true)
        feed.add("👏", count: 8, person: nil, at: start + 9, shown: true)
        feed.add("👏", count: 1, person: "zoom:1", at: start + 30, shown: false)
        let rows = feed.rows { _ in "Maya" }
        XCTAssertEqual(rows.map(\.name), ["Maya", nil, "Maya"])
        XCTAssertEqual(rows.map(\.count), [1, 12, 2])
        XCTAssertEqual(rows.map(\.shown), [false, true, true])
        XCTAssertEqual(rows[1].spoken, "12 👏 from the questions page")
        XCTAssertEqual(feed.came, [RoomReactionCount(emoji: "👏", count: 15)])
        for i in 0..<80 { feed.add("🔥", count: 1, person: "p\(i)", at: start + 40, shown: false) }
        XCTAssertEqual(feed.rows { $0 }.count, RoomReactionFeed.holds)
        XCTAssertEqual(feed.came.map(\.emoji), ["🔥", "👏"])
    }

    func testTheHostsOwnIsAtMostFiveASecondAndNeverTwice() {
        var own = RoomOwnReactions()
        XCTAssertEqual((0..<8).filter { _ in own.take(at: 10) }.count, 5)
        XCTAssertTrue(own.take(at: 11.1))
        own.wait(for: "👍", at: 20)
        XCTAssertFalse(own.isEcho("🎉", at: 20.1))
        XCTAssertTrue(own.isEcho("👍🏽", at: 20.5))
        XCTAssertFalse(own.isEcho("👍", at: 20.6), "one echo for one sent")
        own.wait(for: "👍", at: 30)
        XCTAssertFalse(own.isEcho("👍", at: 36), "from another device, later")
    }

    func testTheCardSitsOverItsButtonAndStaysOnTheScreen() {
        // A 700 bar column in a 920 window, the button 600 along it: centred over it.
        XCTAssertEqual(RoomSlimBar.shift(card: 290, over: 600, row: 700, window: 920, leading: 0, trailing: 0), 250)
        // 100 of the window off the right of the screen: the card stops at the edge.
        let shift = RoomSlimBar.shift(card: 290, over: 600, row: 700, window: 920, leading: 0, trailing: 100)
        XCTAssertEqual((920 - 290) / 2 + shift + 290, 920 - 100 - RoomSlimBar.margin)
    }

    func testTheSmileIsThereWithSomebodyOrQuestionsAndFoldsLast() {
        var m = RoomModel(room: SavedRoom(name: "Office"))
        m.people = [RoomPerson(id: "you", name: "You", tint: .wheat, place: "This Mac", isYou: true)]
        m.room.questionsOn = false
        XCTAssertFalse(m.offersReact)
        m.room.questionsOn = true
        XCTAssertTrue(m.offersReact)
        XCTAssertTrue(RoomPillRules.levels.prefix(5).allSatisfy { !$0.foldsReact })
        XCTAssertTrue(m.moreRows(foldsReact: true).contains(.react))
        XCTAssertFalse(m.moreRows().contains(.react))
        XCTAssertTrue(m.moreRows().contains(.reactions))
        let widest = RoomPillRules.levels[0]
        XCTAssertEqual(RoomPillRules.width(widest, words: 60, draw: false, react: true)
                       - RoomPillRules.width(widest, words: 60, draw: false),
                       RoomPillRules.button + RoomPillRules.spacing(compact: false))
    }
}
