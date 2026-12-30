import AppKit
import XCTest

/// Greenroom Rooms: the switch, the saved room, and the sample states the screens are built on.
@MainActor final class RoomsTests: XCTestCase {

    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    // MARK: The switch

    /// A Release build is rooms with nothing stored (nobody updating has the key), and whatever is stored.
    func testAReleaseBuildIsAlwaysRooms() {
        XCTAssertTrue(RoomsSurface.decide(stored: nil, debug: false))
        XCTAssertTrue(RoomsSurface.decide(stored: false, debug: false))
        XCTAssertTrue(RoomsSurface.decide(stored: true, debug: false))
    }

    func testADevelopmentBuildCanStillShowTheOldScreens() {
        XCTAssertTrue(RoomsSurface.decide(stored: nil, debug: true))
        XCTAssertFalse(RoomsSurface.decide(stored: false, debug: true))
    }

    // MARK: The saved room

    func testSavedRoomSurvivesSavingAndLoading() throws {
        var room = SavedRoom(name: "Hall talk", tint: .honey)
        room.audienceScreen = .presenterLaptop
        room.questionsOn = true
        room.remotePeople = .walkIn
        room.layoutID = "side-by-side"
        room.cameraUID = "cam"
        room.micUID = "mic"
        room.keptPeople = [KeptPerson(id: UUID(), name: "Hall phone", kind: .phone)]
        room.displays = DisplaySetups(second: .peopleAndQuestions, third: .audienceScreen)
        room.appsToOpen = ["com.apple.iWork.Keynote"]
        room.recordOnOpen = true
        room.schedule = RoomSchedule(weekdays: [2, 3], hour: 9, minute: 30, date: Date(timeIntervalSince1970: 1_000))
        room.lastUsed = Date(timeIntervalSince1970: 2_000)
        room.sessionIDs = ["b", "a"]
        room.lastPeople = 4; room.lastAudience = 42; room.lastRemote = 2; room.lastShared = true
        let loaded = try JSONDecoder().decode(SavedRoom.self, from: JSONEncoder().encode(room))
        XCTAssertEqual(loaded, room)
    }

    func testARoomWithOnlyItsNameStillLoads() throws {
        let json = #"{"id":"00000000-0000-0000-0000-000000000001","name":"Your room"}"#
        let room = try JSONDecoder().decode(SavedRoom.self, from: Data(json.utf8))
        XCTAssertEqual(room.name, "Your room")
        XCTAssertEqual(room.remotePeople, .nobody)
        XCTAssertNil(room.audienceScreen)
    }

    // MARK: The sample states

    private func store(_ name: String) -> SampleRoomStore { SampleRoomStore(state: name) }

    /// plans/ is left out when the branch is published, so this runs where the plan is.
    func testEveryStateOfTheMockupsIsThereWithItsValues() throws {
        let url = root.appendingPathComponent("plans/rooms/states.json")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: url.path), "no plans/rooms/states.json")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let states = try XCTUnwrap(json["states"] as? [String: [String: Any]])
        let wanted = states.keys.filter { !$0.hasPrefix("case-") && $0 != "after-settings" }
        XCTAssertEqual(Set(wanted), Set(SampleState.names))
        for name in wanted {
            let sample = try XCTUnwrap(SampleState.named(name), name)
            let fields = Dictionary(uniqueKeysWithValues: Mirror(reflecting: sample).children.map { ($0.label ?? "", $0.value) })
            for (key, value) in states[name] ?? [:] {
                // The presenter’s code is now the Presenter page of Add people, not a sheet (day 23).
                if name == "room-laptop-screen", key == "sheet" { continue }
                let have = try XCTUnwrap(fields[key], "\(name): no field \(key)")
                XCTAssertEqual("\(have)".replacingOccurrences(of: "Optional(", with: "").replacingOccurrences(of: ")", with: ""),
                               (value as? [String]).map { "\($0)" } ?? "\(value)", "\(name).\(key)")
            }
        }
    }

    func testEveryStateDrawsSomethingAndHoldsAtMostOneProblem() {
        XCTAssertEqual(SampleState.names.count, 47)
        for name in SampleState.names {
            let store = store(name)
            switch store.page {
            case .rooms: XCTAssertNil(store.current, name)
            case .recordings: XCTAssertFalse(store.recordings.isEmpty, name)
            default:
                guard let model = store.current else { XCTFail("\(name): no room"); continue }
                XCTAssertLessThanOrEqual([model.problem != nil, model.notice != nil].filter { $0 }.count, 1, name)
            }
        }
    }

    func testPressesMoveBetweenStates() {
        let store = store("room-on-your-own")
        store.actions.record()
        XCTAssertTrue(store.current?.isRecording == true)
        store.actions.stop()
        XCTAssertNotNil(store.current?.justSaved)
        store.actions.showRooms()
        XCTAssertEqual(store.page, .rooms)
        store.open(store.list.next.room.id)
        XCTAssertEqual(store.current?.room.name, "Hall talk")
        store.actions.toggleAudienceScreen()
        XCTAssertEqual(store.current?.card, .audience)
        store.actions.audience.turnOn("lg")
        XCTAssertEqual(store.current?.audienceLine, "On")
        store.actions.audience.turnOff()
        store.actions.audience.closeCard()
        store.actions.chooseMic("shure")
        XCTAssertEqual(store.current?.micName, "Shure MV7")
    }

    // MARK: Words

    // A recording is a recording: nothing says session or counts takes ("take questions" is the verb).
    private let forbidden = #"\b(class|classes|mode|modes|studio|projector|sessions?|(a|this|the) take|takes \d|\d+ takes|\d+ recordings)\b"#

    private func strings(in value: Any) -> [String] {
        if let text = value as? String { return [text] }
        return Mirror(reflecting: value).children.flatMap { strings(in: $0.value) }
    }

    func testNoSampleSaysAForbiddenWord() {
        for name in SampleState.names {
            let store = store(name)
            var words = strings(in: store.list) + strings(in: store.roomRecordings) + strings(in: store.recordings)
            if let model = store.current {
                words += strings(in: model)
                words += [model.audienceLine, model.closeSheetTitle, model.closeSheetText]
                words += model.tabs.map(\.title)
                if let add = model.add { words.append(add.panel.title) }
            }
            for word in words {
                XCTAssertNil(word.range(of: forbidden, options: [.regularExpression, .caseInsensitive]), "\(name): \(word)")
            }
        }
    }

    func testNoWordOnARoomsScreenIsForbidden() throws {
        let folder = root.appendingPathComponent("App/UI/Rooms")
        let walk = try XCTUnwrap(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil))
        let literal = try NSRegularExpression(pattern: #""((?:[^"\\]|\\.)*)""#)
        var seen = 0
        // What people may type, never shown.
        let heard = ["RoomWordRules.swift", "RoomHearing.swift", "RoomSituations.swift",
                     "RoomLongText.swift", "RoomPartsRead.swift"]
        for case let url as URL in walk where url.pathExtension == "swift" && !heard.contains(url.lastPathComponent) {
            for line in try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")
            where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                for match in literal.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                    let text = String(line[Range(match.range(at: 1), in: line)!])
                    seen += 1
                    // A state's own name ("after-past-sessions") is not on a screen.
                    if text.range(of: #"^[a-z0-9]+(-[a-z0-9]+)+$"#, options: .regularExpression) != nil { continue }
                    XCTAssertNil(text.range(of: forbidden, options: [.regularExpression, .caseInsensitive]),
                                 "\(url.lastPathComponent): \(text)")
                }
            }
        }
        XCTAssertGreaterThan(seen, 100)
    }

    // MARK: Symbols

    func testEveryRoomsSymbolExists() throws {
        let source = try String(contentsOf: root.appendingPathComponent("App/UI/Rooms/Kit/RoomsIcons.swift"), encoding: .utf8)
        let block = try XCTUnwrap(source.components(separatedBy: "enum RoomsSymbol {").dropFirst().first?
            .components(separatedBy: "\n}").first)
        let names = block.components(separatedBy: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .flatMap { $0.components(separatedBy: "\"").enumerated().filter { $0.offset % 2 == 1 }.map(\.element) }
        XCTAssertGreaterThan(names.count, 30)
        for name in names where !name.hasPrefix("rooms.") {
            XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), name)
        }
    }

    /// One card beside the picture: what was asked for, else the door.
    func testTheCardBesideThePicture() {
        XCTAssertNil(store("room-on-your-own").current?.card)
        XCTAssertEqual(store("room-add-people").current?.card, .add)
        XCTAssertEqual(store("see-you").current?.card, .people)
        XCTAssertEqual(store("room-hall-with-questions").current?.card, .questions)
        var model = store("room-add-guest").current!
        model.knocks = [RoomKnock(id: "maya", name: "Maya", detail: "From your invite link")]
        XCTAssertEqual(model.card, .add, "what was asked for stays; the door waits as a pill")
        model.add = nil
        XCTAssertEqual(model.card, .knock)
        let shown = store("room-on-your-own")
        shown.actions.chooseTab(.people)
        XCTAssertEqual(shown.current?.card, .people)
        shown.actions.closeCard()
        XCTAssertNil(shown.current?.card)
    }

    /// Only your camera on its own is cropped to fill the window.
    func testOnlyACameraAloneIsCropped() {
        XCTAssertEqual(store("room-on-your-own").current?.fillsPicture, true)
        XCTAssertEqual(store("room-remote-people").current?.fillsPicture, false)
        XCTAssertEqual(store("room-hall-with-questions").current?.fillsPicture, false)
    }

    /// "What is being recorded?": the picture in words, and each sound really going in.
    func testWhatIsBeingRecordedInWords() {
        XCTAssertEqual(RoomRecordingRules.picture(.everyone, guests: ["Maya"]), "You and Maya")
        XCTAssertEqual(RoomRecordingRules.picture(.everyone, guests: ["Maya", "Omar"]), "You, Maya and Omar")
        XCTAssertEqual(RoomRecordingRules.picture(.everyone, guests: ["A", "B", "C", "D"]), "You, A and 3 others")
        XCTAssertEqual(RoomRecordingRules.picture(.screenAndPeople(screen: "Maya\u{2019}s screen"), guests: ["Maya"]),
                       "Maya\u{2019}s screen, with you and Maya")
        XCTAssertEqual(RoomRecordingRules.picture(.layout(nil), guests: []), "You")
        XCTAssertEqual(RoomRecordingRules.picture(.layout("You and screen"), guests: []), "You and screen")
        let lines = RoomRecordingRules.sounds(mic: .noPermission, muted: false, guests: ["Maya"],
                                              guestsRecorded: false, macSound: false, screenSound: nil)
        XCTAssertEqual(lines.map(\.missing), [true, true])
        XCTAssertEqual(lines.first?.text, "Your microphone is off: allow it in System Settings")
        XCTAssertEqual(RoomRecordingRules.sounds(mic: .recording(level: 0.5), muted: true, guests: [],
                                                 guestsRecorded: false, macSound: true, screenSound: nil).map(\.text),
                       ["You\u{2019}re muted", "This Mac\u{2019}s sound"])
        XCTAssertEqual(RoomsClock.mmss(12), "0:12")
        XCTAssertEqual(RoomsClock.mmss(4205), "1:10:05")
    }

    /// Recording, or counting down to it, the whole frame is shown: never cropped.
    func testARecordedPictureIsNeverCropped() {
        var model = store("room-on-your-own").current!
        XCTAssertTrue(model.fillsPicture)
        model.countdown = 3
        XCTAssertFalse(model.fillsPicture)
        XCTAssertTrue(model.framesRecording)
        XCTAssertEqual(store("room-recording").current?.fillsPicture, false)
    }
}

/// Step 13: while you share, the room is a bar.
final class RoomSharingTests: XCTestCase {
    func testSharingFoldsTheRoomAndStoppingBringsItBack() {
        var s = RoomSharing()
        XCTAssertFalse(s.follow(sharing: false, roomOpen: true))   // refused or cancelled: the room stays
        XCTAssertEqual(s.stand, .room)
        XCTAssertFalse(s.follow(sharing: true, roomOpen: true))
        XCTAssertEqual(s.stand, .bar)
        s.openRoom()
        XCTAssertFalse(s.follow(sharing: true, roomOpen: true))
        XCTAssertEqual(s.stand, .beside)   // stays open until folded
        s.fold()
        XCTAssertEqual(s.stand, .bar)
        s.youStopped()
        XCTAssertFalse(s.follow(sharing: false, roomOpen: true))
        XCTAssertEqual(s.stand, .room)
    }

    func testAShareThatEndsByItselfIsSaid() {
        var s = RoomSharing()
        _ = s.follow(sharing: true, roomOpen: true)
        XCTAssertTrue(s.follow(sharing: false, roomOpen: true))
        XCTAssertFalse(s.follow(sharing: false, roomOpen: true))
    }

    func testOneCardAtATimeTheDoorFirst() {
        var m = RoomModel(room: SavedRoom(name: "A"))
        XCTAssertNil(RoomBarCard.current(m, seenQuestions: []))
        m.problem = RoomProblem(kind: .offline, text: "Offline", button: "OK")
        m.knocks = [RoomKnock(id: "1", name: "Sam", detail: "Waiting")]
        XCTAssertEqual(RoomBarCard.current(m, seenQuestions: []), .door(m.knocks[0]))
        m.knocks = []
        XCTAssertEqual(RoomBarCard.current(m, seenQuestions: []), .problem("Offline", button: "OK"))
    }

    func testCardsOpenDownwardWhenThereIsNoRoomAbove() {
        let screen = CGRect(x: 0, y: 0, width: 1400, height: 900)
        let size = CGSize(width: 720, height: 600)
        let low = RoomBarPlacement.window(point: CGPoint(x: 700, y: 24), screen: screen, size: size, pill: 80, inset: 8)
        XCTAssertFalse(low.down)
        XCTAssertEqual(low.frame.minY, 24)
        let high = RoomBarPlacement.window(point: CGPoint(x: 700, y: 800), screen: screen, size: size, pill: 80, inset: 8)
        XCTAssertTrue(high.down)
        XCTAssertLessThanOrEqual(high.frame.maxY, 900)
        XCTAssertGreaterThanOrEqual(high.frame.minY, 0)
        XCTAssertEqual(high.frame.maxY - 16 - 80, 800, "the pill has not moved")
    }

    func testTheBarStaysWhereItWasPutAndOnTheScreen() {
        let screen = CGRect(x: 100, y: 0, width: 1000, height: 800)
        let bar = CGSize(width: 600, height: 80)
        XCTAssertEqual(RoomBarPlacement.point(saved: nil, screen: screen, bar: bar), CGPoint(x: 600, y: 24))
        let put = CGPoint(x: 700, y: 300)
        XCTAssertEqual(RoomBarPlacement.point(saved: RoomBarPlacement.saved(put, screen: screen), screen: screen, bar: bar), put)
        XCTAssertEqual(RoomBarPlacement.point(saved: CGPoint(x: 2, y: 2), screen: screen, bar: bar), CGPoint(x: 800, y: 720))
        XCTAssertEqual(RoomBarPlacement.display(roomOn: 2, laptop: 1, used: [3], present: [1, 2, 3]), 1)
        XCTAssertEqual(RoomBarPlacement.display(roomOn: 2, laptop: 1, used: [], present: [1, 2]), 2)
    }

    /// The display capture leaves every window of this app out except the ones let in by hand. In rooms one place
    /// lets a window in (a popped-out window's pill, `RoomFrost.swift`); the bar never is. A real share still has to
    /// confirm it.
    func testNothingPutsTheBarInTheCapture() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let capture = try String(contentsOf: root.appendingPathComponent("App/Stage/StageScreenSource.swift"), encoding: .utf8)
        XCTAssertTrue(capture.contains("excludingApplications: own + hidden + zoom, exceptingWindows: excepted"))
        XCTAssertTrue(capture.contains("content.windows.filter { state.windowNumbers.contains(Int($0.windowID)) }"))
        let rooms = root.appendingPathComponent("App/UI/Rooms")
        for case let file as URL in FileManager.default.enumerator(at: rooms, includingPropertiesForKeys: nil)! {
            guard file.pathExtension == "swift" else { continue }
            let text = try String(contentsOf: file, encoding: .utf8)
            if file.lastPathComponent != "RoomFrost.swift" {
                XCTAssertFalse(text.contains("ShareVisibleWindows.add"), file.lastPathComponent)
            }
            XCTAssertFalse(text.contains("WindowShareController("), file.lastPathComponent)
        }
    }
}
