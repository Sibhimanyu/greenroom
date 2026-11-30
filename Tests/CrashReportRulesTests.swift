import XCTest

/// Spec: docs/specs/crash-reports.md R2, R4, R5.
final class CrashReportRulesTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_795_000_000)
    private func marker(pid: Int32 = 100, at: Date? = nil, alive: TimeInterval = 600) -> RunMarker {
        let start = at ?? t0
        return RunMarker(launchedAt: start, lastAlive: start.addingTimeInterval(alive), version: "1.8.4", build: "52", pid: pid, os: "macOS 27.2.1")
    }
    private func stamp(_ s: TimeInterval) -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: t0.addingTimeInterval(s))
    }

    // MARK: R2 marker

    // Spec: crash-reports R2
    func testAMarkerFromAnotherDeadProcessIsAnUnfinishedRun() {
        XCTAssertEqual(RunMarkerRules.unfinishedRun(previous: marker(), thisPid: 200, isAlive: { _ in false }), marker())
    }
    // Spec: crash-reports R2
    func testNoMarkerThisProcessOrALiveProcessIsNotACrash() {
        XCTAssertNil(RunMarkerRules.unfinishedRun(previous: nil, thisPid: 200, isAlive: { _ in false }))
        XCTAssertNil(RunMarkerRules.unfinishedRun(previous: marker(pid: 200), thisPid: 200, isAlive: { _ in false }))
        XCTAssertNil(RunMarkerRules.unfinishedRun(previous: marker(), thisPid: 200, isAlive: { _ in true }))
    }
    // Spec: crash-reports R2
    func testPendingKeepsTheNewestUnansweredAndForgetsOldOnes() {
        let now = t0.addingTimeInterval(1000)
        let older = marker(at: t0.addingTimeInterval(-5000))
        let newer = marker(at: t0)
        XCTAssertEqual(RunMarkerRules.pending(existing: older, found: newer, answeredID: nil, now: now), newer)
        XCTAssertEqual(RunMarkerRules.pending(existing: older, found: nil, answeredID: nil, now: now), older)
        XCTAssertNil(RunMarkerRules.pending(existing: older, found: nil, answeredID: older.id, now: now))
        XCTAssertEqual(RunMarkerRules.pending(existing: older, found: newer, answeredID: newer.id, now: now), older)
        XCTAssertNil(RunMarkerRules.pending(existing: older, found: nil, answeredID: nil,
                                            now: t0.addingTimeInterval(RunMarkerRules.expiry + 100_000)))
    }

    // MARK: R5 when to ask

    private func ctx(_ edit: (inout CrashPromptContext) -> Void = { _ in }) -> CrashPromptContext {
        var c = CrashPromptContext(hasPending: true, onboardingShowing: false, mainWindowUp: true, meetingLive: false, askedThisLaunch: false)
        edit(&c); return c
    }
    // Spec: crash-reports R5
    func testAsksOnlyWhenEverythingIsQuiet() {
        XCTAssertTrue(CrashPromptRules.shouldAsk(ctx()))
        XCTAssertFalse(CrashPromptRules.shouldAsk(ctx { $0.hasPending = false }))
        XCTAssertFalse(CrashPromptRules.shouldAsk(ctx { $0.mainWindowUp = false }))
        XCTAssertFalse(CrashPromptRules.shouldAsk(ctx { $0.onboardingShowing = true }))
        XCTAssertFalse(CrashPromptRules.shouldAsk(ctx { $0.meetingLive = true }))
        XCTAssertFalse(CrashPromptRules.shouldAsk(ctx { $0.askedThisLaunch = true }))
    }
    // Spec: crash-reports R5
    func testTheSheetSaysWhatIsIncludedAndRemoved() {
        XCTAssertEqual(CrashPromptRules.title, "Greenroom closed unexpectedly last time.")
        XCTAssertTrue(CrashPromptRules.included.count >= 4)
        XCTAssertTrue(CrashPromptRules.removed.contains("Names"))
    }

    // MARK: Log lines

    // Spec: crash-reports R4
    func testStampsParseWithAndWithoutFractions() {
        XCTAssertNotNil(LogStamp.parse("2026-11-29T15:39:46.205Z Meeting is live"))
        XCTAssertNotNil(LogStamp.parse("2026-11-30T01:15:34Z panel form=x"))
        XCTAssertNil(LogStamp.parse("no stamp here at all"))
        XCTAssertNil(LogStamp.parse("continued line"))
    }
    // Spec: crash-reports R4
    func testTheTailIsCutAtTheRunAndRedacted() {
        let lines = [
            stamp(-100) + " from an older run",
            stamp(10) + " one",
            stamp(20) + " Ana Ruiz is waiting to join.",
            "an unstamped continuation",
            stamp(30) + " three",
            stamp(5000) + " after the end",
        ]
        let tail = LogSlice.tail(lines, from: t0, to: t0.addingTimeInterval(60), count: 10)
        XCTAssertEqual(tail.count, 4)
        XCTAssertTrue(tail[1].hasSuffix("[name] is waiting to join."))
        XCTAssertEqual(LogSlice.tail(lines, from: t0, to: t0.addingTimeInterval(60), count: 2).count, 2)
        let long = LogSlice.tail([stamp(1) + " " + String(repeating: "word ", count: 200)], from: t0, to: t0.addingTimeInterval(60), count: 1, maxLine: 100)
        XCTAssertEqual(long[0].count, 101, "cut at 100 and an ellipsis")
    }
    // Spec: crash-reports R4
    func testRunStateReadsMeetingAndRecordingFromTheLog() {
        let live = [stamp(1) + " Meeting is live \u{2014} you\u{2019}re hosting.", stamp(2) + " Recording\u{2026} (screen + webcam composite)"]
        XCTAssertEqual(RunState.read(sessionLines: live, from: t0, to: t0.addingTimeInterval(60)), RunState(meetingLive: true, recordingLive: true))
        let over = live + [stamp(30) + " Recording stopped: 10 frames", stamp(31) + " Meeting over \u{2014} chat window closed."]
        XCTAssertEqual(RunState.read(sessionLines: over, from: t0, to: t0.addingTimeInterval(60)), RunState())
        XCTAssertEqual(RunState.read(sessionLines: live, from: t0.addingTimeInterval(10), to: t0.addingTimeInterval(60)), RunState(), "lines of an earlier run do not count")
    }

    // MARK: R4 summary

    private func digest() -> CrashDigest {
        var d = CrashDigest()
        d.appVersion = "1.8.4"; d.build = "52"
        d.capturedAt = t0.addingTimeInterval(230)
        d.exceptionType = "EXC_CRASH"; d.signal = "SIGABRT"; d.termination = "Abort trap: 6"
        d.abortMessages = ["abort() called"]
        d.crashedThread = "com.apple.main-thread"
        d.frames = (0..<15).map { "\($0)  Greenroom  frame\($0)" }
        d.exceptionFrames = ["0  CoreFoundation  __exceptionPreprocess + 164"]
        d.appImageUUID = "BUILD-UUID-1"
        return d
    }
    private func input(digest: CrashDigest? = nil, take: String? = nil, sessionCount: Int = 3) -> CrashSummaryInput {
        var session = [stamp(1) + " Meeting is live \u{2014} you\u{2019}re hosting from Greenroom.",
                       stamp(2) + " Recording\u{2026} (screen + webcam composite)"]
        for i in 0..<sessionCount { session.append(stamp(Double(10 + i)) + " Sibhi is waiting to join. line \(i)") }
        let video = [stamp(20) + " Meeting video: 640x480: 25.0 fps achieved", stamp(9999) + " after the end"]
        return CrashSummaryInput(run: marker(), nextLaunch: t0.addingTimeInterval(400), digest: digest,
                                 sessionLog: session, videoLog: video, takeFile: take)
    }

    // Spec: crash-reports R4
    func testSummaryHasTheRunTheCrashAndTheLogs() {
        let text = CrashSummary.build(input(digest: digest(), take: "2026-11-29 21-09-16.mp4"))
        XCTAssertTrue(text.contains("Version: 1.8.4 (build 52), macOS 27.2.1"))
        XCTAssertTrue(text.contains("Crashed: "))
        XCTAssertTrue(text.contains("3 min 50 s into the run"))
        XCTAssertTrue(text.contains("A meeting was live: yes"))
        XCTAssertTrue(text.contains("A recording was in progress: yes. Take file 2026-11-29 21-09-16.mp4 (its folder name is left out)"))
        XCTAssertTrue(text.contains("left as it is"))
        XCTAssertTrue(text.contains("Exception: EXC_CRASH (SIGABRT)"))
        XCTAssertTrue(text.contains("Message: abort() called"))
        XCTAssertTrue(text.contains("Greenroom build id: BUILD-UUID-1"))
        XCTAssertTrue(text.contains("Crashed thread (com.apple.main-thread), top 15 frames:"))
        XCTAssertTrue(text.contains("Where the exception was thrown, top 1 frames:"))
        XCTAssertTrue(text.contains("Session log, last 5 lines"))
        XCTAssertTrue(text.contains("Video log, last 1 lines"))
        XCTAssertFalse(text.contains("after the end"))
    }
    // Spec: crash-reports R3, R4
    func testSummaryNamesAreRedacted() {
        let text = CrashSummary.build(input(digest: digest()))
        XCTAssertFalse(text.contains("Sibhi"))
        XCTAssertTrue(text.contains("[name] is waiting to join. line 0"))
    }
    // Spec: crash-reports R4
    func testSummaryWithoutAMacOSReportSaysSo() {
        let text = CrashSummary.build(input(digest: nil))
        XCTAssertTrue(text.contains("No crash report from macOS was found"))
        XCTAssertTrue(text.contains("Last seen running: "))
        XCTAssertFalse(text.contains("How it crashed:"))
        XCTAssertTrue(text.contains("A recording was in progress: yes. The take file could not be found."))
        XCTAssertTrue(text.contains("Session log, last 5 lines"), "cut at this launch, so the video line at +9999 s is out")
    }
    // Spec: crash-reports R4
    func testStackSymbolsAreNotMistakenForTokens() {
        var d = digest()
        d.frames = ["0  libswiftCore.dylib  _$ss18_fatalErrorMessageyys12StaticStringV_AA_AA_SutF + 420"]
        XCTAssertTrue(CrashSummary.build(input(digest: d)).contains("_$ss18_fatalErrorMessageyys12StaticStringV_AA_AA_SutF + 420"))
    }
    // Spec: crash-reports R4
    func testSummaryQuotesTheTakeRecoveryOfThisLaunch() {
        XCTAssertEqual(CrashSummary.recoveredPhrase, CrashRecoveryRules.recoveredNote)
        var i = input(digest: digest(), take: "2026-11-29 21-09-16.mp4")
        i.sessionLog.append(stamp(401) + " " + CrashRecoveryRules.logSentence(take: "2026-11-29 21-09-16.mp4", seconds: 203))
        i.sessionLog.append(stamp(-500) + " Recovered after the app stopped unexpectedly: an older run (about 5 s kept).")
        let text = CrashSummary.build(i)
        XCTAssertTrue(text.contains("Take recovery at this launch: Recovered after the app stopped unexpectedly: 2026-11-29 21-09-16.mp4 (about 203 s kept)."))
        XCTAssertFalse(text.contains("an older run"), "only this launch\u{2019}s recovery is quoted")
    }
    // Spec: crash-reports R4
    func testSummaryWhenNothingWasLive() {
        var i = input(digest: digest())
        i.sessionLog = [stamp(1) + " Screen: First frame: whole screen"]
        let text = CrashSummary.build(i)
        XCTAssertTrue(text.contains("A meeting was live: no"))
        XCTAssertTrue(text.contains("A recording was in progress: no"))
    }
    // Spec: crash-reports R4
    func testSummaryUsesTheMarkerVersionWhenTheReportHasNone() {
        var d = digest(); d.appVersion = nil; d.build = nil
        XCTAssertTrue(CrashSummary.build(input(digest: d)).contains("Version: 1.8.4 (build 52)"))
    }
    // Spec: crash-reports R4
    func testSummaryKeepsTheLastLinesWithinTheLimit() {
        var i = input(digest: digest(), sessionCount: 0)
        i.sessionLog = (0..<400).map { stamp(Double($0) / 10) + " Meeting video: line number \($0) with some padding text to make it longer" }
        let full = CrashSummary.build(i)
        XCTAssertTrue(full.contains("Session log, last 150 lines"))
        XCTAssertTrue(full.contains("line number 399 "))
        XCTAssertFalse(full.contains("line number 100 "))
        let compact = CrashSummary.build(i, maxCharacters: CrashSummary.compactCharacters)
        XCTAssertLessThanOrEqual(compact.count, CrashSummary.compactCharacters)
        XCTAssertTrue(compact.contains("line number 399 "), "the newest lines survive")
        XCTAssertLessThanOrEqual(full.count, CrashSummary.fullCharacters)
    }
    // Spec: crash-reports R4
    func testDurationWords() {
        XCTAssertEqual(CrashSummary.duration(42), "42 s")
        XCTAssertEqual(CrashSummary.duration(220), "3 min 40 s")
        XCTAssertEqual(CrashSummary.duration(7500), "2 h 5 min")
    }
}
