import XCTest

/// The first ask, the code-7 retry and the drawing watch.
/// Spec: docs/specs/video-subscriptions.md R2.7, R5.2, R6.2, R6.3, R7.6, R8.6.
final class VideoSubscriptionRulesTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

    // MARK: R5.2 size levels

    // Spec: video-subscriptions R5.2
    func testSizeLevelFromBackingPixels() {
        XCTAssertEqual(VideoSizeLevel.of(heightPixels: 179), .p90)
        XCTAssertEqual(VideoSizeLevel.of(heightPixels: 180), .p180)
        XCTAssertEqual(VideoSizeLevel.of(heightPixels: 359), .p180)
        XCTAssertEqual(VideoSizeLevel.of(heightPixels: 360), .p360)
        XCTAssertEqual(VideoSizeLevel.of(heightPixels: 720), .p720)
        XCTAssertEqual(VideoSizeLevel.of(heightPixels: 849), .p720)
        XCTAssertEqual(VideoSizeLevel.of(heightPixels: 850), .p1080)
        XCTAssertNil(VideoSizeLevel.p1080.tier)
        XCTAssertEqual(VideoSizeLevel.p360.tier, .p360)
    }

    // MARK: R2.7 the first ask

    /// 2026-11-26 02:14Z and 03:34Z: Active speaker 370x333 pt, 720p wished,
    /// setResolution(720p) refused seven times. On a 2x screen the view is 666 px:
    /// the size already gives 360p, so no setResolution is made at all.
    // Spec: video-subscriptions R2.7, R5.2
    func testSmallActiveSpeakerAsksNothingButTheUser() {
        let plan = VideoFirstAsk.plan(wish: .p720, heightPixels: 666, ownVideo: false, userSetAt: t0)
        XCTAssertEqual(plan, .sizeOnly(.p360))
        XCTAssertFalse(plan.pinned)
    }

    /// 2026-11-29 15:41:46Z: Multi-speaker place 282x252 pt at 360p, refused at once.
    // Spec: video-subscriptions R2.7
    func testWishEqualToTheSizeAsksNothingMore() {
        XCTAssertEqual(VideoFirstAsk.plan(wish: .p360, heightPixels: 504, ownVideo: false, userSetAt: t0), .sizeOnly(.p360))
        // On a 1x screen the same place is 252 px: 180p by size, never raised (R5.2).
        XCTAssertEqual(VideoFirstAsk.plan(wish: .p360, heightPixels: 252, ownVideo: false, userSetAt: t0), .sizeOnly(.p180))
    }

    /// 2026-11-29 tiles 750x422 pt asked 180p: refused 6 of 6 when asked 0 to 2 s
    /// after the userid. The tier change still has to happen (the budget), but later.
    // Spec: video-subscriptions R2.7, R5.3
    func testLowerTierWaitsAfterTheUser() {
        let plan = VideoFirstAsk.plan(wish: .p180, heightPixels: 844, ownVideo: false, userSetAt: t0)
        XCTAssertEqual(plan, .lower(to: .p180, at: at(VideoFirstAsk.lowerAfter)))
        XCTAssertTrue(plan.pinned)
        XCTAssertEqual(plan.tier, .p180)
        XCTAssertGreaterThan(VideoFirstAsk.lowerAfter, 2.99, "refusals were seen up to 2 s (whole seconds) after the userid")
    }

    /// A view tall enough for 1080p is brought to 720p (never 1080p, R5.1), later.
    // Spec: video-subscriptions R2.7, R5.1
    func testTallViewIsLoweredTo720pLater() {
        XCTAssertEqual(VideoFirstAsk.plan(wish: .p720, heightPixels: 1118, ownVideo: false, userSetAt: t0),
                       .lower(to: .p720, at: at(4)))
        XCTAssertEqual(VideoFirstAsk.plan(wish: .p360, heightPixels: 1118, ownVideo: false, userSetAt: t0),
                       .lower(to: .p360, at: at(4)))
    }

    // Spec: video-subscriptions R2.5
    func testOwnVideoNeverGetsASetResolution() {
        XCTAssertEqual(VideoFirstAsk.plan(wish: .p360, heightPixels: 1200, ownVideo: true, userSetAt: t0), .sizeOnly(.p360))
        XCTAssertEqual(VideoFirstAsk.plan(wish: .p360, heightPixels: 300, ownVideo: true, userSetAt: t0), .sizeOnly(.p180))
    }

    // Spec: video-subscriptions R2.7
    func testWatchHoldsThePlansOneSetResolution() {
        var w = ElementWatch(userSetAt: t0)
        XCTAssertEqual(w.lastRequest, .user)
        w.apply(.sizeOnly(.p360))
        XCTAssertFalse(w.resolutionIsDue(at: at(60)), "a size-only plan never asks again")
        var lower = ElementWatch(userSetAt: t0)
        lower.apply(.lower(to: .p180, at: at(4)))
        XCTAssertFalse(lower.resolutionIsDue(at: at(3.9)))
        XCTAssertTrue(lower.resolutionIsDue(at: at(4)))
    }

    /// Speakers change: the last person's element stays warm, going back to them asks nothing, and a third
    /// person still gets the size the place wants.
    // Spec: video-subscriptions R2.6
    func testANewSpeakerKeepsTheLastOneWarmButNeverShortOfRoom() {
        func warm(_ handle: Int, _ user: UInt32) -> WarmVideoEntry<Int> {
            WarmVideoEntry(handle: handle, user: user, tier: .p720, free: false, parkedAt: t0)
        }
        let ask = VideoRequest(key: "activeSpeaker/stage", priority: 0, wanted: .p720, floor: .p720, current: nil)
        var pool = WarmVideoPool<Int>()
        _ = pool.park(warm(1, 11))
        XCTAssertEqual(pool.evictions(for: [ask], external: VideoUsage()), [], "one warm and one live fit")
        _ = pool.park(warm(2, 12))
        XCTAssertEqual(pool.evictions(for: [ask], external: VideoUsage()), [1], "the oldest gives way")
        XCTAssertNil(pool.take(user: 11, tier: .p720, at: at(2)), "so theirs is taken before room is made")
        XCTAssertEqual(pool.take(user: 12, tier: .p720, at: at(2))?.handle, 2)
    }

    // MARK: R7.6 code 7 is "slow down"

    /// After a code 7 the refused setResolution is asked again after the
    /// spacing (2 s), not after W (8 s).
    // Spec: video-subscriptions R7.6
    func testCode7RetriesTheResolutionAfterTheSpacing() {
        var w = ElementWatch(userSetAt: t0)
        w.apply(.lower(to: .p180, at: at(4)))
        w.subscribed = true
        w.noteRequest(.resolution, at: at(4))
        let wait = w.noteRefusal(code: 7, at: at(4.2), backoffDelay: 2)
        XCTAssertEqual(wait, ElementRecovery.quickRetryWait)
        XCTAssertEqual(w.refusedRequest, .resolution)
        XCTAssertEqual(ElementRecovery.decide(watch: w, now: at(5), rebuilds: 0, showing: .video), .wait)
        XCTAssertEqual(ElementRecovery.decide(watch: w, now: at(6.2), rebuilds: 0, showing: .video), .retry)
        w.readyToRetry()
        XCTAssertEqual(w.quickRetries, 1)
        XCTAssertFalse(w.retried, "a quick retry leaves the patient retry for later")
        XCTAssertTrue(w.resolutionIsDue(at: at(6.2)), "the refused setResolution is what is asked again")
    }

    /// Three quick retries, then the patient path with W.
    // Spec: video-subscriptions R7.6, R7.1
    func testQuickRetriesAreCappedThenWaitW() {
        var w = ElementWatch(userSetAt: t0)
        w.apply(.lower(to: .p180, at: at(4)))
        var now = at(4)
        for _ in 0..<ElementRecovery.maxQuickRetries {
            w.noteRequest(.resolution, at: now)
            XCTAssertEqual(w.noteRefusal(code: 7, at: now, backoffDelay: 2), 2)
            now = now.addingTimeInterval(2)
            XCTAssertEqual(ElementRecovery.decide(watch: w, now: now, rebuilds: 0), .retry)
            w.readyToRetry()
        }
        w.noteRequest(.resolution, at: now)
        XCTAssertEqual(w.noteRefusal(code: 7, at: now, backoffDelay: 2), ElementRecovery.refusalGrace)
        XCTAssertFalse(w.quickRefusal)
    }

    /// Codes other than 7 are real refusals: W, as before.
    // Spec: video-subscriptions R7.1, R7.6
    func testOtherCodesWaitW() {
        var w = ElementWatch(userSetAt: t0)
        XCTAssertEqual(w.noteRefusal(code: 6, at: t0, backoffDelay: 2), ElementRecovery.refusalGrace)
        XCTAssertEqual(w.noteRefusal(code: 3, at: t0, backoffDelay: 16), 16)
    }

    /// A refused userid is not asked again on the same element: after W, a fresh
    /// one (R7.2). No quick path: without the pixels a drawing element cannot be
    /// told from a dark one, and a drawing place is never rebuilt (R7.5).
    // Spec: video-subscriptions R7.2, R7.6
    func testRefusedUserWaitsWThenGetsAFreshElement() {
        var w = ElementWatch(userSetAt: t0)
        w.apply(.sizeOnly(.p360))
        w.subscribed = true
        XCTAssertEqual(w.noteRefusal(code: 7, at: at(0.3), backoffDelay: 2), ElementRecovery.refusalGrace)
        XCTAssertFalse(w.quickRefusal)
        XCTAssertEqual(w.refusedRequest, .user)
        XCTAssertEqual(ElementRecovery.decide(watch: w, now: at(2.3), rebuilds: 0), .wait)
        XCTAssertEqual(ElementRecovery.decide(watch: w, now: at(8.3), rebuilds: 0), .rebuild)
        XCTAssertEqual(ElementRecovery.decide(watch: w, now: at(8.3), rebuilds: ElementRecovery.maxRebuilds), .giveUp)
        XCTAssertEqual(ElementRecovery.decide(watch: w, now: at(8.3), rebuilds: 0, showing: .video, drawing: true), .recovered)
    }

    /// The pixels say it draws: no retry, no fresh element, and the refused tier
    /// change is not asked again.
    // Spec: video-subscriptions R7.6, R6.2
    func testDrawingElementIsNeverRetried() {
        var w = ElementWatch(userSetAt: t0)
        w.apply(.lower(to: .p180, at: at(4)))
        w.noteRequest(.resolution, at: at(4))
        w.noteRefusal(code: 7, at: at(4), backoffDelay: 2)
        XCTAssertEqual(ElementRecovery.decide(watch: w, now: at(6), rebuilds: 0, showing: .video, drawing: true), .recovered)
        w.recoveredByVideo()
        XCTAssertFalse(w.resolutionIsDue(at: at(60)))
        XCTAssertEqual(ElementRecovery.decide(watch: w, now: at(60), rebuilds: 0), .fine)
    }

    /// A refusal that a pass's copy did not see survives the merge with its kind.
    // Spec: video-subscriptions R7.6
    func testMergeKeepsTheRefusalKind() {
        var stored = ElementWatch(userSetAt: t0)
        stored.noteRequest(.resolution, at: at(4))
        stored.noteRefusal(code: 7, at: at(4.1), backoffDelay: 2)
        let pass = ElementWatch(userSetAt: t0)
        let merged = ElementWatch.merged(pass: pass, stored: stored)
        XCTAssertTrue(merged.quickRefusal)
        XCTAssertEqual(merged.refusedRequest, .resolution)
        XCTAssertEqual(merged.refusedUntil, at(6.1))
    }

    // MARK: R6.2, R6.3, R8.6 the drawing watch

    private func noisy(_ seed: Int) -> VideoPixels {
        VideoPixels(lumas: (0..<64).map { UInt8((($0 * 37 + seed * 11) % 160) + 40) })
    }
    private func flat(_ v: UInt8) -> VideoPixels { VideoPixels(lumas: Array(repeating: v, count: 64)) }

    // Spec: video-subscriptions R6.2, R8.6
    func testFirstDrawingTimeIsFromMadeToTheFirstMovingPair() {
        var d = VideoDrawWatch(since: t0)
        XCTAssertTrue(d.wantsSample(at: t0))
        XCTAssertFalse(d.add(flat(10), at: at(0.5)))
        XCTAssertFalse(d.wantsSample(at: at(1.0)))
        XCTAssertTrue(d.wantsSample(at: at(1.5)))
        XCTAssertFalse(d.add(noisy(1), at: at(1.5)))
        XCTAssertTrue(d.add(noisy(2), at: at(2.5)), "this sample gives the first drawing verdict")
        XCTAssertEqual(d.timeToFirstDrawing ?? -1, 2.5, accuracy: 0.001)
        XCTAssertTrue(d.drawing)
        XCTAssertFalse(d.wantsSample(at: at(10)), "a drawing element is not sampled until an event")
        XCTAssertFalse(d.add(noisy(3), at: at(11)), "only the first drawing is reported")
    }

    /// After a refusal a drawing element is checked again from scratch.
    // Spec: video-subscriptions R6.2
    func testRefusalRestartsTheCheck() {
        var d = VideoDrawWatch(since: t0)
        d.add(noisy(1), at: at(1))
        d.add(noisy(2), at: at(2))
        d.noteRefusal(at: at(5))
        XCTAssertFalse(d.drawing)
        XCTAssertTrue(d.wantsSample(at: at(5)))
        XCTAssertEqual(d.refusals, 1)
        XCTAssertEqual(d.timeToFirstDrawing ?? -1, 2, accuracy: 0.001, "the first drawing time stays")
    }

    // Spec: video-subscriptions R6.2
    func testSamplingStopsAtTheCap() {
        var d = VideoDrawWatch(since: t0)
        for i in 0..<VideoDrawWatch.maxSamples { d.add(flat(10), at: at(Double(i))) }
        XCTAssertTrue(d.samplingGaveUp)
        XCTAssertFalse(d.wantsSample(at: at(100)))
    }

    // Spec: video-subscriptions R12.5
    func testReusedElementThatNeverDrawsIsReplaced() {
        var reused = VideoDrawWatch(since: t0, reused: true)
        for i in 0..<VideoDrawWatch.maxSamples { reused.add(flat(10), at: at(Double(i))) }
        XCTAssertTrue(reused.reusedButNotDrawing)
        var fresh = VideoDrawWatch(since: t0)
        for i in 0..<VideoDrawWatch.maxSamples { fresh.add(flat(10), at: at(Double(i))) }
        XCTAssertFalse(fresh.reusedButNotDrawing, "a new element is left to the refusal rules")
        var drew = VideoDrawWatch(since: t0, reused: true)
        drew.add(noisy(1), at: at(1))
        drew.add(noisy(2), at: at(2))
        drew.noteRefusal(at: at(3))
        for i in 0..<VideoDrawWatch.maxSamples { drew.add(flat(10), at: at(4 + Double(i))) }
        XCTAssertFalse(drew.reusedButNotDrawing, "it drew once after the move")
    }

    // Spec: video-subscriptions R6.3
    func testPresumedNeedsVideoAndQuietSeconds() {
        var d = VideoDrawWatch(since: t0)
        XCTAssertFalse(d.notePresumed(videoDataType: true, refusalPending: false, at: at(2)))
        XCTAssertFalse(d.notePresumed(videoDataType: false, refusalPending: false, at: at(5)))
        XCTAssertFalse(d.notePresumed(videoDataType: true, refusalPending: true, at: at(5)))
        d.noteRequest(at: at(4))
        XCTAssertFalse(d.notePresumed(videoDataType: true, refusalPending: false, at: at(6)))
        XCTAssertTrue(d.notePresumed(videoDataType: true, refusalPending: false, at: at(7)))
        XCTAssertFalse(d.notePresumed(videoDataType: true, refusalPending: false, at: at(8)), "once")
        XCTAssertEqual(d.timeToPresumed ?? -1, 7, accuracy: 0.001)
        XCTAssertNil(d.timeToFirstDrawing, "presumed is never drawing")
    }
}
