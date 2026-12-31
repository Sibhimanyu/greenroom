import XCTest

/// The Activity centre's rules (App/Jobs/JobRules.swift): queue policy, words, notification decisions, menu content.
final class JobRulesTests: XCTestCase {
    private func job(_ id: String, _ kind: JobKind, _ state: JobState, progress: Double = 0) -> JobItem {
        JobItem(id: id, kind: kind, title: "Quarterly review", state: state, progress: progress)
    }

    // MARK: queue

    func testOneBigUploadAtATimeAndTheNextWaits() {
        let items = [job("a", .cloudUpload, .running), job("b", .cloudUpload, .queued)]
        XCTAssertEqual(JobQueueRules.toStart(items), [])
        XCTAssertEqual(JobQueueRules.toStart([job("a", .cloudUpload, .done), job("b", .cloudUpload, .queued)]), ["b"])
    }

    func testAPausedUploadKeepsItsPlace() {
        XCTAssertEqual(JobQueueRules.toStart([job("a", .cloudUpload, .paused), job("b", .cloudUpload, .queued)]), [])
    }

    func testDestinationsDoNotBlockEachOther() {
        let items = [job("a", .cloudUpload, .running), job("y", .youtube, .queued), job("r", .render, .queued), job("d", .download, .queued)]
        XCTAssertEqual(Set(JobQueueRules.toStart(items)), ["y", "r", "d"])
    }

    func testRendersGoOneAtATime() {
        XCTAssertEqual(JobQueueRules.toStart([job("a", .render, .running), job("b", .render, .queued)]), [])
        XCTAssertEqual(JobQueueRules.toStart([job("a", .render, .queued), job("b", .render, .queued)]), ["a"])
    }

    func testSmallVersionUploadsJumpTheQueue() {
        let items = [job("big", .cloudUpload, .running), job("big2", .cloudUpload, .queued), job("v", .versionUpload, .queued)]
        XCTAssertEqual(JobQueueRules.toStart(items), ["v"])
        XCTAssertEqual(JobQueueRules.toStart([job("big2", .cloudUpload, .queued), job("v", .versionUpload, .queued)]), ["v", "big2"])
        // And a new one is listed ahead of the big ones waiting.
        let waiting = [job("big", .cloudUpload, .running), job("big2", .cloudUpload, .queued)]
        XCTAssertEqual(JobQueueRules.insertIndex(for: .versionUpload, in: waiting), 1)
        XCTAssertEqual(JobQueueRules.insertIndex(for: .cloudUpload, in: waiting), 2)
    }

    // MARK: words

    func testTimeLeftWords() {
        XCTAssertEqual(JobTextRules.timeLeft(4), "A few seconds left")
        XCTAssertEqual(JobTextRules.timeLeft(42), "About 40 sec left")
        XCTAssertEqual(JobTextRules.timeLeft(190), "About 3 min left")
        XCTAssertEqual(JobTextRules.timeLeft(4800), "About 1 hr 20 min left")
        XCTAssertEqual(JobTextRules.timeLeft(7200), "About 2 hr left")
    }

    func testStatusLines() {
        var j = job("a", .cloudUpload, .running, progress: 0.42)
        XCTAssertEqual(JobTextRules.statusLine(j), "42%")
        j.secondsLeft = 190
        XCTAssertEqual(JobTextRules.statusLine(j), "42% \u{B7} About 3 min left")
        j.state = .paused; j.detail = "Waiting for the recording to finish"
        XCTAssertEqual(JobTextRules.statusLine(j), "Waiting for the recording to finish")
        j.state = .failed; j.detail = "No internet connection."
        XCTAssertEqual(JobTextRules.statusLine(j), "No internet connection.")
        XCTAssertEqual(JobTextRules.statusLine(job("q", .render, .queued)), "Waiting for its turn")
    }

    func testRowLines() {
        var j = job("a", .cloudUpload, .running, progress: 0.42)
        j.secondsLeft = 190
        XCTAssertEqual(JobTextRules.rowLine(j, now: Date()), "Saving to the cloud \u{B7} 42% \u{B7} About 3 min left")
        j.state = .failed; j.detail = "No internet connection."
        XCTAssertEqual(JobTextRules.rowLine(j, now: Date()), "Could not save to the cloud\nNo internet connection.")
        let now = Date()
        j.state = .done; j.finishedAt = now.addingTimeInterval(-300)
        XCTAssertEqual(JobTextRules.rowLine(j, now: now), "Saved to the cloud \u{B7} 5 min ago")
    }

    func testHeadlines() {
        XCTAssertEqual(JobTextRules.headline(job("a", .cloudUpload, .running)), "Saving to the cloud \u{B7} Quarterly review")
        XCTAssertEqual(JobTextRules.headline(job("a", .youtube, .done)), "Uploaded to YouTube \u{B7} Quarterly review")
        XCTAssertEqual(JobTextRules.headline(job("a", .render, .failed)), "Export failed \u{B7} Quarterly review")
    }

    func testPercentNeverShowsMoreThanDone() {
        XCTAssertEqual(JobTextRules.percent(0.999), "99%")
        XCTAssertEqual(JobTextRules.percent(1.4), "100%")
        XCTAssertEqual(JobTextRules.bytes(1_250_000_000), "1.2 GB")
        XCTAssertEqual(JobTextRules.bytes(340_000_000), "340 MB")
    }

    func testRateWaitsForEnoughToSayThenEstimates() {
        var r = JobRate()
        let t0 = Date(timeIntervalSince1970: 1000)
        r.add(fraction: 0, at: t0)
        r.add(fraction: 0.02, at: t0.addingTimeInterval(2))
        XCTAssertNil(r.secondsLeft(fraction: 0.02, now: t0.addingTimeInterval(2)))
        r.add(fraction: 0.10, at: t0.addingTimeInterval(10))
        let left = r.secondsLeft(fraction: 0.10, now: t0.addingTimeInterval(10))
        XCTAssertNotNil(left)
        XCTAssertGreaterThan(left ?? 0, 60)
    }

    // MARK: lists

    func testActivityListsRunningFirstThenFailedAndSkipsQuietVersions() {
        let items = [job("f", .youtube, .failed), job("q", .render, .queued), job("r", .cloudUpload, .running),
                     job("v", .versionUpload, .running), job("d", .cloudUpload, .done)]
        XCTAssertEqual(JobActivityRules.activity(items).map(\.id), ["r", "q", "f"])
    }

    func testRecentlyFinishedKeepsTheLastFiveNewestFirst() {
        var items: [JobItem] = []
        for n in 0..<7 {
            var j = job("d\(n)", .cloudUpload, .done)
            j.finishedAt = Date(timeIntervalSince1970: Double(n))
            items.append(j)
        }
        XCTAssertEqual(JobActivityRules.recentlyFinished(items).map(\.id), ["d6", "d5", "d4", "d3", "d2"])
    }

    func testIconFractionIsByBytesWhenKnown() {
        XCTAssertNil(JobActivityRules.iconFraction([job("d", .cloudUpload, .done)]))
        var a = job("a", .cloudUpload, .running, progress: 0.5); a.bytesDone = 100; a.bytesTotal = 200
        var b = job("b", .youtube, .running, progress: 0.0); b.bytesDone = 0; b.bytesTotal = 800
        XCTAssertEqual(JobActivityRules.iconFraction([a, b]) ?? 0, 0.1, accuracy: 0.001)
        XCTAssertEqual(JobActivityRules.iconFraction([job("x", .render, .running, progress: 0.4), job("y", .render, .paused, progress: 0.2)]) ?? 0, 0.3, accuracy: 0.001)
    }

    func testTheToolbarButtonSaysWhatIsHappening() {
        XCTAssertNil(JobActivityRules.buttonLook([]))
        XCTAssertNil(JobActivityRules.buttonLook([job("v", .versionUpload, .running)]))   // quiet saves stay quiet
        let up = job("a", .cloudUpload, .running, progress: 0.69)
        XCTAssertEqual(JobActivityRules.buttonLook([up]), ActivityButtonLook(symbol: "icloud.and.arrow.up", words: "Uploading 69%"))
        XCTAssertEqual(JobActivityRules.buttonLook([job("r", .render, .running, progress: 0.4)])?.words, "Exporting 40%")
        XCTAssertEqual(JobActivityRules.buttonLook([job("p", .cloudUpload, .paused, progress: 0.5)])?.words, "Paused 50%")
        XCTAssertEqual(JobActivityRules.buttonLook([job("q", .render, .queued)])?.words, "Waiting")
        // Two uploads are still "Uploading"; two different jobs say how many.
        XCTAssertEqual(JobActivityRules.buttonLook([job("a", .cloudUpload, .running, progress: 0.5), job("y", .youtube, .running, progress: 0.5)])?.words, "Uploading 50%")
        XCTAssertEqual(JobActivityRules.buttonLook([job("a", .cloudUpload, .running, progress: 0.5), job("r", .render, .running, progress: 0.5)])?.words, "2 running \u{B7} 50%")
    }

    func testTheToolbarButtonKeepsAFailureInViewAndEndsOnATick() {
        let bad = job("f", .youtube, .failed)
        XCTAssertEqual(JobActivityRules.buttonLook([bad]), ActivityButtonLook(symbol: "exclamationmark.triangle", words: "Didn\u{2019}t finish", failed: true))
        let both = JobActivityRules.buttonLook([bad, job("a", .cloudUpload, .running, progress: 0.2)])
        XCTAssertEqual(both, ActivityButtonLook(symbol: "exclamationmark.triangle", words: "Uploading 20%", failed: true))
        XCTAssertEqual(JobActivityRules.buttonLook([job("d", .cloudUpload, .done)]), ActivityButtonLook(symbol: "checkmark.circle", words: nil))
    }

    func testMoreLine() {
        XCTAssertNil(JobActivityRules.moreLine(total: 4))
        XCTAssertEqual(JobActivityRules.moreLine(total: 6), "and 2 more")
    }

    // MARK: notifications

    func testOneNotificationPerJobAndVersionsAreQuiet() {
        XCTAssertEqual(JobNotificationRules.decide(kind: .cloudUpload, outcome: .done, alreadyNotified: false, appActive: false, viewingSession: false), .banner)
        XCTAssertEqual(JobNotificationRules.decide(kind: .cloudUpload, outcome: .done, alreadyNotified: true, appActive: false, viewingSession: false), .none)
        XCTAssertEqual(JobNotificationRules.decide(kind: .versionUpload, outcome: .failed, alreadyNotified: false, appActive: false, viewingSession: false), .none)
    }

    func testOnThatSessionsPageItIsAToastNotABanner() {
        XCTAssertEqual(JobNotificationRules.decide(kind: .render, outcome: .done, alreadyNotified: false, appActive: true, viewingSession: true), .toast)
        XCTAssertEqual(JobNotificationRules.decide(kind: .render, outcome: .done, alreadyNotified: false, appActive: true, viewingSession: false), .banner)
        XCTAssertEqual(JobNotificationRules.decide(kind: .render, outcome: .failed, alreadyNotified: false, appActive: false, viewingSession: true), .banner)
    }

    func testNotificationWordsAndButtons() {
        var j = job("a", .cloudUpload, .done)
        j.sessionPath = "/s/Quarterly"
        XCTAssertEqual(JobNotificationRules.toastLine(j, outcome: .done), "Saved to the cloud \u{B7} Quarterly review")
        XCTAssertEqual(JobNotificationRules.actions(for: j, outcome: .done), [.open, .reveal])
        XCTAssertEqual(JobNotificationRules.thread(j), "/s/Quarterly")
        XCTAssertEqual(JobNotificationRules.title(job("y", .youtube, .done), outcome: .done), "Uploaded to YouTube")
        XCTAssertEqual(JobNotificationRules.title(job("r", .render, .done), outcome: .done), "Export ready")
        var f = job("f", .render, .failed)
        f.detail = "Disk is full."
        XCTAssertEqual(JobNotificationRules.actions(for: f, outcome: .failed), [])
        f.canRetry = true
        XCTAssertEqual(JobNotificationRules.actions(for: f, outcome: .failed), [.retry])
        XCTAssertEqual(JobNotificationRules.body(f, outcome: .failed), "Quarterly review: Disk is full.")
        XCTAssertNotEqual(JobNotificationRules.requestID(j, outcome: .done), JobNotificationRules.requestID(j, outcome: .failed))
    }

    // MARK: retry and quit

    func testNetworkFailuresRetryByThemselvesAFewTimes() {
        var j = job("a", .cloudUpload, .failed)
        j.failedForNetwork = true; j.canRetry = true
        XCTAssertTrue(JobRetryRules.shouldAutoRetry(j, online: true))
        XCTAssertFalse(JobRetryRules.shouldAutoRetry(j, online: false))
        j.autoRetries = 3
        XCTAssertFalse(JobRetryRules.shouldAutoRetry(j, online: true))
        j.autoRetries = 0; j.failedForNetwork = false
        XCTAssertFalse(JobRetryRules.shouldAutoRetry(j, online: true))
    }

    func testQuitQuestion() {
        let items = [job("a", .cloudUpload, .running), job("b", .render, .queued), job("v", .versionUpload, .running), job("d", .youtube, .done)]
        XCTAssertEqual(JobQuitRules.count(items), 2)
        XCTAssertEqual(JobQuitRules.title(running: 2), "2 jobs still running. Quit anyway?")
        XCTAssertEqual(JobQuitRules.title(running: 1), "1 job is still running. Quit anyway?")
        XCTAssertTrue(JobQuitRules.message(items).contains("carry on next time"))
        XCTAssertEqual(JobQuitRules.count([]), 0)
    }

    // MARK: kept

    func testFinishedListSurvivesARestart() {
        var j = job("d", .render, .done)
        j.finishedAt = Date(timeIntervalSince1970: 50); j.outputPath = "/x.mp4"
        let back = JobHistoryRules.item(from: JobHistoryRules.entries(from: [j])[0])
        XCTAssertEqual(back.state, .done)
        XCTAssertEqual(back.outputPath, "/x.mp4")
        XCTAssertTrue(back.notified)
    }
}
