import XCTest

/// Studio recording's pure rules: when it runs, names, tiers, bitrate, the
/// per-track frame/hold/card decision, the timeline and `people.json`.
final class PeopleRulesTests: XCTestCase {
    // MARK: Settings, tiers, bitrate

    func testRunsOnlyWithMeetingAudioSettingAndAMeeting() {
        // Spec: studio-recording R2.1
        XCTAssertTrue(PeopleRules.wantsPeople(meetingAudioWanted: true, saveEachPersonVideo: true, inMeeting: true))
        XCTAssertFalse(PeopleRules.wantsPeople(meetingAudioWanted: false, saveEachPersonVideo: true, inMeeting: true))
        XCTAssertFalse(PeopleRules.wantsPeople(meetingAudioWanted: true, saveEachPersonVideo: false, inMeeting: true))
        XCTAssertFalse(PeopleRules.wantsPeople(meetingAudioWanted: true, saveEachPersonVideo: true, inMeeting: false))
    }

    func testToggleFollowsMeetingAudio() {
        // Spec: studio-recording R1.2
        XCTAssertTrue(PeopleRules.showsToggle(includeMeetingAudio: true))
        XCTAssertFalse(PeopleRules.showsToggle(includeMeetingAudio: false))
    }

    func testTiersByCount() {
        // Spec: studio-recording R6.1, R6.2
        XCTAssertEqual(PeopleRules.tier(count: 0), .p720)
        XCTAssertEqual(PeopleRules.tier(count: 4), .p720)
        XCTAssertEqual(PeopleRules.tier(count: 5), .p360)
        XCTAssertEqual(PeopleRules.tier(count: 8), .p360)
        XCTAssertEqual(PeopleRules.shareTier, .p1080)
    }

    func testStartingNumbers() {
        // Spec: studio-recording R3.3, R4.3, R4.4, R6.3, R9.1
        XCTAssertEqual(PeopleRules.maxPeople, 8)
        XCTAssertEqual(PeopleRules.holdSeconds, 1)
        XCTAssertEqual(PeopleRules.cardIntervalSeconds, 1)
        XCTAssertEqual(PeopleRules.fragmentSeconds, 2)
        XCTAssertEqual(PeopleRules.retryLimit, 3)
        XCTAssertEqual(PeopleRules.retryWaitSeconds, 8)
    }

    func testBitrateScalesByPixelsWithFloorAndCap() {
        // Spec: studio-recording R5.1
        XCTAssertEqual(PeopleRules.bitrate(width: 1280, height: 720), 2_500_000)
        XCTAssertEqual(PeopleRules.bitrate(width: 640, height: 360), 625_000)
        XCTAssertEqual(PeopleRules.bitrate(width: 160, height: 90), 500_000)
        XCTAssertEqual(PeopleRules.bitrate(width: 1920, height: 1080), 5_625_000)
        XCTAssertEqual(PeopleRules.bitrate(width: 7680, height: 4320), 10_000_000)
        XCTAssertEqual(PeopleRules.bitrate(width: 0, height: 0), 500_000)
    }

    func testFolderAndShareNames() {
        // Spec: studio-recording "What a take leaves on disk"
        let take = URL(fileURLWithPath: "/tmp/Rec/2026-12-11 10-00-00.mp4")
        XCTAssertEqual(PeopleRules.folder(for: take).path, "/tmp/Rec/2026-12-11 10-00-00 people")
        XCTAssertEqual(PeopleRules.shareFileName, "share.mp4")
    }

    // MARK: Names

    func testNamesAreSafeUniqueAndMp4() {
        // Spec: studio-recording R3.4
        var namer = PeopleNamer()
        XCTAssertEqual(namer.claim(displayName: "Priya"), "Priya.mp4")
        XCTAssertEqual(namer.claim(displayName: "priya"), "priya (2).mp4")
        XCTAssertEqual(namer.claim(displayName: "A/B:C"), "A-B-C.mp4")
        XCTAssertEqual(namer.claim(displayName: "  "), "Guest.mp4")
    }

    func testShareNameIsReserved() {
        // Spec: studio-recording R3.4
        var namer = PeopleNamer()
        XCTAssertEqual(namer.claim(displayName: "Share"), "Share (2).mp4")
        XCTAssertEqual(namer.claim(displayName: "SHARE"), "SHARE (3).mp4")
    }

    // MARK: Frame gate

    func testFramesBeforeTheFirstFrameAreDropped() {
        // Spec: studio-recording R4.5
        var gate = PeopleFrameGate(takeStart: 100)
        XCTAssertEqual(gate.frame(at: 99.5), .drop)
        XCTAssertEqual(gate.tick(now: 99.9, cameraOn: true), .drop)
    }

    func testFramesAreWrittenOnTheTakeClock() {
        // Spec: studio-recording R4.1, R4.2
        var gate = PeopleFrameGate(takeStart: 100)
        XCTAssertEqual(gate.frame(at: 100.5), .write(at: 0.5))
        XCTAssertEqual(gate.frame(at: 100.75), .write(at: 0.75))
    }

    func testOutOfOrderFrameIsDropped() {
        // Spec: studio-recording R4.2
        var gate = PeopleFrameGate(takeStart: 0)
        _ = gate.frame(at: 2)
        XCTAssertEqual(gate.frame(at: 1.9), .drop)
    }

    func testCardUntilTheFirstFrameThenOncePerSecond() {
        // Spec: studio-recording R4.3
        var gate = PeopleFrameGate(takeStart: 0)
        XCTAssertEqual(gate.tick(now: 0, cameraOn: true), .card(at: 0))
        XCTAssertEqual(gate.tick(now: 0.5, cameraOn: true), .idle)
        XCTAssertEqual(gate.tick(now: 1.0, cameraOn: true), .card(at: 1))
    }

    func testCameraOffWritesACardOncePerSecond() {
        // Spec: studio-recording R4.3
        var gate = PeopleFrameGate(takeStart: 0)
        XCTAssertEqual(gate.frame(at: 3), .write(at: 3))
        XCTAssertEqual(gate.tick(now: 3.5, cameraOn: false), .idle)
        XCTAssertEqual(gate.tick(now: 4.0, cameraOn: false), .card(at: 4))
        XCTAssertEqual(gate.tick(now: 4.9, cameraOn: false), .idle)
        XCTAssertEqual(gate.tick(now: 5.0, cameraOn: false), .card(at: 5))
    }

    func testGapWithCameraOnHoldsTheLastFrame() {
        // Spec: studio-recording R4.4
        var gate = PeopleFrameGate(takeStart: 0)
        XCTAssertEqual(gate.frame(at: 1), .write(at: 1))
        XCTAssertEqual(gate.tick(now: 2.0, cameraOn: true), .idle)
        XCTAssertEqual(gate.tick(now: 2.1, cameraOn: true), .hold(at: 2.1))
        XCTAssertEqual(gate.tick(now: 2.5, cameraOn: true), .idle)
        XCTAssertEqual(gate.tick(now: 3.2, cameraOn: true), .hold(at: 3.2))
        XCTAssertEqual(gate.frame(at: 3.3), .write(at: 3.3))
    }

    func testCameraOffThenFrameWritesAgain() {
        // Spec: studio-recording R4.3
        var gate = PeopleFrameGate(takeStart: 0)
        XCTAssertEqual(gate.tick(now: 0, cameraOn: false), .card(at: 0))
        XCTAssertEqual(gate.frame(at: 0.4), .write(at: 0.4))
    }

    // MARK: Timeline

    func testTimelineRecordsSpansAndClosesAtTakeEnd() {
        // Spec: studio-recording R7.3, R8.1
        var timeline = PeopleTimeline()
        timeline.personAppeared(userID: 7, name: "Priya", file: "Priya.mp4", voiceFile: "Priya.m4a", atMs: 500)
        timeline.cameraOn(userID: 7, atMs: 500)
        timeline.cameraOff(userID: 7, atMs: 2_000)
        timeline.cameraOn(userID: 7, atMs: 3_000)
        timeline.cameraOn(userID: 7, atMs: 3_100)
        timeline.shareStarted(userID: 7, name: "Priya", atMs: 4_000)
        timeline.shareStarted(userID: 9, name: "Arun", atMs: 6_000)
        let doc = timeline.document(totalMs: 9_000)
        XCTAssertEqual(doc.people.count, 1)
        XCTAssertEqual(doc.people[0].firstSeenMs, 500)
        XCTAssertEqual(doc.people[0].voiceFile, "Priya.m4a")
        XCTAssertEqual(doc.people[0].cameraOn, [PeopleSpan(startMs: 500, endMs: 2_000), PeopleSpan(startMs: 3_000, endMs: 9_000)])
        XCTAssertEqual(doc.share.file, "share.mp4")
        XCTAssertEqual(doc.share.spans, [
            ShareSpan(userID: 7, name: "Priya", startMs: 4_000, endMs: 6_000),
            ShareSpan(userID: 9, name: "Arun", startMs: 6_000, endMs: 9_000),
        ])
    }

    func testShareEndAndEmptyShare() {
        // Spec: studio-recording R7.1, R7.3
        var timeline = PeopleTimeline()
        timeline.shareStarted(userID: 1, name: "A", atMs: 100)
        timeline.shareEnded(atMs: 400)
        timeline.shareEnded(atMs: 500)
        XCTAssertEqual(timeline.document(totalMs: 1_000).share.spans, [ShareSpan(userID: 1, name: "A", startMs: 100, endMs: 400)])
        XCTAssertTrue(PeopleTimeline().document(totalMs: 1_000).share.spans.isEmpty)
    }

    func testPersonWithNoCameraSpanStillListedOnlyWhenAppeared() {
        // Spec: studio-recording R3.1
        var timeline = PeopleTimeline()
        timeline.cameraOn(userID: 3, atMs: 10)
        XCTAssertTrue(timeline.document(totalMs: 100).people.isEmpty)
    }

    // MARK: Store

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("people-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testDocumentRoundTrips() throws {
        // Spec: studio-recording R8.1
        var timeline = PeopleTimeline()
        timeline.personAppeared(userID: 7, name: "Priya", file: "Priya.mp4", voiceFile: nil, atMs: 0)
        timeline.cameraOn(userID: 7, atMs: 0)
        let doc = timeline.document(totalMs: 1_000)
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertTrue(PeopleStore.save(doc, in: dir))
        XCTAssertEqual(PeopleStore.load(in: dir), doc)
        XCTAssertEqual(PeopleStore.decode(PeopleStore.encode(doc)!), doc)
    }

    func testLiveLinesRebuildTheDocument() throws {
        // Spec: studio-recording R8.2, R9.2
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = PeopleStore.liveURL(in: dir)
        let events: [PeopleEvent] = [
            .appeared(userID: 7, name: "Priya", file: "Priya.mp4", voiceFile: "Priya.m4a", atMs: 100),
            .cameraOn(userID: 7, atMs: 100),
            .cameraOff(userID: 7, atMs: 700),
            .cameraOn(userID: 7, atMs: 900),
            .shareStarted(userID: 7, name: "Priya", atMs: 1_000),
        ]
        for e in events { XCTAssertTrue(PeopleStore.appendLine(e, to: url)) }
        let lines = PeopleStore.readLines(at: url)
        XCTAssertEqual(lines.count, 5)
        var live = PeopleTimeline()
        for e in events { live.apply(e) }
        let rebuilt = PeopleStore.rebuild(fromLiveLines: lines, totalMs: 2_000)
        XCTAssertEqual(rebuilt, live.document(totalMs: 2_000))
        XCTAssertEqual(rebuilt?.people[0].cameraOn.last, PeopleSpan(startMs: 900, endMs: 2_000))
    }

    func testRebuildSkipsATornLastLine() {
        // Spec: studio-recording R9.2
        let good = String(data: try! JSONEncoder().encode(PeopleEvent.appeared(userID: 1, name: "A", file: "A.mp4", voiceFile: nil, atMs: 0)), encoding: .utf8)!
        let doc = PeopleStore.rebuild(fromLiveLines: [good, "{\"kind\":\"cam"], totalMs: 50)
        XCTAssertEqual(doc?.people.map(\.name), ["A"])
        XCTAssertNil(PeopleStore.rebuild(fromLiveLines: [], totalMs: 50))
    }
}
