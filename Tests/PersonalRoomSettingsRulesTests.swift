import XCTest
@testable import GreenroomTests

final class PersonalRoomSettingsRulesTests: XCTestCase {
    private let room = ZoomPersonalRoom(number: 3542471135, joinURL: "https://zoom.us/j/3542471135", hostName: "Host")
    private let meeting = ZoomServerToServerClient.ScheduledMeeting(
        id: 81234567890, topic: "Weekly", startTime: nil, isRecurring: false, joinURL: "https://zoom.us/j/81234567890")

    // Spec: personal-room-settings R4.1
    func testBodyHoldsOnlyTheWaitingRoom() throws {
        for value in [true, false] {
            let body = PersonalRoomSettingsRules.body(waitingRoom: value)
            XCTAssertEqual(Set(body.keys), ["settings"])
            let settings = try XCTUnwrap(body["settings"] as? [String: Any])
            XCTAssertEqual(Set(settings.keys), ["waiting_room"])
            XCTAssertEqual(settings["waiting_room"] as? Bool, value)
        }
    }

    // Spec: personal-room-settings R2.2
    func testReadsWaitingRoomAndMissingKeyIsOff() {
        XCTAssertTrue(PersonalRoomSettingsRules.read(["settings": ["waiting_room": true]]).waitingRoom)
        XCTAssertFalse(PersonalRoomSettingsRules.read(["settings": ["waiting_room": false]]).waitingRoom)
        XCTAssertFalse(PersonalRoomSettingsRules.read(["settings": [:] as [String: Any]]).waitingRoom)
        XCTAssertFalse(PersonalRoomSettingsRules.read([:]).waitingRoom)
    }

    // Spec: personal-room-settings R4.3 (reading table)
    func testReadsPasscodeFromAnyOfItsKeys() {
        XCTAssertTrue(PersonalRoomSettingsRules.read(["password": "abc123"]).hasPasscode)
        XCTAssertTrue(PersonalRoomSettingsRules.read(["encrypted_password": "xyz"]).hasPasscode)
        XCTAssertTrue(PersonalRoomSettingsRules.read(["settings": ["passcode": "abc"]]).hasPasscode)
        XCTAssertFalse(PersonalRoomSettingsRules.read(["password": ""]).hasPasscode)
        XCTAssertFalse(PersonalRoomSettingsRules.read([:]).hasPasscode)
    }

    func testReadsAuthenticatedOnly() {
        XCTAssertTrue(PersonalRoomSettingsRules.read(["settings": ["meeting_authentication": true]]).authenticatedOnly)
        XCTAssertFalse(PersonalRoomSettingsRules.read(["settings": ["meeting_authentication": false]]).authenticatedOnly)
        XCTAssertFalse(PersonalRoomSettingsRules.read([:]).authenticatedOnly)
    }

    // Spec: personal-room-settings R4.3
    func testSavedWhenReadBackMatches() {
        let on = PersonalRoomSettingsRules.Reading(waitingRoom: true, hasPasscode: false, authenticatedOnly: false)
        let off = PersonalRoomSettingsRules.Reading(waitingRoom: false, hasPasscode: false, authenticatedOnly: false)
        XCTAssertEqual(PersonalRoomSettingsRules.outcome(asked: true, after: on), .saved)
        XCTAssertEqual(PersonalRoomSettingsRules.outcome(asked: false, after: off), .saved)
    }

    func testKeptOnNeedsPasscodeOnlyWithNoPasscodeAndNoAuth() {
        let bare = PersonalRoomSettingsRules.Reading(waitingRoom: true, hasPasscode: false, authenticatedOnly: false)
        XCTAssertEqual(PersonalRoomSettingsRules.outcome(asked: false, after: bare), .keptOnNeedsPasscode)
        let withCode = PersonalRoomSettingsRules.Reading(waitingRoom: true, hasPasscode: true, authenticatedOnly: false)
        XCTAssertEqual(PersonalRoomSettingsRules.outcome(asked: false, after: withCode), .keptAsWas)
        let authed = PersonalRoomSettingsRules.Reading(waitingRoom: true, hasPasscode: false, authenticatedOnly: true)
        XCTAssertEqual(PersonalRoomSettingsRules.outcome(asked: false, after: authed), .keptAsWas)
    }

    func testKeptAsWasWhenOnWasIgnored() {
        let off = PersonalRoomSettingsRules.Reading(waitingRoom: false, hasPasscode: false, authenticatedOnly: false)
        XCTAssertEqual(PersonalRoomSettingsRules.outcome(asked: true, after: off), .keptAsWas)
    }

    // Spec: personal-room-settings R4.4
    func testSentences() {
        XCTAssertNil(PersonalRoomSettingsRules.sentence(.saved))
        XCTAssertEqual(PersonalRoomSettingsRules.sentence(.keptOnNeedsPasscode),
                       "Zoom kept the waiting room on: a room with no waiting room needs a passcode. Add one in Zoom (Personal Room settings), then try again.")
        XCTAssertEqual(PersonalRoomSettingsRules.sentence(.keptAsWas),
                       "Zoom kept this setting as it was. Your Zoom account may lock it; check with your Zoom admin.")
    }

    // Spec: personal-room-settings R1.1 to R1.4
    func testPencil() {
        let personal = ScheduledEntry.personalRoom(room)
        let scheduled = ScheduledEntry.meeting(meeting)
        var pencil = PersonalRoomSettingsRules.pencil(chosen: personal, isLive: false)
        XCTAssertTrue(pencil.enabled)
        XCTAssertEqual(pencil.help, "Personal room settings")
        pencil = PersonalRoomSettingsRules.pencil(chosen: scheduled, isLive: false)
        XCTAssertTrue(pencil.enabled)
        XCTAssertEqual(pencil.help, "Edit this meeting")
        pencil = PersonalRoomSettingsRules.pencil(chosen: nil, isLive: false)
        XCTAssertFalse(pencil.enabled)
        XCTAssertEqual(pencil.help, "Edit this meeting")
        for chosen in [personal, scheduled, nil] {
            XCTAssertFalse(PersonalRoomSettingsRules.pencil(chosen: chosen, isLive: true).enabled)
        }
    }
}
