import AVFoundation
import XCTest

/// Greenroom Rooms, one real room: the saved rooms, the settings a room holds and gives back, and the rules
/// behind a room opened with nobody else.
final class RoomLiveTests: XCTestCase {

    private var folder: URL!
    private var suite: String!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("rooms-\(UUID().uuidString)", isDirectory: true)
        suite = "rooms.test.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
        defaults.removePersistentDomain(forName: suite)
    }

    private func path(_ name: String) -> URL { folder.appendingPathComponent(name) }
    private func keptAside() throws -> Bool {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0.hasPrefix("rooms.kept-") }
    }
    private func damage(_ name: String) throws { try Data("not a file of rooms".utf8).write(to: path(name)) }

    // MARK: The room file

    func testANewInstallGetsOneRoomOnTheMacsOwnDevices() {
        let library = RoomLibrary(folder: folder)
        XCTAssertEqual(library.rooms.map(\.name), ["My room"])
        XCTAssertNil(library.rooms[0].cameraUID)
        XCTAssertNil(library.rooms[0].micUID)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path("rooms.json").path))
        XCTAssertEqual(RoomLibrary(folder: folder).rooms, library.rooms)
    }

    func testTheFirstRoomIsNamedForThePerson() {
        XCTAssertEqual(RoomLibrary.firstRoomName(account: "Maya Iyer", user: "Ravi K"), "Maya\u{2019}s room")
        XCTAssertEqual(RoomLibrary.firstRoomName(account: nil, user: "Ravi K"), "Ravi\u{2019}s room")
        XCTAssertEqual(RoomLibrary.firstRoomName(account: "a@b.com", user: ""), "My room")
        XCTAssertEqual(RoomLibrary.firstRoomName(), "My room")
    }

    func testRoomsSurviveAndKeepTheirChanges() {
        var library = RoomLibrary(folder: folder)
        let room = library.add(name: "Hall talk")
        library.update(room.id) { $0.layoutID = "side-by-side"; $0.recordOnOpen = true }
        XCTAssertEqual(RoomLibrary(folder: folder).room(room.id)?.layoutID, "side-by-side")
        XCTAssertEqual(RoomLibrary(folder: folder).room(room.id)?.recordOnOpen, true)
    }

    func testADamagedFileIsReadFromTheBackupAndKeptAside() throws {
        var library = RoomLibrary(folder: folder)
        library.add(name: "Second")
        library.add(name: "Third")          // the backup now holds two rooms
        try damage("rooms.json")
        var again = RoomLibrary(folder: folder)
        XCTAssertEqual(again.rooms.map(\.name), ["My room", "Second"])
        again.add(name: "Fourth")
        XCTAssertTrue(try keptAside())
        XCTAssertEqual(RoomLibrary(folder: folder).rooms.map(\.name), ["My room", "Second", "Fourth"])
    }

    func testBothFilesDamagedStartsAgainAndKeepsTheDamagedOne() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try damage("rooms.json")
        try damage("rooms.backup.json")
        XCTAssertEqual(RoomLibrary(folder: folder).rooms.map(\.name), ["My room"])
        XCTAssertTrue(try keptAside())
    }

    func testADuplicateHasNoSessionsAndTheOwnRoomIsLeft() {
        var library = RoomLibrary(folder: folder)
        let first = library.rooms[0].id
        library.update(first) { $0.sessionIDs = ["a"]; $0.lastUsed = Date() }
        let copy = library.duplicate(first)
        XCTAssertEqual(copy?.name, "My room copy")
        XCTAssertEqual(copy?.sessionIDs, [])
        XCTAssertNil(copy?.lastUsed)
        library.delete(first)
        library.delete(copy!.id)
        XCTAssertEqual(library.rooms.map(\.id), [first])
    }

    func testTheListPutsTheLastUsedRoomLarge() {
        var library = RoomLibrary(folder: folder)
        XCTAssertTrue(library.list.isFirstTime)
        let second = library.add(name: "Second")
        library.update(second.id) { $0.lastUsed = Date() }
        XCTAssertEqual(library.list.next.room.name, "Second")
        XCTAssertEqual(library.list.cards.map(\.line), ["Your own room"])
        XCTAssertFalse(library.list.isFirstTime)
    }

    // MARK: The settings a room holds

    /// What the app does: hold, change, say it was the room that changed it.
    private func roomSets(_ value: String, _ key: String) {
        defaults.set(value, forKey: key)
        RoomSettingsSnapshot.mark([key], in: defaults)
    }

    func testSettingsComeBackAsTheyWereIncludingKeysThatHadNoValue() {
        defaults.set("record", forKey: "meetingMode")
        RoomSettingsSnapshot.hold(in: defaults)
        roomSets("stage", "meetingMode")
        roomSets("Hall talk", "className")
        RoomSettingsSnapshot.restoreAtLaunch(defaults)
        XCTAssertEqual(defaults.string(forKey: "meetingMode"), "record")
        XCTAssertNil(defaults.object(forKey: "className"))
        XCTAssertFalse(RoomSettingsSnapshot.isHolding(in: defaults))
    }

    func testWhatThePersonChangedWhileTheRoomWasOpenStays() {
        defaults.set("built-in", forKey: "micDeviceUID")
        defaults.set("record", forKey: "meetingMode")
        RoomSettingsSnapshot.hold(in: defaults)
        roomSets("stage", "meetingMode")
        roomSets("room-mic", "micDeviceUID")
        defaults.set("chosen-in-settings", forKey: "micDeviceUID")
        defaults.set("changed-only-in-settings", forKey: "camera2UID")
        RoomSettingsSnapshot.restoreAtLaunch(defaults)
        XCTAssertEqual(defaults.string(forKey: "micDeviceUID"), "chosen-in-settings")
        XCTAssertEqual(defaults.string(forKey: "camera2UID"), "changed-only-in-settings")
        XCTAssertEqual(defaults.string(forKey: "meetingMode"), "record")
    }

    func testTheSameValueSavedInAnotherOrderStillCountsAsTheRooms() {
        RoomSettingsSnapshot.hold(in: defaults)
        defaults.set(Data(#"{"a":1,"b":2}"#.utf8), forKey: "stageLayoutState")
        RoomSettingsSnapshot.mark(["stageLayoutState"], in: defaults)
        defaults.set(Data(#"{"b":2,"a":1}"#.utf8), forKey: "stageLayoutState")
        RoomSettingsSnapshot.restoreAtLaunch(defaults)
        XCTAssertNil(defaults.object(forKey: "stageLayoutState"))
    }

    func testARoomThatNeverGaveThemBackKeepsTheFirstOnes() {
        defaults.set("record", forKey: "meetingMode")
        RoomSettingsSnapshot.hold(in: defaults)
        roomSets("stage", "meetingMode")
        RoomSettingsSnapshot.hold(in: defaults)     // the next room, after a crash
        roomSets("stage", "meetingMode")
        RoomSettingsSnapshot.restoreAtLaunch(defaults)
        XCTAssertEqual(defaults.string(forKey: "meetingMode"), "record")
    }

    func testAtLaunchWithNothingHeldNothingIsTouched() {
        defaults.set("stage", forKey: "meetingMode")
        RoomSettingsSnapshot.restoreAtLaunch(defaults)
        XCTAssertEqual(defaults.string(forKey: "meetingMode"), "stage")
    }

    func testTheHeldKeysAreTheAppsOwn() {
        for key in [SavedSettings.meetingMode.info.key, SavedSettings.className.info.key, SavedSettings.micDeviceUID.info.key,
                    SavedSettings.stageLayoutState.info.key, SavedSettings.camera2UID.info.key,
                    SavedSettings.cameraArrangement.info.key, CameraDirectorSettings.key,
                    MeetingSetupStore.cameraStateKey, LayoutCamera.shareDefaultsKey] {
            XCTAssertTrue(RoomSettingsSnapshot.keys.contains(key), key)
        }
    }

    // MARK: A room with nobody else

    func testARoomStartsNoStageServicesQuestionsOrFolder() {
        XCTAssertFalse(RoomSessionRules.entersStageServices(roomIsOpen: true))
        XCTAssertFalse(RoomSessionRules.opensSessionWhenUp(stage: true, roomIsOpen: true))
        XCTAssertFalse(RoomSessionRules.stageWantsDeviceServer(stageMode: true, roomsInterface: true, stageServicesUp: false))
    }

    func testTodaysStageIsUnchanged() {
        XCTAssertTrue(RoomSessionRules.entersStageServices(roomIsOpen: false))
        XCTAssertTrue(RoomSessionRules.opensSessionWhenUp(stage: true, roomIsOpen: false))
        for up in [false, true] {
            for mode in [false, true] {
                XCTAssertEqual(RoomSessionRules.stageWantsDeviceServer(stageMode: mode, roomsInterface: false, stageServicesUp: up), mode || up)
            }
        }
    }

    // MARK: The window, deleting and the countdown

    func testClosingTheWindowClosesAsksOrCarriesOn() {
        typealias R = RoomSessionRules
        XCTAssertEqual(R.closingWindow(roomIsOpen: true, recording: false, countdown: false, takeStarting: false), .closeRoom)
        XCTAssertEqual(R.closingWindow(roomIsOpen: true, recording: true, countdown: false, takeStarting: false), .carryOn)
        XCTAssertEqual(R.closingWindow(roomIsOpen: true, recording: false, countdown: true, takeStarting: false), .carryOn)
        XCTAssertEqual(R.closingWindow(roomIsOpen: true, recording: true, countdown: false, takeStarting: false, remoteHere: true), .ask)
        XCTAssertEqual(R.closingWindow(roomIsOpen: false, recording: false, countdown: false, takeStarting: false), .carryOn)
    }

    func testARoomsSessionCanBeDeletedUnlessItIsBeingWrittenOrSent() {
        XCTAssertTrue(RoomSessionRules.mayDeleteSession(held: true, roomIsOpen: true, busy: false, uploading: false))
        XCTAssertFalse(RoomSessionRules.mayDeleteSession(held: true, roomIsOpen: true, busy: true, uploading: false))
        XCTAssertFalse(RoomSessionRules.mayDeleteSession(held: true, roomIsOpen: false, busy: false, uploading: false))
        XCTAssertFalse(RoomSessionRules.mayDeleteSession(held: false, roomIsOpen: true, busy: true, uploading: true))
        XCTAssertTrue(RoomSessionRules.mayDeleteSession(held: false, roomIsOpen: true, busy: true, uploading: false))
    }

    func testTheCountdownKeepsItsLength() {
        let off = RoomSessionRules.countdownToggled(seconds: 10, remembered: nil)
        XCTAssertEqual(off.seconds, 0)
        XCTAssertEqual(RoomSessionRules.countdownToggled(seconds: 0, remembered: off.remembered).seconds, 10)
        XCTAssertEqual(RoomSessionRules.countdownToggled(seconds: 0, remembered: nil).seconds, 3)
        var library = RoomLibrary(folder: folder)
        library.countdownLength = 10
        XCTAssertEqual(RoomLibrary(folder: folder).countdownLength, 10)
    }

    // MARK: Other people in a room

    func testNothingStartsUntilItIsAskedFor() {
        XCTAssertFalse(RoomPeopleRules.deviceServerRuns(askedInRoom: false, pairing: false))
        XCTAssertTrue(RoomPeopleRules.deviceServerRuns(askedInRoom: true, pairing: false))
        XCTAssertFalse(RoomPeopleRules.opensQuestionsAtRecord(questionsOn: false, signedIn: true))
        XCTAssertFalse(RoomPeopleRules.opensQuestionsAtRecord(questionsOn: true, signedIn: false))
        XCTAssertTrue(RoomPeopleRules.opensQuestionsAtRecord(questionsOn: true, signedIn: true))
    }

    func testQuestionsCloseAtStopUnlessSomeoneDependsOnTheirCodes() {
        XCTAssertTrue(RoomPeopleRules.closesQuestionsAtStop(laptopAsked: false, crewAsked: false))
        XCTAssertFalse(RoomPeopleRules.closesQuestionsAtStop(laptopAsked: true, crewAsked: false))
        XCTAssertFalse(RoomPeopleRules.closesQuestionsAtStop(laptopAsked: false, crewAsked: true))
    }

    func testAnAudienceThatHasTheCodeIsSaidToBeAbleToAskWhileTheSessionIsKept() {
        XCTAssertTrue(RoomPeopleRules.audienceCanStillAsk(hadTheCode: true, sessionOpen: true, recording: false, questionsOn: true))
        XCTAssertTrue(RoomPeopleRules.audienceCanStillAsk(hadTheCode: true, sessionOpen: true, recording: true, questionsOn: false))
        XCTAssertFalse(RoomPeopleRules.audienceCanStillAsk(hadTheCode: true, sessionOpen: true, recording: true, questionsOn: true))
        XCTAssertFalse(RoomPeopleRules.audienceCanStillAsk(hadTheCode: false, sessionOpen: true, recording: false, questionsOn: false))
        XCTAssertFalse(RoomPeopleRules.audienceCanStillAsk(hadTheCode: true, sessionOpen: false, recording: false, questionsOn: true))
    }

    func testALaptopGetsTheScreenBackOnlyIfItIsTheSameOneAndQuick() {
        XCTAssertTrue(RoomPeopleRules.restoresShare(lost: "Maya", returned: "Maya", secondsAgo: 59))
        XCTAssertFalse(RoomPeopleRules.restoresShare(lost: "Maya", returned: "Maya", secondsAgo: 61))
        XCTAssertFalse(RoomPeopleRules.restoresShare(lost: "Maya", returned: "Ravi", secondsAgo: 5))
        XCTAssertFalse(RoomPeopleRules.restoresShare(lost: "", returned: "", secondsAgo: 5))
    }

    // MARK: Remote people

    func testAGuestComesIntoTheOpenRoom() {
        typealias R = RoomPeopleRules
        func guest(isCall: Bool = false, ready: Bool = true, recording: Bool = false, whileRecording: Bool = false) -> R.Guest {
            R.guest(isCall: isCall, accountReady: ready, recording: recording, addsWhileRecording: whileRecording)
        }
        XCTAssertEqual(guest(), .add)
        XCTAssertEqual(guest(ready: false), .needsAccount)
        XCTAssertEqual(guest(recording: true), .blocked("Stop recording to add a participant."))
        XCTAssertEqual(guest(recording: true, whileRecording: true), .add)
        XCTAssertEqual(guest(isCall: true, recording: true), .link)
    }

    func testRemotePeopleKeepACallFromClosingUnasked() {
        XCTAssertTrue(RoomSessionRules.quitIsAsked(live: true, roomIsOpen: true, rolling: false, remoteHere: true))
        XCTAssertEqual(RoomSessionRules.closingWindow(roomIsOpen: true, recording: false, countdown: false,
                                                      takeStarting: false, remoteHere: true), .ask)
    }

    func testCameraOffInARoomClosesTheCamera() {
        XCTAssertFalse(RoomSessionRules.keepsCameraOpen(roomIsOpen: true, cameraRuns: false))
        XCTAssertTrue(RoomSessionRules.keepsCameraOpen(roomIsOpen: true, cameraRuns: true))
        XCTAssertTrue(RoomSessionRules.keepsCameraOpen(roomIsOpen: false, cameraRuns: false))
    }

    func testNothingNamingTheCallsServiceIsShownWhileARoomIsOpen() {
        defer { RoomQuiet.roomIsOpen = false }
        RoomQuiet.roomIsOpen = true
        XCTAssertTrue(RoomQuiet.drops("Connecting to Zoom\u{2026}", nil))
        XCTAssertTrue(RoomQuiet.drops("Problem", "zoom said no"))
        XCTAssertFalse(RoomQuiet.drops("Recording saved", "In Documents."))
        RoomQuiet.roomIsOpen = false
        XCTAssertFalse(RoomQuiet.drops("Connecting to Zoom\u{2026}", nil))
    }

    /// The name is said where the account is connected (the button, its page and its errors), where a participant is added, and nowhere else.
    func testTheCallsServiceIsNamedOnlyWhereItsAccountIsConnected() throws {
        let allowed: [String: Set<String>] = [
            "AddPeoplePanel.swift": ["Connect your Zoom account"],
            "RoomsSettingsView.swift": [
                "Connect your Zoom account", "Change the connected Zoom account",
                "Your Zoom account is connected. You let each person in.",
                "Sign in to Greenroom first, then connect your Zoom account.",
                "Connect your Zoom account once, in your browser.",
            ],
            "RoomJoiningRules.swift": ["Connect your Zoom account"],
            // The setup\u{2019}s own page, offered only once other people\u{2019}s accounts can sign in (`ZoomSignInAvailability`).
            "RoomsSetupFlow.swift": ["Zoom", "Connect your Zoom account", "Your Zoom account is connected."],
            // Adding a participant: they join in Zoom, and the page says so.
            "RoomHelperRules.swift": [
                "Zoom participant", "Invite a Zoom participant", "Joins in Zoom: talk, camera or share.",
                "They join in Zoom, and you let them in.",
            ],
            // Day 29, agreed: whose time limit ended the call, the warning before it and the line that tells people.
            "RoomCallEndRules.swift": [
                "Zoom\\u{2019}s free time limit ended the call. The room is still open.",
                "Zoom\\u{2019}s free time limit ended it.",
                "Zoom\\u{2019}s free plan ends this call in \\(time(left)).",
                "Zoom will end this call in \\(time(left)). Open the same link to join again: \\(link)",
            ],
            // Day 29, agreed: the mark that opens the room\u{2019}s call, its card and its row in More.
            "RoomCallStatus.swift": [
                "Zoom call",
                "Zoom call is starting\\u{2026}", "Zoom call is on", "Zoom call is reconnecting\\u{2026}", "Zoom call is off",
            ],
            // Day 29, agreed: under your line to a Moderator or Operator that went by the call.
            "ChatView.swift": ["Sent in Zoom"],
            // The one place the sentence about an account that ran out is written.
            "RoomGuestLinkValue.swift": ["Your Zoom account needs connecting again before participants can join."],
        ]
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/UI/Rooms")
        let walk = try XCTUnwrap(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil))
        let literal = try NSRegularExpression(pattern: #""((?:[^"\\]|\\.)*)""#)
        var named: [String: Set<String>] = [:]
        for case let url as URL in walk where url.pathExtension == "swift" {
            for line in try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")
            where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                for match in literal.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                    let text = String(line[Range(match.range(at: 1), in: line)!])
                    if text.range(of: #"\bZoom\b"#, options: .regularExpression) != nil {
                        named[url.lastPathComponent, default: []].insert(text)
                    }
                }
            }
        }
        XCTAssertEqual(named, allowed)
    }

    // MARK: Quit and outside starts

    func testARoomWithNothingRecordingQuitsWithoutAQuestion() {
        XCTAssertFalse(RoomSessionRules.quitIsAsked(live: true, roomIsOpen: true, rolling: false))
        XCTAssertTrue(RoomSessionRules.quitIsAsked(live: true, roomIsOpen: true, rolling: true))
        XCTAssertTrue(RoomSessionRules.quitIsAsked(live: true, roomIsOpen: false, rolling: false))
        XCTAssertFalse(RoomSessionRules.quitIsAsked(live: false, roomIsOpen: false, rolling: false))
    }

    func testQuitWhileARoomRecordsAsksInTheRoomsWords() {
        var facts = EndAskRules.Facts()
        facts.recordMode = true; facts.session = .stage; facts.recordOnlyActive = true
        facts.liveSession = true; facts.rolling = true; facts.roomOpen = true
        guard case .ask(.quit, let words) = EndAskRules.resolve(.quit, facts) else { return XCTFail("no question") }
        XCTAssertEqual(words.title, "Quit while recording?")
        facts.roomOpen = false
        guard case .ask(.quit, let other) = EndAskRules.resolve(.quit, facts) else { return XCTFail("no question") }
        XCTAssertNotEqual(other.title, words.title)
    }

    func testOutsideStartsGoToRoomsOnlyWithTheRoomsInterface() {
        XCTAssertTrue(RoomSessionRules.sendsStartToRooms(roomsInterface: true))
        XCTAssertFalse(RoomSessionRules.sendsStartToRooms(roomsInterface: false))
    }

    /// The room sets its share right after asking for the picture, and it must not be saved: the session
    /// already counts as up then.
    func testTheSessionCountsAsUpAsSoonAsThePictureIsAskedFor() {
        var phase = SessionPhase()
        XCTAssertTrue(phase.canStart)
        phase.apply(.recordStartRequested)
        XCTAssertTrue(phase.isSessionUp)
    }

    /// One guest or many, camera or none: you and them; a share puts them beside it.
    func testWhatADirectGuestsPictureIsOn() {
        func scene(guests: Int, screen: Bool = false) -> String? {
            RoomPeopleRules.directScene(guests: guests, screen: screen)?.id
        }
        XCTAssertEqual(scene(guests: 1), ShotBuiltIns.everyoneID)
        XCTAssertEqual(scene(guests: 6), ShotBuiltIns.everyoneID)
        XCTAssertEqual(scene(guests: 1, screen: true), RoomPeopleRules.screenAndPeopleID)
        XCTAssertNil(scene(guests: 0))
    }

    /// The call's own video stands in only after five seconds, and leaves as soon as the frames come.
    func testLateVideo() {
        var late = RoomPeopleRules.LateVideo()
        XCTAssertFalse(late.isLate(waiting: [7], now: 100))
        XCTAssertFalse(late.isLate(waiting: [7, 8], now: 104))
        XCTAssertTrue(late.isLate(waiting: [7, 8], now: 105))
        XCTAssertFalse(late.isLate(waiting: [8], now: 106), "8 has waited two seconds only")
        XCTAssertFalse(late.isLate(waiting: [], now: 200))
        XCTAssertFalse(late.isLate(waiting: [7], now: 201), "the wait starts again")
    }

    /// Everyone in a room's call keeps a place for a guest with the camera off; elsewhere it does not.
    func testAGuestWithoutACameraKeepsAPlace() {
        let others = [PanelPerson(id: 7, name: "Maya", cameraOn: false), PanelPerson(id: 8, name: "Omar", cameraOn: true)]
        XCTAssertEqual(EveryoneSeats.eligible(others: others, hidden: []), [8])
        XCTAssertEqual(EveryoneSeats.eligible(others: others, hidden: [], cameraOffToo: true), [7, 8])
    }

    /// The screen on the left, you and your guests in a column beside it.
    func testScreenAndPeople() {
        let sources = DirectorSources(people: [7], ownerCameraOn: true, shareOn: true, everyone: [7])
        let cells = ShotDesignRules.cells(of: ShotDesignRules.resolve(.design(RoomPeopleRules.screenAndPeople), sources))
        XCTAssertEqual(cells.map(\.source), [.share, .ownerCamera, .person(7)])
        XCTAssertLessThan(cells[0].rect.maxX, cells[1].rect.minX + 1)
        XCTAssertLessThan(cells[1].rect.maxY, cells[2].rect.minY + 1, "stacked")
    }
}

/// Step 16: Mute means mute.
final class RoomMuteTests: XCTestCase {
    /// A tenth of a second of a loud word, as the microphone delivers it: interleaved stereo Float32 at 48 kHz.
    private func word(at time: Double) throws -> CMSampleBuffer {
        try XCTUnwrap(AudioMixer.sampleBuffer(samples: [Float](repeating: 0.5, count: 9_600),
                                              at: CMTime(seconds: time, preferredTimescale: 48_000)))
    }

    /// Said before, while and after muted: the middle one is in neither the mix nor your voice file, and the times hold.
    func testAWordSaidWhileMutedIsInNeitherTheMixNorTheVoiceFile() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mute-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let mixer = AudioMixer()
        var mixed: [Float] = []
        mixer.onChunk = { mixed += $0.samples }
        let queue = DispatchQueue(label: "mute-test")
        let voices = TakeVoices(folder: folder, ownerName: "You", ownerUserID: 1, queue: queue,
                                lookup: { _, done in done(nil) }, log: { _ in })
        voices.setFirstFrame(100)
        for i in 0..<30 {
            let heard = try word(at: 100 + Double(i) / 10)
            let kept = (10..<20).contains(i) ? try XCTUnwrap(RoomMute.silenced(heard)) : heard
            let sound = try XCTUnwrap(AudioMixer.floats(from: kept))
            XCTAssertEqual(sound.time, 100 + Double(i) / 10, accuracy: 0.001)
            mixer.add(sound.samples, at: sound.time, from: .microphone)
            queue.sync { voices.add(.owner, stereo: sound.samples, at: sound.time) }
        }
        mixer.flush()
        XCTAssertEqual(mixed.count, 30 * 9_600, "no time is lost")
        XCTAssertEqual(mixed[96_000..<192_000].map(abs).max(), 0)
        XCTAssertGreaterThan(mixed[0..<96_000].map(abs).max() ?? 0, 0.4)
        XCTAssertGreaterThan(mixed[192_000...].map(abs).max() ?? 0, 0.4)

        let entries = await voices.finish(totalSeconds: 3)
        XCTAssertEqual(entries.count, 1)
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "m4a" }
        let file = try AVAudioFile(forReading: XCTUnwrap(files.first))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                    frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let samples = UnsafeBufferPointer(start: try XCTUnwrap(buffer.floatChannelData)[0], count: Int(buffer.frameLength))
        let rate = Int(file.processingFormat.sampleRate)
        func loudest(_ from: Double, _ to: Double) -> Float {
            samples[Int(from * Double(rate))..<min(Int(to * Double(rate)), samples.count)].map(abs).max() ?? 0
        }
        XCTAssertGreaterThan(loudest(0.2, 0.8), 0.3)
        XCTAssertLessThan(loudest(1.15, 1.85), 0.02)
        XCTAssertGreaterThan(loudest(2.2, 2.8), 0.3)
    }

    func testTheRoomFollowsTheCallsOwnMute() {
        XCTAssertTrue(RoomMute.follow(callMuted: false, roomMuted: true, seen: nil) == (true, true))
        XCTAssertTrue(RoomMute.follow(callMuted: false, roomMuted: false, seen: false) == (false, false))
        XCTAssertTrue(RoomMute.follow(callMuted: true, roomMuted: false, seen: false) == (true, false))   // the host
        // Just unmuted here, the call not yet caught up: stays unmuted.
        XCTAssertTrue(RoomMute.follow(callMuted: true, roomMuted: false, seen: true) == (false, false))
    }

    func testARoomsStopAsksInItsOwnQuestion() {
        XCTAssertTrue(EndAskRules.roomAsks(.stopRecording, roomOpen: true))
        XCTAssertFalse(EndAskRules.roomAsks(.stopRecording, roomOpen: false), "the everyday app asks as it did")
        XCTAssertFalse(EndAskRules.roomAsks(.quit, roomOpen: true))
        // Pressed again while it is asked: not an answer. The question\u{2019}s button and a helper\u{2019}s Stop are.
        XCTAssertTrue(EndAskRules.roomRepeatIsNoAnswer(.menuBar))
        XCTAssertTrue(EndAskRules.roomRepeatIsNoAnswer(.shortcut))
        XCTAssertFalse(EndAskRules.roomRepeatIsNoAnswer(.stageConsole))
        XCTAssertTrue(EndAskRules.isStop(.stopStageTake))
        XCTAssertFalse(EndAskRules.isStop(.end))
    }
}

/// Step 16: your camera off keeps your place beside the guests.
final class RoomCameraOffPlaceTests: XCTestCase {
    func testYourNameTileStaysInTheEveryoneGrid() {
        var sources = DirectorSources(people: [2], ownerCameraOn: false)
        XCTAssertEqual(ShotDesignRules.sources(for: .everyoneGrid, sources), [.person(2)])
        sources.keepsOwnerPlace = true
        XCTAssertEqual(ShotDesignRules.sources(for: .everyoneGrid, sources), [.ownerCamera, .person(2)])
        XCTAssertEqual(ShotDesignRules.sources(for: .myCamera, sources), [])
    }
}
