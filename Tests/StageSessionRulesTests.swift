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

    func testTheMainWindowBecomesTheConsolePageOnceTheSessionHasSettled() {
        XCTAssertTrue(R.opensConsolePage(session: .stage, sessionUp: true, startInFlight: false))
        XCTAssertFalse(R.opensConsolePage(session: .stage, sessionUp: true, startInFlight: true), "the picture is still building")
        XCTAssertFalse(R.opensConsolePage(session: .stage, sessionUp: false, startInFlight: false), "a failed or cancelled start")
        XCTAssertFalse(R.opensConsolePage(session: .record, sessionUp: true, startInFlight: false), "Record keeps its own surface")
    }

    func testTheConsoleIsReachableOnlyWhileAStageSessionIsUp() {
        XCTAssertTrue(R.consoleReachable(session: .stage, sessionUp: true))
        XCTAssertFalse(R.consoleReachable(session: .stage, sessionUp: false))
        XCTAssertFalse(R.consoleReachable(session: .record, sessionUp: true))
    }

    func testStageServicesOutliveAQuickLookAtAnotherTab() {
        XCTAssertEqual(StageSessionRules.keepAliveAfterLeaving, 120)
    }
}
