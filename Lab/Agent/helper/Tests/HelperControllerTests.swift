import XCTest
import CoreGraphics

/// The whole controller (the real one) over synthetic devices: protocol in, protocol and encoded media out.
final class HelperControllerTests: XCTestCase {
    /// SyntheticPlatform with recording overlay and injector, and settable permissions.
    final class TestPlatform: HelperPlatform {
        let inner = SyntheticPlatform()
        let overlay = RecordingOverlay()
        let injector = RecordingInjector()
        let logger = RecordingLogger()
        let fakeSetup = SyntheticSetup()
        var thisMac = false
        var leftOutPID: Int32?
        var setup: PermissionSetup { fakeSetup }
        var displayFrame: CGRect { inner.displayFrame }
        var selectedDisplayID: UInt32? { get { inner.selectedDisplayID } set { inner.selectedDisplayID = newValue } }
        var capturedDisplayID: UInt32 { inner.capturedDisplayID }
        var machine: MachineControls { inner.machine }
        var displayPixels: CGSize { inner.displayPixels }
        var web: WebBrowsing { inner.web }
        func makeActivityProbe() -> ActivityProbe { inner.makeActivityProbe() }
        var capabilities: HelperCapabilities { inner.capabilities }
        var helperVersion: String { "test" }
        func makeScreen(excludingWindow: @escaping () -> UInt32?) -> PictureSource { excluded = excludingWindow(); return inner.makeScreen(excludingWindow: excludingWindow) }
        func makeCamera() -> PictureSource { inner.makeCamera() }
        func makeMic() -> MicSource { inner.makeMic() }
        func makeSystemAudio() -> SystemAudioSource { inner.makeSystemAudio() }
        func makeOverlay() -> OverlayPresenting { overlay }
        func makeInputLogger() -> InputLogging { logger }
        func makeInjector() -> InputInjecting { injector }
        let speaker = RecordingSpeaker()
        func makeSpeaker() -> TalkPlaying { speaker }
        /// Every item shown, nil for taken away; and where the item stands.
        private(set) var indicators: [TesterIndicator?] = []
        var indicatorFrame: CGRect?
        func showIndicator(_ indicator: TesterIndicator?) { indicators.append(indicator) }
        func isOnIndicator(_ point: CGPoint) -> Bool { indicatorFrame?.contains(point) ?? false }
        var echoCancel = false
        var silent = false
        func needsEchoCancellation() -> Bool { echoCancel }
        func outputIsSilent() -> Bool { silent }
        func readLevels() -> DeviceLevels { inner.readLevels() }
        func setVolume(_ level: Double, muted: Bool) { inner.setVolume(level, muted: muted) }
        func setBrightness(_ level: Double) { inner.setBrightness(level) }
        func setBluetooth(_ on: Bool) { inner.setBluetooth(on) }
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
        private var _cards: [TesterCard?] = []
        private var _scenes: [CalibrationScene?] = []
        func presentCard(_ card: TesterCard?) { lock.lock(); _cards.append(card); lock.unlock() }
        func showCalibration(_ scene: CalibrationScene?) { lock.lock(); _scenes.append(scene); lock.unlock() }
        private var _trails: [PointerTrail] = []
        func showPointer(_ trail: PointerTrail) { lock.lock(); _trails.append(trail); lock.unlock() }
        var trails: [PointerTrail] { lock.lock(); defer { lock.unlock() }; return _trails }
        /// Every card the overlay was asked to show, in order (nil: none).
        var cards: [TesterCard?] { lock.lock(); defer { lock.unlock() }; return _cards }
        var scenes: [CalibrationScene?] { lock.lock(); defer { lock.unlock() }; return _scenes }
        var lastCard: TesterCard? { cards.last ?? nil }
        /// The last thing said about the dim was "lift it".
        var dimLifted: Bool { if let last = scenes.last { return last == nil } else { return false } }
        var pairingCards: [PairingCard] { cards.compactMap { if case .pairing(let p)? = $0 { return p } else { return nil } } }
        var lastBoard: MarkBoard? { lock.lock(); defer { lock.unlock() }; return boards.last }
    }
    /// An input tap that works, whose Esc the test can press.
    final class RecordingLogger: InputLogging {
        private let lock = NSLock()
        private var handler: (() -> Void)?
        var started = true
        private let inner = SyntheticPlatform().makeInputLogger()      // the scripted click and moves
        func start(display: CGRect, onEvent: @escaping (LoggedInput) -> Void) -> Bool { started ? inner.start(display: display, onEvent: onEvent) : false }
        func stop() { inner.stop() }
        func watchInput(_ h: ((Double) -> Void)?) {}
        func listenForEscape(_ h: (() -> Void)?) { lock.lock(); handler = h; lock.unlock() }
        var listening: Bool { lock.lock(); defer { lock.unlock() }; return handler != nil }
        func pressEscape() { lock.lock(); let h = handler; lock.unlock(); h?() }
    }
    final class RecordingInjector: InputInjecting {
        var isTrusted = true
        private let lock = NSLock()
        private var _posted: [[InjectAction]] = []
        func post(_ actions: [InjectAction]) { lock.lock(); _posted.append(actions); lock.unlock() }
        var posted: [[InjectAction]] { lock.lock(); defer { lock.unlock() }; return _posted }
    }

    final class RecordingSpeaker: TalkPlaying {
        private let lock = NSLock()
        private var _starts = 0, _stops = 0, _played = 0
        var outcome: TalkStart?
        func start(voiceProcessing: Bool, onMic: (([Float], Double) -> Void)?) -> TalkStart {
            lock.lock(); defer { lock.unlock() }; _starts += 1
            return outcome ?? (voiceProcessing ? .echoCancelled : .plain)
        }
        func play(opus packet: Data) { lock.lock(); _played += 1; lock.unlock() }
        func stop() { lock.lock(); _stops += 1; lock.unlock() }
        var counts: (starts: Int, stops: Int, played: Int) { lock.lock(); defer { lock.unlock() }; return (_starts, _stops, _played) }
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

    private func make(linger: Double = TalkRules.lingerSeconds) -> (HelperController, TestPlatform, Collector) {
        let p = TestPlatform(), c = Collector()
        let controller = HelperController(platform: p, send: { f, _ in c.add(f); return true }, talkLingerSeconds: linger)
        return (controller, p, c)
    }

    private func send(_ controller: HelperController, _ m: ToHelper) { controller.handle(.text(HelperJSON.encode(m))) }

    private func wait(_ what: String, timeout: TimeInterval = 8, _ cond: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !cond() && Date() < end { Thread.sleep(forTimeInterval: 0.02) }
        XCTAssertTrue(cond(), "timed out waiting for \(what)")
    }

    private func levels(_ out: Collector) -> [DeviceLevels] {
        out.texts().compactMap { if case .relay(.deviceLevels(let v, let m, let b, let t)) = $0 { return DeviceLevels(volume: v, muted: m, brightness: b, bluetooth: t) } else { return nil } }
    }

    // MARK: The menu bar item (CR35)

    func testTheItemFollowsTheAgentAndGoesWithIt() {
        let (c, p, _) = make()
        send(c, .indicator(state: .watched, streams: ["screen"], unrecorded: []))
        send(c, .indicator(state: .watched, streams: ["screen"], unrecorded: []))
        send(c, .indicator(state: .recording, streams: ["screen", "mic"], unrecorded: []))
        send(c, .indicator(state: .none, streams: [], unrecorded: []))
        send(c, .indicator(state: .recording, streams: [], unrecorded: []))
        c.linkClosed()
        XCTAssertEqual(p.indicators, [TesterIndicator(recording: false, streams: ["screen"]), TesterIndicator(recording: true, streams: ["screen", "mic"]), nil,
                                      TesterIndicator(recording: true), nil])
        XCTAssertNil(p.overlay.lastCard, "nothing over the screen")
    }

    func testAClickOnTheItemIsNotLogged() {
        let (c, p, out) = make()
        p.indicatorFrame = CGRect(x: 560, y: 530, width: 40, height: 20)     // where the scripted click lands
        send(c, .indicator(state: .watched, streams: [], unrecorded: []))
        start(c)
        func kinds() -> [HostInputKind] { out.texts().compactMap { if case .relay(.inputEvent(_, let k, _, _, _, _, _, _)) = $0 { return k } else { return nil } } }
        wait("the moves after the click") { kinds().filter { $0 == .move }.count == 2 }
        XCTAssertFalse(kinds().contains(.click))
        XCTAssertFalse(out.texts().contains { if case .relay(.activity(let a)) = $0 { return a.kind == "element" } else { return false } })
        c.linkClosed()
    }

    // MARK: Asking for permissions

    private func start(_ c: HelperController, camera: Bool = true, preview: Bool = false, sound: Bool = false, id: String = "s1") {
        send(c, .captureStart(sessionID: id, screen: true, camera: camera, mic: true, fps: nil, maxDimension: nil, agentClockUS: 0, preview: preview, sound: sound))
        c.q.sync {}
    }

    /// LA10: whatever is missing, a session says so to the crew and brings up nothing on the tester's screen.
    func testASessionNeverAsksForAnything() {
        for preview in [false, true] {
            let (c, p, out) = make()
            p.fakeSetup.permissions = HelperPermissions()
            p.injector.isTrusted = false
            start(c, preview: preview, sound: true)
            send(c, .forward(.talkOn))
            send(c, .forward(.controlStart(controlID: "c1")))
            c.q.sync {}
            XCTAssertTrue(p.fakeSetup.asks.isEmpty, "preview \(preview)")
            XCTAssertTrue(preview || out.texts().contains { if case .relay(.controlDenied) = $0 { return true } else { return false } }, "the crew hear why")
            c.linkClosed()
        }
    }

    func testTheHostsAskIsCarriedOutAndAnswered() {
        let (c, p, out) = make()
        p.fakeSetup.permissions.mic = false
        send(c, .forward(.command(CommandRequest(requestID: "r1", name: "permissions.ask", permission: "mic"))))
        send(c, .forward(.command(CommandRequest(requestID: "r2", name: "permissions.ask", permission: "nonsense"))))
        c.q.sync {}
        XCTAssertEqual(p.fakeSetup.asks, [[.microphone]])
        let results = out.texts().compactMap { if case .relay(.commandResult(let r)) = $0 { return r } else { return nil } }
        XCTAssertEqual(results.map(\.ok), [true, false])
        XCTAssertEqual(results.first?.text, "card")
    }

    func testTalkWithoutTheMicrophoneStillPlaysWithoutVoiceProcessing() {
        let (c, p, out) = make()
        p.echoCancel = true
        p.fakeSetup.permissions.mic = false
        start(c)
        send(c, .forward(.talkOn))
        c.q.sync {}
        XCTAssertTrue(out.texts().contains { if case .captureState("speaker", .running, "Headset") = $0 { return true } else { return false } })
        c.linkClosed()
    }

    func testLevelsAreSaidOnConnectAndOnlyOnChange() {
        let p = TestPlatform(), out = Collector()
        let c = HelperController(platform: p, send: { f, _ in out.add(f); return true }, levelPollSeconds: 0.05)
        send(c, .serviceHello(v: 1))
        wait("the first levels") { !self.levels(out).isEmpty }
        XCTAssertEqual(levels(out), [DeviceLevels(volume: 0.5, muted: false, brightness: 0.8, bluetooth: true)])
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(levels(out).count, 1, "nothing changed, nothing is said")
        p.inner.simulate(DeviceLevels(volume: 0.25, muted: true, brightness: nil))     // the tester's own keys; the lid closes
        wait("the change") { self.levels(out).count == 2 }
        XCTAssertEqual(levels(out).last, DeviceLevels(volume: 0.25, muted: true, brightness: nil))
        c.linkClosed()
        p.inner.simulate(DeviceLevels(volume: 1, muted: false, brightness: nil))
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(levels(out).count, 2, "polling stops with the link")
    }

    func testSettingVolumeAndBrightnessNeedsNoSessionAndReportsBack() {
        let (c, p, out) = make()
        send(c, .serviceHello(v: 1))
        send(c, .forward(.deviceSetVolume(level: 0.9, muted: true)))
        send(c, .forward(.deviceSetBrightness(level: 7)))     // clamped
        wait("the levels after both sets") { self.levels(out).last == DeviceLevels(volume: 0.9, muted: true, brightness: 1, bluetooth: true) }
        XCTAssertEqual(p.inner.readLevels(), DeviceLevels(volume: 0.9, muted: true, brightness: 1, bluetooth: true))
    }

    /// The grid only previews machines, and its selection bar sets volume and brightness: a preview must not stop them.
    func testVolumeAndBrightnessStillWorkDuringAPreview() {
        let (c, p, out) = make()
        send(c, .serviceHello(v: 1))
        start(c, preview: true)
        send(c, .forward(.deviceSetVolume(level: 0.3, muted: false)))
        send(c, .forward(.deviceSetBrightness(level: 0.4)))
        wait("the levels after both sets") { self.levels(out).last == DeviceLevels(volume: 0.3, muted: false, brightness: 0.4, bluetooth: true) }
        XCTAssertEqual(p.inner.readLevels(), DeviceLevels(volume: 0.3, muted: false, brightness: 0.4, bluetooth: true))
    }

    func testBluetoothSwitchesWithNoSessionAndDuringAPreview() {
        let (c, p, out) = make()
        send(c, .serviceHello(v: 1))
        send(c, .forward(.deviceSetBluetooth(on: false)))
        wait("Bluetooth off") { self.levels(out).last?.bluetooth == false }
        start(c, preview: true)
        send(c, .forward(.deviceSetBluetooth(on: true)))
        wait("Bluetooth on again") { self.levels(out).last?.bluetooth == true }
        XCTAssertEqual(p.inner.readLevels().bluetooth, true)
    }

    // MARK: The Mac's own sound

    private func soundTexts(_ out: Collector) -> [HelperMediaText] {
        out.texts().compactMap { if case .streamText("sound", let m) = $0 { return m } else { return nil } }
    }

    /// The observer's voice is played by this process, so this setting is what keeps it off the tester's sound track.
    func testSystemAudioNeverIncludesTheHelpersOwnSound() {
        let c = HelperSoundRules.configuration()
        XCTAssertTrue(c.capturesAudio)
        XCTAssertTrue(c.excludesCurrentProcessAudio)
        XCTAssertEqual([c.sampleRate, c.channelCount], [48_000, 2])
    }

    func testPlanarBuffersBecomeInterleavedStereo() {
        XCTAssertEqual(HelperSoundRules.interleaved([[1, 2], [3, 4]]), [1, 3, 2, 4])
        XCTAssertEqual(HelperSoundRules.interleaved([[1, 2]]), [1, 1, 2, 2])
        XCTAssertEqual(HelperSoundRules.interleaved([]), [])
    }

    func testStereoBlocksAreTwentyMillisecondsOfEachSide() {
        var blocker = OpusBlocker(); blocker.channels = 2
        let blocks = blocker.push([Float](repeating: 0, count: 960 * 3), hostSeconds: 10)      // 30 ms of stereo
        XCTAssertEqual(blocks.map(\.block.count), [1920])
        XCTAssertEqual(blocker.push([Float](repeating: 0, count: 960), hostSeconds: 10.03).map(\.hostSeconds), [10.02])
    }

    func testSoundIsStreamedOnlyWhenAskedAndNeverInAPreview() {
        let (c, _, out) = make()
        send(c, .captureStart(sessionID: "s1", screen: false, camera: false, mic: false, fps: nil, maxDimension: nil, agentClockUS: 1_000_000, sound: true))
        wait("sound blocks") { out.media(.sound).count >= 6 }
        XCTAssertEqual(soundTexts(out).first, .audio(codec: "opus", rate: 48_000, channels: 2))
        XCTAssertTrue(out.media(.sound).allSatisfy { $0.header.kind == .opus && $0.header.timestampMicros > 500_000 })
        send(c, .captureStop)
        wait("the source to stop") { out.texts().contains { if case .captureState("sound", .stopped, _) = $0 { return true } else { return false } } }

        for start: ToHelper in [.captureStart(sessionID: "s2", screen: false, camera: false, mic: false, fps: nil, maxDimension: nil, agentClockUS: 0),
                                .captureStart(sessionID: "p1", screen: false, camera: false, mic: false, fps: 3, maxDimension: 640, agentClockUS: 0, preview: true, sound: true)] {
            let (c2, _, out2) = make()
            send(c2, start)
            Thread.sleep(forTimeInterval: 0.2)
            XCTAssertTrue(out2.media(.sound).isEmpty)
            XCTAssertTrue(soundTexts(out2).isEmpty)
            c2.linkClosed()
        }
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

    func testThePointerIsDrawnOnTheOverlayAndNeverTouchesTheMouse() {
        let (c, p, _) = make()
        send(c, .captureStart(sessionID: "s", screen: false, camera: false, mic: false, fps: nil, maxDimension: nil, agentClockUS: 0))
        send(c, .forward(.pointerMove(x: 0.2, y: 0.4)))
        send(c, .forward(.pointerClick(x: 0.6, y: 0.4)))
        send(c, .forward(.pointerHide))
        wait("three pointer updates") { p.overlay.trails.count >= 3 }
        XCTAssertEqual(p.overlay.trails[1].ripples.count, 1)
        XCTAssertEqual(p.overlay.trails[1].samples.last?.x, 0.6)
        XCTAssertTrue(p.overlay.trails[2].samples.isEmpty)
        XCTAssertTrue(p.overlay.boards.isEmpty)
        send(c, .captureStop)
    }

    func testGazeCalibrationShowsEachDotAndReportsWhenOnTheAgentClock() throws {
        let (c, p, out) = make()
        send(c, .captureStart(sessionID: "s", screen: false, camera: false, mic: false, fps: nil, maxDimension: nil, agentClockUS: 5_000_000))
        send(c, .forward(.gazeCalibrate(calibrationID: "g1", points: [UnitPoint(x: 0.1, y: 0.1), UnitPoint(x: 0.9, y: 0.9)], dwellMs: 500)))
        wait("the answer", timeout: 12) { out.texts().contains { if case .relay(.gazeCalibrated) = $0 { return true } else { return false } } }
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
        XCTAssertTrue(p.overlay.scenes.contains { $0?.dot?.leadIn == true })
        XCTAssertEqual(p.overlay.scenes.compactMap { $0?.dot?.index }.max(), 1)
        // The intro card counted 3, 2, 1 first, then gave way; the done card holds the dim for 1.2 s and then everything lifts.
        let intros = p.overlay.cards.compactMap { c -> Int? in if case .calibrationIntro(let i)? = c { return i.secondsLeft } else { return nil } }
        XCTAssertEqual(intros, [3, 2, 1])
        wait("the done card", timeout: 3) { p.overlay.cards.contains { $0 == .calibrationDone } }
        wait("the dim lifts", timeout: 3) { p.overlay.dimLifted }
        XCTAssertNil(p.overlay.lastCard, "no card is left")
        XCTAssertNil(p.overlay.scenes.last ?? nil, "the dim is lifted at the end")
        send(c, .captureStop)
    }

    func testEscSkipsTheCalibrationTellsTheHostAndLiftsTheDim() {
        let (c, p, out) = make()
        send(c, .captureStart(sessionID: "s", screen: false, camera: false, mic: false, fps: nil, maxDimension: nil, agentClockUS: 0))
        send(c, .forward(.gazeCalibrate(calibrationID: "g5", points: GazeRules.standardPoints, dwellMs: 1500)))
        wait("the intro card") { p.overlay.cards.contains { if case .calibrationIntro(let i)? = $0 { return i.canSkip } else { return false } } }
        XCTAssertTrue(p.logger.listening, "Esc is heard while the calibration runs")
        p.logger.pressEscape()
        wait("the host is told", timeout: 2) { out.texts().contains { if case .relay(.gazeSkipped("g5")) = $0 { return true } else { return false } } }
        wait("the cut answer") { out.texts().contains { if case .relay(.gazeCalibrated("g5", let d, false)) = $0 { return d.isEmpty } else { return false } } }
        XCTAssertFalse(p.logger.listening, "Esc is not listened for outside a calibration")
        wait("everything lifts") { p.overlay.lastCard == nil && p.overlay.cards.count >= 2 }
        let n = p.overlay.cards.count
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(p.overlay.cards.count, n, "the run is over: no more cards")
        send(c, .captureStop)
    }

    func testEscMidRunReportsTheDotsShownAndNoDoneCard() throws {
        let (c, p, out) = make()
        send(c, .captureStart(sessionID: "s", screen: false, camera: false, mic: false, fps: nil, maxDimension: nil, agentClockUS: 0))
        send(c, .forward(.gazeCalibrate(calibrationID: "g6", points: GazeRules.standardPoints, dwellMs: 1500)))
        wait("the first dot", timeout: 6) { p.overlay.scenes.contains { $0?.dot?.leadIn == false } }
        p.logger.pressEscape()
        wait("skipped, then the answer") { out.texts().contains { if case .relay(.gazeCalibrated("g6", let d, false)) = $0 { return d.count == 1 } else { return false } } }
        let order = out.texts().compactMap { t -> String? in
            if case .relay(.gazeSkipped) = t { return "skipped" }
            if case .relay(.gazeCalibrated) = t { return "calibrated" }
            return nil
        }
        XCTAssertEqual(order, ["skipped", "calibrated"], "gaze.skipped comes first, then the cut answer")
        XCTAssertFalse(p.overlay.cards.contains { $0 == .calibrationDone })
        wait("the dim lifts") { p.overlay.dimLifted }
        send(c, .captureStop)
    }

    func testWithoutInputMonitoringTheCalibrationHasNoSkipAndSaysNothingAboutEsc() {
        let (c, p, _) = make()
        p.logger.started = false
        send(c, .captureStart(sessionID: "s", screen: false, camera: false, mic: false, fps: nil, maxDimension: nil, agentClockUS: 0))
        send(c, .forward(.gazeCalibrate(calibrationID: "g7", points: GazeRules.standardPoints, dwellMs: 1500)))
        wait("the intro card") { p.overlay.cards.contains { if case .calibrationIntro(let i)? = $0 { return !i.canSkip } else { return false } } }
        XCTAssertFalse(p.logger.listening)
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
        Thread.sleep(forTimeInterval: 3.9)     // past the intro and the lead-in, inside the first dot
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

    func testAButtonStillDownIsLetGoWhenControlEnds() {
        let (c, p, out) = make()
        send(c, .captureStart(sessionID: "s", screen: false, camera: false, mic: false, fps: nil, maxDimension: nil, agentClockUS: 0))
        send(c, .forward(.controlStart(controlID: "c1")))
        wait("control.started") { out.texts().contains { if case .relay(.controlStarted("c1")) = $0 { return true } else { return false } } }
        send(c, .forward(.controlClick(x: 0.5, y: 0.5, button: .left, action: .down)))
        send(c, .forward(.controlEnd(controlID: "c1")))
        wait("the release") { p.injector.posted.count >= 2 }
        XCTAssertEqual(p.injector.posted.last, [.button(.left, down: false, at: CGPoint(x: 720, y: 450), clickCount: 1)])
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

    private var opusPacket: Data { WifiCamWire.frameHeaderBytes(kind: .opus, timestampMicros: 77) + Data([0xF8, 0xFF, 0xFE]) }

    private func speakerStates(_ out: Collector) -> [(HelperCaptureStatus, String?)] {
        out.texts().compactMap { if case .captureState("speaker", let status, let detail) = $0 { return (status, detail) } else { return nil } }
    }

    func testAudioQueuedAtReleaseIsNotCutOffAndTheNextPressDoesNotReopen() {
        let (c, p, out) = make(linger: 0.6)
        send(c, .forward(.talkOn))
        c.handle(HelperFraming.media(.talk, frame: opusPacket))
        send(c, .forward(.talkOff))
        c.handle(HelperFraming.media(.talk, frame: opusPacket))      // sent before the release, arriving after it
        wait("both played") { p.speaker.counts.played == 2 }
        XCTAssertEqual(p.speaker.counts.stops, 0, "the speaker stays open so what is queued plays out")
        send(c, .forward(.talkOn))
        wait("running twice") { self.speakerStates(out).filter { $0.0 == .running }.count == 2 }
        XCTAssertEqual(p.speaker.counts.starts, 1, "a press inside the linger reuses the open path")
        send(c, .forward(.talkOff))
        wait("closed after the linger") { p.speaker.counts.stops == 1 }
        c.handle(HelperFraming.media(.talk, frame: opusPacket))
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(p.speaker.counts.played, 2, "long after the release nothing is played")
    }

    func testAMutedMacIsReportedToTheControlRoom() {
        let (c, p, out) = make()
        p.silent = true
        send(c, .forward(.talkOn))
        wait("reported") { !self.speakerStates(out).isEmpty }
        XCTAssertEqual(speakerStates(out).first?.0, .unavailable)
        XCTAssertEqual(speakerStates(out).first?.1, TalkRules.silentWords)
        c.handle(HelperFraming.media(.talk, frame: opusPacket))
        wait("still played, in case the volume comes up") { p.speaker.counts.played == 1 }
    }

    func testASpeakerThatWillNotOpenIsReported() {
        let (c, p, out) = make()
        p.speaker.outcome = .failed
        send(c, .forward(.talkOn))
        wait("reported") { self.speakerStates(out).first?.0 == .unavailable }
    }

    // MARK: The card

    private func inFiveMinutes() -> UInt64 { UInt64(Date().timeIntervalSince1970) + 300 }

    func testThePairingCodeIsDrawnOnTheOverlayWithoutASessionAndComesDownOnHide() {
        let (c, p, _) = make()
        send(c, .pairingShow(code: "123456", hostName: "Control room A", expiresAt: inFiveMinutes()))
        wait("the card") { p.overlay.pairingCards.count == 1 }
        XCTAssertEqual(p.overlay.pairingCards.first?.code, "123456")
        XCTAssertEqual(p.overlay.pairingCards.first?.hostName, "Control room A")
        XCTAssertEqual(p.overlay.shown, 0, "the card needs no capture session")
        send(c, .pairingHide)
        wait("the card comes down") { p.overlay.cards.count == 2 && p.overlay.lastCard == nil }
        send(c, .pairingHide)       // a second hide is not a second window operation
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(p.overlay.cards.count, 2)
    }

    func testAWrongCodeUpdatesTheCardInPlaceAndShakesOnceEach() {
        let (c, p, _) = make()
        send(c, .pairingShow(code: "123456", hostName: "A", expiresAt: inFiveMinutes()))
        send(c, .pairingUpdate(state: .wrongCode, triesLeft: 2))
        send(c, .pairingUpdate(state: .wrongCode, triesLeft: 1))
        wait("two updates") { p.overlay.pairingCards.count == 3 }
        XCTAssertEqual(p.overlay.pairingCards.map(\.shakes), [0, 1, 2])
        XCTAssertEqual(p.overlay.pairingCards.map(\.triesLeft), [nil, 2, 1])
        XCTAssertTrue(p.overlay.pairingCards.allSatisfy { $0.phase == .waiting })
    }

    func testPairedShowsTheCheckForOneAndAHalfSecondsThenLeaves() {
        let (c, p, _) = make()
        send(c, .pairingShow(code: "123456", hostName: "Ada's Mac", expiresAt: inFiveMinutes()))
        send(c, .pairingUpdate(state: .paired, triesLeft: nil))
        wait("paired card") { p.overlay.pairingCards.last?.phase == .paired }
        let at = Date()
        wait("it leaves", timeout: 4) { p.overlay.lastCard == nil && p.overlay.cards.count == 3 }
        XCTAssertGreaterThan(Date().timeIntervalSince(at), 1.2)
        XCTAssertLessThan(Date().timeIntervalSince(at), 2.2)
    }

    func testClosedShowsPairingClosedForTwoSecondsThenLeaves() {
        let (c, p, _) = make()
        send(c, .pairingShow(code: "123456", hostName: "A", expiresAt: inFiveMinutes()))
        send(c, .pairingUpdate(state: .closed, triesLeft: nil))
        wait("closed card") { p.overlay.pairingCards.last?.phase == .closed }
        let at = Date()
        wait("it leaves", timeout: 4) { p.overlay.lastCard == nil && p.overlay.cards.count == 3 }
        XCTAssertGreaterThan(Date().timeIntervalSince(at), 1.7)
        send(c, .pairingUpdate(state: .paired, triesLeft: nil))      // after it ended: nothing
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(p.overlay.cards.count, 3)
    }

    func testAnExpiredCardIsNeverShownAndALiveOneClosesItselfAtExpiry() {
        let (c, p, _) = make()
        send(c, .pairingShow(code: "111111", hostName: "A", expiresAt: UInt64(Date().timeIntervalSince1970) - 5))
        Thread.sleep(forTimeInterval: 0.15)
        XCTAssertTrue(p.overlay.cards.isEmpty)
        send(c, .pairingShow(code: "222222", hostName: "A", expiresAt: UInt64(Date().timeIntervalSince1970) + 3))     // whole seconds: at least 2 are left
        wait("shown") { p.overlay.pairingCards.count == 1 }
        wait("closed when the time is up", timeout: 8) { p.overlay.pairingCards.last?.phase == .closed }
        wait("and then gone", timeout: 4) { p.overlay.lastCard == nil }
    }

    func testTheCardComesDownWhenTheLinkToTheServiceCloses() {
        let (c, p, _) = make()
        send(c, .pairingShow(code: "333333", hostName: "A", expiresAt: inFiveMinutes()))
        wait("shown") { p.overlay.pairingCards.count == 1 }
        c.linkClosed()
        XCTAssertNil(p.overlay.lastCard)
    }

    func testIdentifyShowsTheNameAndLabelForThreeSecondsThenLeaves() {
        let (c, p, _) = make()
        send(c, .identify(deviceName: "Lab-04", testerLabel: "Tester 2"))
        wait("the card") { if case .identify(let i)? = p.overlay.lastCard { return i == IdentifyCard(deviceName: "Lab-04", testerLabel: "Tester 2") } else { return false } }
        XCTAssertEqual(p.overlay.shown, 0, "Identify needs no session")
        let at = Date()
        wait("it leaves", timeout: 5) { p.overlay.lastCard == nil }
        XCTAssertGreaterThan(Date().timeIntervalSince(at), 2.5)
    }

    func testIdentifyOverThePairingCardCrossfadesAndThePairingCardComesBack() {
        let (c, p, _) = make()
        send(c, .pairingShow(code: "123456", hostName: "A", expiresAt: inFiveMinutes()))
        send(c, .identify(deviceName: "Lab-04", testerLabel: ""))
        wait("back to pairing", timeout: 6) { p.overlay.cards.count == 3 }
        let kinds = p.overlay.cards.map { $0?.kind }
        XCTAssertEqual(kinds, [.pairing, .identify, .pairing], "one card at a time: the newer over the older, then the older again")
    }
}

/// The set-up window as the controller sees it (PROTOCOL.md section 9: permissions, device state, rename).
final class HelperControllerSetupTests: XCTestCase {
    private final class Sent {
        private let lock = NSLock()
        private var messages: [FromHelper] = []
        func add(_ f: HelperFrame) {
            if case .text(let t) = f, let m = try? HelperJSON.decode(FromHelper.self, from: t) { lock.lock(); messages.append(m); lock.unlock() }
        }
        var all: [FromHelper] { lock.lock(); defer { lock.unlock() }; return messages }
    }

    private func wait(_ condition: @escaping () -> Bool) {
        let done = expectation(for: NSPredicate { _, _ in condition() }, evaluatedWith: nil)
        wait(for: [done], timeout: 5)
    }

    private func send(_ controller: HelperController, _ m: ToHelper) { controller.handle(.text(HelperJSON.encode(m))) }

    func testPermissionsFollowHelloAndChangesAndTheNameGoesBack() {
        let platform = HelperControllerTests.TestPlatform()
        let sent = Sent()
        let controller = HelperController(platform: platform, send: { f, _ in sent.add(f); return true })
        send(controller, .serviceHello(v: 1))
        wait { sent.all.contains(.permissions(platform.fakeSetup.permissions)) }
        send(controller, .deviceState(name: "Lab-04", paired: false))
        wait { platform.fakeSetup.device?.name == "Lab-04" }
        platform.fakeSetup.onPermissionsChange?(HelperPermissions(camera: true))
        platform.fakeSetup.onRename?("Grace's Mac")
        wait { sent.all.contains(.permissions(HelperPermissions(camera: true))) && sent.all.contains(.rename(name: "Grace's Mac")) }
    }

    func testSetupNeverShowsDuringASession() {
        let platform = HelperControllerTests.TestPlatform()
        let controller = HelperController(platform: platform, send: { _, _ in true })
        send(controller, .setupShow)
        wait { platform.fakeSetup.shown == 1 }
        send(controller, .captureStart(sessionID: "s1", screen: false, camera: false, mic: false, fps: nil, maxDimension: nil, agentClockUS: 0))
        send(controller, .setupShow)
        wait { platform.fakeSetup.sessionActive }
        send(controller, .captureStop)
        wait { !platform.fakeSetup.sessionActive }
        XCTAssertEqual(platform.fakeSetup.shown, 1)
    }

    func testTheWindowTakesTheCodeInPlaceOfTheCard() {
        let platform = HelperControllerTests.TestPlatform()
        platform.fakeSetup.showsPairing = true
        let controller = HelperController(platform: platform, send: { _, _ in true })
        let expires = UInt64(Date().timeIntervalSince1970) + 300
        send(controller, .pairingShow(code: "123456", hostName: "Control room", expiresAt: expires))
        wait { platform.fakeSetup.pairing?.code == "123456" }
        XCTAssertTrue(platform.overlay.pairingCards.isEmpty, "one place at a time")
        // The window closes: the card takes over.
        platform.fakeSetup.showsPairing = false
        platform.fakeSetup.onPairingPlaceChange?()
        wait { !platform.overlay.pairingCards.isEmpty }
    }
}
