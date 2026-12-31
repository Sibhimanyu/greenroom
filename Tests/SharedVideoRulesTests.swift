//
//  SharedVideoRulesTests.swift
//  GreenroomTests
//
//  The shared video follows the saved edit (docs/specs/workdrive-sharing.md SV1 to SV12): one video per burst of saves, only for
//  who may send, never over a recording, and nothing left behind.
//
import XCTest

final class SharedVideoRulesTests: XCTestCase {
    private typealias R = SharedVideoRules
    private let now = Date(timeIntervalSince1970: 1_000_000)

    private func facts(signedIn: Bool = true, hasSession: Bool = true, connection: ShareConnectionKind = .connected,
                       loaded: Bool = true, row: Bool = true, owner: Bool = true, canEdit: Bool = true,
                       grant: EditGrantState? = nil, ready: Bool = true) -> R.OfferFacts {
        R.OfferFacts(signedIn: signedIn, hasSession: hasSession, connection: connection, libraryLoaded: loaded, rowFound: row,
                     isOwner: owner, canEdit: canEdit, grant: grant.map { EditGrant(state: $0) }, copyReady: ready)
    }

    func testASecondSaveWithinTheWaitMakesOneVideoAndStartsTheWaitAgain() {
        var q = R.Queue()
        q.saved(folder: "/s", take: "/s/Take 1.mp4", versionID: "a", now: now)
        XCTAssertEqual(q.waitLeft("/s/Take 1.mp4", now: now), R.wait)
        q.saved(folder: "/s", take: "/s/Take 1.mp4", versionID: "b", now: now.addingTimeInterval(15))
        XCTAssertEqual(q.items.count, 1)
        XCTAssertEqual(q.owed("/s/Take 1.mp4")?.versionID, "b")
        XCTAssertEqual(q.waitLeft("/s/Take 1.mp4", now: now.addingTimeInterval(20)), 15)
        XCTAssertEqual(q.waitLeft("/s/Take 1.mp4", now: now.addingTimeInterval(36)), 0)
    }

    // SV13
    func testARecordingThatShowsChatGetsOneVideoAndAnotherOnlyWhenAMessageIsTakenOut() {
        var removed = TimelineEdits()
        let first = R.stamp(removed)
        XCTAssertTrue(R.recordingNeedsVideo(overlaysShow: true, hasSavedEdit: false, stamp: first, sent: nil))
        XCTAssertFalse(R.recordingNeedsVideo(overlaysShow: true, hasSavedEdit: false, stamp: first, sent: first))
        XCTAssertFalse(R.recordingNeedsVideo(overlaysShow: true, hasSavedEdit: true, stamp: first, sent: nil), "its edit has a video of its own")
        XCTAssertFalse(R.recordingNeedsVideo(overlaysShow: false, hasSavedEdit: false, stamp: first, sent: nil), "nothing to draw")
        removed.hide(entryID: "chat-1")
        XCTAssertTrue(R.recordingNeedsVideo(overlaysShow: true, hasSavedEdit: false, stamp: R.stamp(removed), sent: first))
        XCTAssertTrue(R.recordingNeedsVideo(overlaysShow: false, hasSavedEdit: false, stamp: R.stamp(removed), sent: first), "the last message went")
    }

    func testTheSettingIsAboutSavedEditsOnlyAndAnOlderQueueStillReads() throws {
        XCTAssertFalse(R.settingApplies(versionID: R.recordingID))
        XCTAssertTrue(R.settingApplies(versionID: "a"))
        XCTAssertNil(try JSONDecoder().decode(R.Queue.self, from: Data(#"{"items":[]}"#.utf8)).recorded)
    }

    func testEachTakeIsOwedOnItsOwnAndCancelDropsOne() {
        var q = R.Queue()
        q.saved(folder: "/s", take: "/s/Take 1.mp4", versionID: "a", now: now)
        q.saved(folder: "/s", take: "/s/Take 2.mp4", versionID: "b", now: now)
        q.drop("/s/Take 1.mp4")
        XCTAssertEqual(q.items.map(\.versionID), ["b"])
        XCTAssertNil(q.waitLeft("/s/Take 1.mp4", now: now))
    }

    func testWhatIsOwedSurvivesARestart() throws {
        var q = R.Queue()
        q.saved(folder: "/s", take: "/s/Take 1.mp4", versionID: "a", now: now)
        let back = try JSONDecoder().decode(R.Queue.self, from: JSONEncoder().encode(q))
        XCTAssertEqual(back, q)
        XCTAssertEqual(back.waitLeft("/s/Take 1.mp4", now: now.addingTimeInterval(3600)), 0)
    }

    func testNothingIsMadeOutsideTheCloudViewOnlyOrSignedOut() {
        XCTAssertEqual(R.offer(facts()), .yes)
        XCTAssertEqual(R.offer(facts(signedIn: false)), .no)
        XCTAssertEqual(R.offer(facts(hasSession: false)), .no)
        XCTAssertEqual(R.offer(facts(connection: .notConnected)), .no)
        XCTAssertEqual(R.offer(facts(row: false)), .no)
        XCTAssertEqual(R.offer(facts(ready: false)), .no, "not in the cloud yet")
        XCTAssertEqual(R.offer(facts(owner: false, canEdit: false)), .no, "view only")
        XCTAssertEqual(R.offer(facts(owner: false, grant: .refused)), .no)
        XCTAssertEqual(R.offer(facts(owner: false, grant: .active)), .yes)
    }

    func testAnUnansweredLibraryOrWorkDriveKeepsWhatIsOwed() {
        XCTAssertEqual(R.offer(facts(connection: .unknown)), .unknown)
        XCTAssertEqual(R.offer(facts(loaded: false, row: false)), .unknown)
        XCTAssertEqual(R.step(settingOn: true, offer: .unknown, busy: nil), .later)
    }

    func testARecordingAlwaysWins() {
        XCTAssertEqual(R.busy(recording: true, meeting: true, session: true), .recording)
        XCTAssertEqual(R.busy(recording: false, meeting: true, session: true), .meeting)
        XCTAssertEqual(R.busy(recording: false, meeting: false, session: true), .session)
        XCTAssertNil(R.busy(recording: false, meeting: false, session: false))
        XCTAssertEqual(R.step(settingOn: true, offer: .yes, busy: .recording), .hold("Waiting for the recording to finish"))
        XCTAssertEqual(R.step(settingOn: true, offer: .yes, busy: nil), .render)
        XCTAssertEqual(R.step(settingOn: true, offer: .no, busy: .recording), .drop)
        XCTAssertEqual(R.step(settingOn: false, offer: .yes, busy: nil), .drop)
    }

    func testAHeldRenderTakesNoPlaceInTheRenderLaneAndOnlyOneRendersAtATime() {
        var mine = JobItem(id: "a", kind: .sharedVideo, title: "S")
        mine.held = true
        let export = JobItem(id: "b", kind: .render, title: "S")
        XCTAssertEqual(JobQueueRules.toStart([mine, export]), ["b"])
        mine.held = false
        XCTAssertEqual(JobQueueRules.toStart([mine, export]), ["a"])
        var running = export
        running.state = .running
        XCTAssertEqual(JobQueueRules.toStart([mine, running]), [])
    }

    func testSuccessIsQuietAndAFailureSpeaks() {
        func told(_ outcome: JobOutcome) -> JobNoteDecision {
            JobNotificationRules.decide(kind: .renderUpload, outcome: outcome, alreadyNotified: false, appActive: false,
                                        viewingSession: false, quietSuccess: true)
        }
        XCTAssertEqual(told(.done), .none)
        XCTAssertEqual(told(.failed), .banner)
        XCTAssertEqual(JobKind.sharedVideo.activeVerb, "Updating the shared video")
    }

    func testLeftoversGoAndAWantedVideoKeepsItsTimeMap() {
        let names = ["a.mp4", "a.timemap.json", "b.mp4", "b.timemap.json"]
        XCTAssertEqual(R.leftovers(names: names, wanted: ["a.mp4"]), ["b.mp4", "b.timemap.json"])
        XCTAssertEqual(R.fileName(take: "/s/Take 1.mov", versionID: "v", token: "ab12"), "Take 1-v-ab12.mp4")
    }

    private func job(_ file: String, take: String?, folder: String = "/s") -> RenderUploadJob {
        var j = RenderUploadJob(sessionID: "1", folder: folder, file: file, title: "S", remoteName: file, size: 1)
        j.auto = take.map { RenderAuto(takeFile: $0, takeNo: 1) }
        return j
    }

    func testANewerVideoReplacesAWaitingOneAndFollowsOneThatIsGoing() {
        let newer = job("new.mp4", take: "Take 1.mp4")
        XCTAssertTrue(R.replaced(job("old.mp4", take: "Take 1.mp4"), by: newer, running: false))
        XCTAssertFalse(R.replaced(job("old.mp4", take: "Take 1.mp4"), by: newer, running: true))
        XCTAssertFalse(R.replaced(job("hand.mp4", take: nil), by: newer, running: false), "sent by hand")
        XCTAssertFalse(R.replaced(job("two.mp4", take: "Take 2.mp4"), by: newer, running: false))
        XCTAssertFalse(R.replaced(job("old.mp4", take: "Take 1.mp4", folder: "/t"), by: newer, running: false))
        XCTAssertFalse(R.replaced(newer, by: newer, running: false))
    }

    func testTheMarkTravelsWithTheRenderAndSurvivesARestart() throws {
        let j = job("v.mp4", take: "Take 1.mp4")
        XCTAssertEqual(try JSONDecoder().decode(RenderUploadJob.self, from: JSONEncoder().encode(j)), j)
        let fields = RenderExtras(auto: j.auto).fields
        XCTAssertEqual(fields["auto"] as? Bool, true)
        XCTAssertEqual(fields["takeFile"] as? String, "Take 1.mp4")
        XCTAssertEqual(fields["takeNo"] as? Int, 1)
        XCTAssertNil(RenderExtras().fields["auto"])
    }

    func testAnEditThatCannotBeDrawnWholeIsNotTriedAgainAtLaunch() {
        var q = R.Queue()
        q.saved(folder: "/s", take: "/s/Take 1.mp4", versionID: "a", now: now)
        q.setStopped("/s/Take 1.mp4", true)
        XCTAssertEqual(q.owed("/s/Take 1.mp4")?.stopped, true)
        q.saved(folder: "/s", take: "/s/Take 1.mp4", versionID: "b", now: now)
        XCTAssertNil(q.owed("/s/Take 1.mp4")?.stopped, "a new save starts again")
    }

    func testTheSettingIsOnUnlessTurnedOff() {
        XCTAssertTrue(R.isOn(stored: nil))
        XCTAssertFalse(R.isOn(stored: false))
    }
}
