import XCTest

/// One thing asks at a time in the whole room: the share over the picture, and the island\u{2019}s questions and news.
final class RoomAskingRulesTests: XCTestCase {
    private let office = SavedRoom(name: "Office")
    private let maya = RoomKnock(id: "maya", name: "Maya Raman", detail: "")
    private let urgent = RoomProblem(kind: .stillHeard, text: "Participants may still hear you.", button: "OK")

    /// A room just open, with the share to be asked and its displays not read.
    private func opening(_ change: (inout RoomModel) -> Void = { _ in }) -> RoomModel {
        var m = RoomModel(room: office)
        m.audience = RoomAudience()
        m.shareAsk = RoomShareCard(title: "Share your screen?")
        change(&m)
        return m
    }

    private func display(_ id: String, at: Int = 1, of: Int = 1) -> DisplayAsk {
        var ask = DisplayAsk(id: id, name: "DELL \(id)")
        (ask.at, ask.of) = (at, of)
        return ask
    }

    private func read(_ m: RoomModel, _ ask: DisplayAsk? = nil) -> RoomModel {
        var m = m
        m.audience?.displaysRead = true
        m.audience?.ask = ask
        m.audience?.hasNewScreen = ask != nil
        return m
    }

    /// Looks at `m` from `from` to `to`, as the island\u{2019}s clock does.
    private func run(_ desk: inout RoomIslandDesk, from: Double, to: Double, dialog: Bool = false) {
        var now = from
        while now <= to + 0.001 {
            _ = desk.tick(at: now, showing: desk.card != nil, held: false, dialog: dialog)
            now += 0.2
        }
    }

    private func up(_ desk: RoomIslandDesk) -> String {
        switch desk.turn {
        case .share: return desk.card.map { "share+\($0.key)" } ?? "share"
        default: return desk.card?.key ?? ""
        }
    }

    // MARK: As the room opens

    func testADisplayReadFirstIsAskedBeforeTheShare() {
        var desk = RoomIslandDesk()
        var m = opening()
        desk.take(m, at: 0)
        XCTAssertEqual(up(desk), "", "the displays are not read yet")
        m = read(m, display("a"))
        desk.take(m, at: 0.5)
        XCTAssertEqual(up(desk), "display|a|choose")
        m.turn = desk.turn
        XCTAssertNil(m.asking)
        m = read(m)
        desk.take(m, at: 2)
        XCTAssertEqual(up(desk), "", "a moment between two questions")
        run(&desk, from: 2.2, to: 2.6)
        XCTAssertEqual(up(desk), "share")
        m.turn = desk.turn
        XCTAssertEqual(m.asking, .share)
    }

    /// The share\u{2019}s card is made first; the displays come after.
    func testAShareMadeBeforeTheDisplaysAreReadStillWaits() {
        var desk = RoomIslandDesk()
        var m = opening { $0.audience = nil; $0.phase = .opening }
        desk.take(m, at: 0)
        run(&desk, from: 0.2, to: 10)
        XCTAssertEqual(up(desk), "", "the room is not up: its time has not begun")
        m = read(opening(), display("a"))
        desk.take(m, at: 11)
        XCTAssertEqual(up(desk), "display|a|choose")
    }

    func testTwoDisplaysThenTheShare() {
        var desk = RoomIslandDesk()
        var m = read(opening(), display("a", at: 1, of: 2))
        desk.take(m, at: 0)
        XCTAssertEqual(up(desk), "display|a|choose")
        m = read(m, display("b", at: 2, of: 2))
        desk.take(m, at: 1)
        XCTAssertEqual(up(desk), "")
        run(&desk, from: 1.2, to: 1.6)
        XCTAssertEqual(up(desk), "display|b|choose")
        m = read(m)
        desk.take(m, at: 3)
        run(&desk, from: 3.2, to: 3.6)
        XCTAssertEqual(up(desk), "share")
    }

    func testWithNoDisplayTheShareComesAtOnce() {
        var desk = RoomIslandDesk()
        desk.take(read(opening()), at: 0)
        XCTAssertEqual(up(desk), "share")
    }

    func testDisplaysNotReadInThreeSecondsAreNotWaitedFor() {
        var desk = RoomIslandDesk()
        desk.take(opening(), at: 0)
        run(&desk, from: 0.2, to: 2.8)
        XCTAssertEqual(up(desk), "")
        run(&desk, from: 3, to: 3.2)
        XCTAssertEqual(up(desk), "share")
        // Read late: the display waits behind the share card that is up.
        desk.take(read(opening(), display("a")), at: 4)
        XCTAssertEqual(up(desk), "share")
    }

    // MARK: Later

    func testAKnockTakesTheSharesPlaceAndTheShareComesBack() {
        var desk = RoomIslandDesk()
        var m = read(opening())
        desk.take(m, at: 0)
        m.knocks = [maya]
        desk.take(m, at: 1)
        XCTAssertEqual(up(desk), "door|maya")
        m.knocks = []
        desk.take(m, at: 2)
        XCTAssertEqual(up(desk), "")
        // A display plugged in meanwhile is still behind the share.
        desk.take(read(m, display("a")), at: 2.2)
        run(&desk, from: 2.4, to: 2.6)
        XCTAssertEqual(up(desk), "share")
    }

    func testAnUrgentProblemIsAtOnceAndTheNextInLineIsNot() {
        var desk = RoomIslandDesk()
        var m = read(opening())
        desk.take(m, at: 0)
        m.problem = urgent
        desk.take(m, at: 0.1)
        XCTAssertEqual(desk.card?.title, urgent.text)
    }

    func testTheNextPersonAtTheDoorComesAMomentAfterTheAnswer() {
        var desk = RoomIslandDesk()
        var m = read(opening { $0.shareAsk = nil })
        m.knocks = [maya]
        desk.take(m, at: 0)
        m.knocks = [maya, RoomKnock(id: "li", name: "Li", detail: "")]
        desk.take(m, at: 1)
        XCTAssertEqual(up(desk), "door|maya,li", "the same first in line: no gap")
        m.knocks = [RoomKnock(id: "li", name: "Li", detail: "")]
        desk.take(m, at: 2)
        XCTAssertEqual(up(desk), "")
        run(&desk, from: 2.2, to: 2.6)
        XCTAssertEqual(up(desk), "door|li")
    }

    func testAQuestionUpStaysWhenADisplayIsPluggedIn() {
        var desk = RoomIslandDesk()
        var m = read(opening { $0.shareAsk = nil })
        m.laptopAsking = "Ravi"
        desk.take(m, at: 0)
        desk.take(read(m, display("a")), at: 1)
        XCTAssertEqual(up(desk), "laptop|Ravi")
    }

    func testNothingLandsOnTheCountDownAndTheShareKeepsItsPlace() {
        var desk = RoomIslandDesk()
        var m = read(opening())
        desk.take(m, at: 0)
        m.countdown = 3
        m.laptopAsking = "Ravi"
        desk.take(m, at: 1)
        XCTAssertNil(desk.card)
        m.countdown = nil
        desk.take(m, at: 4)
        XCTAssertEqual(up(desk), "share")
    }

    // MARK: News

    func testNewsDuringAQuestionIsToldAfter() {
        var desk = RoomIslandDesk()
        var m = read(opening())
        desk.take(m, at: 0)
        m.toast = RoomToast(text: "Link copied", button: "OK")
        desk.take(m, at: 1)
        XCTAssertEqual(up(desk), "share", "nothing on the island over the share card")
        run(&desk, from: 1.2, to: 10)
        m.shareAsk = nil
        desk.take(m, at: 10.2)
        XCTAssertEqual(desk.card?.title, "Link copied")
    }

    func testNewsThatIsUpGivesWayToAQuestion() {
        var desk = RoomIslandDesk()
        var m = read(opening { $0.shareAsk = nil; $0.toast = RoomToast(text: "Link copied", button: "OK") })
        desk.take(m, at: 0)
        XCTAssertEqual(desk.card?.title, "Link copied")
        m.laptopAsking = "Ravi"
        desk.take(m, at: 1)
        XCTAssertEqual(up(desk), "laptop|Ravi")
        m.laptopAsking = nil
        desk.take(m, at: 2)
        XCTAssertEqual(desk.card?.title, "Link copied")
    }

    func testNewsGoneStaleBehindAQuestionIsDropped() {
        var desk = RoomIslandDesk()
        var m = read(opening())
        desk.take(m, at: 0)
        m.toast = RoomToast(text: "Link copied", button: "OK")
        desk.take(m, at: 1)
        run(&desk, from: 1.2, to: 22)
        m.shareAsk = nil
        desk.take(m, at: 22.2)
        XCTAssertNil(desk.card)
    }

    // MARK: Text may look blurry

    private func blurry(_ change: (inout RoomModel) -> Void = { _ in }) -> RoomModel {
        var m = read(opening())
        var setup = RoomSetup()
        setup.onePicture = true
        m.room.setup = setup
        m.pictureBlurry = true
        change(&m)
        return m
    }

    func testBlurryWaitsForEveryQuestionHoweverLongThenIsSaidOnce() {
        var desk = RoomIslandDesk()
        var m = blurry()
        desk.take(m, at: 0)
        run(&desk, from: 0.2, to: 60)
        XCTAssertEqual(up(desk), "share")
        m.shareAsk = nil
        desk.take(m, at: 60.2)
        run(&desk, from: 60.4, to: 61)
        XCTAssertNil(desk.card, "a second after the last question")
        run(&desk, from: 61.2, to: 61.6)
        XCTAssertEqual(desk.card?.title, RoomPictureLayout.blurry)
        run(&desk, from: 61.8, to: 70)
        XCTAssertNil(desk.card)
        desk.take(m, at: 71)
        run(&desk, from: 71, to: 75)
        XCTAssertNil(desk.card, "once")
    }

    func testBlurryWaitsForADialog() {
        var desk = RoomIslandDesk()
        var m = blurry { $0.shareAsk = nil; $0.sheet = .close }
        desk.take(m, at: 0)
        run(&desk, from: 0.2, to: 5)
        XCTAssertNil(desk.card, "a sheet in the room")
        m.sheet = nil
        desk.take(m, at: 5.2)
        run(&desk, from: 5.4, to: 30, dialog: true)
        XCTAssertNil(desk.card, "a dialog over the page")
        run(&desk, from: 30.2, to: 31.6)
        XCTAssertEqual(desk.card?.key, RoomIslandDesk.blurryCard)
    }

    func testBlurryGivesWayToAQuestionAndIsSaidAfter() {
        var desk = RoomIslandDesk()
        var m = blurry { $0.shareAsk = nil }
        desk.take(m, at: 0)
        run(&desk, from: 0.2, to: 1.4)
        XCTAssertEqual(desk.card?.key, RoomIslandDesk.blurryCard)
        m.knocks = [maya]
        desk.take(m, at: 2)
        XCTAssertEqual(desk.card?.key, "door|maya")
        m.knocks = []
        desk.take(m, at: 3)
        run(&desk, from: 3.2, to: 4.4)
        XCTAssertEqual(desk.card?.key, RoomIslandDesk.blurryCard)
        run(&desk, from: 4.6, to: 12)
        XCTAssertNil(desk.card)
        run(&desk, from: 12.2, to: 16)
        XCTAssertNil(desk.card)
    }

    func testBlurryIsDroppedOnlyWhenThePictureIsNoLongerLimited() {
        var desk = RoomIslandDesk()
        var m = blurry()
        desk.take(m, at: 0)
        m.pictureBlurry = false
        m.shareAsk = nil
        desk.take(m, at: 1)
        run(&desk, from: 1.2, to: 5)
        XCTAssertNil(desk.card)
    }

    // MARK: The pill

    func testNoNewDisplayPillWhileTheDisplayIsAskedAbout() {
        var m = read(opening(), display("a"))
        XCTAssertNil(m.audiencePill)
        m.audience?.ask = nil
        XCTAssertEqual(m.audiencePill?.title, "New display", "put away without an answer")
    }
}
