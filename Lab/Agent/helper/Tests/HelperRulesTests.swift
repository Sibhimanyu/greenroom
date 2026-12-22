import XCTest
import AppKit

final class HelperMarkRulesTests: XCTestCase {
    private func begin(_ id: String, _ tool: HostTool = .pen, _ pts: [(Double, Double)] = [(0.1, 0.2)]) -> HostMessage {
        .markBegin(id: id, tool: tool, color: "#FF3B30", points: pts.map { UnitPoint(x: $0.0, y: $0.1) })
    }

    func testBoardBeginPointsEraseClear() {
        var b = MarkBoard()
        XCTAssertTrue(b.apply(begin("a")))
        XCTAssertTrue(b.apply(.markPoints(id: "a", points: [UnitPoint(x: 0.3, y: 0.4)])))
        XCTAssertEqual(b.marks.first?.points.count, 2)
        XCTAssertFalse(b.apply(.markPoints(id: "nope", points: [UnitPoint(x: 0, y: 0)])), "points for an unknown stroke change nothing")
        XCTAssertFalse(b.apply(.markEnd(id: "a")))
        XCTAssertTrue(b.apply(begin("b", .arrow)))
        XCTAssertTrue(b.apply(.markErase(id: "a")))
        XCTAssertEqual(b.marks.map(\.id), ["b"])
        XCTAssertFalse(b.apply(.markErase(id: "a")))
        XCTAssertTrue(b.apply(.markClear))
        XCTAssertTrue(b.marks.isEmpty)
        XCTAssertFalse(b.apply(.markClear))
        XCTAssertFalse(b.apply(.talkOn), "non-mark messages are not the board's business")
    }

    func testBeginningAnExistingIdStartsItOver() {
        var b = MarkBoard()
        b.apply(begin("a", .pen, [(0, 0), (1, 1)]))
        b.apply(begin("a", .pen, [(0.5, 0.5)]))
        XCTAssertEqual(b.marks.count, 1)
        XCTAssertEqual(b.marks[0].points.count, 1)
    }

    func testBoardIsBounded() {
        var b = MarkBoard()
        for i in 0..<(MarkBoard.maxMarks + 20) { b.apply(begin("m\(i)")) }
        XCTAssertEqual(b.marks.count, MarkBoard.maxMarks)
        XCTAssertEqual(b.marks.first?.id, "m20")
    }

    func testUnitPointsLandOnTheDisplay() {
        let size = CGSize(width: 1440, height: 900)
        XCTAssertEqual(MarkMapping.point(UnitPoint(x: 0, y: 0), size: size), .zero)
        XCTAssertEqual(MarkMapping.point(UnitPoint(x: 1, y: 1), size: size), CGPoint(x: 1440, y: 900))
        XCTAssertEqual(MarkMapping.point(UnitPoint(x: 0.25, y: 0.5), size: size), CGPoint(x: 360, y: 450))
        XCTAssertEqual(MarkMapping.point(UnitPoint(x: 1.5, y: -1), size: size), CGPoint(x: 1440, y: 0), "clamped, never off screen")
    }

    /// The arithmetic is Greenroom's own `MarkProjection`: the same answer for any interior point.
    @MainActor func testMappingAgreesWithGreenroomsMarkProjection() throws {
        let size = CGSize(width: 1440, height: 900)
        for (x, y) in [(0.1, 0.2), (0.5, 0.5), (0.9, 0.75)] {
            let ours = MarkMapping.point(UnitPoint(x: x, y: y), size: size)
            // Source: a 1000x1000 stand-in for the unit square (MarkProjection wants a source wider than one point).
            let theirs = try XCTUnwrap(MarkProjection.canvasPoint(forGlobal: CGPoint(x: x * 1000, y: y * 1000), source: CGRect(x: 0, y: 0, width: 1000, height: 1000), placed: CGRect(origin: .zero, size: size)))
            XCTAssertEqual(ours.x, theirs.x, accuracy: 0.001)
            XCTAssertEqual(ours.y, theirs.y, accuracy: 0.001)
        }
    }

    func testColours() throws {
        let red = try XCTUnwrap(MarkMapping.color(hex: "#FF3B30"))
        XCTAssertEqual(red.redComponent, 1, accuracy: 0.001)
        XCTAssertEqual(red.greenComponent, 0x3B / 255.0, accuracy: 0.001)
        XCTAssertNil(MarkMapping.color(hex: "red"))
        XCTAssertNil(MarkMapping.color(hex: "#GG0000"))
        XCTAssertNil(MarkMapping.color(hex: "#FFF"))
    }

    @MainActor func testReplayBuildsGreenroomMarksInOrder() {
        var b = MarkBoard()
        b.apply(begin("pen", .pen, [(0.1, 0.1), (0.2, 0.2)]))
        b.apply(begin("arrow", .arrow, [(0.5, 0.5), (0.7, 0.6)]))
        b.apply(begin("hl", .highlighter, [(0.3, 0.3), (0.4, 0.3)]))
        b.apply(begin("ptr", .pointer, [(0.9, 0.9)]))
        let model = ScreenAnnotationModel()
        MarkMapping.replay(b, size: CGSize(width: 1000, height: 500), into: model)
        XCTAssertEqual(model.marks.map(\.tool), [.pen, .arrow, .highlighter], "a pointer stroke draws nothing")
        XCTAssertEqual(model.marks[1].points.last, CGPoint(x: 700, y: 300))
    }

    @MainActor func testAnEraserStrokeRubsOutWhatIsUnderIt() {
        var b = MarkBoard()
        b.apply(begin("arrow", .arrow, [(0.5, 0.5), (0.6, 0.5)]))
        b.apply(begin("pen", .pen, [(0.1, 0.1), (0.15, 0.1)]))
        b.apply(begin("rub", .eraser, [(0.55, 0.5)]))      // right on the arrow's shaft
        let model = ScreenAnnotationModel()
        MarkMapping.replay(b, size: CGSize(width: 1000, height: 500), into: model)
        XCTAssertEqual(model.marks.map(\.tool), [.pen])
    }

    /// The painter really draws what replay produced (Greenroom's `AnnotationMarksRenderer`, the Stage's own copy).
    @MainActor func testGreenroomsRendererPaintsTheReplayedMarks() throws {
        var b = MarkBoard()
        b.apply(begin("pen", .pen, [(0.2, 0.5), (0.8, 0.5)]))
        let model = ScreenAnnotationModel()
        let size = CGSize(width: 400, height: 200)
        MarkMapping.replay(b, size: size, into: model)
        let overlay = try XCTUnwrap(AnnotationMarksRenderer.image(of: model.marks, over: CGRect(origin: .zero, size: size)))
        let cg = overlay.image
        let data = try XCTUnwrap(cg.dataProvider?.data as Data?)
        // A pixel on the stroke (x = 200, y = 100) is opaque; one far from it is transparent.
        func alpha(_ x: Int, _ y: Int) -> UInt8 { data[y * cg.bytesPerRow + x * 4 + 3] }
        let s = Int(Double(cg.width) / size.width)
        XCTAssertGreaterThan(alpha(200 * s, 100 * s), 200)
        XCTAssertEqual(alpha(200 * s, 10 * s), 0)
    }
}

final class HelperInputRulesTests: XCTestCase {
    func testKeyNamesRoundTrip() {
        for (code, name) in HelperKeys.names {
            XCTAssertEqual(HelperKeys.name(forCode: code), name)
            if code != 76 { XCTAssertEqual(HelperKeys.code(forName: name), code, name) }   // 76 is keypad Enter, named like Return
        }
        XCTAssertEqual(HelperKeys.code(forName: "A"), 0, "names are matched case-insensitively for letters")
        XCTAssertEqual(HelperKeys.code(forName: "ArrowLeft"), 123)
        XCTAssertEqual(HelperKeys.code(forName: "F5"), 96)
        XCTAssertEqual(HelperKeys.code(forName: "Return"), 36)
        XCTAssertNil(HelperKeys.code(forName: "Banana"))
        XCTAssertEqual(Set(HelperKeys.names.values).count, HelperKeys.names.count - 1, "only Return is named twice")
    }

    func testModifiers() {
        XCTAssertEqual(HelperKeys.modifiers(from: [.maskCommand, .maskShift]), ["shift", "command"])
        XCTAssertEqual(HelperKeys.modifiers(from: []), [])
        XCTAssertEqual(HelperKeys.flags(from: ["control", "alt", "bogus"]), [.maskControl, .maskAlternate])
    }

    func testOnlyShortcutsAndSpecialKeysAreLoggedAndNeverUnderSecureInput() {
        XCTAssertFalse(HelperKeys.shouldLog(name: "a", modifiers: [], secureInputOn: false), "typing is never logged")
        XCTAssertFalse(HelperKeys.shouldLog(name: "a", modifiers: ["shift"], secureInputOn: false))
        XCTAssertFalse(HelperKeys.shouldLog(name: "a", modifiers: ["alt"], secureInputOn: false))
        XCTAssertTrue(HelperKeys.shouldLog(name: "a", modifiers: ["command"], secureInputOn: false))
        XCTAssertTrue(HelperKeys.shouldLog(name: "c", modifiers: ["control"], secureInputOn: false))
        XCTAssertTrue(HelperKeys.shouldLog(name: "Return", modifiers: [], secureInputOn: false))
        XCTAssertTrue(HelperKeys.shouldLog(name: "ArrowLeft", modifiers: [], secureInputOn: false))
        XCTAssertTrue(HelperKeys.shouldLog(name: "F5", modifiers: [], secureInputOn: false))
        XCTAssertFalse(HelperKeys.shouldLog(name: "Space", modifiers: [], secureInputOn: false), "plain Space is typing")
        XCTAssertFalse(HelperKeys.shouldLog(name: "Backspace", modifiers: [], secureInputOn: false))
        XCTAssertTrue(HelperKeys.shouldLog(name: "Space", modifiers: ["command"], secureInputOn: false))
        XCTAssertFalse(HelperKeys.shouldLog(name: "Return", modifiers: ["command"], secureInputOn: true), "never while secure input is on")
    }

    func testPointsOnTheDisplay() throws {
        let display = CGRect(x: 100, y: 50, width: 1000, height: 500)    // a display not at the origin
        let u = try XCTUnwrap(HelperInputRules.unitPoint(global: CGPoint(x: 350, y: 300), display: display))
        XCTAssertEqual(u.x, 0.25, accuracy: 1e-9)
        XCTAssertEqual(u.y, 0.5, accuracy: 1e-9)
        XCTAssertNil(HelperInputRules.unitPoint(global: CGPoint(x: 99, y: 300), display: display))
        XCTAssertNil(HelperInputRules.unitPoint(global: CGPoint(x: 350, y: 551), display: display))
        XCTAssertEqual(HelperInputRules.globalPoint(x: 0.25, y: 0.5, display: display), CGPoint(x: 350, y: 300))
        XCTAssertEqual(HelperInputRules.globalPoint(x: 1, y: 1, display: display), CGPoint(x: 1099, y: 549), "one point inside the far edge")
        XCTAssertEqual(HelperInputRules.globalPoint(x: -2, y: 7, display: display), CGPoint(x: 100, y: 549))
    }

    func testMovesAreThrottled() {
        var t = HelperInputRules.MoveThrottle()
        XCTAssertTrue(t.accept(t: 0, x: 0.1, y: 0.1))
        XCTAssertFalse(t.accept(t: 0.05, x: 0.5, y: 0.5), "too soon")
        XCTAssertFalse(t.accept(t: 0.2, x: 0.1001, y: 0.1), "barely moved")
        XCTAssertTrue(t.accept(t: 0.25, x: 0.2, y: 0.2))
    }

    private let display = CGRect(x: 0, y: 0, width: 1000, height: 500)

    func testClickBecomesMoveDownUp() {
        let a = InjectRules.actions(for: .controlClick(x: 0.5, y: 0.25, button: .left, action: .click), display: display)
        let p = CGPoint(x: 500, y: 125)
        XCTAssertEqual(a, [.move(p), .button(.left, down: true, at: p, clickCount: 1), .button(.left, down: false, at: p, clickCount: 1)])
        XCTAssertEqual(InjectRules.actions(for: .controlClick(x: 0.5, y: 0.25, button: .right, action: .up), display: display), [.button(.right, down: false, at: p, clickCount: 1)])
        XCTAssertEqual(InjectRules.actions(for: .controlClick(x: 0.5, y: 0.25, button: .middle, action: .down), display: display).count, 2)
    }

    func testScrollDirectionIsFlippedForCGEvent() {
        // The wire: positive dy scrolls down. CGEvent wheel1: positive scrolls up.
        XCTAssertEqual(InjectRules.actions(for: .controlScroll(x: 0.5, y: 0.5, dx: 0, dy: 3), display: display), [.scroll(at: CGPoint(x: 500, y: 250), wheelY: -3, wheelX: 0)])
        XCTAssertEqual(InjectRules.actions(for: .controlScroll(x: 0.5, y: 0.5, dx: 2, dy: -1), display: display), [.scroll(at: CGPoint(x: 500, y: 250), wheelY: 1, wheelX: -2)])
        XCTAssertEqual(InjectRules.actions(for: .controlScroll(x: 0.5, y: 0.5, dx: .nan, dy: 1e9), display: display), [.scroll(at: CGPoint(x: 500, y: 250), wheelY: -100, wheelX: 0)])
    }

    func testKeysAndMoves() {
        XCTAssertEqual(InjectRules.actions(for: .controlKey(key: "Return", down: true, modifiers: ["shift"]), display: display), [.key(code: 36, down: true, flags: .maskShift)])
        XCTAssertEqual(InjectRules.actions(for: .controlKey(key: "Banana", down: true, modifiers: []), display: display), [])
        XCTAssertEqual(InjectRules.actions(for: .controlMove(x: 0, y: 0), display: display), [.move(.zero)])
        XCTAssertEqual(InjectRules.actions(for: .talkOn, display: display), [], "only control.* injects")
    }

    func testTakeControlGate() {
        var g = ControlGate()
        XCTAssertFalse(g.isActive)
        XCTAssertEqual(g.start(controlID: "c1", trusted: false), .controlDenied(controlID: "c1", reason: "accessibility_not_granted"))
        XCTAssertFalse(g.isActive)
        XCTAssertEqual(g.start(controlID: "c1", trusted: true), .controlStarted(controlID: "c1"))
        XCTAssertTrue(g.isActive)
        g.end(controlID: "other")
        XCTAssertTrue(g.isActive, "another control's end does not end this one")
        g.end(controlID: "c1")
        XCTAssertFalse(g.isActive)
        _ = g.start(controlID: "c2", trusted: true)
        g.end(controlID: nil)
        XCTAssertFalse(g.isActive)
        _ = g.start(controlID: "c3", trusted: true)
        g.endAll()
        XCTAssertFalse(g.isActive)
    }
}

final class HelperMediaRulesTests: XCTestCase {
    func testPictureSizeFit() {
        XCTAssertTrue(VideoSizeRules.fit(width: 3024, height: 1964, maxDimension: 1920) == (1920, 1246))
        XCTAssertTrue(VideoSizeRules.fit(width: 1280, height: 720, maxDimension: 1920) == (1280, 720), "never upscaled")
        XCTAssertTrue(VideoSizeRules.fit(width: 1281, height: 721, maxDimension: nil) == (1280, 720), "even edges")
        XCTAssertTrue(VideoSizeRules.fit(width: 2560, height: 1440, maxDimension: 0) == (2560, 1440))
        XCTAssertEqual(VideoSizeRules.clampedFPS(nil), 30)
        XCTAssertEqual(VideoSizeRules.clampedFPS(500), 60)
        XCTAssertEqual(VideoSizeRules.clampedFPS(0), 1)
    }

    func testAvcCParsesWithGreenroomsOwnParser() throws {
        let sps = Data([0x67, 0x64, 0x00, 0x1F, 0xAC]), pps = Data([0x68, 0xEE, 0x3C, 0x80])
        let avcc = try XCTUnwrap(HelperAVCC.build(sps: [sps], pps: [pps]))
        let cfg = try XCTUnwrap(WifiCamWire.parseAVCC(avcc))
        XCTAssertEqual(cfg.sps, [sps])
        XCTAssertEqual(cfg.pps, [pps])
        XCTAssertEqual(cfg.nalLengthSize, 4)
        XCTAssertEqual(HelperAVCC.codecString(sps: sps), "avc1.64001f")
        XCTAssertNil(HelperAVCC.build(sps: [], pps: [pps]))
        XCTAssertNil(HelperAVCC.build(sps: [Data([0x67])], pps: [pps]))
        XCTAssertNil(HelperAVCC.codecString(sps: Data([0x67])))
    }

    func testBlockerMakesExact20msBlocksWithTheirOwnTimes() {
        var b = OpusBlocker()
        var out = b.push([Float](repeating: 0.1, count: 480), hostSeconds: 10.000)
        XCTAssertTrue(out.isEmpty)
        out = b.push([Float](repeating: 0.1, count: 480), hostSeconds: 10.010)
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out[0].block.count, 960)
        XCTAssertEqual(out[0].hostSeconds, 10.000, accuracy: 1e-9)
        out = b.push([Float](repeating: 0.1, count: 2000), hostSeconds: 10.020)
        XCTAssertEqual(out.count, 2)
        XCTAssertEqual(out[0].hostSeconds, 10.020, accuracy: 1e-9)
        XCTAssertEqual(out[1].hostSeconds, 10.040, accuracy: 1e-9)
    }

    func testBlockerReanchorsAfterAStall() {
        var b = OpusBlocker()
        _ = b.push([Float](repeating: 0, count: 480), hostSeconds: 1.0)          // half a block waiting
        let out = b.push([Float](repeating: 0, count: 960), hostSeconds: 5.0)     // four seconds later
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out[0].hostSeconds, 5.0, accuracy: 1e-9, "the stale half block was dropped, not stamped as 1.0")
    }

    func testAgentClockMapping() {
        let m = AgentClockMap(agentAtAnchorUS: 48_300_000, anchorHostSeconds: 1000)
        XCTAssertEqual(m.agentMicros(hostSeconds: 1000), 48_300_000)
        XCTAssertEqual(m.agentMicros(hostSeconds: 1000.5), 48_800_000)
        XCTAssertEqual(m.agentMicros(hostSeconds: 999.9), 48_200_000, "a frame captured just before the message still gets a stamp")
        XCTAssertEqual(AgentClockMap(agentAtAnchorUS: 100, anchorHostSeconds: 50).agentMicros(hostSeconds: 40), 0, "never below zero")
    }

    func testEchoCancellationFollowsTheOutputDevice() {
        typealias R = HelperAudioRoute
        XCTAssertTrue(R.needsEchoCancellation(transport: R.builtIn, dataSource: nil), "the laptop's loudspeakers")
        XCTAssertFalse(R.needsEchoCancellation(transport: R.builtIn, dataSource: R.headphonesSource), "headphones in the jack")
        XCTAssertFalse(R.needsEchoCancellation(transport: R.bluetooth, dataSource: nil))
        XCTAssertFalse(R.needsEchoCancellation(transport: R.usb, dataSource: nil))
        XCTAssertTrue(R.needsEchoCancellation(transport: R.hdmi, dataSource: nil))
        XCTAssertTrue(R.needsEchoCancellation(transport: R.fourCC("zzzz"), dataSource: nil), "unknown: cancel")
    }
}

final class HelperPairingCardRulesTests: XCTestCase {
    func testWordsGroupingAndCountdown() {
        XCTAssertEqual(PairingCardRules.title(hostName: "Control room A"), "Pairing with Control room A")
        XCTAssertEqual(PairingCardRules.title(hostName: "  \n "), "Pairing with the control room")
        XCTAssertEqual(PairingCardRules.cleanHostName("A\u{7}B\nC"), "ABC", "control characters never reach the screen")
        XCTAssertEqual(PairingCardRules.cleanHostName(String(repeating: "x", count: 200)).count, 60)
        XCTAssertEqual(PairingCardRules.groupedCode("004217"), "004 217")
        XCTAssertEqual(PairingCardRules.groupedCode("12345"), "12345")
        XCTAssertEqual(PairingCardRules.countdown(secondsLeft: 299), "4:59")
        XCTAssertEqual(PairingCardRules.countdown(secondsLeft: 60), "1:00")
        XCTAssertEqual(PairingCardRules.countdown(secondsLeft: -3), "0:00")
        XCTAssertEqual(PairingCardRules.countdownLine(secondsLeft: 5), "Expires in 0:05")
    }

    func testSecondsLeftRoundsUpAndExpiryIsZero() {
        let now = Date()
        XCTAssertEqual(PairingCardRules.secondsLeft(expiresAt: now.addingTimeInterval(299.2), now: now), 300)
        XCTAssertEqual(PairingCardRules.secondsLeft(expiresAt: now.addingTimeInterval(-1), now: now), 0)
        XCTAssertTrue(PairingCardRules.isExpired(PairingCard(code: "1", hostName: "", expiresAt: now), now: now))
        XCTAssertFalse(PairingCardRules.isExpired(PairingCard(code: "1", hostName: "", expiresAt: now.addingTimeInterval(1)), now: now))
    }

    func testTheCardIsCentredAndSizedForTheDisplay() {
        for display in [CGSize(width: 1440, height: 900), CGSize(width: 1280, height: 800), CGSize(width: 2560, height: 1440), CGSize(width: 600, height: 400)] {
            let f = PairingCardRules.cardFrame(display: display)
            XCTAssertEqual(f.midX, display.width / 2, accuracy: 1, "\(display)")
            XCTAssertEqual(f.midY, display.height / 2, accuracy: 1, "\(display)")
            XCTAssertLessThanOrEqual(f.width, display.width - 24 * 2 + 0.5, "inside the display with a margin: \(display)")
            XCTAssertGreaterThan(f.height, 0)
        }
        XCTAssertEqual(PairingCardRules.cardSize(display: CGSize(width: 1440, height: 900)).width, 432, "30 % of the width")
        XCTAssertEqual(PairingCardRules.cardSize(display: CGSize(width: 800, height: 600)).width, 420, "never narrower than 420")
        XCTAssertEqual(PairingCardRules.cardSize(display: CGSize(width: 5120, height: 2880)).width, 640, "never wider than 640")
    }

    func testTheCodeIsTheLargestThingOnTheCard() {
        for w in [420.0, 432, 640] {
            XCTAssertGreaterThan(PairingCardRules.codeFontSize(cardWidth: w), PairingCardRules.titleFontSize(cardWidth: w) * 2)
            XCTAssertGreaterThan(PairingCardRules.titleFontSize(cardWidth: w), PairingCardRules.smallFontSize(cardWidth: w))
        }
    }
}


final class HelperGazeRulesTests: XCTestCase {
    private func sequence(_ n: Int = 3, dwell: Int = 1500) -> GazeSequence {
        GazeSequence(points: (0..<n).map { UnitPoint(x: Double($0) / 10, y: 0.5) }, dwellMs: dwell)!
    }

    func testThePointsAreCleanedAndTheDwellClamped() {
        let s = GazeSequence(points: [UnitPoint(x: -1, y: 2), UnitPoint(x: .nan, y: 0.5), UnitPoint(x: 0.3, y: 0.3)], dwellMs: 50)!
        XCTAssertEqual(s.points, [UnitPoint(x: 0, y: 1), UnitPoint(x: 0.3, y: 0.3)])
        XCTAssertEqual(s.dwellMs, 500)
        XCTAssertEqual(GazeSequence(points: [UnitPoint(x: 0, y: 0)], dwellMs: 60_000)!.dwellMs, 5000)
        XCTAssertNil(GazeSequence(points: [], dwellMs: 1500))
        XCTAssertEqual(GazeSequence(points: (0..<40).map { _ in UnitPoint(x: 0.5, y: 0.5) }, dwellMs: 1500)!.points.count, 25)
        XCTAssertEqual(sequence().totalMs, 800 + 3 * 1500)
    }

    func testTheFirstDotIsUpDuringTheLeadInAndNotCounted() {
        var t = GazeRunTracker(id: "g", sequence: sequence(), startedAt: 100)
        let d = t.advance(now: 100.4)
        XCTAssertEqual(d, GazeDisplay(x: 0, y: 0.5, progress: 0, leadIn: true))
        XCTAssertTrue(t.shown.isEmpty)
    }

    func testEachDotStartsWhereThePreviousEnds() {
        var t = GazeRunTracker(id: "g", sequence: sequence(), startedAt: 100)
        _ = t.advance(now: 100.9)                 // dot 0 begins (800 ms lead-in has passed)
        var d = t.advance(now: 101.65)
        XCTAssertEqual(d?.leadIn, false)
        XCTAssertEqual(d?.x, 0)
        XCTAssertEqual(d!.progress, 0.5, accuracy: 0.1)
        d = t.advance(now: 102.4)                 // dot 1 (800 + 1500 = 2300 ms)
        XCTAssertEqual(d?.x, 0.1)
        _ = t.advance(now: 103.9)                 // dot 2 (3800 ms)
        XCTAssertNil(t.advance(now: 105.4))       // done at 5300 ms
        XCTAssertTrue(t.finished)
        let shown = t.shown
        XCTAssertEqual(shown.count, 3)
        XCTAssertEqual(shown[0].start, 100.9, accuracy: 1e-9)
        XCTAssertEqual(shown[0].end, shown[1].start, accuracy: 1e-9)
        XCTAssertEqual(shown[2].end, 105.4, accuracy: 1e-9)
        XCTAssertTrue(t.completed)
    }

    func testACutRunKeepsOnlyTheDotsItShowedAndIsNotCompleted() {
        var t = GazeRunTracker(id: "g", sequence: sequence(), startedAt: 0)
        _ = t.advance(now: 0.9)
        _ = t.advance(now: 2.4)                   // dot 1 is up
        t.cut(now: 2.6)
        XCTAssertEqual(t.shown.count, 2)
        XCTAssertEqual(t.shown[1].end, 2.6, accuracy: 1e-9)
        XCTAssertFalse(t.completed)
    }

    func testTheDotRadiusIsBigAndScalesWithTheDisplay() {
        XCTAssertEqual(GazeRules.dotRadius(displayWidth: 1000), 22)
        XCTAssertEqual(GazeRules.dotRadius(displayWidth: 3000), 36)
    }
}
