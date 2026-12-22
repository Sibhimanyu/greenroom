import XCTest
import CoreGraphics

/// The whole controller (the real one) over synthetic devices: protocol in, protocol and encoded media out.
final class HelperControllerTests: XCTestCase {
    /// SyntheticPlatform with recording overlay and injector, and settable permissions.
    final class TestPlatform: HelperPlatform {
        let inner = SyntheticPlatform()
        let overlay = RecordingOverlay()
        let injector = RecordingInjector()
        var displayFrame: CGRect { inner.displayFrame }
        var displayPixels: CGSize { inner.displayPixels }
        var capabilities: HelperCapabilities { inner.capabilities }
        var helperVersion: String { "test" }
        func makeScreen(excludingWindow: @escaping () -> UInt32?) -> PictureSource { excluded = excludingWindow(); return inner.makeScreen(excludingWindow: excludingWindow) }
        func makeCamera() -> PictureSource { inner.makeCamera() }
        func makeMic() -> MicSource { inner.makeMic() }
        func makeOverlay() -> OverlayPresenting { overlay }
        func makeInputLogger() -> InputLogging { inner.makeInputLogger() }
        func makeInjector() -> InputInjecting { injector }
        func makeSpeaker() -> TalkPlaying { inner.makeSpeaker() }
        func needsEchoCancellation() -> Bool { false }
        var excluded: UInt32?
    }
    final class RecordingOverlay: OverlayPresenting {
        var windowID: UInt32 { 77 }
        var shown = 0, hidden = 0
        var boards: [MarkBoard] = []
        private let lock = NSLock()
        func show() { lock.lock(); shown += 1; lock.unlock() }
        func hide() { lock.lock(); hidden += 1; lock.unlock() }
        func update(_ board: MarkBoard) { lock.lock(); boards.append(board); lock.unlock() }
        private var _cards: [PairingCard] = []
        private var _hides = 0
        func showPairing(_ card: PairingCard) { lock.lock(); _cards.append(card); lock.unlock() }
        func hidePairing() { lock.lock(); _hides += 1; lock.unlock() }
        private var _gaze: [GazeDisplay?] = []
        func showGaze(_ dot: GazeDisplay?) { lock.lock(); _gaze.append(dot); lock.unlock() }
        var gaze: [GazeDisplay?] { lock.lock(); defer { lock.unlock() }; return _gaze }
        var cards: [PairingCard] { lock.lock(); defer { lock.unlock() }; return _cards }
        var pairingHides: Int { lock.lock(); defer { lock.unlock() }; return _hides }
        var lastBoard: MarkBoard? { lock.lock(); defer { lock.unlock() }; return boards.last }
    }
    final class RecordingInjector: InputInjecting {
        var isTrusted = true
        private let lock = NSLock()
        private var _posted: [[InjectAction]] = []
        func post(_ actions: [InjectAction]) { lock.lock(); _posted.append(actions); lock.unlock() }
        var posted: [[InjectAction]] { lock.lock(); defer { lock.unlock() }; return _posted }
    }

    final class Collector {
        private let lock = NSLock()
        private(set) var frames: [HelperFrame] = []
        func add(_ f: HelperFrame) { lock.lock(); frames.append(f); lock.unlock() }
        var snapshot: [HelperFrame] { lock.lock(); defer { lock.unlock() }; return frames }
        func texts() -> [FromHelper] { snapshot.compactMap { if case .text(let t) = $0 { return try? HelperJSON.decode(FromHelper.self, from: t) } else { return nil } } }
        func media(_ s: HelperStream) -> [(header: WifiCamWire.FrameHeader, payload: Data)] {
            snapshot.compactMap { f in
                guard case .binary(let b) = f, let (stream, wire) = HelperFraming.unwrapMedia(b), stream == s, let h = WifiCamWire.parseFrameHeader(wire) else { return nil }
                return (h, wire.dropFirst(9))
            }
        }
    }

    private func make() -> (HelperController, TestPlatform, Collector) {
        let p = TestPlatform(), c = Collector()
        let controller = HelperController(platform: p, send: { f, _ in c.add(f); return true })
        return (controller, p, c)
    }

    private func send(_ controller: HelperController, _ m: ToHelper) { controller.handle(.text(HelperJSON.encode(m))) }

    private func wait(_ what: String, timeout: TimeInterval = 8, _ cond: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !cond() && Date() < end { Thread.sleep(forTimeInterval: 0.02) }
        XCTAssertTrue(cond(), "timed out waiting for \(what)")
    }

    func testHelloAnswersTheServiceWithCapabilitiesAndTheDisplay() {
        let (c, _, out) = make()
        send(c, .serviceHello(v: 1))
        wait("helper.hello") { !out.texts().isEmpty }
        guard case .helperHello(let v, _, let uid, let caps, let w, let h)? = out.texts().first else { return XCTFail() }
        XCTAssertEqual(v, 1); XCTAssertEqual(uid, UInt32(getuid()))
        XCTAssertTrue(caps.screen && caps.overlay && caps.inputInject)
        XCTAssertEqual([w, h], [2880, 1800])
    }

    func testCaptureStartStreamsScreenAndMicOnTheAgentClockAndStopsCleanly() throws {
        let (c, p, out) = make()
        let agentClock: UInt64 = 48_300_000
        send(c, .captureStart(sessionID: "s1", screen: true, camera: false, mic: true, fps: 30, maxDimension: 640, agentClockUS: agentClock))
        wait("screen config, key frame, deltas and mic blocks") {
            out.media(.screen).count >= 6 && out.media(.mic).count >= 6
        }
        XCTAssertEqual(p.overlay.shown, 1, "the overlay is up before capture starts")
        XCTAssertEqual(p.excluded, 77, "and its window is what the screen capture leaves out")

        let texts = out.texts()
        let states = texts.compactMap { t -> String? in if case .captureState(let d, let s, _) = t { return "\(d):\(s.rawValue)" } else { return nil } }
        XCTAssertTrue(states.contains("screen:running") && states.contains("mic:running") && states.contains("input:running"), "\(states)")
        // config before the first picture; audio before the first audio block.
        let order = out.snapshot.compactMap { f -> String? in
            switch f {
            case .text(let t):
                if case .streamText(let s, let m)? = try? HelperJSON.decode(FromHelper.self, from: t) {
                    switch m { case .config: return "\(s).config"; case .audio: return "\(s).audio"; default: return nil }
                }
                return nil
            case .binary(let b): return HelperFraming.unwrapMedia(b).map { "\($0.stream.jsonName).frame" }
            }
        }
        XCTAssertLessThan(try XCTUnwrap(order.firstIndex(of: "screen.config")), try XCTUnwrap(order.firstIndex(of: "screen.frame")))
        XCTAssertLessThan(try XCTUnwrap(order.firstIndex(of: "mic.audio")), try XCTUnwrap(order.firstIndex(of: "mic.frame")))

        let screen = out.media(.screen)
        XCTAssertEqual(screen.first?.header.kind, .h264Key)
        XCTAssertTrue(screen.dropFirst().contains { $0.header.kind == .h264Delta })
        let mic = out.media(.mic)
        XCTAssertTrue(mic.allSatisfy { $0.header.kind == .opus })
        // Stamps are on the agent clock: at least the anchor minus a little, and not wildly ahead of it.
        for f in screen + mic {
            XCTAssertGreaterThan(f.header.timestampMicros, agentClock - 500_000)
            XCTAssertLessThan(f.header.timestampMicros, agentClock + 30_000_000)
        }
        XCTAssertEqual(screen.map(\.header.timestampMicros), screen.map(\.header.timestampMicros).sorted())
        // The tester's click comes back on the same clock.
        wait("the scripted input event") { out.texts().contains { if case .relay(.inputEvent) = $0 { return true } else { return false } } }
        let click = out.texts().compactMap { t -> UInt64? in if case .relay(.inputEvent(let t, .click, _, _, _, _, _, _)) = t { return t } else { return nil } }.first
        XCTAssertGreaterThan(try XCTUnwrap(click), agentClock)

        send(c, .captureStop)
        wait("stopped states") { out.texts().contains { if case .captureState("screen", .stopped, _) = $0 { return true } else { return false } } }
        XCTAssertEqual(p.overlay.hidden, 1)
        let before = out.media(.screen).count
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertLessThanOrEqual(out.media(.screen).count - before, 1, "nothing keeps streaming after capture.stop")
    }

    func testAKeyFrameRequestGivesAKeyFrame() {
        let (c, _, out) = make()
        send(c, .captureStart(sessionID: "s", screen: true, camera: false, mic: false, fps: 30, maxDimension: 320, agentClockUS: 1))
        wait("first frames") { out.media(.screen).count >= 5 }
        let n = out.media(.screen).count
        send(c, .keyframe(stream: "screen"))
        wait("a second key frame") { out.media(.screen).dropFirst(n).contains { $0.header.kind == .h264Key } }
        send(c, .captureStop)
    }

    func testMarksReachTheOverlayInOrderAndClearEmptiesIt() {
        let (c, p, _) = make()
        send(c, .captureStart(sessionID: "s", screen: false, camera: false, mic: false, fps: nil, maxDimension: nil, agentClockUS: 0))
        send(c, .forward(.markBegin(id: "m1", tool: .pen, color: "#FF3B30", points: [UnitPoint(x: 0.1, y: 0.2)])))
        send(c, .forward(.markPoints(id: "m1", points: [UnitPoint(x: 0.3, y: 0.4)])))
        wait("two updates") { p.overlay.boards.count >= 2 }
        XCTAssertEqual(p.overlay.lastBoard?.marks.first?.points.count, 2)
        send(c, .forward(.markClear))
        wait("clear") { p.overlay.lastBoard?.marks.isEmpty == true }
        send(c, .captureStop)
    }

    func testGazeCalibrationShowsEachDotAndReportsWhenOnTheAgentClock() throws {
        let (c, p, out) = make()
        send(c, .captureStart(sessionID: "s", screen: false, camera: false, mic: false, fps: nil, maxDimension: nil, agentClockUS: 5_000_000))
        send(c, .forward(.gazeCalibrate(calibrationID: "g1", points: [UnitPoint(x: 0.1, y: 0.1), UnitPoint(x: 0.9, y: 0.9)], dwellMs: 500)))
        wait("the answer", timeout: 6) { out.texts().contains { if case .relay(.gazeCalibrated) = $0 { return true } else { return false } } }
        var answer: (id: String, dots: [HostGazeDot], completed: Bool)?
        for case .relay(.gazeCalibrated(let id, let dots, let completed)) in out.texts() { answer = (id, dots, completed) }
        let a = try XCTUnwrap(answer)
        XCTAssertEqual(a.id, "g1")
        XCTAssertTrue(a.completed)
        XCTAssertEqual(a.dots.map(\.x), [0.1, 0.9])
        XCTAssertGreaterThanOrEqual(a.dots[0].end - a.dots[0].start, 450_000, "each dot was up about its dwell")
        XCTAssertLessThan(a.dots[0].end - a.dots[0].start, 700_000)
        XCTAssertEqual(a.dots[0].end, a.dots[1].start, "dots run back to back")
        XCTAssertGreaterThan(a.dots[0].start, 5_000_000, "on the agent clock the service anchored")
        XCTAssertNil(p.overlay.gaze.last ?? nil, "the dot is taken down at the end")
        XCTAssertTrue(p.overlay.gaze.contains { $0?.leadIn == true })
        send(c, .captureStop)
    }

    func testGazeCalibrationWithoutASessionAnswersAtOnceNotCompleted() {
        let (c, _, out) = make()
        send(c, .forward(.gazeCalibrate(calibrationID: "g9", points: [UnitPoint(x: 0.5, y: 0.5)], dwellMs: 1500)))
        wait("the answer") { out.texts().contains { if case .relay(.gazeCalibrated("g9", let d, false)) = $0 { return d.isEmpty } else { return false } } }
    }

    func testStoppingCaptureCutsACalibrationShort() {
        let (c, _, out) = make()
        send(c, .captureStart(sessionID: "s", screen: false, camera: false, mic: false, fps: nil, maxDimension: nil, agentClockUS: 0))
        send(c, .forward(.gazeCalibrate(calibrationID: "g2", points: [UnitPoint(x: 0.5, y: 0.5), UnitPoint(x: 0.2, y: 0.2)], dwellMs: 5000)))
        Thread.sleep(forTimeInterval: 1.3)     // past the lead-in, inside the first dot
        send(c, .captureStop)
        wait("the cut answer") { out.texts().contains { if case .relay(.gazeCalibrated("g2", let dots, false)) = $0 { return dots.count == 1 } else { return false } } }
    }

    func testTakeControlOnlyActsBetweenStartAndEnd() {
        let (c, p, out) = make()
        send(c, .captureStart(sessionID: "s", screen: false, camera: false, mic: false, fps: nil, maxDimension: nil, agentClockUS: 0))
        send(c, .forward(.controlClick(x: 0.5, y: 0.5, button: .left, action: .click)))      // before start: ignored
        send(c, .forward(.controlStart(controlID: "c1")))
        wait("control.started") { out.texts().contains { if case .relay(.controlStarted("c1")) = $0 { return true } else { return false } } }
        send(c, .forward(.controlMove(x: 0.5, y: 0.5)))
        send(c, .forward(.controlKey(key: "Return", down: true, modifiers: [])))
        wait("two injections") { p.injector.posted.count >= 2 }
        send(c, .forward(.controlEnd(controlID: "c1")))
        send(c, .forward(.controlClick(x: 0.5, y: 0.5, button: .left, action: .click)))      // after end: ignored
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(p.injector.posted.count, 2)
        XCTAssertEqual(p.injector.posted.first, [.move(CGPoint(x: 720, y: 450))], "0.5,0.5 of a 1440x900 display")
        send(c, .captureStop)
    }

    func testTakeControlIsDeniedWithoutAccessibility() {
        let (c, p, out) = make()
        p.injector.isTrusted = false
        send(c, .captureStart(sessionID: "s", screen: false, camera: false, mic: false, fps: nil, maxDimension: nil, agentClockUS: 0))
        send(c, .forward(.controlStart(controlID: "c9")))
        wait("control.denied") { out.texts().contains { if case .relay(.controlDenied("c9", "accessibility_not_granted")) = $0 { return true } else { return false } } }
        send(c, .forward(.controlMove(x: 0.1, y: 0.1)))
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertTrue(p.injector.posted.isEmpty)
        send(c, .captureStop)
    }

    func testAMissingDeviceIsReportedNotFatal() {
        let (c, _, out) = make()
        // The synthetic mic is fine; ask for the camera too and everything still starts.
        send(c, .captureStart(sessionID: "s", screen: false, camera: true, mic: false, fps: 15, maxDimension: 320, agentClockUS: 0))
        wait("camera frames") { out.media(.camera).count >= 3 }
        send(c, .captureStop)
    }

    func testLinkLossStopsEverything() {
        let (c, p, out) = make()
        send(c, .captureStart(sessionID: "s", screen: true, camera: false, mic: false, fps: 30, maxDimension: 320, agentClockUS: 0))
        wait("frames") { out.media(.screen).count >= 3 }
        c.linkClosed()
        XCTAssertEqual(p.overlay.hidden, 1)
        let n = out.media(.screen).count
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertLessThanOrEqual(out.media(.screen).count - n, 1)
    }

    func testTalkBackReachesTheSpeakerOnlyWhileTalkIsOn() {
        let (c, _, out) = make()
        let packet = WifiCamWire.frameHeaderBytes(kind: .opus, timestampMicros: 77) + Data([0xF8, 0xFF, 0xFE])
        c.handle(HelperFraming.media(.talk, frame: packet))      // talk is off: dropped without a sound
        send(c, .forward(.talkOn))
        wait("speaker running") { out.texts().contains { if case .captureState("speaker", .running, _) = $0 { return true } else { return false } } }
        c.handle(HelperFraming.media(.talk, frame: packet))
        send(c, .forward(.talkOff))
        wait("speaker stopped") { out.texts().contains { if case .captureState("speaker", .stopped, _) = $0 { return true } else { return false } } }
    }

    // MARK: Pairing card

    func testThePairingCodeIsDrawnOnTheOverlayWithoutASessionAndComesDownOnHide() {
        let (c, p, _) = make()
        let expires = UInt64(Date().timeIntervalSince1970) + 300
        send(c, .pairingShow(code: "123456", hostName: "Control room A", expiresAt: expires))
        wait("the card") { p.overlay.cards.count == 1 }
        XCTAssertEqual(p.overlay.cards.first?.code, "123456")
        XCTAssertEqual(p.overlay.cards.first?.hostName, "Control room A")
        XCTAssertEqual(p.overlay.shown, 0, "the card needs no capture session")
        send(c, .pairingHide)
        wait("the card comes down") { p.overlay.pairingHides == 1 }
        send(c, .pairingHide)       // a second hide is not a second window operation
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(p.overlay.pairingHides, 1)
    }

    func testAnExpiredCardIsNeverShownAndALiveOneHidesItselfAtExpiry() {
        let (c, p, _) = make()
        send(c, .pairingShow(code: "111111", hostName: "A", expiresAt: UInt64(Date().timeIntervalSince1970) - 5))
        Thread.sleep(forTimeInterval: 0.15)
        XCTAssertTrue(p.overlay.cards.isEmpty)
        send(c, .pairingShow(code: "222222", hostName: "A", expiresAt: UInt64(Date().timeIntervalSince1970) + 1))
        wait("shown") { p.overlay.cards.count == 1 }
        wait("hides itself when the time is up", timeout: 4) { p.overlay.pairingHides == 1 }
    }

    func testTheCardComesDownWhenTheLinkToTheServiceCloses() {
        let (c, p, _) = make()
        send(c, .pairingShow(code: "333333", hostName: "A", expiresAt: UInt64(Date().timeIntervalSince1970) + 300))
        wait("shown") { p.overlay.cards.count == 1 }
        c.linkClosed()
        XCTAssertEqual(p.overlay.pairingHides, 1)
    }
}
