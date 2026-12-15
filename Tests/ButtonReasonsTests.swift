import XCTest
import CoreGraphics

/// "A faded button says what is missing": each rule gives the sentence and the yes/no from one value.
final class ButtonReasonsTests: XCTestCase {
    private let R = ButtonReasons.self
    private let c = LayoutGeometry.cell
    private let screen = CGSize(width: 1440, height: 810)

    private func full() -> [UnitRect] { [UnitRect(x: 0, y: 0, w: 1, h: 1)] }

    // MARK: Add a window

    func testAnEmptyDisplayIsNotFull() {
        let kinds = LayoutGeometry.addableKinds(viewsEnabled: false)
        XCTAssertNil(R.addWindow(others: [], display: screen, kinds: kinds))
    }

    func testAWindowFillingTheDisplayMakesItFull() {
        let kinds = LayoutGeometry.addableKinds(viewsEnabled: true)
        XCTAssertEqual(R.addWindow(others: full(), display: screen, kinds: kinds), R.displayFull)
    }

    func testFullMeansNoSpotAtTheMinimumSizeNotNoSpotAtTheDefaultSize() {
        // Left half taken: the right half still fits a Chat at its minimum, so not full.
        let kinds = LayoutGeometry.addableKinds(viewsEnabled: false)
        let leftHalf = UnitRect(x: 0, y: 0, w: 0.5, h: 1)
        XCTAssertNil(R.addWindow(others: [leftHalf], display: screen, kinds: kinds))
        // Only a sliver (100 pt wide) left: nothing fits at its minimum.
        let sliver = UnitRect(x: 0, y: 0, w: 1 - 100.0 / 1440.0, h: 1)
        XCTAssertNotNil(R.addWindow(others: [sliver], display: screen, kinds: kinds))
    }

    func testTheReasonAndTheClickAgree() {
        // For every layout of one to three pieces, the button is faded exactly when placeNew finds no spot for any kind.
        let kinds = LayoutGeometry.addableKinds(viewsEnabled: true)
        let layouts: [[UnitRect]] = [
            [], [UnitRect(x: 0, y: 0, w: 0.5, h: 1)], [UnitRect(x: 0, y: 0, w: 1, h: 0.9)],
            [UnitRect(x: 0, y: 0, w: 0.9, h: 1), UnitRect(x: 0.9, y: 0, w: 0.1, h: 1)],
            [UnitRect(x: 0, y: 0, w: 1, h: 1)],
        ]
        for others in layouts {
            let canPlace = kinds.contains { LayoutGeometry.placeNew($0, avoiding: others, display: screen) != nil }
            XCTAssertEqual(R.addWindow(others: others, display: screen, kinds: kinds) == nil, canPlace, "\(others)")
        }
    }

    func testTheMeetingViewsAreOnlyCountedWhenTheyAreOn() {
        XCTAssertFalse(LayoutGeometry.addableKinds(viewsEnabled: false).contains { $0.view != nil })
        XCTAssertTrue(LayoutGeometry.addableKinds(viewsEnabled: true).contains { $0.view != nil })
    }

    // MARK: Start

    func testStartPhaseReasonsMatchCanStart() {
        for running in [false, true] { for scene in [false, true] { for stopping in [false, true] {
            let reason = R.startBlock(isRunning: running, sceneInUse: scene, isStopping: stopping)
            XCTAssertEqual(reason == nil, !running && !scene && !stopping)
        } } }
    }

    func testAnIdlePhaseHasNoStartReasonAndABusyOneHas() {
        XCTAssertNil(SessionPhase().startBlockReason)
        XCTAssertTrue(SessionPhase().canStart)
        var p = SessionPhase()
        p.apply(.meetingStartRequested)
        XCTAssertEqual(p.startBlockReason, R.sessionBusy)
        XCTAssertFalse(p.canStart)
    }

    func testStartNeedsAPickedMeetingInMyMeetings() {
        XCTAssertEqual(R.start(phaseBlock: nil, mode: .join, hostingReady: true, meetingDigits: 0), R.noMeetingPicked)
        XCTAssertEqual(R.start(phaseBlock: nil, mode: .join, hostingReady: true, meetingDigits: 8), R.noMeetingPicked)
        XCTAssertNil(R.start(phaseBlock: nil, mode: .join, hostingReady: true, meetingDigits: 9))
        XCTAssertNil(R.start(phaseBlock: nil, mode: .join, hostingReady: true, meetingDigits: 11))
    }

    func testNewMeetingNeedsZoomHostingAndRecordNeedsNothing() {
        XCTAssertEqual(R.start(phaseBlock: nil, mode: .create, hostingReady: false, meetingDigits: 0), R.zoomNotReady)
        XCTAssertNil(R.start(phaseBlock: nil, mode: .create, hostingReady: true, meetingDigits: 0))
        for mode in [MeetingMode.record, .stage] {
            XCTAssertNil(R.start(phaseBlock: nil, mode: mode, hostingReady: false, meetingDigits: 0))
        }
    }

    func testThePhaseReasonComesFirst() {
        XCTAssertEqual(R.start(phaseBlock: R.sessionBusy, mode: .join, hostingReady: false, meetingDigits: 0), R.sessionBusy)
    }

    // MARK: Forms

    func testSetUpForMeNamesTheMissingField() {
        XCTAssertEqual(R.setUpForMe(name: " ", email: "a@b.c"), "Add your name first.")
        XCTAssertEqual(R.setUpForMe(name: "Sam", email: "nope"), "Add your email first.")
        XCTAssertNil(R.setUpForMe(name: "Sam", email: "a@b.c"))
    }

    func testYouTubeUploadNamesTheFirstMissingThing() {
        XCTAssertEqual(R.youtubeUpload(title: "T", madeForKids: false, signedIn: false, uploading: false), "Sign in with Google first.")
        XCTAssertEqual(R.youtubeUpload(title: " ", madeForKids: false, signedIn: true, uploading: false), "Give the video a title first.")
        XCTAssertEqual(R.youtubeUpload(title: "T", madeForKids: nil, signedIn: true, uploading: false), "Answer \u{201C}Made for kids\u{201D} first.")
        XCTAssertNil(R.youtubeUpload(title: "T", madeForKids: true, signedIn: true, uploading: false))
        XCTAssertNotNil(R.youtubeUpload(title: "T", madeForKids: true, signedIn: true, uploading: true))
    }

    func testYouTubeReasonAgreesWithTheOldRule() {
        for title in ["", " ", "T"] { for kids in [nil, true, false] as [Bool?] { for signed in [false, true] {
            XCTAssertEqual(R.youtubeUpload(title: title, madeForKids: kids, signedIn: signed, uploading: false) == nil,
                           YouTubeUploadRules.canUpload(title: title, madeForKids: kids, signedIn: signed))
        } } }
    }

    func testPostNeedsALink() {
        XCTAssertEqual(R.postLink(link: "  ", posting: false), "Paste the link first.")
        XCTAssertNil(R.postLink(link: "https://x.y", posting: false))
        XCTAssertNotNil(R.postLink(link: "https://x.y", posting: true))
    }

    func testListeningAndPermissionReasons() {
        XCTAssertNotNil(R.startListening(inMeeting: true, ready: true, notReady: nil))
        XCTAssertEqual(R.startListening(inMeeting: false, ready: false, notReady: "Whisper not set up"), "Whisper not set up. Set it up above first.")
        XCTAssertNil(R.startListening(inMeeting: false, ready: true, notReady: nil))
        XCTAssertNotNil(R.continuePermission(allowed: false))
        XCTAssertNil(R.continuePermission(allowed: true))
        XCTAssertNotNil(R.permissionInMeeting(inMeeting: true))
        XCTAssertNil(R.permissionInMeeting(inMeeting: false))
    }

    func testNoReasonSaysClassOrIsJargon() {
        let all = [R.sessionBusy, R.sessionStopping, R.noMeetingPicked, R.zoomNotReady, R.displayFull]
        for s in all {
            XCTAssertFalse(s.lowercased().contains("class"))
            XCTAssertTrue(s.hasSuffix("."), s)
        }
    }
}
