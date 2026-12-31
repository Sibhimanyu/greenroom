import XCTest

final class RoomLaptopCableTests: XCTestCase {
    private typealias Laptop = RoomLaptopCable.Laptop

    private func maya(_ state: StageBigReport.State = .idle, second: Bool = false, can: Bool = true, slot: Int = 1) -> Laptop {
        Laptop(slot: slot, name: "Maya", report: StageBigReport(can: can, second: second, state: state))
    }
    private let tv = RoomLaptopCable.Screen(name: "LG TV", plugged: true, showing: true)
    private let nothing = RoomLaptopCable.Screen()

    @discardableResult
    private func step(_ cable: inout RoomLaptopCable, _ laptops: [Laptop], _ screen: RoomLaptopCable.Screen? = nil) -> [String] {
        cable.step(laptops, screen: screen ?? tv, onAir: 1)
    }

    func testOnlyWhileALaptopThatKnowsAboutItPresents() {
        var cable = RoomLaptopCable()
        step(&cable, [])
        XCTAssertNil(cable.panel)
        step(&cable, [Laptop(slot: 1, name: "Maya", report: nil)])
        XCTAssertNil(cable.panel, "an older page is not offered")
        step(&cable, [maya(second: true)])
        XCTAssertEqual(cable.panel?.rows.map(\.title), ["My Mac", "Maya\u{2019}s laptop"])
        XCTAssertEqual(cable.panel?.rows.map(\.detail), ["LG TV, showing now", "A second screen is plugged in there"])
        XCTAssertEqual(cable.panel?.rows.map(\.selected), [true, false])
    }

    func testMyMacKeepsShowingUntilTheirPageSaysItIsUp() {
        var cable = RoomLaptopCable()
        step(&cable, [maya()])
        cable.choose(1)
        for state: StageBigReport.State in [.idle, .plug, .reshare, .blocked, .ready] {
            step(&cable, [maya(state)])
            XCTAssertFalse(cable.keepsMyScreenClosed, "\(state)")
            XCTAssertEqual(cable.panel?.waiting, "Maya")
        }
        XCTAssertEqual(cable.panel?.rows.last?.detail, "Waiting for Maya to press the button")
        step(&cable, [maya(.live, second: true)])
        XCTAssertTrue(cable.keepsMyScreenClosed)
        XCTAssertEqual(cable.panel?.live, "Maya")
        XCTAssertNil(cable.panel?.waiting)
    }

    func testCancelGoesBackAndRemindCountsUp() {
        var cable = RoomLaptopCable()
        step(&cable, [maya()])
        cable.remind()
        XCTAssertEqual(cable.ask, 0, "nobody to remind")
        cable.choose(1)
        cable.remind(); cable.remind()
        XCTAssertEqual(cable.ask, 2)
        cable.choose(nil)
        XCTAssertNil(cable.chosen)
        XCTAssertFalse(cable.keepsMyScreenClosed)
        XCTAssertEqual(cable.panel?.rows.first?.selected, true)
    }

    func testWhenItComesOffNothingSwitchesByItself() {
        var cable = RoomLaptopCable()
        // Plugged in here again after a minute: the screen asks, and nothing has it yet.
        let asked = RoomLaptopCable.Screen(name: "LG TV", plugged: true, showing: false)
        step(&cable, [maya()])
        cable.choose(1)
        step(&cable, [maya(.live, second: true)], nothing)
        XCTAssertEqual(step(&cable, [maya(.left)], nothing), ["The audience screen is not on Maya\u{2019}s laptop."])
        XCTAssertTrue(cable.keepsMyScreenClosed)
        XCTAssertEqual(cable.chosen, 1)
        XCTAssertEqual(cable.panel?.lost, "Not on the audience screen")
        XCTAssertEqual(step(&cable, [maya(.left)], asked), [], "said once")
        XCTAssertTrue(cable.keepsMyScreenClosed, "plugged in here again, and still nothing switches")
        step(&cable, [maya(.live, second: true)], asked)
        XCTAssertEqual(cable.panel?.live, "Maya")
        step(&cable, [maya(.left)], asked)
        cable.takeBack()
        XCTAssertFalse(cable.keepsMyScreenClosed)
        XCTAssertNil(cable.panel?.lost)
    }

    func testPluggedBackInWithinAMinuteItIsThisMacsAgain() {
        // The screen rules put it straight back: showing again, without a question.
        var cable = RoomLaptopCable()
        step(&cable, [maya()])
        step(&cable, [maya()], nothing)
        cable.choose(1)
        step(&cable, [maya(.live, second: true)], nothing)
        step(&cable, [maya(.left)], nothing)
        XCTAssertTrue(cable.keepsMyScreenClosed)
        XCTAssertEqual(step(&cable, [maya(.left)]), [])
        XCTAssertNil(cable.chosen)
        XCTAssertFalse(cable.keepsMyScreenClosed)

        // Their page says so later than this Mac sees its screen.
        step(&cable, [maya()], nothing)
        cable.choose(1)
        step(&cable, [maya(.live, second: true)], nothing)
        step(&cable, [maya(.live, second: true)])
        XCTAssertTrue(cable.keepsMyScreenClosed)
        XCTAssertEqual(step(&cable, [maya(.left)]), [])
        XCTAssertFalse(cable.keepsMyScreenClosed)
    }

    func testAnsweringForAScreenHereTakesItBack() {
        var cable = RoomLaptopCable()
        step(&cable, [maya()])
        cable.choose(1)
        step(&cable, [maya(.live, second: true)], nothing)
        step(&cable, [], nothing)
        XCTAssertTrue(cable.keepsMyScreenClosed)
        cable.takeBack()
        XCTAssertFalse(cable.keepsMyScreenClosed)

        // With nothing to take back, a cable question stays.
        step(&cable, [maya(second: true)])
        XCTAssertEqual(cable.asking, "Maya")
        cable.takeBack()
        XCTAssertEqual(cable.asking, "Maya")
    }

    func testALaptopThatLeaves() {
        var cable = RoomLaptopCable()
        step(&cable, [maya()])
        cable.choose(1)
        XCTAssertEqual(step(&cable, []), ["Maya left."], "it never got there: My Mac still has it")
        XCTAssertNil(cable.chosen)
        XCTAssertFalse(cable.keepsMyScreenClosed)

        step(&cable, [maya()])
        cable.choose(1)
        step(&cable, [maya(.live, second: true)])
        XCTAssertEqual(step(&cable, []), ["Maya\u{2019}s laptop is not connected."])
        XCTAssertNil(cable.chosen, "whoever takes the slot next is not asked")
        XCTAssertTrue(cable.keepsMyScreenClosed)
        XCTAssertNotNil(cable.panel?.lost)
        cable.choose(nil)
        XCTAssertNil(cable.panel)
    }

    func testUnpluggedHereAsksOnlyAboutALaptopWithASecondDisplay() {
        var cable = RoomLaptopCable()
        step(&cable, [maya()])
        step(&cable, [maya()], nothing)
        XCTAssertNil(cable.asking, "no second display there")
        step(&cable, [maya(second: true)], nothing)
        XCTAssertEqual(cable.asking, "Maya", "plugged in there later")
        XCTAssertEqual(RoomLaptopWords.questionWords("Maya"),
                       "Maya\u{2019}s laptop has a second display. Show the audience screen on it?")
    }

    func testUnpluggedHereWithASecondDisplayThereAsksAgain() {
        var cable = RoomLaptopCable()
        step(&cable, [maya(second: true)])
        cable.notNow()
        step(&cable, [maya(second: true)])
        XCTAssertNil(cable.asking, "not now")
        step(&cable, [maya(second: true)], nothing)
        XCTAssertEqual(cable.asking, "Maya", "the screen came out here")
        cable.notNow()
        step(&cable, [maya(second: true)], nothing)
        XCTAssertNil(cable.asking)

        step(&cable, [maya(second: true)])
        step(&cable, [maya(second: true)], nothing)
        XCTAssertEqual(cable.asking, "Maya")
        step(&cable, [maya()], nothing)
        XCTAssertNil(cable.asking, "unplugged there")
    }

    func testThisMacsScreenUpAgainWithdrawsTheQuestion() {
        var cable = RoomLaptopCable()
        step(&cable, [maya(second: true)])
        cable.notNow()
        step(&cable, [maya(second: true)], nothing)
        XCTAssertEqual(cable.asking, "Maya")
        step(&cable, [maya(second: true)], .init(name: "LG TV", plugged: true, showing: false))
        XCTAssertEqual(cable.asking, "Maya", "only plugged in")
        step(&cable, [maya(second: true)])
        XCTAssertNil(cable.asking, "up here again")

        step(&cable, [maya()])
        step(&cable, [maya(second: true)])
        XCTAssertEqual(cable.asking, "Maya", "plugged in there while this one shows")
        step(&cable, [maya(second: true)])
        XCTAssertEqual(cable.asking, "Maya")
    }

    func testUnpluggedHerePicksTheLaptopThatHasTheDisplay() {
        var cable = RoomLaptopCable()
        let sam = Laptop(slot: 2, name: "Sam", report: StageBigReport(can: true, second: true, state: .idle))
        step(&cable, [maya(), sam])
        cable.notNow()
        step(&cable, [maya(), sam], nothing)
        XCTAssertEqual(cable.asking, "Sam", "Maya is on air and has no second display")
    }

    func testASecondScreenThereAsksOnce() {
        var cable = RoomLaptopCable()
        step(&cable, [maya()])
        XCTAssertNil(cable.asking)
        step(&cable, [maya(second: true)])
        XCTAssertEqual(cable.askingSlot, 1)
        cable.notNow()
        step(&cable, [maya(second: true)])
        XCTAssertNil(cable.asking)
        step(&cable, [maya()])
        step(&cable, [maya(second: true)])
        XCTAssertEqual(cable.asking, "Maya", "plugged in again")
        step(&cable, [maya()])
        XCTAssertNil(cable.asking, "pulled out before it was answered")
    }

    func testABrowserThatCannotIsChosenAndWaitedFor() {
        var cable = RoomLaptopCable()
        step(&cable, [maya(second: true, can: false)])
        XCTAssertNil(cable.asking)
        XCTAssertEqual(cable.panel?.rows.last?.needsChrome, true)
        XCTAssertEqual(cable.panel?.rows.last?.detail, "")
        cable.choose(1)
        XCTAssertEqual(cable.chosen, 1)
        step(&cable, [maya(second: true, can: false)])
        XCTAssertEqual(cable.panel?.waiting, "Maya")
        XCTAssertEqual(cable.panel?.rows.last?.detail, "Waiting for Maya to open it in Ulaa, Chrome or Edge")
        XCTAssertFalse(cable.keepsMyScreenClosed)
    }

    func testSeveralLaptopsAreARowEach() {
        var cable = RoomLaptopCable()
        let sam = Laptop(slot: 2, name: "Sam", report: StageBigReport(can: true, second: false, state: .idle))
        step(&cable, [maya(), sam])
        XCTAssertEqual(cable.panel?.rows.map(\.title), ["My Mac", "Maya\u{2019}s laptop", "Sam\u{2019}s laptop"])
        cable.choose(2)
        XCTAssertEqual(cable.panel?.rows.map(\.selected), [false, false, true])
        XCTAssertEqual(cable.panel?.waiting, "Sam")
    }

    // MARK: The messages

    func testThePagesWord() {
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"big","can":true,"second":false,"state":"plug"}"#),
                       .big(StageBigReport(can: true, second: false, state: .plug)))
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"big","can":true,"state":"plug"}"#), .unknown)
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"big","can":true,"second":true,"state":"live","cards":true}"#),
                       .big(StageBigReport(can: true, second: true, state: .live, cards: true)))
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"big","can":true,"second":true,"state":"new"}"#), .unknown)
    }

    func testInARoomTheLaptopOnlySharesUntilItSaysItsAudienceScreenIsLive() {
        let wish = StageBigWish(want: true, ask: 1)
        XCTAssertEqual(StageCapsRules.mode(.room, wish: wish, report: nil), .share, "the page has not said what it can do yet")
        XCTAssertEqual(StageCapsRules.mode(.room, wish: wish, report: StageBigReport(can: true, second: true, state: .idle)), .share)
        XCTAssertEqual(StageCapsRules.mode(.share, wish: wish, report: StageBigReport(can: true, second: true, state: .live)), .room)
        XCTAssertEqual(StageCapsRules.mode(.room, wish: nil, report: nil), .room, "outside a room, as before")
        XCTAssertEqual(StageCapsRules.mode(.share, wish: nil, report: nil), .share)
    }

    func testCapsSayWhatTheRoomWantsOnlyInARoom() throws {
        XCTAssertFalse(StageControlWords.capsAsking(fps: 30, mode: "share", seq: 1).contains("big"))
        let words = StageControlWords.capsAsking(fps: 30, mode: "share", seq: 1, big: StageBigWish(want: false, ask: 0))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(words.utf8)) as? [String: Any])
        let big = try XCTUnwrap(object["big"] as? [String: Any])
        XCTAssertEqual(big["want"] as? Bool, false)
        XCTAssertEqual(big["ask"] as? Int, 0)
        var last = CapsSnapshot(fps: 30, open: false, projector: false, reason: "", standby: nil, mode: .share, bigWant: true)
        var now = last
        now.bigAsk = 1
        XCTAssertTrue(StageCapsRules.shouldSend(last: last, now: now, force: false), "Remind goes out")
        last = now
        XCTAssertFalse(StageCapsRules.shouldSend(last: last, now: now, force: false))
    }

    func testChatBesideTheSlides() throws {
        let lines = (1...8).map { StageSideLine(name: String(repeating: "n", count: 60), text: "\($0)" + String(repeating: "t", count: 300)) }
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(StageControlWords.side(lines).utf8)) as? [String: Any])
        let chat = try XCTUnwrap(object["chat"] as? [[String: String]])
        XCTAssertEqual(object["type"] as? String, "side")
        XCTAssertEqual(chat.count, 6)
        XCTAssertEqual(chat.first?["text"]?.first, "3", "the newest six")
        XCTAssertEqual(chat.first?["name"]?.count, 40)
        XCTAssertEqual(chat.first?["text"]?.count, 200)
        XCTAssertEqual(StageControlWords.side([]), #"{"chat":[],"type":"side"}"#)
    }

    /// Day 29: the room remembers a laptop, and the wish is given by itself only while no screen here is up.
    func testARememberedLaptopIsAskedForByItselfUnlessThisMacsScreenIsUp() {
        var cable = RoomLaptopCable()
        _ = cable.step([maya(second: true)], screen: tv, onAir: 1, remembered: "Maya")
        XCTAssertNil(cable.chosen, "this Mac\u{2019}s screen is up")
        _ = cable.step([maya(second: true)], screen: nothing, onAir: 1, remembered: "Maya")
        XCTAssertEqual(cable.chosen, 1)
    }

    func testAPresenterJoiningWouldBeGivenItOnlyWhileNobodyHasIt() {
        var cable = RoomLaptopCable()
        XCTAssertFalse(cable.offersNext(remembered: nil, showing: false), "the room keeps no laptop")
        XCTAssertTrue(cable.offersNext(remembered: "Maya", showing: false))
        XCTAssertFalse(cable.offersNext(remembered: "Maya", showing: true), "this Mac\u{2019}s audience screen is up")
        _ = cable.step([maya(second: true)], screen: nothing, onAir: 1, remembered: "Maya")
        XCTAssertFalse(cable.offersNext(remembered: "Maya", showing: false), "Maya has it")
        var reloading = maya(second: true)
        reloading.reconnecting = true
        _ = cable.step([reloading], screen: nothing, onAir: 1, remembered: "Maya")
        XCTAssertTrue(cable.offersNext(remembered: "Maya", showing: false), "her reload")
    }
}
