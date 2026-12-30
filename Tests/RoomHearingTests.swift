import XCTest

/// What was heard, made into changes, without the model: names matched by our code, what is not there refused, what
/// was not said left alone; the word lists; and what of the model's answer is let in.
final class RoomHearingTests: XCTestCase {
    private var room: SavedRoom {
        var room = SavedRoom(name: "Studio")
        var setup = RoomSetup()
        setup.ownLayouts = [RoomOwnLayout(id: "lesson", name: "Lesson", parts: [
            RoomLayoutPart(id: "a", role: .screen, rect: .full, shape: .rectangle),
        ])]
        room.setup = setup
        return room
    }

    private var facts: RoomChangeFacts {
        var facts = RoomChangeFacts()
        facts.cameras = [.init(id: "cam1", name: "FaceTime HD Camera"), .init(id: "cam2", name: "Desk Camera"),
                         .init(id: "cam3", name: "Logitech C920")]
        facts.firstCamera = "cam1"
        facts.mics = [.init(id: "mic1", name: "MacBook Pro Microphone"), .init(id: "mic2", name: "AirPods Pro")]
        facts.alsoMics = [facts.mics[1]]
        return facts
    }

    private func heard(_ items: [(RoomHeard.Setting, String)]) -> RoomHeard {
        var heard = RoomHeard()
        for (setting, value) in items { heard.add(setting, value) }
        return heard
    }

    private func understood(_ sentence: String) -> RoomUnderstood {
        RoomMeaning.understand(RoomWordRules.heard(sentence, ownLayouts: ["Lesson"]), room, facts)
    }

    func testNothingHeardChangesNothing() {
        let out = RoomMeaning.understand(RoomHeard(), room, facts)
        XCTAssertEqual(out, RoomUnderstood())
    }

    func testDeviceNamesAreMatchedAgainstWhatIsThere() {
        XCTAssertEqual(RoomMeaning.device("use the logitech", facts.cameras), "cam3")
        XCTAssertEqual(RoomMeaning.device("the desk cam", facts.cameras), "cam2")
        XCTAssertEqual(RoomMeaning.device("airpods", facts.mics), "mic2")
        XCTAssertNil(RoomMeaning.device("the camera", facts.cameras))
        let out = RoomMeaning.understand(heard([(.microphone, "the yeti")]), room, facts)
        XCTAssertEqual(out.changes, [])
        XCTAssertEqual(out.unplaced.count, 1)
    }

    func testWhatIsNotThereIsNotDone() {
        let out = RoomMeaning.understand(heard([(.swapScreens, "on"), (.callSees, "corner")]), room, facts)
        XCTAssertEqual(out.changes, [])
        XCTAssertEqual(out.unplaced.count, 2)
    }

    func testAPartOnAScreenBringsTheScreen() {
        let out = RoomMeaning.understand(heard([(.audienceChat, "on")]), room, facts)
        XCTAssertEqual(out.changes, [.audiencePart(.chat, on: true), .screenUse(.audience, on: true)])
        XCTAssertEqual(out.said, [.audiencePart, .screenUse])
    }

    func testDeletingALayoutStaysToBeAskedAbout() {
        XCTAssertEqual(understood("delete the lesson layout").changes, [.deleteLayout("lesson")])
    }

    func testTheAudienceScreenAndTheRecordingCanBeEachOther() {
        for words in ["record what the audience sees", "record the audience screen"] {
            XCTAssertTrue(understood(words).changes.contains(.recordingLayout(.audience)), words)
            XCTAssertTrue(understood(words).changes.contains(.separateRecording(true)), words)
        }
        for words in ["show the recording on the audience screen", "show the audience the recording"] {
            XCTAssertTrue(understood(words).changes.contains(.audiencePart(.recording, on: true)), words)
        }
    }

    func testTheWordLists() {
        XCTAssertEqual(understood("blurr the bakground n turn on qestions").changes, [.background("blur"), .questions(true)])
        XCTAssertEqual(understood("countdown of 5 seconds before recording").changes, [.countdown(5)])
        XCTAssertEqual(understood("call this room Grade 9 Physics").changes, [.name("Grade 9 Physics")])
        XCTAssertEqual(understood("no audience screen, no questions").changes,
                       [.screenUse(.audience, on: false), .questions(false)])
        XCTAssertEqual(understood("what's the weather like today"), RoomUnderstood())
    }

    func testRoomsOwnPicturesByWhatIsInThem() {
        let asked: [(String, CameraBackgroundPreset)] = [
            ("put me in front of a bookshelf", .bookshelves), ("bookshelves behind me", .bookshelves),
            ("use a library background", .bookshelves), ("use the bookshelf picture", .bookshelves),
            ("make my background a green room", .greenroom), ("a wooden wall behind me", .wood),
            ("brick background please", .brick), ("sit me in front of a terracotta wall", .terracotta),
            ("a garden backdrop", .garden), ("put plants behind me", .plants),
            ("put me in the meeting room", .meeting), ("change my background to blue", .blue),
            ("change my background to brick", .brick), ("can i have a bookshelf behind me", .bookshelves),
        ]
        for (sentence, preset) in asked {
            XCTAssertEqual(RoomWordRules.heard(sentence)[.background], preset.rawValue, sentence)
        }
        // Named, not asked for; their own things; part of another word.
        for sentence in ["this is for my book club", "record the meeting room class", "show the brick diagram on the projector",
                         "i teach plant biology", "there is a bookshelf behind me", "keep my bookshelf in the background",
                         "no brick background", "a woodwind lesson behind me", "i have a green screen behind me",
                         "the blue team sits behind me"] {
            XCTAssertNil(RoomWordRules.heard(sentence)[.background], sentence)
        }
        XCTAssertEqual(RoomWordRules.heard("blur the plants behind me")[.background], "blur")
        XCTAssertEqual(understood("put me in front of a bookshelf").changes, [.background("bg-bookshelves")])
    }

    func testWhatIsNoSettingIsSaidBack() {
        for sentence in ["start recording now", "invite priya to the class", "delete this room", "make the video 4k"] {
            let out = understood(sentence)
            XCTAssertEqual(out.changes, [], sentence)
            XCTAssertEqual(out.unplaced.count, 1, sentence)
        }
    }

    func testAMadeLayoutIsChosenAndRecorded() {
        let out = understood("put me on the left and my screen on the right")
        XCTAssertEqual(out.said, [.makeLayout, .recordingLayout, .separateRecording])
    }

    func testTheModelIsNotBelievedAboutWhatWasNotSaid() {
        var model = heard([(.background, "blur"), (.questions, "on"), (.camera, "cameras")])
        model.layout = [.init(who: .me, at: .centre)]
        let checked = RoomHearing.grounded(model, "please let people ask questions")
        XCTAssertEqual(checked.items, [.init(setting: .questions, value: "on")])
        XCTAssertEqual(checked.layout, [])
    }

    func testTheListsComeFirstAndARefusalShutsTheModelOut() {
        let words = heard([(.background, "normal")])
        let model = heard([(.background, "blur"), (.questions, "on")])
        let both = RoomHearing.together(words, model, "no blur behind me, questions please")
        XCTAssertEqual(both[.background], "normal")
        XCTAssertEqual(both[.questions], "on")
        var refused = RoomHeard()
        refused.unplaced = ["no"]
        XCTAssertEqual(RoomHearing.together(refused, model, "start recording with questions"), refused)
    }
}
