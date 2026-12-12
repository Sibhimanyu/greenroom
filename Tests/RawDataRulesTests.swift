import XCTest

// Spec: studio-recording R28, raw video needs raw recording: one owner for it, never give up for good,
// remote shares found by asking Zoom as well as by its event.
final class RawDataRulesTests: XCTestCase {

    // MARK: R28.1 the raw recording ledger

    // Spec: studio-recording R28.1
    func testFirstHolderStartsItAndTheSecondDoesNot() {
        var l = RawRecordingLedger()
        XCTAssertEqual(l.acquire(.video), .start)
        l.started()
        XCTAssertEqual(l.acquire(.audio), .none)
        XCTAssertTrue(l.running)
    }

    // Spec: studio-recording R28.1
    func testItStopsOnlyWhenNeitherNeedsIt() {
        var l = RawRecordingLedger()
        _ = l.acquire(.audio); l.started(); _ = l.acquire(.video)
        XCTAssertEqual(l.release(.audio), .none)   // the audio feed stopping does not kill video
        XCTAssertTrue(l.running)
        XCTAssertEqual(l.release(.video), .stop)
        l.stopped()
        XCTAssertFalse(l.running)
    }

    // Spec: studio-recording R28.1
    func testVideoStoppingDoesNotKillAudio() {
        var l = RawRecordingLedger()
        _ = l.acquire(.video); l.started(); _ = l.acquire(.audio)
        XCTAssertEqual(l.release(.video), .none)
        XCTAssertEqual(l.release(.audio), .stop)
    }

    // Spec: studio-recording R28.1
    func testReleasingWhatWasNeverHeldDoesNothing() {
        var l = RawRecordingLedger()
        XCTAssertEqual(l.release(.video), .none)
        _ = l.acquire(.audio); l.started()
        XCTAssertEqual(l.release(.video), .none)
        XCTAssertTrue(l.running)
    }

    // Spec: studio-recording R28.1
    func testAFailedStartLeavesNobodyHoldingAndTheNextAsksAgain() {
        var l = RawRecordingLedger()
        XCTAssertEqual(l.acquire(.video), .start)
        l.startFailed(.video)
        XCTAssertFalse(l.holds(.video))
        XCTAssertFalse(l.running)
        XCTAssertEqual(l.acquire(.audio), .start)
    }

    // Spec: studio-recording R28.1
    func testAcquiringTwiceByTheSameHolderIsOneHold() {
        var l = RawRecordingLedger()
        _ = l.acquire(.video); l.started()
        XCTAssertEqual(l.acquire(.video), .none)
        XCTAssertEqual(l.release(.video), .stop)
    }

    // Spec: studio-recording R28.1
    func testMeetingEndForgetsEverything() {
        var l = RawRecordingLedger()
        _ = l.acquire(.video); l.started()
        l.reset()
        XCTAssertFalse(l.running)
        XCTAssertFalse(l.holds(.video))
        XCTAssertEqual(l.acquire(.audio), .start)
    }

    // MARK: R28.2 never give up for good

    // Spec: studio-recording R28.2
    func testRetriesQuicklyThenSlowlyAndNeverStops() {
        var r = SubscribeRetry()
        let waits = (0..<8).map { _ in r.failed(why: "NoLicense").wait }
        XCTAssertEqual(waits, [8, 8, 8, 16, 32, 60, 60, 60])
    }

    // Spec: studio-recording R28.2
    func testLogsOnlyAChangeOfStateNotEveryAttempt() {
        var r = SubscribeRetry()
        let logs = (0..<6).map { _ in r.failed(why: "NoLicense").logIt }
        // First refusal, then once more when it goes to the slow schedule.
        XCTAssertEqual(logs, [true, false, false, true, false, false])
        XCTAssertTrue(r.failed(why: "createRender failed").logIt)   // a different reason
    }

    // Spec: studio-recording R28.2
    func testTheOwnerHearsOfARefusalOnceUntilItSucceeds() {
        var r = SubscribeRetry()
        let reports = (0..<7).map { _ in r.failed(why: "x").reportRefusal }
        XCTAssertEqual(reports.filter { $0 }.count, 1)
        XCTAssertEqual(reports.firstIndex(of: true), 3)
        _ = r.succeeded()
        let again = (0..<4).map { _ in r.failed(why: "x").reportRefusal }
        XCTAssertEqual(again.filter { $0 }.count, 1)
    }

    // Spec: studio-recording R28.2
    func testATriggerRestartsTheFastScheduleOnlyWhenThereIsSomethingToRetry() {
        var r = SubscribeRetry()
        XCTAssertFalse(r.trigger())            // nothing refused yet
        for _ in 0..<5 { _ = r.failed(why: "x") }
        XCTAssertTrue(r.trigger())             // raw recording came on, or the camera did
        XCTAssertEqual(r.failed(why: "x").wait, 8)
        XCTAssertFalse(r.failed(why: "x").logIt)   // same reason: not said again
    }

    // Spec: studio-recording R28.2
    func testSuccessReportsItWasRefusedBefore() {
        var r = SubscribeRetry()
        XCTAssertFalse(r.succeeded())
        _ = r.failed(why: "x")
        XCTAssertTrue(r.succeeded())
        XCTAssertFalse(r.succeeded())
    }

    // MARK: R28.3 a remote share found by asking

    // Spec: studio-recording R28.3
    func testAShareZoomListsButWeNeverHeardOfIsFound() {
        let d = ShareReconcile.diff(known: [], live: [.init(source: 7, user: 3)], myself: 1)
        XCTAssertEqual(d.began, [.init(source: 7, user: 3)])
        XCTAssertTrue(d.ended.isEmpty)
    }

    // Spec: studio-recording R28.3
    func testAShareWeKnowButZoomNoLongerListsEnded() {
        let d = ShareReconcile.diff(known: [7, 8], live: [.init(source: 8, user: 3)], myself: 1)
        XCTAssertEqual(d.ended, [7])
        XCTAssertTrue(d.began.isEmpty)
    }

    // Spec: studio-recording R28.3
    func testMyOwnShareIsNeverTakenForSomeoneElses() {
        let d = ShareReconcile.diff(known: [], live: [.init(source: 9, user: 1)], myself: 1)
        XCTAssertTrue(d.began.isEmpty)
    }

    // Spec: studio-recording R28.3
    func testNothingChangedSaysNothing() {
        let d = ShareReconcile.diff(known: [7], live: [.init(source: 7, user: 3)], myself: 1)
        XCTAssertTrue(d.began.isEmpty)
        XCTAssertTrue(d.ended.isEmpty)
    }
}
