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
        XCTAssertEqual(InjectRules.actions(for: .controlClick(x: 0.5, y: 0.25, button: .left, action: .up, modifiers: ["command"]), display: display),
                       [.button(.left, down: false, at: p, clickCount: 1, flags: .maskCommand)])
    }

    private func run(_ mouse: inout InjectRules.MouseState, _ message: HostMessage, _ now: Double) -> [InjectAction] {
        mouse.actions(for: message, display: display, now: now, doubleClickInterval: 0.5)
    }

    private func click(_ x: Double, _ action: HostButtonAction, _ button: HostMouseButton = .left, _ modifiers: [String] = []) -> HostMessage {
        .controlClick(x: x, y: 0.25, button: button, action: action, modifiers: modifiers)
    }

    func testAMoveWithAButtonHeldIsADragOfItAndTheReleaseGetsTheLastPoint() {
        var m = InjectRules.MouseState()
        _ = run(&m, click(0.5, .down, .left, ["command"]), 10)
        let a = CGPoint(x: 600, y: 125), b = CGPoint(x: 700, y: 125)
        XCTAssertEqual(run(&m, .controlMove(x: 0.6, y: 0.25), 10.1), [.drag(.left, to: a, delta: CGSize(width: 100, height: 0), clickCount: 1, flags: .maskCommand)])
        XCTAssertEqual(run(&m, click(0.7, .up), 10.2), [.drag(.left, to: b, delta: CGSize(width: 100, height: 0), clickCount: 1, flags: .maskCommand),
                                                       .button(.left, down: false, at: b, clickCount: 1)])
        XCTAssertEqual(run(&m, .controlMove(x: 0.6, y: 0.25), 10.3), [.move(a)], "let go")
        for button in [HostMouseButton.right, .middle] {
            var other = InjectRules.MouseState()
            _ = run(&other, click(0.5, .down, button), 0)
            guard case .drag(button, _, _, _, _) = run(&other, .controlMove(x: 0.6, y: 0.25), 0)[0] else { return XCTFail("\(button)") }
        }
    }

    func testControlEndingLetsGoOfWhatIsHeld() {
        var m = InjectRules.MouseState()
        _ = run(&m, click(0.5, .down), 0)
        _ = run(&m, .controlMove(x: 0.6, y: 0.25), 0.1)
        XCTAssertEqual(m.releaseAll(), [.button(.left, down: false, at: CGPoint(x: 600, y: 125), clickCount: 1)])
        XCTAssertEqual(m.releaseAll(), [])
        XCTAssertEqual(run(&m, .controlMove(x: 0.5, y: 0.25), 0.2), [.move(CGPoint(x: 500, y: 125))])
    }

    func testPressesCloseInTimeAndPlaceCountUp() {
        func counts(_ actions: [InjectAction]) -> [Int] {
            actions.compactMap { if case let .button(_, _, _, count, _) = $0 { return count } else { return nil } }
        }
        var m = InjectRules.MouseState()
        XCTAssertEqual(counts(run(&m, click(0.5, .click), 1.0)), [1, 1])
        XCTAssertEqual(counts(run(&m, click(0.503, .click), 1.4)), [2, 2], "three points away")
        XCTAssertEqual(counts(run(&m, click(0.5, .down), 1.8)), [3])
        XCTAssertEqual(counts(run(&m, click(0.5, .up), 1.9)), [3])
        XCTAssertEqual(counts(run(&m, click(0.5, .click), 2.9)), [1, 1], "too late")
        XCTAssertEqual(counts(run(&m, click(0.52, .click), 3.0)), [1, 1], "too far")
        XCTAssertEqual(counts(run(&m, click(0.52, .click, .right), 3.1)), [1, 1], "another button")
        XCTAssertEqual(counts(run(&m, click(0.5, .down), 5)), [1])
        guard case let .drag(_, _, _, count, _) = run(&m, .controlMove(x: 0.9, y: 0.25), 5.1)[0] else { return XCTFail("a drag") }
        XCTAssertEqual(count, 1)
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
    func testVoiceGateIsOnAtOnceAndOffAfterAQuiet() {
        var gate = VoiceGate()
        let loud = [Float](repeating: 0.2, count: 480), quiet = [Float](repeating: 0, count: 480)
        XCTAssertNil(gate.push(quiet, at: 0))
        XCTAssertEqual(gate.push(loud, at: 0.1), true)
        XCTAssertNil(gate.push(quiet, at: 0.5), "a gap between words")
        XCTAssertEqual(gate.push(quiet, at: 1.0), false)
        XCTAssertNil(gate.push([], at: 2))
    }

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
    private let now = Date(timeIntervalSince1970: 1_000_000)
    private func card(_ edit: (inout PairingCard) -> Void = { _ in }) -> PairingCard {
        var c = PairingCard(code: "482913", hostName: "Ada's Mac", expiresAt: now.addingTimeInterval(292))
        edit(&c)
        return c
    }

    func testWordsAreTheSpecsAndNeverShowControlCharacters() {
        XCTAssertEqual(PairingCardRules.title, "Your observer wants to pair")
        XCTAssertEqual(PairingCardRules.instruction(hostName: "Studio Mac"), "Tell them this code to pair with Studio Mac.")
        XCTAssertEqual(PairingCardRules.instruction(hostName: "  \n "), "Tell them this code.")
        XCTAssertEqual(PairingCardRules.cleanHostName("A\u{7}B\nC"), "ABC")
        XCTAssertEqual(PairingCardRules.cleanHostName(String(repeating: "x", count: 200)).count, 60)
        XCTAssertEqual(PairingCardRules.pairedLine(hostName: "Ada's Mac"), "Paired with Ada's Mac")
        XCTAssertEqual(PairingCardRules.pairedLine(hostName: ""), "Paired")
        XCTAssertEqual(PairingCardRules.closedLine, "Pairing closed")
        XCTAssertEqual(PairingCardRules.hint, "Not expecting this? Do nothing.")
        XCTAssertEqual(PairingCardRules.wrongCodeLine(triesLeft: 2), "That didn't match. Read it again. 2 tries left.")
        XCTAssertEqual(PairingCardRules.wrongCodeLine(triesLeft: 1), "That didn't match. Read it again. 1 try left.")
    }

    func testTheCodeIsThreePlusThree() {
        XCTAssertEqual(PairingCardRules.codeGroups("004217").0, "004")
        XCTAssertEqual(PairingCardRules.codeGroups("004217").1, "217")
        XCTAssertNil(PairingCardRules.codeGroups("12345").1)
        XCTAssertEqual(PairingCardRules.groupedCode("004217"), "004 217")
        XCTAssertEqual(PairingCardRules.codeFontSize, 52)
    }

    func testCountdownTextAndRing() {
        XCTAssertEqual(PairingCardRules.countdown(secondsLeft: 292), "4:52")
        XCTAssertEqual(PairingCardRules.countdown(secondsLeft: 60), "1:00")
        XCTAssertEqual(PairingCardRules.countdown(secondsLeft: 5), "0:05")
        XCTAssertEqual(PairingCardRules.countdown(secondsLeft: -3), "0:00")
        XCTAssertEqual(PairingCardRules.secondsLeft(expiresAt: now.addingTimeInterval(299.2), now: now), 300)
        XCTAssertEqual(PairingCardRules.secondsLeft(expiresAt: now.addingTimeInterval(-1), now: now), 0)
        XCTAssertEqual(PairingCardRules.ringFraction(secondsLeft: 150, windowSeconds: 300), 0.5)
        XCTAssertEqual(PairingCardRules.ringFraction(secondsLeft: 999, windowSeconds: 300), 1)
        XCTAssertEqual(PairingCardRules.ringFraction(secondsLeft: 5, windowSeconds: 0), 0)
        XCTAssertTrue(PairingCardRules.isExpired(PairingCard(code: "1", hostName: "", expiresAt: now), now: now))
        XCTAssertFalse(PairingCardRules.isExpired(PairingCard(code: "1", hostName: "", expiresAt: now.addingTimeInterval(1)), now: now))
    }

    func testAWrongCodeShakesOnceAndSaysHowManyTriesAreLeft() {
        let c = PairingCardRules.apply(.wrongCode, triesLeft: 2, to: card())
        XCTAssertEqual(c.triesLeft, 2)
        XCTAssertEqual(c.shakes, 1)
        XCTAssertEqual(c.phase, .waiting)
        let d = PairingCardRules.apply(.wrongCode, triesLeft: 1, to: c)
        XCTAssertEqual(d.shakes, 2, "one shake per wrong code")
        XCTAssertEqual(d.triesLeft, 1)
    }

    func testPairedAndClosedEndTheCardAndLaterUpdatesAreIgnored() {
        let paired = PairingCardRules.apply(.paired, triesLeft: nil, to: card { $0.triesLeft = 1 })
        XCTAssertEqual(paired.phase, .paired)
        XCTAssertNil(paired.triesLeft)
        XCTAssertEqual(PairingCardRules.apply(.closed, triesLeft: nil, to: paired).phase, .paired)
        XCTAssertEqual(PairingCardRules.apply(.closed, triesLeft: nil, to: card()).phase, .closed)
        XCTAssertEqual(PairingCardRules.apply(.wrongCode, triesLeft: 0, to: card()).phase, .closed, "no tries left is the window closing")
        XCTAssertEqual(PairingCardRules.linger(.paired), 2)
        XCTAssertEqual(PairingCardRules.linger(.closed), 3)
        XCTAssertNil(PairingCardRules.linger(.waiting))
    }
}

final class HelperCardRulesTests: XCTestCase {
    func testTheCardIsFourteenRadiusThirtyTwoPaddingAtMost420AndCentred() {
        XCTAssertEqual(CardRules.cornerRadius, 32)
        XCTAssertEqual(CardRules.padding, 32)
        XCTAssertEqual(CardRules.iconSize, 22)
        XCTAssertEqual(CardRules.width(display: CGSize(width: 2560, height: 1440)), 480)
        XCTAssertEqual(CardRules.width(display: CGSize(width: 400, height: 700)), 352, "never closer than 24 to the edge")
        let f = CardRules.frame(display: CGSize(width: 1440, height: 900), size: CGSize(width: 420, height: 260))
        XCTAssertEqual(f.midX, 720, accuracy: 1)
        XCTAssertEqual(f.midY, 450, accuracy: 1)
    }

    func testMotionIsFadeAndRiseFromNinetyEightAndFadesOnlyUnderReduceMotion() {
        XCTAssertEqual(CardRules.Motion.enterDuration, 0.2)
        XCTAssertEqual(CardRules.Motion.leaveDuration, 0.15)
        XCTAssertEqual(CardRules.enterScale(reduceMotion: false), 0.98)
        XCTAssertEqual(CardRules.enterScale(reduceMotion: true), 1)
        XCTAssertFalse(CardRules.shakeOffsets(reduceMotion: false).isEmpty)
        XCTAssertTrue(CardRules.shakeOffsets(reduceMotion: true).isEmpty, "no shake under Reduce Motion")
        XCTAssertEqual(CardRules.shakeOffsets(reduceMotion: false).first, 0)
        XCTAssertEqual(CardRules.shakeOffsets(reduceMotion: false).last, 0, "the shake settles where it began")
    }

    func testCardsOfTheSameKindUpdateInPlaceAndOthersCrossfade() {
        let a = TesterCard.pairing(PairingCard(code: "1", hostName: "", expiresAt: .distantFuture))
        var p = PairingCard(code: "1", hostName: "", expiresAt: .distantFuture); p.shakes = 3
        XCTAssertEqual(a.kind, TesterCard.pairing(p).kind)
        XCTAssertNotEqual(a.kind, TesterCard.calibrationDone.kind)
        XCTAssertNotEqual(TesterCard.identify(IdentifyCard(deviceName: "x", testerLabel: "")).kind, a.kind)
    }

    func testIdentifyShowsTheCleanedNameForThreeSeconds() {
        XCTAssertEqual(IdentifyRules.seconds, 3)
        XCTAssertEqual(IdentifyRules.nameFontSize, 44)
        XCTAssertEqual(IdentifyRules.card(deviceName: "Lab\n-04", testerLabel: " Tester 2 "), IdentifyCard(deviceName: "Lab-04", testerLabel: "Tester 2"))
        XCTAssertEqual(IdentifyRules.card(deviceName: "  ", testerLabel: "").deviceName, "This device")
        XCTAssertEqual(IdentifyRules.card(deviceName: String(repeating: "n", count: 200), testerLabel: "").deviceName.count, 60)
    }
}


final class HelperGazeRulesTests: XCTestCase {
    private func sequence(_ n: Int = 3, dwell: Int = 1500) -> GazeSequence {
        GazeSequence(points: (0..<n).map { UnitPoint(x: Double($0) / 10, y: 0.5) }, dwellMs: dwell)!
    }
    private let intro = Double(GazeRules.introMs) / 1000, lead = Double(GazeRules.leadInMs) / 1000

    func testThePointsAreCleanedAndTheDwellClamped() {
        let s = GazeSequence(points: [UnitPoint(x: -1, y: 2), UnitPoint(x: .nan, y: 0.5), UnitPoint(x: 0.3, y: 0.3)], dwellMs: 50)!
        XCTAssertEqual(s.points, [UnitPoint(x: 0, y: 1), UnitPoint(x: 0.3, y: 0.3)])
        XCTAssertEqual(s.dwellMs, 500)
        XCTAssertEqual(GazeSequence(points: [UnitPoint(x: 0, y: 0)], dwellMs: 60_000)!.dwellMs, 5000)
        XCTAssertNil(GazeSequence(points: [], dwellMs: 1500))
        XCTAssertEqual(GazeSequence(points: (0..<40).map { _ in UnitPoint(x: 0.5, y: 0.5) }, dwellMs: 1500)!.points.count, 25)
        XCTAssertEqual(sequence().totalMs, 3000 + 600 + 3 * 1500)
    }

    func testTheStandardPointsAreCentreCornersThenEdgeMiddlesInsetEightPercent() {
        let p = GazeRules.standardPoints
        XCTAssertEqual(p.count, 9)
        XCTAssertEqual(p[0], UnitPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(Set(p[1...4].map { "\($0.x),\($0.y)" }), ["0.08,0.08", "0.92,0.08", "0.92,0.92", "0.08,0.92"])
        XCTAssertEqual(Set(p[5...8].map { "\($0.x),\($0.y)" }), ["0.5,0.08", "0.92,0.5", "0.5,0.92", "0.08,0.5"])
        XCTAssertEqual(p.count, Set(p.map { "\($0.x),\($0.y)" }).count)
    }

    func testTheIntroCountsThreeTwoOneForThreeSeconds() {
        var t = GazeRunTracker(id: "g", sequence: sequence(), startedAt: 100)
        XCTAssertEqual(t.advance(now: 100.0), .intro(secondsLeft: 3))
        XCTAssertEqual(t.advance(now: 100.9), .intro(secondsLeft: 3))
        XCTAssertEqual(t.advance(now: 101.1), .intro(secondsLeft: 2))
        XCTAssertEqual(t.advance(now: 102.2), .intro(secondsLeft: 1))
        XCTAssertEqual(t.advance(now: 102.99), .intro(secondsLeft: 1))
        XCTAssertTrue(t.shown.isEmpty, "the intro is never a dot")
    }

    func testTheFirstDotIsUpDuringTheLeadInAndNotCounted() {
        var t = GazeRunTracker(id: "g", sequence: sequence(), startedAt: 100)
        let f = t.advance(now: 100 + intro + 0.2)
        XCTAssertEqual(f, .dot(GazeDisplay(x: 0, y: 0.5, progress: 0, leadIn: true, index: 0, total: 3)))
        XCTAssertTrue(t.shown.isEmpty)
    }

    func testEachDotStartsWhereThePreviousEndsAndGlidesInOverThreeHundredMs() {
        var t = GazeRunTracker(id: "g", sequence: sequence(), startedAt: 100)
        let d0 = 100 + intro + lead                        // dot 0 begins
        _ = t.advance(now: d0 + 0.01)
        guard case .dot(let mid) = t.advance(now: d0 + 0.75) else { return XCTFail() }
        XCTAssertFalse(mid.leadIn)
        XCTAssertEqual(mid.index, 0)
        XCTAssertEqual(mid.progress, 0.5, accuracy: 0.01, "the centre has shrunk half way")
        // Dot 1 begins at d0 + 1.5: at its first instant the dot has not left dot 0, 150 ms in it is half way, after 300 ms it is there.
        guard case .dot(let start) = t.advance(now: d0 + 1.5) else { return XCTFail() }
        XCTAssertEqual(start.x, 0, accuracy: 1e-9)
        guard case .dot(let half) = t.advance(now: d0 + 1.5 + 0.15) else { return XCTFail() }
        XCTAssertEqual(half.x, 0.05, accuracy: 0.001, "ease in and out is half way at half the time")
        guard case .dot(let arrived) = t.advance(now: d0 + 1.5 + 0.31) else { return XCTFail() }
        XCTAssertEqual(arrived.x, 0.1, accuracy: 1e-9)
        XCTAssertEqual(arrived.index, 1)
        _ = t.advance(now: d0 + 3.05)                       // dot 2
        XCTAssertEqual(t.advance(now: d0 + 4.6), .over)
        XCTAssertTrue(t.finished)
        let shown = t.shown
        XCTAssertEqual(shown.count, 3)
        XCTAssertEqual(shown[0].start, d0 + 0.01, accuracy: 1e-9)
        XCTAssertEqual(shown[0].end, shown[1].start, accuracy: 1e-9)
        XCTAssertEqual(shown[2].end, d0 + 4.6, accuracy: 1e-9)
        XCTAssertTrue(t.completed)
    }

    func testTheGlideIsEasedAndNeverAJump() {
        XCTAssertEqual(GazeRules.easeInOut(0), 0)
        XCTAssertEqual(GazeRules.easeInOut(1), 1)
        XCTAssertEqual(GazeRules.easeInOut(0.5), 0.5, accuracy: 1e-9)
        XCTAssertLessThan(GazeRules.easeInOut(0.1), 0.1, "slow to start")
        XCTAssertGreaterThan(GazeRules.easeInOut(0.9), 0.9, "slow to land")
        let a = UnitPoint(x: 0, y: 0), b = UnitPoint(x: 1, y: 1)
        var last = 0.0
        for ms in stride(from: 0, through: 300, by: 20) {
            let x = GazeRules.position(from: a, to: b, intoDotMs: ms).x
            XCTAssertGreaterThanOrEqual(x, last)
            XCTAssertLessThan(x - last, 0.2, "no jump between 20 ms steps")
            last = x
        }
        XCTAssertEqual(GazeRules.position(from: a, to: b, intoDotMs: 900), b)
        XCTAssertEqual(GazeRules.position(from: nil, to: b, intoDotMs: 0), b, "the first dot appears in place")
    }

    func testACutRunKeepsOnlyTheDotsItShowedAndIsNotCompleted() {
        var t = GazeRunTracker(id: "g", sequence: sequence(), startedAt: 0)
        let d0 = intro + lead
        _ = t.advance(now: d0 + 0.1)
        _ = t.advance(now: d0 + 1.6)              // dot 1 is up
        t.cut(now: d0 + 1.8)
        XCTAssertEqual(t.shown.count, 2)
        XCTAssertEqual(t.shown[1].end, d0 + 1.8, accuracy: 1e-9)
        XCTAssertFalse(t.completed)
    }

    func testTheDotLooksAsSpecified() {
        XCTAssertEqual(GazeRules.Dot.diameter, 28)
        XCTAssertEqual(GazeRules.Dot.ringWidth, 3)
        XCTAssertEqual(GazeRules.Dot.deep, 0x00401C)
        XCTAssertEqual(GazeRules.dimAlpha, 0.7)
        XCTAssertEqual(GazeRules.centreDiameter(progress: 0), 10)
        XCTAssertEqual(GazeRules.centreDiameter(progress: 1), 3)
        XCTAssertLessThan(GazeRules.centreDiameter(progress: 0.6), GazeRules.centreDiameter(progress: 0.3), "the centre shrinks as the dwell goes")
        XCTAssertEqual(GazeRules.counterLine(index: 3, total: 9, canSkip: false), "4 of 9")
        XCTAssertEqual(GazeRules.counterLine(index: 3, total: 9, canSkip: true), "4 of 9 \u{00B7} Esc to skip")
        XCTAssertEqual(GazeRules.counterLine(index: 0, total: 9, canSkip: false, leadIn: true), "Look at the dot")
        XCTAssertEqual(GazeRules.doneLine, "Thanks, all done.")
        XCTAssertEqual(GazeRules.doneCardMs, 1200)
        XCTAssertEqual(GazeRules.dimMs, 200)
    }
}

final class HelperLevelRulesTests: XCTestCase {
    func testClampKeepsZeroToOneAndRefusesWhatIsNotANumber() {
        XCTAssertEqual(LevelRules.clamp(-1), 0)
        XCTAssertEqual(LevelRules.clamp(0.4), 0.4)
        XCTAssertEqual(LevelRules.clamp(3), 1)
        XCTAssertNil(LevelRules.clamp(.nan))
        XCTAssertNil(LevelRules.clamp(.infinity))
    }

    func testVolumeAndMuteComeAndGoTogether() {
        XCTAssertEqual(LevelRules.levels(volume: 0.3, muted: nil, brightness: nil), DeviceLevels(volume: 0.3, muted: false, brightness: nil))
        XCTAssertEqual(LevelRules.levels(volume: nil, muted: true, brightness: 0.6), DeviceLevels(volume: nil, muted: nil, brightness: 0.6))
    }

    func testAChangeNeedsMoreThanRounding() {
        let a = DeviceLevels(volume: 0.5, muted: false, brightness: 0.5)
        XCTAssertTrue(LevelRules.changed(from: nil, to: a))
        XCTAssertFalse(LevelRules.changed(from: a, to: DeviceLevels(volume: 0.503, muted: false, brightness: 0.497)))
        XCTAssertTrue(LevelRules.changed(from: a, to: DeviceLevels(volume: 0.51, muted: false, brightness: 0.5)))
        XCTAssertTrue(LevelRules.changed(from: a, to: DeviceLevels(volume: 0.5, muted: true, brightness: 0.5)))
        XCTAssertTrue(LevelRules.changed(from: a, to: DeviceLevels(volume: 0.5, muted: false, brightness: nil)), "a control that went away")
        XCTAssertTrue(LevelRules.changed(from: a, to: DeviceLevels(volume: 0.5, muted: false, brightness: 0.5, bluetooth: false)))
    }

    func testAnAbsentValueIsLeftOutOfTheMessage() {
        XCTAssertEqual(HelperJSON.encode(DeviceLevels().message), #"{"type":"device.levels"}"#)
        XCTAssertTrue(HelperJSON.encode(DeviceLevels(bluetooth: false).message).contains(#""bluetooth":false"#))
    }
}

/// The observer's laser pointer (PROTOCOL.md 6.18).
final class HelperPointerRulesTests: XCTestCase {
    func testTheDotStaysThenFadesByOneSecond() {
        XCTAssertEqual(PointerTrail.opacity(age: 0.5), 1)
        XCTAssertEqual(PointerTrail.opacity(age: 0.85), 0.5, accuracy: 0.001)
        XCTAssertEqual(PointerTrail.opacity(age: 1.0), 0)
    }

    func testTheTrailIsShortTheRippleEndsAndHideIsAtOnce() {
        var trail = PointerTrail()
        for i in 0..<30 { trail.move(x: Double(i) / 100, y: 0.5, at: Double(i) / 30) }
        XCTAssertLessThanOrEqual(trail.frame(at: 1).trail.count, 11)
        trail.click(x: 0.3, y: 0.5, at: 1)
        XCTAssertEqual(trail.frame(at: 1.3).ripples.first?.progress ?? 0, 0.5, accuracy: 0.001)
        XCTAssertTrue(trail.isVisible(at: 1.9))
        XCTAssertFalse(trail.isVisible(at: 2.1))
        trail.hide()
        XCTAssertFalse(trail.isVisible(at: 1.1))
    }

    func testPointerMessagesDrawOnTheBoardOfMarksNot() {
        var board = MarkBoard()
        XCTAssertFalse(board.apply(.pointerMove(x: 0.5, y: 0.5)))
        XCTAssertTrue(board.marks.isEmpty)
    }
}
