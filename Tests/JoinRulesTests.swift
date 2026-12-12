import XCTest

// Spec: studio-recording R17
final class JoinRulesTests: XCTestCase {

    // R17.2: the link
    func testEmptyFieldSaysNothingAndCannotJoin() {
        XCTAssertEqual(JoinRules.field(link: "  "), .empty)
        XCTAssertFalse(JoinRules.canJoin(link: "", busy: false))
        XCTAssertNil(JoinRules.message(link: ""))
    }

    func testBadLinkSaysTheExactSentenceAndJoinStaysOff() {
        XCTAssertEqual(JoinRules.field(link: "hello there"), .invalid)
        XCTAssertEqual(JoinRules.message(link: "hello there"), "That doesn\u{2019}t look like a Zoom meeting link.")
        XCTAssertFalse(JoinRules.canJoin(link: "hello there", busy: false))
    }

    func testLinkWithPasscodeIsReadyAndHidesThePasscodeField() {
        let link = "https://us02web.zoom.us/j/81234567890?pwd=abc123"
        XCTAssertEqual(JoinRules.field(link: link), .ready(number: "81234567890", passcode: "abc123"))
        XCTAssertFalse(JoinRules.showsPasscodeField(link: link))
        XCTAssertTrue(JoinRules.canJoin(link: link, busy: false))
    }

    func testNumberAloneNeedsAPasscodeFieldButJoinIsAllowed() {
        XCTAssertEqual(JoinRules.field(link: "812 3456 7890"), .ready(number: "81234567890", passcode: ""))
        XCTAssertTrue(JoinRules.showsPasscodeField(link: "812 3456 7890"))
        XCTAssertTrue(JoinRules.canJoin(link: "812 3456 7890", busy: false))
    }

    func testPasscodeFieldIsShownBeforeAnythingIsPasted() {
        XCTAssertTrue(JoinRules.showsPasscodeField(link: ""))
    }

    func testBusyBlocksJoin() {
        XCTAssertFalse(JoinRules.canJoin(link: "812 3456 7890", busy: true))
    }

    func testTypedPasscodeFillsInOnlyWhenTheLinkHasNone() {
        XCTAssertEqual(JoinRules.request(link: "812 3456 7890", typedPasscode: " 1234 ")?.passcode, "1234")
        let linked = "https://zoom.us/j/81234567890?pwd=abc"
        XCTAssertEqual(JoinRules.request(link: linked, typedPasscode: "zzz")?.passcode, "abc")
        XCTAssertEqual(JoinRules.request(link: linked, typedPasscode: "")?.number, "81234567890")
        XCTAssertNil(JoinRules.request(link: "nope", typedPasscode: ""))
    }

    // R17.4: Leave only leaves
    func testAJoinedMeetingIsAlwaysAParticipantForEnd() {
        XCTAssertEqual(LiveExit.meetingKind(createdHere: false, endsForAll: true, joinedByLink: true), .participant)
        XCTAssertEqual(LiveExit.meetingKind(createdHere: false, endsForAll: true), .host)
        XCTAssertEqual(LiveExit.meetingKind(createdHere: true, endsForAll: true), .host)
    }

    func testLeaveWordsForAJoin() {
        XCTAssertEqual(JoinRules.endWords(joinedByLink: true, hostNow: true), "Leave Meeting")
        XCTAssertEqual(JoinRules.endWords(joinedByLink: false, hostNow: true), "End Meeting for All")
        XCTAssertEqual(JoinRules.endWords(joinedByLink: false, hostNow: false), "Leave Meeting")
    }

    func testLeaveOnlyLeavesWhateverTheRole() {
        XCTAssertFalse(JoinRules.leaveEndsMeeting(joinedByLink: true, hostNow: true))
        XCTAssertTrue(JoinRules.leaveEndsMeeting(joinedByLink: false, hostNow: true))
        XCTAssertFalse(JoinRules.leaveEndsMeeting(joinedByLink: false, hostNow: false))
    }

    // R16.7 / R17.4: host-only controls
    func testHostOnlyControlsFollowTheLiveRole() {
        for control in JoinRules.HostOnly.allCases {
            XCTAssertFalse(JoinRules.available(control, hostOrCoHost: false), "\(control)")
            XCTAssertTrue(JoinRules.available(control, hostOrCoHost: true), "\(control)")
        }
        XCTAssertEqual(Set(JoinRules.HostOnly.allCases), [.waitingRoom, .muteOthers, .lockMeeting])
    }

    // R17.5: one plain sentence
    func testRefusalWords() {
        XCTAssertEqual(JoinRules.refusal("That meeting has already ended.", crossAccount: false),
                       "That meeting has already ended.")
        let external = JoinRules.refusal("whatever", crossAccount: true)
        XCTAssertEqual(external, "Zoom would not let this account join a meeting on another Zoom account.")
        XCTAssertFalse(external.contains("\n"))
    }

    // Spec: studio-recording R17.7: Join a meeting is hidden until the Marketplace approval; one switch brings it back.
    func testJoinEntryIsHiddenUntilZoomApproves() {
        XCTAssertFalse(JoinFeature.isEnabled)
        XCTAssertFalse(JoinFeature.showsHomeEntry)
    }
}
