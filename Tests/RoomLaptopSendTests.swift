import CoreImage
import CoreVideo
import XCTest

/// Day 29: when the audience screen\u{2019}s picture is encoded for a presenter\u{2019}s laptop, when it is not, and that
/// it all stops. The line to the page is a stand-in.
final class RoomLaptopSendTests: XCTestCase {
    private final class Wire: RoomLaptopWire {
        var ready = false, dead = false, weak = false, closed = false
        var sent: [CVPixelBuffer] = []
        var heardWords: [StagePictureWord] = []
        func heard(_ word: StagePictureWord) { heardWords.append(word) }
        func send(_ buffer: CVPixelBuffer) { sent.append(buffer) }
        func close() { closed = true }
    }

    private let page = CGSize(width: 1920, height: 1080)
    private var feed = RoomLaptopFeed()
    private var wires: [Wire] = []
    private var said: [String] = []
    private var screenReads = 0
    private lazy var send = RoomLaptopSend(feed: feed, make: { [unowned self] in
        let made = Wire(); wires.append(made); return made
    }, say: { [unowned self] in said.append($0) })

    override func tearDown() { send.stop() }

    private var sources: RoomLaptopSources {
        RoomLaptopSources(screen: { [unowned self] in
            screenReads += 1
            return CIImage(color: .red).cropped(to: CGRect(origin: .zero, size: page))
        }, people: { [:] }, second: { nil })
    }

    private func content(alone: Bool) -> RoomAudienceFeed.Content {
        let under = CIImage(color: .green).cropped(to: CGRect(origin: .zero, size: page))
        let place = alone ? CGRect(origin: .zero, size: page) : CGRect(x: 40, y: 230, width: 1100, height: 620)
        return RoomAudienceFeed.Content(key: "room", under: under, slots: [.init(rect: place, source: .screen)], size: page)
    }

    private func show(alone: Bool, yours: Bool = true) {
        feed.show(content(alone: alone), onlyScreen: alone, yours: yours, sources: sources)
    }

    func testNothingIsMadeWithNothingOnTheScreenOrOnlyTheirOwn() {
        send.step(at: 1)
        show(alone: true)
        send.step(at: 2)
        send.step(at: 3)
        XCTAssertTrue(wires.isEmpty)
        XCTAssertFalse(send.isEncoding)
        // A page may still hold the picture of an earlier line: it is told once.
        XCTAssertEqual(said, [StageControlWords.picture(on: false)])
    }

    func testAroundTheirScreenTheLineOpensAndTheirScreenIsNeverInIt() throws {
        show(alone: false)
        send.step(at: 1)
        XCTAssertEqual(wires.count, 1)
        XCTAssertEqual(said, [StageControlWords.picture(on: true)])
        XCTAssertTrue(wires[0].sent.isEmpty, "not before the page has its end")
        wires[0].ready = true
        send.step(at: 1.1)
        let buffer = try XCTUnwrap(wires[0].sent.first)
        XCTAssertEqual([CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer)], [1920, 1088])
        XCTAssertEqual(screenReads, 0)
        send.step(at: 1.11)
        XCTAssertEqual(wires[0].sent.count, 1, "a still page at 15")
        send.step(at: 1.2)
        XCTAssertEqual(wires[0].sent.count, 2)
        // Back to their screen alone: closed, and said.
        show(alone: true)
        send.step(at: 1.3)
        XCTAssertTrue(wires[0].closed)
        XCTAssertFalse(send.isEncoding)
        XCTAssertEqual(said.last, StageControlWords.picture(on: false))
    }

    /// The program draws an own layout a moment after it is chosen: until then nothing is known, and the laptop\u{2019}s
    /// own screen must not come up in the meantime.
    private func drawOwn() {
        let full = CIImage(color: .blue).cropped(to: CGRect(origin: .zero, size: page))
        feed.offer(nil, on: page, full: full, draw: { _ in full })
    }

    private func upAndSending(at now: TimeInterval) {
        send.step(at: now)
        wires[0].ready = true
        send.step(at: now + 0.1)
    }

    /// The line stays, nothing is said or sent until the layout is drawn, then the pictures go on.
    private func keptUntilDrawn(at now: TimeInterval, _ change: () -> Void) {
        let sent = wires[0].sent.count, words = said
        change()
        send.step(at: now)
        send.step(at: now + 0.1)
        XCTAssertNil(feed.mode())
        XCTAssertNil(feed.picture())
        XCTAssertTrue(send.isEncoding && !wires[0].closed, "the line stays")
        XCTAssertEqual(said, words, "no \u{201C}off\u{201D}")
        XCTAssertEqual(wires[0].sent.count, sent)
        drawOwn()
        send.step(at: now + 0.2)
        XCTAssertEqual(wires[0].sent.count, sent + 1)
        XCTAssertEqual(wires.count, 1)
    }

    func testAnotherPresenterOnAirWithAnOwnLayoutKeepsTheLine() {
        feed.showOwn(yours: true, sources: sources)
        send.step(at: 0.5)
        drawOwn()
        upAndSending(at: 1)
        keptUntilDrawn(at: 2) { feed.showOwn(yours: false, sources: sources) }
    }

    func testFromPartsToAnOwnLayoutKeepsTheLine() {
        show(alone: false)
        upAndSending(at: 1)
        keptUntilDrawn(at: 2) { feed.showOwn(yours: true, sources: sources) }
    }

    func testBlankLiftedToAnOwnLayoutKeepsTheLine() {
        // Blank is a page of chosen parts with nothing on it.
        feed.show(RoomAudienceFeed.Content(key: "blank", under: content(alone: false).under, slots: [], size: page),
                  onlyScreen: false, yours: true, sources: sources)
        upAndSending(at: 1)
        keptUntilDrawn(at: 2) { feed.showOwn(yours: true, sources: sources) }
    }

    func testNothingIsSentAtFirstUntilTheLayoutIsKnown() {
        feed.showOwn(yours: true, sources: sources)
        send.step(at: 1)
        send.step(at: 2)
        XCTAssertTrue(wires.isEmpty)
        XCTAssertEqual(said, [])
        drawOwn()
        send.step(at: 3)
        XCTAssertEqual(wires.count, 1)
    }

    func testSomebodyElsesScreenIsInTheWholePicture() {
        show(alone: true, yours: false)
        send.step(at: 1)
        wires.first?.ready = true
        send.step(at: 1.1)
        XCTAssertEqual(wires.first?.sent.count, 1)
        XCTAssertEqual(screenReads, 1)
    }

    func testStoppingEndsTheTimerAndTheLine() {
        show(alone: false)
        send.start()
        XCTAssertTrue(send.isTicking)
        send.step(at: 1)
        XCTAssertTrue(send.isEncoding && feed.wanted)
        send.stop()
        XCTAssertFalse(send.isTicking)
        XCTAssertFalse(send.isEncoding)
        XCTAssertFalse(feed.wanted)
        XCTAssertTrue(wires.allSatisfy(\.closed))
    }

    func testAFailedLineIsMadeAgainAfterAMoment() {
        show(alone: false)
        send.step(at: 1)
        wires[0].dead = true
        send.step(at: 1.1)
        XCTAssertTrue(wires[0].closed)
        XCTAssertEqual(wires.count, 1)
        send.step(at: 3.2)
        XCTAssertEqual(wires.count, 2)
    }

    func testALineThatDiesAndIsRemadeNeverSaysOff() {
        show(alone: false)
        upAndSending(at: 1)
        wires[0].dead = true
        send.step(at: 2)
        send.step(at: 4.1)
        XCTAssertEqual(wires.count, 2)
        XCTAssertEqual(said, [StageControlWords.picture(on: true), StageControlWords.picture(on: true)])
        // Dead again, and their own screen alone before another is made: now it is said.
        wires[1].dead = true
        send.step(at: 5)
        show(alone: true)
        send.step(at: 5.1)
        XCTAssertEqual(said.last, StageControlWords.picture(on: false))
    }

    func testOneOddReportDoesNotTakeTheLineDown() {
        let live = StageBigReport(can: true, second: true, state: .live, picture: true)
        var odd = live; odd.state = .ready
        var links = RoomLaptopLinks()
        XCTAssertFalse(links.follow(wanted: true, report: odd, now: 0).up, "not up yet: nothing to keep")
        XCTAssertTrue(links.follow(wanted: true, report: live, now: 1).up)
        let kept = links.follow(wanted: true, report: odd, now: 2)
        XCTAssertTrue(kept.up && kept.waiting)
        let back = links.follow(wanted: true, report: live, now: 2.5)
        XCTAssertTrue(back.up && back.again, "the page may have let its end go: a new line, the picture kept")
        XCTAssertFalse(links.follow(wanted: true, report: live, now: 3).again)
        XCTAssertTrue(links.follow(wanted: true, report: odd, now: 4).up)
        XCTAssertFalse(links.follow(wanted: true, report: odd, now: 4 + RoomLaptopLinks.grace).up, "it stayed so: off")
        XCTAssertTrue(links.follow(wanted: true, report: live, now: 9).up)
        XCTAssertFalse(links.follow(wanted: false, report: live, now: 9.1).up, "the Mac\u{2019}s own word is at once")
    }

    func testTheRoomClosingClearsWhatWasHeld() {
        show(alone: false)
        send.step(at: 1)
        feed.clear()
        send.step(at: 1.1)
        XCTAssertFalse(send.isEncoding)
    }

    func testOnlyTheChosenLaptopOnTheScreenWithAPageThatCanHasASender() {
        let live = StageBigReport(can: true, second: true, state: .live, picture: true)
        XCTAssertTrue(RoomLaptopPictureRules.links(wanted: true, report: live))
        XCTAssertFalse(RoomLaptopPictureRules.links(wanted: false, report: live), "another laptop, or no room")
        XCTAssertFalse(RoomLaptopPictureRules.links(wanted: true, report: nil))
        var older = live; older.picture = false
        XCTAssertFalse(RoomLaptopPictureRules.links(wanted: true, report: older))
        var off = live; off.state = .ready
        XCTAssertFalse(RoomLaptopPictureRules.links(wanted: true, report: off), "taken off the audience screen")
    }

    func testAnOwnLayoutIsOfferedOnlyWhileASenderRuns() {
        let box = ResolvedBox(id: "own-a", role: .share, sources: [.share],
                              rect: CGRect(x: 40, y: 230, width: 1100, height: 620), radius: 0, border: false, fit: .fit,
                              nameChip: false, layerShape: nil)
        let shot = ResolvedShot(background: ShotStandard.background, boxes: [box], fellBackToStage: false)
        let full = CIImage(color: .blue).cropped(to: CGRect(origin: .zero, size: page))
        var drawn = 0
        func offer() { feed.offer(shot, on: page, full: full, draw: { _ in drawn += 1; return full }) }
        feed.showOwn(yours: true, sources: sources)
        offer()
        XCTAssertEqual(drawn, 0, "nobody takes it")
        XCTAssertNil(feed.mode())
        send.step(at: 1)
        offer()
        XCTAssertEqual(drawn, 1)
        send.step(at: 1.1)
        XCTAssertTrue(send.isEncoding)
    }

    func testThePageSaysItCanAndItsDisplay() {
        let said = #"{"type":"big","can":true,"second":true,"state":"live","picture":true,"width":2560,"height":1440}"#
        guard case .big(let report) = StageControlMessage.parse(said) else { return XCTFail("not read") }
        XCTAssertTrue(report.picture)
        XCTAssertEqual(report.shape, CGSize(width: 2560, height: 1440))
        guard case .big(let older) = StageControlMessage.parse(#"{"type":"big","can":true,"second":true,"state":"live"}"#)
        else { return XCTFail("not read") }
        XCTAssertFalse(older.picture)
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"picture","offer":"v=0"}"#), .audience(.offer("v=0")))
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"picture","ice":{"candidate":"c","sdpMid":"0","sdpMLineIndex":0}}"#),
                       .audience(.ice(candidate: "c", mid: "0", line: 0)))
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"picture"}"#), .unknown)
    }

    func testPrivateAndTeamMessagesNeverReachTheAudienceScreen() {
        var open = RoomChatLine(id: "open", name: "Priya", text: "Hello")
        open.toEveryone = true
        var whisper = open; whisper.id = "private"; whisper.privateWith = "Sam"; whisper.toEveryone = false
        var team = open; team.id = "team"; team.team = true; team.toEveryone = false
        XCTAssertEqual(RoomAudienceRules.screenLines([open, whisper, team], before: [], removed: []).map(\.id), ["open"])
    }

    func testReactionsAreToldAsSharesOfThePage() throws {
        var floats = RoomFloats()
        floats.add(id: "a", emoji: "\u{1F44D}", at: 10)
        let words = try XCTUnwrap(RoomLaptopFloats.words(floats.risen, at: 10, page: page, parts: RoomFloatParts(), still: false))
        let told = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(words.utf8)) as? [String: Any])
        let one = try XCTUnwrap((told["list"] as? [[String: Any]])?.first)
        XCTAssertEqual(told["type"] as? String, "floats")
        XCTAssertEqual(one["emoji"] as? String, "\u{1F44D}")
        for key in ["x", "bottom", "size"] {
            XCTAssertTrue((0...1).contains(try XCTUnwrap(one[key] as? Double)), key)
        }
        XCTAssertNil(RoomLaptopFloats.words(floats.risen, at: 20, page: page, parts: RoomFloatParts(), still: false))
    }
}
