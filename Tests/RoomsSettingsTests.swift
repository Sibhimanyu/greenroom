import XCTest

final class RoomsSettingsTests: XCTestCase {
    func testOldTabNamesLandOnTheirPart() {
        XCTAssertEqual(RoomsSettingsPart.of(tab: "cameraLook"), .background)
        XCTAssertEqual(RoomsSettingsPart.of(tab: "shortcuts"), .shortcuts)
        XCTAssertNil(RoomsSettingsPart.of(tab: "account"))
        XCTAssertNil(RoomsSettingsPart.of(tab: nil))
    }

    func testSpaceLine() {
        XCTAssertEqual(RoomsSettingsValues.spaceLine(freeBytes: 10_000_000_000, secondsLeft: 3 * 3600),
                       "10 GB left, about 3 hours of recording")
        XCTAssertEqual(RoomsSettingsValues.spaceLine(freeBytes: 3_000_000_000, secondsLeft: 20 * 60),
                       "3 GB left, about 20 minutes of recording")
        XCTAssertEqual(RoomsSettingsValues.spaceLine(freeBytes: 1_000_000_000, secondsLeft: 0),
                       "1 GB left, no room to record")
        XCTAssertEqual(RoomsSettingsValues.spaceLine(freeBytes: nil, secondsLeft: 0), "")
    }

    func testCountdownChoicesKeepASavedLength() {
        var values = RoomsSettingsValues()
        values.countdown = 7
        XCTAssertEqual(values.countdownChoices.map(\.name), ["Off", "3 seconds", "5 seconds", "7 seconds", "10 seconds"])
        XCTAssertEqual(values.countdownChoices.filter(\.isChosen).map(\.id), ["7"])
        XCTAssertEqual(RoomsSettingsValues.countdownName(0), "Off")
    }

    func testARoomTakeHasTheGuestEvenWithTheOldSwitchOff() {
        func plan(roomIsOpen: Bool) -> SoundRoutes.TakePlan {
            let sounds = RoomSessionRules.takeSounds(roomIsOpen: roomIsOpen, includeMeetingAudio: false, saveEachVoice: false)
            var facts = SoundRoutes.Facts()
            facts.meetingLive = true
            facts.includeMeetingAudio = sounds.meetingAudio
            facts.saveEachVoice = sounds.eachVoice
            return SoundRoutes.takePlan(facts)
        }
        XCTAssertTrue(plan(roomIsOpen: true).meetingAudio)
        XCTAssertTrue(plan(roomIsOpen: true).voices)
        XCTAssertFalse(plan(roomIsOpen: false).meetingAudio)
        XCTAssertFalse(plan(roomIsOpen: false).voices)
        let kept = RoomSessionRules.takeSounds(roomIsOpen: false, includeMeetingAudio: true, saveEachVoice: false)
        XCTAssertTrue(kept.meetingAudio)
        XCTAssertFalse(kept.eachVoice)
    }
}
