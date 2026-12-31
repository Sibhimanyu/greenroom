import CoreGraphics
import CoreMedia
import XCTest

/// Starting a capture again after it stopped by itself (PROTOCOL.md 6.20): the rules, and the controller over fakes.
final class HelperResumeRulesTests: XCTestCase {
    func testWaitsBackOffAndTheLastRepeats() {
        var rules = ResumeRules(); rules.maxPerWindow = 100
        var state = ResumeState()
        var now = 0.0
        var waits: [Double] = []
        for _ in 0..<6 { let d = state.nextDelay(now: now, rules: rules); waits.append(d); now += d }
        XCTAssertEqual(waits, [1, 2, 5, 10, 10, 10])
    }

    func testNoMoreThanTheCapInAMinute() {
        var state = ResumeState()
        var now = 0.0
        var fired: [Double] = []
        for _ in 0..<20 { now += state.nextDelay(now: now, rules: ResumeRules()); fired.append(now) }
        for t in fired { XCTAssertLessThanOrEqual(fired.filter { $0 > t - 60 && $0 <= t }.count, 6, "\(fired)") }
        XCTAssertEqual(fired[6], 61, accuracy: 0.001, "the seventh waits for the first to leave the minute")
    }

    func testAStableStreamStartsOverButTheCapStillCounts() {
        var state = ResumeState()
        XCTAssertEqual(state.nextDelay(now: 0, rules: ResumeRules()), 1)
        state.running(now: 1)
        XCTAssertEqual(state.nextDelay(now: 3, rules: ResumeRules()), 2, "stopped again at once: still backing off")
        state.running(now: 5)
        XCTAssertEqual(state.nextDelay(now: 100, rules: ResumeRules()), 1, "it ran for a while")
        var clicked = ResumeState()
        var rules = ResumeRules(); rules.stableSeconds = 0
        var now = 0.0
        for _ in 0..<6 { now += clicked.nextDelay(now: now, rules: rules); clicked.running(now: now) }
        XCTAssertGreaterThan(clicked.nextDelay(now: now, rules: rules), 40, "pressing Stop over and over meets the cap")
    }
}

final class HelperResumeControllerTests: XCTestCase {
    /// A screen, camera, microphone or sound source the test starts, stops and interrupts by hand.
    final class FakeSource: PictureSource, MicSource, SystemAudioSource, InterruptibleSource {
        var onInterrupt: ((CaptureInterruption, String) -> Void)?
        let answer: HelperCaptureStatus
        private(set) var stopped = false
        init(answer: HelperCaptureStatus) { self.answer = answer }
        func start(maxDimension: Int?, fps: Int, onFrame: @escaping (CVPixelBuffer, Double) -> Void, onState: @escaping (HelperCaptureStatus, String?) -> Void) { onState(answer, "fake \(answer.rawValue)") }
        func start(onSamples: @escaping ([Float], Double) -> Void, onState: @escaping (HelperCaptureStatus, String?) -> Void) { onState(answer, "fake \(answer.rawValue)") }
        func stop() { stopped = true }
    }

    final class Platform: HelperPlatform {
        let inner = SyntheticPlatform()
        var thisMac = false
        var leftOutPID: Int32?
        let fakeSetup = SyntheticSetup()
        private let lock = NSLock()
        private var made: [String: [FakeSource]] = [:]
        /// What the next sources of a device answer; `.running` once these run out.
        var answers: [String: [HelperCaptureStatus]] = [:]
        private func make(_ device: String) -> FakeSource {
            lock.lock(); defer { lock.unlock() }
            let answer = answers[device]?.isEmpty == false ? answers[device]!.removeFirst() : .running
            let source = FakeSource(answer: answer)
            made[device, default: []].append(source)
            return source
        }
        func sources(_ device: String) -> [FakeSource] { lock.lock(); defer { lock.unlock() }; return made[device] ?? [] }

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
        func makeScreen(excludingWindow: @escaping () -> UInt32?) -> PictureSource { make("screen") }
        func makeCamera() -> PictureSource { make("camera") }
        func makeMic() -> MicSource { make("mic") }
        func makeSystemAudio() -> SystemAudioSource { make("sound") }
        func makeOverlay() -> OverlayPresenting { inner.makeOverlay() }
        func makeInputLogger() -> InputLogging { inner.makeInputLogger() }
        func makeInjector() -> InputInjecting { inner.makeInjector() }
        func makeSpeaker() -> TalkPlaying { inner.makeSpeaker() }
        func showIndicator(_ indicator: TesterIndicator?) {}
        func isOnIndicator(_ point: CGPoint) -> Bool { false }
        func needsEchoCancellation() -> Bool { false }
        func outputIsSilent() -> Bool { false }
        func readLevels() -> DeviceLevels { inner.readLevels() }
        func setVolume(_ level: Double, muted: Bool) {}
        func setBrightness(_ level: Double) {}
        func setBluetooth(_ on: Bool) {}
    }

    private let platform = Platform()
    private var frames: [HelperFrame] = []
    private let lock = NSLock()
    private lazy var controller: HelperController = {
        var rules = ResumeRules(); rules.delays = [0.02]
        return HelperController(platform: platform, send: { [unowned self] f, _ in lock.lock(); frames.append(f); lock.unlock(); return true }, resumeRules: rules)
    }()

    override func tearDown() { controller.linkClosed() }

    private var texts: [FromHelper] {
        lock.lock(); defer { lock.unlock() }
        return frames.compactMap { if case .text(let t) = $0 { return try? HelperJSON.decode(FromHelper.self, from: t) } else { return nil } }
    }
    /// The `capture.state`s with a code, as "device status code resuming".
    private var changes: [String] {
        texts.compactMap { if case let .captureChange(d, s, _, code, resuming) = $0 { return "\(d) \(s.rawValue) \(code) \(resuming)" } else { return nil } }
    }

    private func start(camera: Bool = false, mic: Bool = false, sound: Bool = false, preview: Bool = false, resume: Bool = true) {
        controller.handle(.text(HelperJSON.encode(ToHelper.captureStart(sessionID: "s", screen: true, camera: camera, mic: mic, fps: 15, maxDimension: 320,
                                                                        agentClockUS: 0, preview: preview, sound: sound, resumeAfterUserStop: resume))))
        controller.q.sync {}
    }
    private func interrupt(_ device: String, _ kind: CaptureInterruption, _ why: String = "The user stopped the stream") {
        platform.sources(device).last?.onInterrupt?(kind, why)
        controller.q.sync {}
    }
    private func wait(_ what: String, _ cond: () -> Bool) {
        let end = Date().addingTimeInterval(5)
        while !cond() && Date() < end { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertTrue(cond(), "timed out waiting for \(what): \(changes)")
    }
    private func settle() { Thread.sleep(forTimeInterval: 0.15); controller.q.sync {} }

    func testAStoppedShareIsStartedAgainForScreenAndSound() {
        for preview in [false, true] {
            start(sound: true, preview: preview)
            let before = platform.sources("screen").count
            interrupt("screen", .userStopped)
            wait("the screen again") { platform.sources("screen").count == before + 1 && changes.last == "screen running resumed false" }
            XCTAssertTrue(platform.sources("screen")[before - 1].stopped)
        }
        start(sound: true)
        interrupt("sound", .userStopped)
        wait("the sound again") { changes.last == "sound running resumed false" }
        XCTAssertTrue(changes.contains("sound unavailable user_stopped true"))
    }

    /// The display was off when the session began: there is no screen to capture until it wakes.
    func testAScreenThatWasOffAtTheStartIsTriedAgain() {
        platform.answers = ["screen": [.unavailable, .unavailable], "sound": [.unavailable]]
        start(sound: true)
        wait("both back") { changes.contains("screen running resumed false") && changes.contains("sound running resumed false") }
        XCTAssertTrue(changes.contains("screen unavailable failed true"))
        XCTAssertEqual(platform.sources("screen").count, 3)
        XCTAssertEqual(platform.sources("sound").count, 2)
    }

    /// A Mac without a camera has none to wait for.
    func testACameraThatIsNotThereIsNotTriedAgain() {
        platform.answers = ["camera": [.unavailable]]
        start(camera: true)
        settle()
        XCTAssertEqual(platform.sources("camera").count, 1)
    }

    func testTheSentenceIsKeptForPeople() {
        start()
        interrupt("screen", .userStopped, "The screen capture stopped: The user stopped the stream")
        XCTAssertTrue(texts.contains(.captureChange(device: "screen", status: .unavailable, detail: "The screen capture stopped: The user stopped the stream", code: "user_stopped", resuming: true)))
    }

    func testThePolicyLeavesAStoppedShareStoppedButNotAnError() {
        start(sound: true, resume: false)
        interrupt("screen", .userStopped)
        interrupt("sound", .userStopped)
        settle()
        XCTAssertEqual(platform.sources("screen").count, 1)
        XCTAssertEqual(platform.sources("sound").count, 1)
        XCTAssertEqual(changes, ["screen unavailable user_stopped false", "sound unavailable user_stopped false"])
        XCTAssertTrue(texts.contains(.streamText(stream: "sound", text: .audioOff(reason: "none"))))
        start(resume: false)
        interrupt("screen", .failed, "boom")
        wait("an error is still retried") { changes.last == "screen running resumed false" }
    }

    func testFailedAttemptsRepeatQuietly() {
        start()
        platform.answers["screen"] = [.unavailable, .unavailable]
        interrupt("screen", .userStopped)
        wait("the third attempt") { platform.sources("screen").count == 4 && changes.last == "screen running resumed false" }
        XCTAssertEqual(changes.count, 2, "one lost, one back: \(changes)")
        XCTAssertFalse(texts.contains { if case .captureState("screen", .unavailable, _) = $0 { return true } else { return false } })
    }

    func testARevokedPermissionGoesToTheCard() {
        start()
        platform.answers["screen"] = [.denied]
        interrupt("screen", .userStopped)
        wait("denied") { texts.contains { if case .captureState("screen", .denied, _) = $0 { return true } else { return false } } }
        settle()
        XCTAssertEqual(platform.sources("screen").count, 2, "no more attempts")
        XCTAssertEqual(platform.fakeSetup.asks.last?.permissions, [.screen])
        XCTAssertEqual(platform.fakeSetup.asks.last?.explicit, false)
        platform.fakeSetup.onPermissionsChange?(HelperPermissions(screen: true, camera: true, mic: true, accessibility: true, input: true))
        wait("back once allowed") { changes.last == "screen running resumed false" }
    }

    func testCameraAndMicrophoneErrorsAreRestarted() {
        start(camera: true, mic: true)
        interrupt("camera", .failed, "The camera stopped")
        interrupt("mic", .failed, "gone")
        wait("both back") { changes.contains("camera running resumed false") && changes.contains("mic running resumed false") }
        XCTAssertEqual(platform.sources("camera").count, 2)
        XCTAssertEqual(platform.sources("mic").count, 2)
    }

    func testAnInterruptedCameraWaitsUntilItIsFree() {
        start(camera: true)
        interrupt("camera", .interrupted, "The camera was interrupted.")
        settle()
        XCTAssertEqual(platform.sources("camera").count, 1)
        interrupt("camera", .interruptionEnded)
        wait("back") { changes.last == "camera running resumed false" }
        XCTAssertEqual(changes.first, "camera unavailable interrupted true")
    }

    func testTheEndOfTheSessionCancelsAWaitingAttemptAndLateWordsAreIgnored() {
        start()
        let first = platform.sources("screen")[0]
        interrupt("screen", .userStopped)
        controller.handle(.text(HelperJSON.encode(ToHelper.captureStop)))
        controller.q.sync {}
        settle()
        XCTAssertEqual(platform.sources("screen").count, 1)
        start()
        first.onInterrupt?(.userStopped, "late")
        settle()
        XCTAssertEqual(platform.sources("screen").count, 2)
        XCTAssertEqual(changes.count, 1)
    }

    func testTheNewMessagesSurviveTheTrip() throws {
        for m in [FromHelper.captureChange(device: "screen", status: .unavailable, detail: "x", code: "user_stopped", resuming: true),
                  .captureChange(device: "screen", status: .running, detail: nil, code: "resumed", resuming: false)] {
            XCTAssertEqual(try HelperJSON.decode(FromHelper.self, from: HelperJSON.encode(m)), m)
        }
        let off = ToHelper.captureStart(sessionID: "s", screen: true, camera: false, mic: false, fps: nil, maxDimension: nil, agentClockUS: 1, resumeAfterUserStop: false)
        XCTAssertTrue(HelperJSON.encode(off).contains("\"resume_after_user_stop\":false"))
        XCTAssertEqual(try HelperJSON.decode(ToHelper.self, from: HelperJSON.encode(off)), off)
    }
}
