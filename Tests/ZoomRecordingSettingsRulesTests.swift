import XCTest
@testable import GreenroomTests

final class ZoomRecordingSettingsRulesTests: XCTestCase {
    typealias Rules = ZoomRecordingSettingsRules
    typealias Model = ZoomRecordingSettingsModel

    private func json(_ object: [String: Any]) -> Data { try! JSONSerialization.data(withJSONObject: object) }
    private let full: [String: Any] = ["recording": [
        "local_recording": true,
        "recording_notification_for_zoom_client": ["play_voice_prompt": "Guest only", "ask_host_to_confirm": true],
    ] as [String: Any]]

    // Spec: zoom-recording-settings R1.2
    func testReadsBothFields() {
        let r = Rules.read(full)
        XCTAssertEqual(r.localRecording, true)
        XCTAssertEqual(r.voicePrompt, .guestOnly)
    }

    // Spec: zoom-recording-settings R1.2
    func testMissingFieldsAreUnknownNotOff() {
        XCTAssertEqual(Rules.read([:]), Rules.Reading(localRecording: nil, voicePrompt: nil))
        let onlyLocal = Rules.read(["recording": ["local_recording": false]])
        XCTAssertEqual(onlyLocal.localRecording, false)
        XCTAssertNil(onlyLocal.voicePrompt)
        let odd = Rules.read(["recording": ["recording_notification_for_zoom_client": ["play_voice_prompt": "Someone"]]])
        XCTAssertNil(odd.voicePrompt)
    }

    // Spec: zoom-recording-settings R4.1
    func testPatchBodyHoldsOnlyTheChangedField() {
        let a = Rules.patchBody(.localRecording(true)) as NSDictionary
        XCTAssertEqual(a, ["recording": ["local_recording": true]] as NSDictionary)
        let b = Rules.patchBody(.voicePrompt(.noOne)) as NSDictionary
        XCTAssertEqual(b, ["recording": ["recording_notification_for_zoom_client": ["play_voice_prompt": "No one"]]] as NSDictionary)
    }

    func testVoicePromptValuesAreZoomsOwnWords() {
        XCTAssertEqual(Rules.VoicePrompt.allCases.map(\.rawValue), ["All participants", "Guest only", "No one"])
    }

    // Spec: zoom-recording-settings R4.2, R4.3
    func testReadBackOutcome() {
        XCTAssertEqual(Rules.outcome(asked: .localRecording(true), after: .init(localRecording: true, voicePrompt: nil)), .saved)
        XCTAssertEqual(Rules.outcome(asked: .localRecording(true), after: .init(localRecording: false, voicePrompt: nil)), .keptAsWas)
        XCTAssertEqual(Rules.outcome(asked: .localRecording(true), after: .init(localRecording: nil, voicePrompt: nil)), .keptAsWas)
        XCTAssertEqual(Rules.outcome(asked: .voicePrompt(.noOne), after: .init(localRecording: nil, voicePrompt: .noOne)), .saved)
        XCTAssertEqual(Rules.outcome(asked: .voicePrompt(.noOne), after: .init(localRecording: nil, voicePrompt: .allParticipants)), .keptAsWas)
    }

    // Spec: zoom-recording-settings R1.1, R2.1
    func testInterpretsTheAnswers() {
        XCTAssertEqual(Rules.interpret(status: 200, body: json(full)), .reading(Rules.read(full)))
        let scope = json(["code": 4711, "message": "Invalid access token, does not contain scopes:[user:read:settings:admin]."])
        XCTAssertEqual(Rules.interpret(status: 400, body: scope), .missingPermission)
        XCTAssertEqual(Rules.interpret(status: 401, body: json(["message": "Invalid access token, does not contain scopes:[x]"])), .missingPermission)
        XCTAssertEqual(Rules.interpret(status: 500, body: json(["message": "Server trouble"])), .failed("Server trouble"))
        XCTAssertEqual(Rules.interpret(status: 200, body: Data("nope".utf8)), .failed(Rules.unreadable))
        XCTAssertEqual(Rules.writeResult(status: 204, body: Data()), .ok)
        XCTAssertEqual(Rules.writeResult(status: 400, body: scope), .missingPermission)
        XCTAssertEqual(Rules.writeResult(status: 400, body: json(["message": "No"])), .failed("No"))
    }

    // MARK: State machine (spec R5)

    private func ready(_ r: Rules.Reading = .init(localRecording: false, voicePrompt: .allParticipants)) -> Model {
        var m = Model()
        m.loadFinished(.reading(r))
        return m
    }

    // Spec: zoom-recording-settings R1.3, R5
    func testStartsLoadingWithControlsDisabled() {
        let m = Model()
        XCTAssertEqual(m.state, .loading)
        XCTAssertTrue(m.showsSpinner)
        XCTAssertFalse(m.controlsEnabled)
    }

    // Spec: zoom-recording-settings R5, R3.4
    func testLoadMoves() {
        var m = ready()
        XCTAssertEqual(m.state, .ready)
        XCTAssertTrue(m.controlsEnabled)
        XCTAssertFalse(m.showsSpinner)
        m.loadFinished(.missingPermission)
        XCTAssertEqual(m.state, .missingPermission)
        XCTAssertEqual(m.message, Rules.permissionLine)
        XCTAssertFalse(m.controlsEnabled)
        m.loadFinished(.failed("Zoom is down"))
        XCTAssertEqual(m.state, .failed("Zoom is down"))
        XCTAssertTrue(m.offersTryAgain)
        m.loadFinished(nil)
        XCTAssertEqual(m.state, .notConnected)
        XCTAssertEqual(m.message, Rules.notConnectedLine)
        var partial = Model()
        partial.loadFinished(.reading(.init(localRecording: true, voicePrompt: nil)))
        XCTAssertTrue(partial.localEnabled)
        XCTAssertFalse(partial.voiceEnabled)
    }

    // Spec: zoom-recording-settings R4.5
    func testAskingStartsSavingAndShowsTheAskedValue() {
        var m = ready()
        XCTAssertTrue(m.ask(.localRecording(true)))
        XCTAssertEqual(m.state, .saving(.localRecording(true)))
        XCTAssertTrue(m.showsSpinner)
        XCTAssertFalse(m.controlsEnabled)
        XCTAssertEqual(m.shownLocalRecording, true)
        XCTAssertFalse(m.ask(.voicePrompt(.noOne)), "no second save while one runs")
        var loading = Model()
        XCTAssertFalse(loading.ask(.localRecording(true)))
    }

    // Spec: zoom-recording-settings R4.2
    func testSavedGoesBackToReadyWithZoomsValue() {
        var m = ready()
        _ = m.ask(.localRecording(true))
        m.saveFinished(asked: .localRecording(true), write: .ok, readBack: .reading(.init(localRecording: true, voicePrompt: .allParticipants)))
        XCTAssertEqual(m.state, .ready)
        XCTAssertEqual(m.reading.localRecording, true)
        XCTAssertNil(m.message)
    }

    // Spec: zoom-recording-settings R4.3
    func testKeptShowsZoomsValueAndTheSentence() {
        var m = ready()
        _ = m.ask(.localRecording(true))
        m.saveFinished(asked: .localRecording(true), write: .ok, readBack: .reading(.init(localRecording: false, voicePrompt: .allParticipants)))
        XCTAssertEqual(m.state, .kept(Rules.keptSentence))
        XCTAssertEqual(m.reading.localRecording, false)
        XCTAssertEqual(m.message, Rules.keptSentence)
        XCTAssertTrue(m.controlsEnabled, "the person can try another value")
        XCTAssertTrue(m.ask(.localRecording(true)))
    }

    // Spec: zoom-recording-settings R4.4
    func testReadBackFailingSaysSoAndOffersTryAgain() {
        var m = ready()
        _ = m.ask(.localRecording(true))
        m.saveFinished(asked: .localRecording(true), write: .ok, readBack: .failed("x"))
        XCTAssertEqual(m.state, .failed(Rules.couldNotConfirm))
        XCTAssertTrue(m.offersTryAgain)
        var p = ready()
        _ = p.ask(.localRecording(true))
        p.saveFinished(asked: .localRecording(true), write: .ok, readBack: .missingPermission)
        XCTAssertEqual(p.state, .missingPermission)
    }

    // Spec: zoom-recording-settings R4.6, R2.1
    func testWriteFailures() {
        var m = ready()
        _ = m.ask(.voicePrompt(.noOne))
        m.saveFinished(asked: .voicePrompt(.noOne), write: .failed("Not allowed"), readBack: nil)
        XCTAssertEqual(m.state, .failed("Not allowed"))
        var p = ready()
        _ = p.ask(.voicePrompt(.noOne))
        p.saveFinished(asked: .voicePrompt(.noOne), write: .missingPermission, readBack: nil)
        XCTAssertEqual(p.state, .missingPermission)
    }

    // Spec: zoom-recording-settings R2.2
    func testPermissionButtonFollowsTheRoute() {
        XCTAssertEqual(Rules.permissionButton(ownApps: true), "Add permission")
        XCTAssertEqual(Rules.permissionButton(ownApps: false), "Open Zoom settings")
    }

    // Spec: zoom-recording-settings R3.1, R3.3
    func testWords() {
        XCTAssertEqual(Rules.groupTitle, "Zoom recording")
        XCTAssertEqual(Rules.groupCaption, "Your Zoom account\u{2019}s settings, the same as on zoom.us.")
        XCTAssertEqual(Rules.localCaption, "Needed to record the meeting\u{2019}s audio.")
    }

    // Spec: zoom-recording-settings R8. Owner, 2026-11-29: on is always better for Greenroom and off
    // gives nothing back, so there is no switch; Greenroom turns it on when the meeting's audio is wanted.
    func testTurnsLocalRecordingOnOnlyWhenOffAndTheMeetingsAudioIsWanted() {
        XCTAssertTrue(Rules.turnsOnLocalRecording(.init(localRecording: false, voicePrompt: nil), includeMeetingAudio: true))
        XCTAssertFalse(Rules.turnsOnLocalRecording(.init(localRecording: true, voicePrompt: nil), includeMeetingAudio: true))
        XCTAssertFalse(Rules.turnsOnLocalRecording(.init(localRecording: false, voicePrompt: nil), includeMeetingAudio: false))
        // Zoom did not say: never guess.
        XCTAssertFalse(Rules.turnsOnLocalRecording(.init(localRecording: nil, voicePrompt: nil), includeMeetingAudio: true))
    }

    // Spec: zoom-recording-settings R8.3
    func testLockedOffShowsOneLineWhileReady() {
        var m = ZoomRecordingSettingsModel()
        m.loadFinished(.reading(.init(localRecording: false, voicePrompt: .noOne)))
        XCTAssertNil(m.message)
        m.localLockedOff = true
        XCTAssertEqual(m.message, Rules.lockedOffSentence)
        XCTAssertTrue(Rules.lockedOffSentence.contains("Record to computer files"))
    }

    // Spec: zoom-recording-settings R6.1, R6.2, R6.3
    func testScopeListHasTheTwoSettingsScopes() {
        let read = ZoomScopes.scope(.settingsRead)
        XCTAssertEqual(read.name, "user:read:settings:admin")
        XCTAssertEqual(read.legacy, "user:read:admin")
        XCTAssertEqual(read.purpose, "Read your Zoom settings")
        let write = ZoomScopes.scope(.settingsUpdate)
        XCTAssertEqual(write.name, "user:update:settings:admin")
        XCTAssertEqual(write.legacy, "user:write:admin")
        XCTAssertEqual(write.purpose, "Change your Zoom settings")
        XCTAssertTrue(ZoomScopes.names.contains(read.name))
        XCTAssertTrue(ZoomScopes.names.contains(write.name))
        XCTAssertEqual(ZoomScopes.count, 10)
        XCTAssertEqual(ZoomScopes.countWord, "ten")
        XCTAssertFalse(ZoomScopes.missing(in: ["user:read:admin"]).contains { $0.key == .settingsRead })
        XCTAssertTrue(ZoomScopes.missing(in: []).contains { $0.key == .settingsUpdate })
        XCTAssertEqual(ZoomOAuth.settingsScopes, ["user:read:settings", "user:update:settings"])
        XCTAssertFalse(ZoomOAuth.requiredScopes.contains("user:update:settings"))
    }

    // Spec: zoom-recording-settings R7.1
    func testMeetingAudioRefusalPointsAtGreenroom() {
        XCTAssertEqual(MeetingAudioRefusal.notAllowed.sentence,
                       "Recording without the meeting\u{2019}s audio: Zoom didn\u{2019}t allow it. Turn on Record to computer files in Settings, Devices, Recording.")
    }
}
