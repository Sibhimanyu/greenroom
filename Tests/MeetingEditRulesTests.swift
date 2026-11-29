import XCTest
@testable import GreenroomTests

final class MeetingEditRulesTests: XCTestCase {
    private let full: [String: Any] = [
        "join_url": "https://zoom.us/j/3542471135?pwd=abc",
        "password": "Room_42",
        "settings": [
            "waiting_room": false, "join_before_host": true, "mute_upon_entry": true,
            "host_video": true, "participant_video": false, "meeting_authentication": false,
        ] as [String: Any],
    ]

    // Spec: meeting-edit-sheets R2.1
    func testReadsTheInviteAndEverySetting() {
        let invite = MeetingInvite.read(full)
        XCTAssertEqual(invite.joinURL, "https://zoom.us/j/3542471135?pwd=abc")
        XCTAssertEqual(invite.passcode, "Room_42")
        XCTAssertTrue(invite.hasPasscode)
        let o = MeetingOptions.read(full)
        XCTAssertTrue(o.studentsJoinDirectly)
        XCTAssertTrue(o.joinBeforeHost)
        XCTAssertEqual(o.muteUponEntry, true)
        XCTAssertEqual(o.hostVideo, true)
        XCTAssertEqual(o.participantVideo, false)
        XCTAssertEqual(o.passcode, "", "the passcode field starts empty")
    }

    // Spec: meeting-edit-sheets R2.2
    func testMissingKeysReadAsOffAndNoPasscode() {
        let o = MeetingOptions.read([:])
        XCTAssertTrue(o.studentsJoinDirectly)
        XCTAssertFalse(o.joinBeforeHost)
        XCTAssertEqual(o.muteUponEntry, false)
        let invite = MeetingInvite.read([:])
        XCTAssertEqual(invite.joinURL, "")
        XCTAssertFalse(invite.hasPasscode)
        XCTAssertTrue(MeetingInvite.read(["settings": ["passcode": "ab"]]).hasPasscode)
        let encrypted = MeetingInvite.read(["encrypted_password": "xyz"])
        XCTAssertTrue(encrypted.hasPasscode)
        XCTAssertEqual(encrypted.passcode, "")
    }

    // Spec: meeting-edit-sheets R6.1
    func testPatchHoldsOnlyWhatChanged() throws {
        let original = MeetingOptions.read(full)
        XCTAssertTrue(original.patch(from: original).isEmpty)
        var edited = original
        edited.muteUponEntry = false
        let patch = edited.patch(from: original)
        XCTAssertEqual(Set(patch.keys), ["settings"])
        let settings = try XCTUnwrap(patch["settings"] as? [String: Any])
        XCTAssertEqual(Set(settings.keys), ["mute_upon_entry"])
        XCTAssertEqual(settings["mute_upon_entry"] as? Bool, false)
    }

    func testPatchPutsPasscodeAtTheTopAndOnlyWhenTyped() {
        let original = MeetingOptions.read(full)
        var edited = original
        edited.passcode = "abc123"
        let patch = edited.patch(from: original)
        XCTAssertEqual(patch["password"] as? String, "abc123")
        XCTAssertNil(patch["settings"], "no setting changed")
        XCTAssertNil(original.patch(from: original)["password"], "empty keeps it as is")
    }

    func testPatchWaitingRoomAndVideoKeys() throws {
        let original = MeetingOptions.read(full)
        var edited = original
        edited.studentsJoinDirectly = false
        edited.hostVideo = false
        edited.participantVideo = true
        let settings = try XCTUnwrap(edited.patch(from: original)["settings"] as? [String: Any])
        XCTAssertEqual(settings["waiting_room"] as? Bool, true)
        XCTAssertEqual(settings["host_video"] as? Bool, false)
        XCTAssertEqual(settings["participant_video"] as? Bool, true)
        // Waiting room on forces join-before-host off, and that is what is sent.
        XCTAssertEqual(settings["join_before_host"] as? Bool, false)
        XCTAssertNil(settings["mute_upon_entry"])
    }

    // Spec: meeting-edit-sheets R4.3
    func testJoinBeforeHostOnlyWithoutAWaitingRoom() {
        var o = MeetingOptions(joinBeforeHost: true)
        XCTAssertTrue(o.canJoinBeforeHost)
        XCTAssertTrue(o.effectiveJoinBeforeHost)
        o.studentsJoinDirectly = false
        XCTAssertFalse(o.canJoinBeforeHost)
        XCTAssertFalse(o.effectiveJoinBeforeHost)
    }

    // Spec: meeting-edit-sheets R7.1
    func testPasscodeValidation() {
        XCTAssertNil(MeetingEditRules.passcodeProblem(""))
        XCTAssertNil(MeetingEditRules.passcodeProblem("Ab1@-_*xyz"))
        XCTAssertEqual(MeetingEditRules.passcodeProblem("Ab1@-_*xyz1"), MeetingEditRules.passcodeProblemText)
        for bad in ["has space", "semi;colon", "dot.dot", "caf\u{E9}", "a#b", "\u{1F600}"] {
            XCTAssertEqual(MeetingEditRules.passcodeProblem(bad), MeetingEditRules.passcodeProblemText, bad)
        }
    }

    // Spec: meeting-edit-sheets R7.2
    func testWaitingRoomOffNeedsAPasscode() {
        let bare = MeetingInvite(joinURL: "u", passcode: "", hasPasscode: false, authenticatedOnly: false)
        var o = MeetingOptions()
        XCTAssertEqual(MeetingEditRules.waitingRoomRule(o, invite: bare), "Zoom needs a passcode or the waiting room. Add a passcode below.")
        XCTAssertNotNil(MeetingEditRules.blocker(o, invite: bare))
        o.passcode = "abc"
        XCTAssertNil(MeetingEditRules.waitingRoomRule(o, invite: bare))
        o.passcode = ""
        o.studentsJoinDirectly = false
        XCTAssertNil(MeetingEditRules.waitingRoomRule(o, invite: bare))
        o.studentsJoinDirectly = true
        let coded = MeetingInvite(joinURL: "u", passcode: "x", hasPasscode: true, authenticatedOnly: false)
        XCTAssertNil(MeetingEditRules.waitingRoomRule(o, invite: coded))
        let authed = MeetingInvite(joinURL: "u", passcode: "", hasPasscode: false, authenticatedOnly: true)
        XCTAssertNil(MeetingEditRules.waitingRoomRule(o, invite: authed))
        XCTAssertNil(MeetingEditRules.waitingRoomRule(o, invite: nil), "a new meeting keeps what create does today")
    }

    func testBlockerReportsABadPasscodeFirst() {
        var o = MeetingOptions()
        o.passcode = "no good!"
        XCTAssertEqual(MeetingEditRules.blocker(o, invite: nil), MeetingEditRules.passcodeProblemText)
    }

    // Spec: meeting-edit-sheets R6.3
    func testKeptNamesTheSettingsZoomIgnored() {
        let original = MeetingOptions.read(full)
        var asked = original
        asked.muteUponEntry = false
        asked.hostVideo = false
        asked.passcode = "newcode"
        let invite = MeetingInvite(joinURL: "u", passcode: "newcode", hasPasscode: true, authenticatedOnly: false)
        var now = original
        now.hostVideo = false
        XCTAssertEqual(MeetingEditRules.kept(asked: asked, original: original, now: now, invite: invite), [.muteUponEntry])
        now.muteUponEntry = false
        XCTAssertEqual(MeetingEditRules.kept(asked: asked, original: original, now: now, invite: invite), [])
        let old = MeetingInvite(joinURL: "u", passcode: "Room_42", hasPasscode: true, authenticatedOnly: false)
        XCTAssertEqual(MeetingEditRules.kept(asked: asked, original: original, now: now, invite: old), [.passcode])
    }

    func testKeptSentences() {
        XCTAssertNil(MeetingEditRules.keptSentence([], waitingRoom: nil))
        XCTAssertEqual(MeetingEditRules.keptSentence([.muteUponEntry], waitingRoom: nil),
                       "Zoom kept \u{201C}Mute people when they join\u{201D} as it was. Your Zoom account may lock it; check with your Zoom admin.")
        XCTAssertEqual(MeetingEditRules.keptSentence([.hostVideo, .participantVideo], waitingRoom: nil),
                       "Zoom kept these as they were: Your video on, Everyone\u{2019}s video on. Your Zoom account may lock them; check with your Zoom admin.")
        XCTAssertEqual(MeetingEditRules.keptSentence([.waitingRoom], waitingRoom: .keptOnNeedsPasscode),
                       PersonalRoomSettingsRules.sentence(.keptOnNeedsPasscode))
    }
}
