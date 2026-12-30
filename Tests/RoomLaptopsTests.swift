import XCTest

/// Laptops in an open room, over a stand-in engine and line.
@MainActor final class RoomLaptopsTests: XCTestCase {
    private var home: URL!
    private var engine: FakeRoom!
    private var line: FakeLaptopLine!
    private var visit: RoomVisit!
    private var laptops: RoomLaptops!
    private var actions = RoomActions()
    private var said: [String] = []
    private var held: [Bool] = []
    private var turnedOn: [String] = []
    private var redraws = 0
    private var clock = Date(timeIntervalSince1970: 1000)
    private var mine: RoomAudience?

    override func setUp() async throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("laptops-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        engine = FakeRoom()
        line = FakeLaptopLine()
        engine.line = line
        visit = RoomVisit(engine: engine, library: RoomLibrary(folder: home, firstName: "Hall"))
        XCTAssertTrue(visit.open(visit.library.rooms[0].id))
        engine.up()
        engine.roomLaptopAsked = true
        said = []; held = []; turnedOn = []; redraws = 0; mine = nil
        laptops = RoomLaptops(engine: engine, line: line, visit: visit, now: { [unowned self] in clock })
        laptops.say = { [unowned self] in said.append($0) }
        laptops.sayBriefly = { [unowned self] in said.append($0) }
        laptops.redraw = { [unowned self] in redraws += 1 }
        laptops.screen = { [unowned self] in mine }
        laptops.holdMyScreen = { [unowned self] on, _ in held.append(on) }
        laptops.turnOnMyScreen = { [unowned self] in turnedOn.append($0) }
        actions = RoomActions()
        laptops.wire(&actions)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: home) }

    private func beat() { laptops.follow(); laptops.stepCable() }

    private var shown: [String] { engine.asked.filter { $0.hasPrefix("show laptop") } }

    func testOfTwoWithOneNameTheOneThatDropsIsSaidAndTheOtherIsNotPutUp() {
        line.join(1, "Sam", sharing: true)
        beat()
        line.join(2, "Sam")
        beat()
        line.leave(1)
        beat(); beat()
        XCTAssertEqual(engine.shareTarget.kind, .nothing)
        XCTAssertEqual(said, ["Sam\u{2019}s screen is no longer shown."])
        XCTAssertEqual(shown, ["show laptop 1"])
        // The other one reloads later: it never had the screen.
        line.leave(2)
        beat()
        clock += 61
        line.join(2, "Sam")
        beat()
        XCTAssertEqual(shown, ["show laptop 1"])
    }

    func testOfTwoWithOneNameTheOneThatComesBackGetsTheScreen() {
        line.join(1, "Sam", sharing: true)
        beat()
        line.join(2, "Sam")
        beat()
        line.leave(1)
        beat()
        line.join(3, "Sam", sharing: true)
        beat()
        XCTAssertEqual(shown, ["show laptop 1", "show laptop 3"])
    }

    func testALaptopThatReloadsBetweenTwoBeatsKeepsTheScreen() {
        line.join(1, "Maya", sharing: true)
        beat()
        line.join(2, "Ravi")
        beat()
        line.reload(1)
        line.rejoin(1)
        line.picturedSlots.insert(1)
        line.onAirSlot = 1
        beat()
        XCTAssertEqual(engine.shareTarget.kind, .presentation)
        XCTAssertEqual(line.onAirSlot, 1)
        XCTAssertEqual(said, [])
    }

    func testALaptopThatOnlyStopsSharingIsNotPutBackUp() {
        line.join(1, "Maya", sharing: true)
        beat()
        line.picturedSlots.remove(1)
        beat(); beat()
        XCTAssertEqual(engine.shareTarget.kind, .nothing)
        XCTAssertEqual(shown, ["show laptop 1"])
    }

    func testALaptopThatComesBackDoesNotTakeTheScreenFromWhatIsSharedNow() {
        line.join(1, "Maya", sharing: true)
        beat()
        line.leave(1)
        beat()
        engine.shareTarget = FakeRoom.shared(.whiteboard)
        beat()
        line.join(1, "Maya")
        beat()
        XCTAssertEqual(engine.shareTarget.kind, .whiteboard)
    }

    func testALaptopSharingGoesUpByItselfAndASecondIsAskedAbout() {
        line.join(1, "Maya", sharing: true)
        beat()
        XCTAssertEqual(engine.asked, ["show laptop 1"])
        line.join(2, "Sam", sharing: true)
        beat()
        XCTAssertEqual(engine.asked, ["show laptop 1"], "something is shared: asked first")
        XCTAssertEqual(visit.state.laptopShows.asking?.name, "Sam")
        actions.showLaptop()
        XCTAssertEqual(engine.asked.last, "show laptop 2")
        XCTAssertEqual(visit.state.sharedLaptop, nil)
        XCTAssertNil(visit.state.laptopShows.asking)
        XCTAssertEqual(redraws, 1)
    }

    func testALaptopThatDropsAndComesBackWithinAMinuteGetsTheScreenAgain() {
        line.join(1, "Maya", sharing: true)
        beat(); beat()
        XCTAssertEqual(visit.state.sharedLaptop, "Maya")
        line.leave(1)
        beat()
        XCTAssertEqual(engine.shareTarget.kind, .nothing)
        XCTAssertEqual(said, ["Maya\u{2019}s screen is no longer shown."])
        clock += 30
        line.join(3, "Maya", sharing: true)
        beat()
        XCTAssertEqual(engine.asked.last, "show laptop 3")
    }

    func testAfterAMinuteOrAnotherShareItDoesNotTakeTheScreen() {
        line.join(1, "Maya", sharing: true)
        beat(); beat()
        line.leave(1)
        beat()
        clock += 61
        line.join(1, "Maya")
        beat()
        XCTAssertEqual(engine.asked.filter { $0.hasPrefix("show") }.count, 1)
    }

    func testRemovingTheLaptopOnAirDoesNotBringItBack() {
        line.join(1, "Maya", sharing: true)
        beat(); beat()
        laptops.act(1, .remove)
        XCTAssertEqual(line.removed, [1])
        XCTAssertNil(visit.state.sharedLaptop)
        XCTAssertNil(visit.state.lostLaptop)
    }

    func testTheCableMovesToALaptopAndBackToThisMac() throws {
        line.join(1, "Maya")
        line.bigReports[1] = StageBigReport(can: true, second: false, state: .idle)
        beat()
        actions.audience.useLaptop(1)
        XCTAssertEqual(visit.state.cable.chosen, 1)
        XCTAssertEqual(engine.asked, ["show laptop 1"], "nothing was shared, so their screen goes on stage too")
        line.bigReports[1] = StageBigReport(can: true, second: true, state: .live)
        beat()
        XCTAssertEqual(held.last, true, "this Mac's screen is held")
        var model = RoomModel(room: SavedRoom(name: "Hall"))
        model.audience = RoomAudience()
        laptops.tell(model)
        XCTAssertEqual(line.told?.chosen, 1)

        var screen = RoomAudience()
        screen.displays = [.init(id: "tv", name: "LG TV")]
        screen.displayID = "tv"
        mine = screen
        actions.audience.turnOffLaptop()
        XCTAssertNil(visit.state.cable.chosen)
        actions.audience.useLaptop(1)
        actions.audience.useLaptop(nil)
        XCTAssertEqual(turnedOn, ["tv"], "Cancel puts it back on the screen it had")
    }

    func testTheCardsGoOnlyToALaptopThatIsOnTheScreenAndDrawsThem() {
        var draws: [Bool] = []
        laptops.cardsOnLaptop = { draws.append($0) }
        line.join(1, "Maya")
        line.bigReports[1] = StageBigReport(can: true, second: true, state: .idle, cards: true)
        beat()
        actions.audience.useLaptop(1)
        var model = RoomModel(room: SavedRoom(name: "Hall"))
        model.audience = RoomAudience()
        model.audience?.laptopCards.question = .init(text: "Why?", name: "Priya")
        laptops.tell(model)
        XCTAssertEqual(line.toldCards, RoomOverlayRules.Show(), "not on the screen yet")
        line.bigReports[1] = StageBigReport(can: true, second: true, state: .live)
        beat()
        XCTAssertEqual(draws.last, false, "an older page draws none")
        line.bigReports[1] = StageBigReport(can: true, second: true, state: .live, cards: true)
        beat()
        XCTAssertEqual(draws.last, true)
        laptops.tell(model)
        XCTAssertEqual(line.toldCards.question?.text, "Why?")
    }

    /// Day 29: the audience picture goes only to the laptop on the screen whose page can show it. The chat is still
    /// sent: the page puts it away while the picture, which has it, is showing, and only then.
    func testThePictureIsForALaptopOnTheScreenWhosePageCanShowIt() {
        var takes: [RoomLaptopTake?] = []
        laptops.pictureOnLaptop = { takes.append($0) }
        line.join(1, "Maya", sharing: true)
        line.bigReports[1] = StageBigReport(can: true, second: true, state: .idle, picture: true)
        beat()
        actions.audience.useLaptop(1)
        beat()
        XCTAssertEqual(takes.last, .some(nil), "not on the screen yet")
        line.bigReports[1] = StageBigReport(can: true, second: true, state: .live)
        beat()
        XCTAssertEqual(takes.last, .some(nil), "an older page keeps today\u{2019}s")
        var model = RoomModel(room: SavedRoom(name: "Hall"))
        model.audience = RoomAudience()
        model.audience?.show = RoomAudienceShow(wanted: [.sharedScreen, .chat])
        model.audience?.chatLines = [RoomChatLine(id: "1", name: "Priya", text: "Hello")]
        laptops.tell(model)
        XCTAssertEqual(line.told?.chat, ["Hello"], "beside an older page\u{2019}s slides")
        line.bigReports[1] = StageBigReport(can: true, second: true, state: .live, picture: true,
                                            shape: CGSize(width: 2560, height: 1440))
        beat()
        XCTAssertEqual(takes.last, RoomLaptopTake(slot: 1, yours: true, shape: CGSize(width: 2560, height: 1440)))
        laptops.tell(model)
        XCTAssertEqual(line.told?.chat, ["Hello"], "the page hides it; if the picture never comes it is not lost")
        // A reload: nothing to send to until its page says it is up again.
        line.reload(1)
        beat()
        XCTAssertEqual(takes.last, .some(nil))
    }

    func testALaptopThatLeavesBeforeItsScreenArrivedIsTakenDownThoughAnotherStays() {
        line.join(1, "Maya")
        line.join(2, "Ravi")
        beat()
        actions.showLaptop()
        laptops.act(2, .showScreen)
        beat()
        line.leave(2)
        beat()
        XCTAssertEqual(engine.asked, ["show laptop 2", "stop share"])
    }

    func testYesWithNoCableQuestionMovesNothing() {
        line.join(1, "Maya")
        line.bigReports[1] = StageBigReport(can: true, second: false, state: .idle)
        beat()
        actions.audience.useLaptop(1)
        actions.audience.cableYes()
        XCTAssertEqual(visit.state.cable.chosen, 1)
    }

    func testAnAnswerForAScreenHereTakesItBackFromTheLaptop() {
        line.join(1, "Maya")
        line.bigReports[1] = StageBigReport(can: true, second: false, state: .idle)
        beat()
        actions.audience.useLaptop(1)
        actions.audience.turnOn("tv")
        XCTAssertNil(visit.state.cable.chosen)
    }

    func testARoomThatHasGoneNeitherShowsNorTells() {
        line.join(1, "Maya", sharing: true)
        visit.leave()
        engine.asked = []
        beat()
        laptops.tell(RoomModel(room: SavedRoom(name: "Hall")))
        XCTAssertEqual(engine.asked, [])
        XCTAssertNil(line.told)
    }

    func testALaptopWhoseBrowserCannotIsChosenAndWaitedFor() {
        line.join(1, "Maya")
        line.bigReports[1] = StageBigReport(can: false, second: false, state: .idle)
        beat()
        actions.audience.useLaptop(1)
        XCTAssertEqual(visit.state.cable.chosen, 1)
        XCTAssertEqual(visit.state.cable.panel?.waiting, "Maya")
        XCTAssertFalse(visit.state.cable.keepsMyScreenClosed, "this Mac keeps the picture")
    }

    func testChoosingAudienceOnAScreenHereTakesItBackFromTheLaptop() {
        line.join(1, "Maya")
        line.bigReports[1] = StageBigReport(can: true, second: false, state: .idle)
        beat()
        actions.audience.useLaptop(1)
        actions.audience.showOn("tv", .mine([.chat], own: nil))
        XCTAssertEqual(visit.state.cable.chosen, 1, "your screen is not the audience\u{2019}s")
        actions.audience.showOn("tv", .audience(layout: "auto"))
        XCTAssertNil(visit.state.cable.chosen)
        actions.audience.useLaptop(1)
        actions.audience.turnOn("tv")
        XCTAssertNil(visit.state.cable.chosen)
    }

    // MARK: A direct guest\u{2019}s screen goes by the same rule

    private let maya = Int(GuestLinkRules.firstID), ravi = Int(GuestLinkRules.firstID) + 1

    func testAGuestsScreenIsShownAtOnceWhenNothingIsShared() {
        engine.guestShares(maya, "Maya")
        beat()
        XCTAssertEqual(engine.roomGuestShown, maya)
        XCTAssertNil(visit.state.laptopShows.asking)
    }

    func testAGuestsScreenWaitsAndIsAskedAboutWhileYouShare() {
        engine.shareTarget = FakeRoom.shared(.display)
        engine.guestShares(maya, "Maya")
        beat(); beat()
        XCTAssertNil(engine.guestPut)
        XCTAssertEqual(visit.state.laptopShows.asking?.name, "Maya")
        XCTAssertEqual(engine.shareTarget.kind, .display)
        actions.showLaptop()
        beat()
        XCTAssertEqual(engine.shareTarget.kind, .nothing)
        XCTAssertEqual(engine.roomGuestShown, maya)
        XCTAssertNil(visit.state.laptopShows.asking)
    }

    func testNotNowLeavesItWaitingAndTheirRowStillShowsIt() {
        engine.shareTarget = FakeRoom.shared(.display)
        engine.guestShares(maya, "Maya")
        beat()
        actions.laptopNotNow()
        beat()
        XCTAssertNil(visit.state.laptopShows.asking)
        XCTAssertNil(engine.guestPut)
        laptops.act(maya, .showScreen)
        beat()
        XCTAssertEqual(engine.roomGuestShown, maya)
    }

    func testTheSecondGuestIsAskedAbout() {
        engine.guestShares(maya, "Maya")
        beat()
        engine.guestShares(ravi, "Ravi")
        beat()
        XCTAssertEqual(engine.roomGuestShown, maya)
        XCTAssertEqual(visit.state.laptopShows.asking?.name, "Ravi")
        actions.showLaptop()
        beat(); beat()
        XCTAssertEqual(engine.roomGuestShown, ravi)
    }

    func testYourShareTakesTheirsDownAndItDoesNotComeBackByItself() {
        engine.guestShares(maya, "Maya")
        beat()
        engine.shareTarget = FakeRoom.shared(.display)
        XCTAssertNil(engine.roomGuestShown)   // at once, before the beat
        beat()
        XCTAssertNil(engine.guestPut)
        engine.shareTarget = FakeRoom.shared(.nothing)
        beat(); beat()
        XCTAssertNil(engine.guestPut)
        XCTAssertEqual(said, [])
    }

    func testALaptopWaitsWhileAGuestIsShownAndAGuestWhileALaptopIs() {
        engine.guestShares(maya, "Maya")
        beat()
        line.join(1, "Sam", sharing: true)
        beat()
        XCTAssertEqual(visit.state.laptopShows.asking?.name, "Sam")
        XCTAssertEqual(shown, [])
        actions.showLaptop()
        beat(); beat()
        XCTAssertEqual(shown, ["show laptop 1"])
        XCTAssertNil(engine.guestPut)
        engine.guestShares(ravi, "Ravi")
        beat()
        XCTAssertEqual(visit.state.laptopShows.asking?.name, "Ravi")
        XCTAssertNil(engine.guestPut)
    }

    func testAShownGuestWhoStopsIsTakenDownAndSaid() {
        engine.guestShares(maya, "Maya")
        beat()
        engine.guestStops(maya)
        beat(); beat()
        XCTAssertNil(engine.guestPut)
        XCTAssertEqual(said, ["Maya\u{2019}s screen is no longer shown."])
    }

    func testACallGuestsShareTakesTheirsDownAndItDoesNotComeBackByItself() {
        engine.guestShares(maya, "Maya")
        beat()
        engine.callShare = 7
        engine.roomGuestSharing = "Sam"
        XCTAssertNil(engine.roomGuestShown)   // at once: nothing claims theirs is shown
        beat()
        XCTAssertNil(engine.guestPut)
        engine.callShare = nil
        engine.roomGuestSharing = nil
        beat(); beat()
        XCTAssertNil(engine.guestPut)
        XCTAssertEqual(said, [])
    }

    func testAGuestWhoSharesDuringACallShareIsAskedAboutAndCanBeShownOverIt() {
        engine.callShare = 7
        engine.roomGuestSharing = "Sam"
        engine.guestShares(maya, "Maya")
        beat()
        XCTAssertNil(engine.guestPut)
        XCTAssertEqual(visit.state.laptopShows.asking?.name, "Maya")
        actions.showLaptop()
        beat(); beat()
        XCTAssertEqual(engine.roomGuestShown, maya)
        // Another share in the call, later, takes the picture.
        engine.callShare = 8
        beat()
        XCTAssertNil(engine.guestPut)
    }

    func testAGuestsRowOffersStopSharingWhileTheyShare() {
        XCTAssertEqual(GuestLinkRules.menu(micOn: false, sharing: false, shown: false), [.message, .remove])
        XCTAssertEqual(GuestLinkRules.menu(micOn: true, sharing: true, shown: true), [.stopSharing, .mute, .message, .remove])
        XCTAssertEqual(GuestLinkRules.menu(micOn: false, sharing: true, shown: false), [.showScreen, .stopSharing, .message, .remove])
        XCTAssertEqual(RoomPersonMenu.stopSharing.title, "Stop sharing")
    }
}
