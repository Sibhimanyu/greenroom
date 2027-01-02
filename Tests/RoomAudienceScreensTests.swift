import XCTest

/// The open room's screens on a made-up desk.
@MainActor final class RoomAudienceScreensTests: XCTestCase {
    private let desk = FakeDesk()
    private var setup = RoomSetup()
    private lazy var screens: RoomAudienceScreens = {
        let made = RoomAudienceScreens(desk: desk)
        made.keep = { [unowned self] _, change in change(&setup) }
        desk.audience = { [unowned made] in made.audienceScreens }
        return made
    }()
    private lazy var actions: RoomAudienceActions = {
        var a = RoomAudienceActions()
        screens.wire(&a)
        return a
    }()
    private let room = DisplayShow.audience(layout: "room")
    private let chat = DisplayShow.mine([.chat], own: nil)

    private func open(plugged: Set<String> = []) {
        desk.plugged = plugged
        desk.roomIsOpen = true
        screens.open(UUID(), setup: setup)
        screens.follow(up: true)
        desk.pass(1)
    }

    private func beat() {
        screens.poll()
        desk.pass(1)
    }

    private func press(_ id: String, _ show: DisplayShow) {
        actions.showOn(id, show)
        desk.pass(1)
    }

    /// The lid shut with one other screen: said once, and the audience screen is back with the lid within the minute.
    func testTheShutLidIsSaidOnceAndTheScreenComesBack() {
        open(plugged: ["a"])
        press("a", room)
        var said: [String] = []
        screens.say = { said.append($0) }
        desk.lidOpen = false
        desk.window = "a"
        screens.screensMoved()
        beat()
        XCTAssertNil(screens.rules.on)
        XCTAssertEqual(screens.note, RoomAudienceRules.lidShut)
        desk.pass(5)
        screens.screensMoved()
        beat()
        XCTAssertEqual(said, [RoomAudienceRules.lidShut])
        desk.lidOpen = true
        screens.screensMoved()
        beat()
        XCTAssertEqual(screens.rules.on, "a")
        XCTAssertNil(screens.note)
    }

    func testTwoMirroredProjectorsAreOneDisplay() {
        desk.mirrored = ["a", "b"]
        desk.mirrors = [ScreenMirror(id: "a", main: "a"), ScreenMirror(id: "b", main: "a")]
        open(plugged: ["a", "b"])
        beat()
        XCTAssertEqual(screens.rules.screens.map(\.id), ["a"])
        XCTAssertFalse(screens.rules.saysMirrored)
    }

    func testAPluggedInDisplayAsksAndNothingGoesUpUntilThePress() {
        setup.uses = RoomScreenUses(audience: true, second: true)
        open()
        desk.plugged = ["a"]
        screens.screensMoved()
        desk.pass(1)
        XCTAssertEqual(screens.rules.question, "a")
        XCTAssertFalse(desk.projector.isOpen)
        XCTAssertNil(desk.people)
        XCTAssertEqual(desk.attention, 1)
        var audience = RoomAudience()
        screens.write(into: &audience)
        XCTAssertEqual(audience.ask, DisplayAsk(id: "a", name: "a", last: nil, number: 1))
        XCTAssertEqual(audience.known, [DisplayKnown(id: "a", name: "a", show: .nothing, isHere: true)])
        press("a", room)
        XCTAssertEqual(desk.projector.screen, "a")
        XCTAssertEqual(setup.screens.map(\.show), [room])
    }

    func testEveryDisplayGetsItsOwnWindowAndASecondAudienceOneCopies() {
        open(plugged: ["a", "b", "c", "d"])
        press("a", room)
        press("b", room)
        press("c", chat)
        press("d", .mine([.everyone], own: nil))
        XCTAssertEqual(desk.projector.screen, "a")
        XCTAssertEqual(desk.copies, ["b"])
        XCTAssertEqual(desk.mine, [RoomMineDisplay(id: "c", pieces: [.chat], own: nil),
                                   RoomMineDisplay(id: "d", pieces: [.everyone], own: nil)])
        XCTAssertEqual(screens.audienceScreens, ["a", "b"])
        XCTAssertEqual(screens.usedScreens, ["a", "b", "c", "d"])
        // The first pulled: the copy becomes the Projector\u{2019}s.
        desk.plugged.remove("a")
        screens.screensMoved()
        desk.pass(1)
        XCTAssertEqual(desk.projector.screen, "b")
        XCTAssertEqual(desk.copies, [])
        screens.close()
        XCTAssertEqual(desk.mine, [])
        XCTAssertFalse(desk.projector.isOpen)
    }

    func testAPressChoosesTheAudienceLayoutAndItIsKept() {
        open(plugged: ["a"])
        press("a", .audience(layout: "auto"))
        XCTAssertEqual(setup.audience.layout, .auto)
        screens.follow(layout: "recording")
        desk.pass(1)
        XCTAssertEqual(screens.rules.shown["a"], .audience(layout: "recording"))
        XCTAssertEqual(setup.screens.map(\.show), [.audience(layout: "recording")])
    }

    func testAChangeStillSettlingWhenTheScreensSleptIsLookedAtAfterAMissedWake() {
        open()
        desk.plugged = ["a"]
        screens.screensMoved()
        screens.sleep()
        desk.pass(30)
        beat()
        beat()
        XCTAssertEqual(screens.rules.question, "a")
    }

    func testAPulledScreenComesBackOnThoughTheRoomsWindowWasPutOnIt() {
        open(plugged: ["a"])
        press("a", room)
        desk.plugged = []
        screens.screensMoved()
        desk.pass(5)
        // macOS returns a window to the display it was on; here the room's, to the one that was plugged back.
        desk.plugged = ["a"]
        desk.window = "a"
        screens.screensMoved()
        desk.pass(1)
        XCTAssertEqual(screens.rules.on, "a")
        XCTAssertEqual(desk.window, "lap", "and the room's window is moved off it")
    }

    func testTheProjectorStaysShutWhileALaptopHasIt() {
        open(plugged: ["a", "b"])
        screens.laptop(holdsMyScreen: true, live: true)
        press("a", room)
        press("b", room)
        XCTAssertFalse(desk.projector.isOpen)
        XCTAssertEqual(desk.copies, [])
    }

    func testTurnOnMovesTheAudienceAndTurnOffTakesEveryCopyDown() {
        open(plugged: ["a", "b"])
        press("a", room)
        actions.turnOn("b")
        desk.pass(1)
        XCTAssertEqual(screens.rules.audienceOn, ["b"])
        press("a", room)
        var turnedOff = false
        screens.turnedOff = { turnedOff = true }
        actions.turnOff()
        desk.pass(1)
        XCTAssertTrue(turnedOff)
        XCTAssertFalse(desk.projector.isOpen)
        XCTAssertEqual(desk.copies, [])
        XCTAssertNil(screens.rules.question, "turned off is not asked about")
    }

    func testADisplayGivenSomethingElseInTheOpenRoomActsAtOnce() {
        open(plugged: ["a", "b"])
        press("a", chat)
        press("b", .mine([.everyone], own: nil))
        setup.screens[setup.screens.firstIndex { $0.identity.uuid == "a" }!].show = .mine([.questions], own: nil)
        screens.apply(setup, swapped: false)
        desk.pass(1)
        XCTAssertEqual(desk.mine, [RoomMineDisplay(id: "a", pieces: [.questions], own: nil),
                                   RoomMineDisplay(id: "b", pieces: [.everyone], own: nil)])
        XCTAssertEqual(setup.screens.first { $0.identity.uuid == "a" }?.show, .mine([.questions], own: nil))
    }

    func testTheFirstDisplayGivenToYouTakesTheLayoutMadeBeforeItWasThere() {
        setup.uses = RoomScreenUses(second: true, pieces: [.questions, .chat])
        setup.mineLayout = "made"
        open()
        desk.plugged = ["a"]
        screens.screensMoved()
        desk.pass(1)
        press("a", .mine([.questions, .chat], own: nil))
        XCTAssertEqual(desk.mine, [RoomMineDisplay(id: "a", pieces: [.questions, .chat], own: "made")])
    }

    func testRoomSettingsActAtOnce() {
        open(plugged: ["a"])
        press("a", chat)
        setup.uses?.pieces = [.everyone]
        screens.apply(setup, swapped: false)
        desk.pass(1)
        XCTAssertEqual(desk.mine.first?.pieces, [.everyone])
        setup.uses?.second = false
        screens.apply(setup, swapped: false)
        desk.pass(1)
        XCTAssertNil(desk.people)
    }
}
