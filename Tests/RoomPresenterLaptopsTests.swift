import XCTest

/// A presenter who reloads, hides or drops: the same laptop in the open room, over the stand-in engine and line.
@MainActor final class RoomPresenterLaptopsTests: XCTestCase {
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

    // MARK: A presenter who reloads

    private func up(_ state: StageBigReport.State = .live, why: StageBigReport.Why? = nil) -> StageBigReport {
        StageBigReport(can: true, second: true, state: state, why: why)
    }

    /// sibhi on slot 1 with the audience screen on their second display.
    private func onTheirLaptop() {
        line.join(1, "sibhi")
        line.bigReports[1] = up(.idle)
        beat()
        actions.audience.useLaptop(1)
        line.bigReports[1] = up()
        beat()
        said = []
    }

    private var panel: RoomLaptopPanel? { visit.state.cable.panel }
    private var cards: [RoomDisplayCard] {
        var audience = RoomAudience()
        audience.laptop = panel
        return RoomDisplaysRules.laptopCards(audience)
    }

    /// Their window is up and not full: the host\u{2019}s card asks for the click, until it is made. An older page says nothing.
    func testTheCardSaysOneClickIsNeeded() {
        onTheirLaptop()
        var waiting = up()
        waiting.click = true
        line.bigReports[1] = waiting
        beat()
        XCTAssertEqual(cards.map(\.line), ["Needs one click on sibhi\u{2019}s laptop"])
        line.bigReports[1] = up()
        beat()
        XCTAssertEqual(cards.map(\.line), [RoomDisplaysRules.onLaptopLine])
    }

    func testTheClickIsReadFromThePagesMessage() {
        let message = #"{"type":"big","can":true,"second":true,"state":"live","click":true}"#
        guard case .big(let report) = StageControlMessage.parse(message) else { return XCTFail() }
        XCTAssertTrue(report.click)
    }

    func testAReloadIsOneCardThatReconnects() {
        onTheirLaptop()
        for round in 1...2 {
            line.reload(1)
            beat()
            XCTAssertEqual(cards.map(\.name), ["sibhi\u{2019}s laptop"], "round \(round): one card")
            XCTAssertEqual(cards.first?.line, RoomLaptopWords.reconnecting)
            XCTAssertEqual(visit.state.cable.chosen, 1)
            XCTAssertTrue(visit.state.cable.keepsMyScreenClosed)
            clock += 7
            line.rejoin(1)
            beat()
            XCTAssertEqual(cards.map(\.name), ["sibhi\u{2019}s laptop"])
            line.bigReports[1] = up(.idle)
            beat()
            XCTAssertEqual(panel?.waiting, "sibhi", "their page asks for the one press")
            XCTAssertEqual(cards.first?.remind, "sibhi", "with Cancel beside it, which is the way back")
            XCTAssertTrue(visit.state.cable.keepsMyScreenClosed)
            line.bigReports[1] = up()
            beat()
            XCTAssertEqual(panel?.live, "sibhi")
        }
        XCTAssertEqual(said, [], "nothing is said over the room")
    }

    func testAConnectionThatDropsAndJoinsWithNoLeft() {
        onTheirLaptop()
        line.bigReports[1] = nil
        line.rejoin(1)
        beat()
        XCTAssertEqual(cards.first?.line, RoomLaptopWords.reconnecting)
        XCTAssertEqual(said, [])
        line.bigReports[1] = up()
        beat()
        XCTAssertEqual(panel?.live, "sibhi")
    }

    func testNotBackAfterTwentySeconds() {
        onTheirLaptop()
        line.reload(1)
        beat()
        clock += 19
        beat()
        XCTAssertEqual(said, [])
        clock += 2
        beat()
        XCTAssertEqual(cards.map(\.name), ["sibhi\u{2019}s laptop"])
        XCTAssertEqual(cards.first?.line, "Not connected.")
        XCTAssertEqual(cards.first?.takeBack, true)
        XCTAssertEqual(said, ["sibhi\u{2019}s screen is no longer shown.", "sibhi\u{2019}s laptop is not connected."])
        clock += 30
        line.rejoin(1)
        line.bigReports[1] = up(.idle)
        beat()
        XCTAssertEqual(cards.map(\.name), ["sibhi\u{2019}s laptop"], "back late: still one card")
        XCTAssertEqual(cards.first?.chosen, .audience)
    }

    func testRemovedOrLeftIsAtOnce() {
        onTheirLaptop()
        line.removePresenter(slot: 1)
        beat()
        XCTAssertEqual(cards.map(\.line), ["Not connected."])
    }

    func testSomebodyElseInThatPlaceGetsNothingOfTheirs() {
        onTheirLaptop()
        line.reload(1)
        beat()
        line.join(1, "sibhi")
        line.bigReports[1] = up(.idle)
        beat()
        XCTAssertNil(visit.state.cable.chosen, "not by the name, not by the place")
        XCTAssertEqual(cards.map(\.name), ["sibhi\u{2019}s laptop", "sibhi\u{2019}s laptop"], "the new one, and the one that went")
        XCTAssertEqual(cards.map(\.takeBack), [false, true])
    }

    func testReloadWhileOnlyWaited() {
        line.join(1, "sibhi")
        line.bigReports[1] = up(.plug)
        beat()
        actions.audience.useLaptop(1)
        line.reload(1)
        beat()
        XCTAssertEqual(visit.state.cable.chosen, 1)
        XCTAssertFalse(visit.state.cable.keepsMyScreenClosed, "this Mac still has it")
        line.rejoin(1)
        line.bigReports[1] = up(.plug)
        beat()
        XCTAssertEqual(panel?.waiting, "sibhi")
        XCTAssertEqual(said, [])
    }

    func testAShareSurvivesAReload() {
        line.join(1, "sibhi", sharing: true)
        beat()
        line.bigReports[1] = up(.idle)
        beat()
        line.reload(1)
        beat(); beat()
        XCTAssertEqual(said, [], "nothing is said while they may be back")
        clock += 8
        line.rejoin(1)
        line.bigReports[1] = up(.idle)
        line.picturedSlots.insert(1)
        beat(); beat()
        XCTAssertEqual(shown, ["show laptop 1", "show laptop 1"])
        clock += 30
        beat()
        XCTAssertEqual(said, [])
    }

    func testAShareThatDoesNotComeBackIsSaidLater() {
        line.join(1, "sibhi", sharing: true)
        beat()
        line.bigReports[1] = up(.idle)
        beat()
        line.reload(1)
        beat()
        XCTAssertEqual(said, [])
        clock += 21
        beat(); beat()
        XCTAssertEqual(said, ["sibhi\u{2019}s screen is no longer shown."])
    }

    func testWhyItIsNotOnTheirScreen() {
        for (why, words) in [(StageBigReport.Why.unplugged, "The display was unplugged from sibhi\u{2019}s laptop."),
                             (.stopped, "sibhi stopped showing it."), (nil, "Not on the audience screen")] {
            var cable = RoomLaptopCable()
            func step(_ report: StageBigReport) -> [String] {
                cable.step([.init(slot: 1, name: "sibhi", report: report, who: "x")], screen: .init(), onAir: 1)
            }
            _ = step(up(.idle))
            cable.choose(1)
            _ = step(up())
            let over = step(up(.left, why: why))
            XCTAssertEqual(over, [why == nil ? "The audience screen is not on sibhi\u{2019}s laptop." : words])
            XCTAssertEqual(cable.panel?.lost, words)
            XCTAssertEqual(cable.chosen, 1, "the choice is kept")
            XCTAssertNil(cable.asking, "and the host is asked nothing")
        }
    }

    func testAHiddenScreenIsSaidAndNothingElseFollows() {
        onTheirLaptop()
        line.picturedSlots.insert(1)
        beat(); beat()
        engine.asked = []
        line.hide(1, true)
        beat(); beat()
        XCTAssertEqual(cards.map(\.line), ["Presenter, screen hidden"])
        XCTAssertNil(visit.state.cable.asking)
        XCTAssertNil(panel?.lost)
        XCTAssertEqual(said, [])
        XCTAssertEqual(engine.asked, [], "still on the stage as it was")

        line.reload(1)
        beat()
        XCTAssertEqual(cards.map(\.line), [RoomLaptopWords.reconnecting])
        line.rejoin(1)
        line.bigReports[1] = up()
        line.picturedSlots.insert(1)
        beat(); beat()
        XCTAssertEqual(cards.map(\.line), ["Presenter, screen hidden"], "kept until their page says otherwise")
        line.hide(1, false)
        beat()
        XCTAssertEqual(cards.map(\.line), [RoomDisplaysRules.onLaptopLine])
        XCTAssertEqual(said, [])
    }
}
