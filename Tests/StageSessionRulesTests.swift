import XCTest

/// docs/specs/stage-mode.md S14: the words and the top bar of a Stage session, separate from a take.
final class StageSessionRulesTests: XCTestCase {
    private typealias R = StageSessionRules

    func testHomeSaysStartSessionAndNothingRecords() {
        XCTAssertEqual(R.startTitle, "Start Session")
        XCTAssertTrue(R.startHelp.contains("Nothing is recorded until you press Record"))
        XCTAssertFalse(R.startTitle.contains("Record"))
    }

    func testNotRecordingShowsRecordAndNoTakeControls() {
        let bar = R.topBar(recording: false, countingDown: false, takeBusy: false, saving: false)
        XCTAssertEqual(bar, R.TopBar(showsRecord: true, showsTake: false, recordDisabled: false))
        XCTAssertEqual(R.notRecording, "Not recording")
    }

    func testRecordIsHeldWhileACountdownRunsATakeStartsOrTheFileCloses() {
        XCTAssertTrue(R.topBar(recording: false, countingDown: true, takeBusy: false, saving: false).recordDisabled)
        XCTAssertTrue(R.topBar(recording: false, countingDown: false, takeBusy: true, saving: false).recordDisabled)
        XCTAssertTrue(R.topBar(recording: false, countingDown: false, takeBusy: false, saving: true).recordDisabled)
    }

    func testRecordingShowsTimePauseAndStop() {
        let bar = R.topBar(recording: true, countingDown: false, takeBusy: false, saving: false)
        XCTAssertEqual(bar, R.TopBar(showsRecord: false, showsTake: true, recordDisabled: false))
        XCTAssertEqual(R.stopRecordingTitle, "Stop recording")
    }

    func testStopRecordingQuestionKeepsTheSession() {
        let w = R.stopRecordingWords()
        XCTAssertEqual(w.title, "Stop recording?")
        XCTAssertEqual(w.keep, "Keep recording")
        XCTAssertEqual(w.confirm, "Stop and save")
        XCTAssertTrue(w.detail.contains("session stays up"))
    }

    func testEndSessionQuestionSaysTheRecordingIsSavedOnlyWhenOneRolls() {
        XCTAssertEqual(R.endSessionWords(recording: true).title, "End the session? The recording is saved.")
        XCTAssertEqual(R.endSessionWords(recording: false).title, "End the session?")
        XCTAssertEqual(R.endSessionWords(recording: false).confirm, "End session")
    }

    func testWordsNeverSayClass() {
        let all = [R.startHelp, R.endSessionHelp, R.openConsoleHelp, R.stopRecordingHelp, R.recordHelp(shortcut: nil),
                   R.stopRecordingWords().detail, R.endSessionWords(recording: true).detail]
        for line in all { XCTAssertFalse(line.lowercased().contains("class"), line) }
    }

    func testMainWindowStepsAsideWhileTheConsoleIsOpenOrATakeRolls() {
        XCTAssertTrue(R.mainWindowLive(recording: false, isStage: true, consoleClosed: false))
        XCTAssertFalse(R.mainWindowLive(recording: false, isStage: true, consoleClosed: true), "Home returns with its live row")
        XCTAssertTrue(R.mainWindowLive(recording: true, isStage: true, consoleClosed: true), "a take keeps it away (pill)")
        // Record mode: the old rule, only a rolling take.
        XCTAssertFalse(R.mainWindowLive(recording: false, isStage: false, consoleClosed: false))
        XCTAssertTrue(R.mainWindowLive(recording: true, isStage: false, consoleClosed: false))
    }

    func testStageServicesOutliveAQuickLookAtAnotherTab() {
        XCTAssertEqual(StageSessionRules.keepAliveAfterLeaving, 120)
    }
}
