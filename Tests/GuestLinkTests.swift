import AVFoundation
import XCTest

/// Step 20 L: one link for everybody. Off, a room is exactly as it was.
final class GuestLinkTests: XCTestCase {

    func testAScreenPictureIsKeptOnlyWhileTheyShare() {
        XCTAssertEqual(GuestLinkRules.keptScreen(nil, arrived: 1, sharing: true), 1)
        XCTAssertEqual(GuestLinkRules.keptScreen(1, arrived: nil, sharing: true), 1)
        XCTAssertNil(GuestLinkRules.keptScreen(1, arrived: nil, sharing: false))   // they stopped
        XCTAssertNil(GuestLinkRules.keptScreen(nil, arrived: 1, sharing: false))   // one that came late
    }

    func testTheCallsSharePicturesWaitAsideWhileADirectGuestsIsUp() {
        var room = Room()
        room.shareSourceID = GuestLinkRules.firstID
        XCTAssertFalse(ProgramFreshnessRules.takesShareFrame(room: room, source: 7))
        XCTAssertTrue(ProgramFreshnessRules.takesShareFrame(room: room, source: GuestLinkRules.firstID))
        room.shareSourceID = 7
        XCTAssertTrue(ProgramFreshnessRules.takesShareFrame(room: room, source: 7))
        XCTAssertTrue(ProgramFreshnessRules.takesShareFrame(room: Room(), source: 7))
    }

    func testItIsOffUntilSwitchedOn() {
        let defaults = UserDefaults(suiteName: "guest-link-\(UUID().uuidString)")!
        XCTAssertFalse(GuestLinkRules.isOn(defaults))
        defaults.set(true, forKey: "rooms.oneLink")
        XCTAssertTrue(GuestLinkRules.isOn(defaults))
    }

    func testOffTheRoomShowsTodaysLinkUnchanged() {
        XCTAssertEqual(GuestLinkRules.shownLink(on: false, roomPage: "https://x/room/#a", todays: "https://z/j/1"), "https://z/j/1")
        XCTAssertNil(GuestLinkRules.shownLink(on: false, roomPage: "https://x/room/#a", todays: nil))
        XCTAssertEqual(GuestLinkRules.shownLink(on: true, roomPage: "https://x/room/#a", todays: "https://z/j/1"), "https://x/room/#a")
        XCTAssertEqual(GuestLinkRules.shownLink(on: true, roomPage: nil, todays: "https://z/j/1"), "https://z/j/1")
    }

    func testWithNoDirectGuestsThePictureIsAsItWas() {
        var facts = RoomFacts()
        let before = RoomRules.make(RoomReading(members: [RoomMember(id: 5, name: "A", videoOn: true, isMyself: false)]), facts)
        XCTAssertEqual(before.others.map(\.id), [5])
        XCTAssertNil(before.share)
        facts.directGuests = [RoomMember(id: GuestLinkRules.firstID, name: "B", videoOn: true, isMyself: false)]
        facts.directShare = RoomRemoteShare(userID: GuestLinkRules.firstID, sourceID: GuestLinkRules.firstID)
        let with = RoomRules.make(RoomReading(members: [RoomMember(id: 5, name: "A", videoOn: true, isMyself: false)]), facts)
        XCTAssertEqual(with.others.map(\.id), [5, GuestLinkRules.firstID])
        XCTAssertEqual(with.shareSourceID, GuestLinkRules.firstID)
    }

    func testBeforeLetInOnlyATryIsAnswered() {
        let probe = "v=0\r\nm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\n"
        let media = probe + "m=audio 9 UDP/TLS/RTP/SAVPF 111\r\n"
        XCTAssertTrue(GuestLinkRules.mayAnswer(sdp: probe, admitted: false))
        XCTAssertFalse(GuestLinkRules.mayAnswer(sdp: media, admitted: false))
        XCTAssertFalse(GuestLinkRules.mayAnswer(sdp: probe + "m=video 9 x\r\n", admitted: false))
        XCTAssertTrue(GuestLinkRules.mayAnswer(sdp: media, admitted: true))
    }

    private func block(_ value: Int16) -> [Int16] { [Int16](repeating: value, count: GuestLinkRules.blockSamples) }

    func testEveryGuestHearsEveryoneButThemselves() {
        let guests: [UInt32: [Int16]] = [1: block(10), 2: block(200)]
        XCTAssertEqual(GuestLinkRules.hears(1, host: block(3_000), guests: guests, other: [block(5)]).first, 3_205)
        XCTAssertEqual(GuestLinkRules.hears(2, host: block(3_000), guests: guests).first, 3_010)
        XCTAssertEqual(GuestLinkRules.mix([block(30_000), block(30_000)]).first, Int16.max)
        XCTAssertEqual(GuestLinkRules.mix([]).count, 480)
    }

    func testOneBeatRecordsEachGuestAndTheMix() throws {
        final class Stand: GuestHostAudio {
            var played: [[Int16]] = []
            func start() throws {}
            func stop() {}
            func voice() -> [Int16] { [Int16](repeating: 7, count: 480) }
            func play(_ block: [Int16]) { played.append(block) }
        }
        let sound = GuestSound()
        var each: [UInt32: Float] = [:], mixed: Float = 0
        sound.recordGuest = { id, samples, _ in each[id] = samples.first }
        sound.recordMix = { samples, _ in mixed = samples.first ?? 0 }
        sound.heard(1, block(3_277))
        sound.heard(2, block(6_554))
        sound.heard(3, [1, 2, 3])   // not a full block yet: not this beat
        sound.beat(at: 1)
        XCTAssertEqual(each.keys.sorted(), [1, 2])
        XCTAssertEqual(each[1] ?? 0, 0.1, accuracy: 0.001)
        XCTAssertEqual(mixed, 0.3, accuracy: 0.001)
        XCTAssertEqual(sound.mix(for: 1).first, 6_554)
    }

    func testAReplyAndWhatAPageSendsAreRead() {
        func message(_ text: String) -> GuestLinkRules.PageMessage? { GuestLinkRules.pageMessage(Data(text.utf8)) }
        XCTAssertEqual(message(#"{"type":"chat","text":"yes","reply":{"name":"Maya","text":"Can you see it?"}}"#),
                       .reply("yes", GuestQuote(name: "Maya", text: "Can you see it?")))
        XCTAssertEqual(message(#"{"type":"chat","text":"yes","reply":{"name":"Maya"}}"#), .chat("yes"))
        XCTAssertEqual(message(#"{"type":"media","mic":false,"camera":true}"#), .media(mic: false, camera: true))
        XCTAssertNil(message(#"{"type":"media","mic":"no"}"#))
    }

    func testAPageSaysOnlyWhatItMay() {
        func message(_ text: String) -> GuestLinkRules.PageMessage? { GuestLinkRules.pageMessage(Data(text.utf8)) }
        XCTAssertEqual(message(#"{"type":"chat","text":" hi "}"#), .chat("hi"))
        XCTAssertEqual(message(#"{"type":"screen","on":true}"#), .screen(true))
        XCTAssertNil(message(#"{"type":"admit"}"#))
        XCTAssertNil(message("nonsense"))
    }

    func testAGuestIsAskedOnlyThroughAPageThatShowsTheAsk() {
        func message(_ text: String) -> GuestLinkRules.PageMessage? { GuestLinkRules.pageMessage(Data(text.utf8)) }
        XCTAssertEqual(message(#"{"type":"hello","asks":true}"#), .takesAsks)
        XCTAssertEqual(message(#"{"type":"hello","private":true}"#), .takesPrivate)
        func menu(_ mic: Bool, _ camera: Bool, _ asks: Bool, mics: Bool = true, cameras: Bool = true) -> [RoomPersonMenu] {
            GuestLinkRules.menu(micOn: mic, sharing: false, shown: false, cameraOn: camera, takesAsks: asks,
                                hasMic: mics, hasCamera: cameras)
        }
        XCTAssertEqual(menu(false, false, true, mics: false), [.askVideo, .message, .remove], "no microphone, or refused")
        XCTAssertEqual(menu(false, false, true, cameras: false), [.askUnmute, .message, .remove], "no camera, or refused")
        XCTAssertEqual(message(#"{"type":"media","mic":false,"camera":false,"hasMic":true,"hasCamera":false}"#),
                       .media(mic: false, camera: false, hasMic: true, hasCamera: false))
        XCTAssertEqual(message(#"{"type":"media","mic":true,"camera":true}"#), .media(mic: true, camera: true), "an older page has neither")
        XCTAssertEqual(menu(true, true, true), [.mute, .stopVideo, .message, .remove])
        XCTAssertEqual(menu(false, false, true), [.askUnmute, .askVideo, .message, .remove])
        XCTAssertEqual(menu(true, true, false), [.mute, .message, .remove], "an older page")
        XCTAssertEqual(menu(false, false, false), [.message, .remove])
    }

    // Night 1, item 1.
    func testMutedIsSilenceToGuestsAtOnceAndFromTheStart() {
        final class Stand: GuestHostAudio {
            func start() throws {}
            func stop() {}
            func voice() -> [Int16] { [Int16](repeating: 700, count: 480) }
            func play(_ block: [Int16]) {}
        }
        let sound = GuestSound()
        sound.make = { _ in Stand() }
        sound.setMuted(true)
        XCTAssertNoThrow(try sound.start())
        sound.beat(at: 1)
        XCTAssertEqual(sound.mix(for: 1).first, 0)
        sound.setMuted(false)
        sound.beat(at: 1.01)
        XCTAssertEqual(sound.mix(for: 1).first, 700)
        sound.setMuted(true)
        XCTAssertEqual(sound.mix(for: 1).first, 0, "from the press, not from the next beat")
        sound.stop()
    }

    // Item 2.
    func testAPrivateMessageIsNeverPassedOn() {
        XCTAssertTrue(GuestLinkRules.mayForward(outgoing: false, privatePartner: 0))
        XCTAssertFalse(GuestLinkRules.mayForward(outgoing: false, privatePartner: 42))
        XCTAssertFalse(GuestLinkRules.mayForward(outgoing: true, privatePartner: 0))
    }

    // Items 7, 8 and 9.
    func testTheCallsAddressAndARoomsAddress() {
        XCTAssertNil(GuestLinkRules.callAddress(callUp: false, joinURL: "https://z/j/1"))
        XCTAssertEqual(GuestLinkRules.callAddress(callUp: true, joinURL: "https://z/j/1"), "https://z/j/1")
        let room = UUID()
        XCTAssertNotEqual(GuestLinkRules.bookKey(origin: "https://a", room: room), GuestLinkRules.bookKey(origin: "http://b", room: room))
        XCTAssertNotEqual(GuestLinkRules.secretName(origin: "https://a", room: room), GuestLinkRules.secretName(origin: "http://b", room: room))
        XCTAssertLessThan(GuestLinkRules.unnamedSeconds, GuestLinkRules.lostSeconds)
        XCTAssertEqual(GuestLinkRules.waitingCap, 40)   // a whole class at the door at once
        XCTAssertEqual(GuestLinkRules.namedCap, GuestLinkRules.waitingCap + GuestLinkRules.maximum)
        XCTAssertTrue(GuestLinkRules.fullWords.contains("8 participants"))
    }

    // Item 14.
    func testTheGuestSoundUsesTheChosenMicrophoneAndFollowsAChange() throws {
        final class Stand: GuestHostAudio {
            var running = false
            func start() throws { running = true }
            func stop() { running = false }
            func voice() -> [Int16] { [] }
            func play(_ block: [Int16]) {}
        }
        var made: [(String, Stand)] = []
        let sound = GuestSound()
        sound.make = { uid in let s = Stand(); made.append((uid, s)); return s }
        try sound.follow(microphone: "desk")   // before anyone is here: only remembered
        XCTAssertTrue(made.isEmpty)
        try sound.start()
        try sound.follow(microphone: "desk")
        try sound.follow(microphone: "lapel")
        XCTAssertEqual(made.map(\.0), ["desk", "lapel"])
        XCTAssertEqual(made.map(\.1.running), [false, true])
        sound.stop()
    }

    // Item 16.
    func testBlocksAreStampedByCountingNotByWhenTheThreadWoke() {
        var clock = GuestLinkRules.BeatClock()
        let stamps = [100.0, 100.014, 100.021, 100.038, 100.04].map { clock.stamp($0) }
        for (i, stamp) in stamps.enumerated() { XCTAssertEqual(stamp, 100 + Double(i) * 0.01, accuracy: 1e-9) }
        XCTAssertEqual(clock.stamp(105), 105, "a large gap starts again")
        XCTAssertEqual(clock.stamp(105.013), 105.01, accuracy: 1e-9)
    }

    // Item 17: Development only, Debug only.
    func testAReleaseBuildHasNoAddressForTheOneLink() {
        XCTAssertNil(GuestLinkRules.origin(isDebug: false, localTrial: "http://127.0.0.1:1", development: "https://dev"))
        XCTAssertEqual(GuestLinkRules.origin(isDebug: true, localTrial: nil, development: "https://dev"), "https://dev")
        XCTAssertEqual(GuestLinkRules.origin(isDebug: true, localTrial: "", development: "https://dev"), "https://dev")
        XCTAssertEqual(GuestLinkRules.origin(isDebug: true, localTrial: "http://127.0.0.1:1", development: "https://dev"), "http://127.0.0.1:1")
    }

    // Everyone in one place.

    func testAMovedGuestIsAwaitedUntilTheyArrive() {
        var move = GuestLinkRules.Move()
        let start = Date(timeIntervalSince1970: 1_000)
        move.add(key: "a", name: "Asha", at: start, alreadyThere: ["Ravi"])
        move.add(key: "a", name: "Asha", at: start, alreadyThere: ["Ravi"])
        move.add(key: "b", name: " asha ", at: start, alreadyThere: ["Ravi"])
        move.add(key: "c", name: "Ravi", at: start, alreadyThere: ["Ravi"])
        XCTAssertEqual(move.people.map(\.key), ["a", "b", "c"], "one of each, never two")
        XCTAssertFalse(move.arrived(["Ravi"]), "the Ravi who was there before is not the one moved")
        XCTAssertTrue(move.arrived(["Ravi", "ASHA"]))
        XCTAssertEqual(move.people.map(\.key), ["b", "c"], "one arrival counts for one of two with a name")
        XCTAssertFalse(move.arrived(["Ravi", "Asha"]), "the same arrival is not counted again")
        XCTAssertEqual(move.overdue(at: start + 59), [])
        XCTAssertEqual(move.overdue(at: start + 60), [" asha ", "Ravi"])
        XCTAssertEqual(move.overdue(at: start + 90), [], "said once")
        XCTAssertTrue(move.people.allSatisfy(\.late), "late, still listed")
        move.dismiss("b")
        XCTAssertEqual(move.people.map(\.key), ["c"])
        move.clear()
        XCTAssertTrue(move.people.isEmpty)
    }

    func testTheWordsForTheMoveNameNoService() {
        let words = [GuestLinkRules.awayDetail(others: 0), GuestLinkRules.awayDetail(others: 2),
                     GuestLinkRules.lateWords("Asha"), GuestLinkRules.fullWords]
        XCTAssertTrue(GuestLinkRules.awayDetail(others: 2).contains("moves everyone else"))
        XCTAssertFalse(GuestLinkRules.awayDetail(others: 0).contains("everyone else"))
        XCTAssertTrue(GuestLinkRules.lateWords("Asha").contains("can\u{2019}t hear you"))
        XCTAssertFalse(words.contains { $0.localizedCaseInsensitiveContains("zoom") })
    }

    /// Their connection is closed a moment after they go to the call, and they would be heard twice.
    func testNothingMoreIsHeardFromAGuestWhoHasGone() {
        let sound = GuestSound()
        var recorded: [UInt32] = []
        sound.recordGuest = { id, _, _ in recorded.append(id) }
        let block = [Int16](repeating: 4000, count: GuestLinkRules.blockSamples)
        sound.heard(1, block)
        sound.heard(2, block)
        sound.forget(1)
        sound.heard(1, block)
        sound.beat(at: 1)
        XCTAssertEqual(recorded, [2])
    }

    func testNobodyGoesByTheHostsNames() {
        for name in ["Host", " h O s t ", "H\u{43E}st", "HOST.", "\u{FF28}ost", "H0st", "You", "Y\u{3BF}u", "\u{423}ou",
                     "sibhi  MANYU", "S\u{456}bhi Manyu", "\u{200B}"] {
            XCTAssertEqual(GuestLinkRules.guestName(name, hostNames: ["Sibhi Manyu", ""]), "Participant", name)
        }
        for name in ["Asha", "Hostess", "Youssef", "Sibhi"] {
            XCTAssertEqual(GuestLinkRules.guestName(name, hostNames: ["Sibhi Manyu"]), name)
        }
    }

    /// "Make a new link" goes on only when the old one is shut.
    func testALinkTheServiceDidNotHearAboutIsNotCountedAsShut() {
        XCTAssertTrue(GuestLinkRules.isShut(status: 200))
        XCTAssertTrue(GuestLinkRules.isShut(status: 404))
        for status in [nil, 401, 403, 429, 500] { XCTAssertFalse(GuestLinkRules.isShut(status: status)) }
    }

    /// The recorder is named again on the main thread while the sound thread is calling it.
    func testTheRecordersCanBeSwappedWhileTheyAreCalled() {
        let sound = GuestSound()
        let block = [Int16](repeating: 100, count: GuestLinkRules.blockSamples)
        let count = NSLock()
        var calls = 0
        let done = expectation(description: "beats")
        DispatchQueue.global(qos: .userInteractive).async {
            for beat in 0..<3000 {
                sound.heard(1, block)
                sound.beat(at: Double(beat) * 0.01)
            }
            done.fulfill()
        }
        for _ in 0..<20_000 {
            // A fresh capture each time, so the closure replaced is really let go of.
            let box = NSObject()
            sound.recordGuest = { _, _, _ in _ = box; count.lock(); calls += 1; count.unlock() }
            sound.recordMix = { _, _ in _ = box }
        }
        wait(for: [done], timeout: 30)
        sound.recordGuest = { _, _, _ in calls += 1 }
        let before = calls
        sound.heard(1, block)
        sound.beat(at: 40)
        XCTAssertEqual(calls, before + 1)
    }

    func testALaptopsScreenStaysInThePictureWithADirectGuest() {
        // A laptop's screen is this Mac's screen slot; nobody shares through a call.
        let guest = GuestLinkRules.firstID
        let sources = DirectorSources(people: [guest], ownerCameraOn: true, ownerScreenOn: true)
        func drawn(_ design: ShotDesign) -> [ProgramSource] { ShotDesignRules.resolve(design, sources).boxes.flatMap(\.sources) }

        let arranged = RoomPeopleRules.directScene(guests: 1, screen: true)
        XCTAssertNotNil(arranged)
        if let arranged {
            XCTAssertTrue(drawn(arranged).contains(.ownerScreen))
            XCTAssertTrue(drawn(arranged).contains(.person(guest)))
            XCTAssertEqual(drawn(arranged).filter { $0 == .ownerCamera }.count, 1, "you, never twice")
        }

        // A chosen layout's screen box draws the laptop too.
        let chosen = StageLayoutRules.Layout(id: "chosen", name: "Chosen", boxes: [
            .init(slot: .screen, rect: UnitRect(x: 0, y: 0, w: 0.7, h: 1)),
            .init(slot: .camera(0), rect: UnitRect(x: 0.72, y: 0, w: 0.28, h: 0.4)),
        ])
        XCTAssertEqual(drawn(StageLayoutRules.design(chosen)), [.ownerScreen, .camera1])
    }

    func testWithNoCallTheRoomsPictureIsItsDirectGuests() {
        XCTAssertNil(RoomPeopleRules.directScene(guests: 0, screen: true))
        XCTAssertEqual(RoomPeopleRules.directScene(guests: 2, screen: false)?.id, ShotBuiltIns.everyoneID)
        XCTAssertEqual(RoomPeopleRules.directScene(guests: 1, screen: true)?.id, RoomPeopleRules.screenAndPeopleID)
        var facts = RoomFacts()
        facts.mode = .stage
        facts.directGuests = [RoomMember(id: GuestLinkRules.firstID, name: "B", videoOn: true, isMyself: false)]
        let room = RoomRules.make(RoomReading(), facts)
        XCTAssertEqual(room.others.map(\.id), [GuestLinkRules.firstID])
        XCTAssertTrue(room.rosterKnown)
    }

    // A recording goes on through the move: the voice heard directly ends, the same person's by the call begins.
    func testBothVoicesAreKeptThroughAMove() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("move-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let queue = DispatchQueue(label: "guest-move-test")
        let voices = TakeVoices(folder: folder, ownerName: "Sam", ownerUserID: 1, queue: queue,
                                lookup: { _, done in done("Asha") }, log: { _ in }, ownerOnlyIfJoined: true)
        voices.setFirstFrame(100)
        let tone = [Float](repeating: 0.5, count: 9_600)
        for i in 0..<40 {
            let at = Double(i) / 10
            queue.sync {
                voices.add(.owner, stereo: tone, at: 100 + at)
                if at < 1 { voices.add(.user(GuestLinkRules.firstID), stereo: tone, at: 100 + at) }
                if at >= 2 { voices.add(.user(7), stereo: tone, at: 100 + at) }
            }
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
        let entries = await voices.finish(totalSeconds: 4)
        XCTAssertEqual(Set(entries.map(\.userID)), [1, 7, GuestLinkRules.firstID])
        for entry in entries {
            let audio = try AVAudioFile(forReading: folder.appendingPathComponent(entry.file))
            XCTAssertEqual(Double(audio.length) / audio.processingFormat.sampleRate, 4, accuracy: 0.2, entry.file)
        }
    }

    // Night 1, items 10 and 15.
    func testANewLinkForgetsTheOldAddressAndAGuestsLineShowsOnce() {
        let room = UUID(), other = UUID()
        let book = [GuestLinkRules.bookKey(origin: "o", room: room): "old", GuestLinkRules.bookKey(origin: "o", room: other): "keep"]
        XCTAssertEqual(GuestLinkRules.forgetting(book, origin: "o", room: room), [GuestLinkRules.bookKey(origin: "o", room: other): "keep"])
        XCTAssertTrue(GuestLinkRules.isEcho(mine: true, text: "Asha: hi", echoes: ["Asha: hi"]))
        XCTAssertFalse(GuestLinkRules.isEcho(mine: false, text: "Asha: hi", echoes: ["Asha: hi"]), "someone else may write the same")
        XCTAssertFalse(GuestLinkRules.isEcho(mine: true, text: "hi", echoes: ["Asha: hi"]))
    }
}

/// A phone that scanned the code on this Mac.
final class GuestPhoneHereTests: XCTestCase {
    private func block(_ value: Int16) -> [Int16] { [Int16](repeating: value, count: GuestLinkRules.blockSamples) }

    func testTheCodeLetsInOnlyWhileItIsTheOneShownAndNew() {
        let now = Date()
        let code = GuestLinkRules.newPhoneCode()
        XCTAssertEqual(code.count, 32)
        XCTAssertNotEqual(code, GuestLinkRules.newPhoneCode())
        let current = GuestLinkRules.PhoneCode(code: code, until: now.addingTimeInterval(GuestLinkRules.phoneCodeSeconds))
        XCTAssertTrue(GuestLinkRules.mayEnterByCode(code, current: current, now: now))
        XCTAssertFalse(GuestLinkRules.mayEnterByCode(code, current: current, now: now.addingTimeInterval(301)))
        XCTAssertFalse(GuestLinkRules.mayEnterByCode(GuestLinkRules.newPhoneCode(), current: current, now: now))
        XCTAssertFalse(GuestLinkRules.mayEnterByCode(code, current: nil, now: now))
        XCTAssertFalse(GuestLinkRules.mayEnterByCode(nil, current: current, now: now))
    }

    func testAPhoneBackByItselfNeverUndoesWhatWasChosenSince() {
        func knock(byCode: Bool = false, offered: String? = nil, keys: [String] = ["a", "b"], back: Bool = false,
                   inUse: String? = nil) -> GuestLinkRules.PhoneKnock {
            GuestLinkRules.phoneKnock(byCode: byCode, offered: offered, keys: keys, back: back, inUse: inUse)
        }
        XCTAssertEqual(knock(byCode: true, inUse: "b"), .camera, "a code just scanned takes over")
        XCTAssertEqual(knock(offered: "a"), .camera)
        XCTAssertEqual(knock(offered: "a", inUse: "a"), .camera, "the same phone before its dead connection was noticed")
        XCTAssertEqual(knock(offered: "a", inUse: "b"), .taken, "it must not put the connected camera out")
        XCTAssertEqual(knock(back: true), .camera, "dropped before it was given a key")
        XCTAssertEqual(knock(back: true, inUse: "b"), .taken)
        XCTAssertEqual(knock(offered: "gone", back: true), .scan, "stopped while it was away stays stopped")
        XCTAssertEqual(knock(), .scan)
    }

    func testTheLinkCarriesTheCodeAndTheCamerasPageAfterTheHash() {
        let link = GuestLinkRules.phonePage("https://x.test/room/#abc", code: "0f", camera: "https://192.168.1.2:8443/?t=a&b=1")
        XCTAssertEqual(link, "https://x.test/room/#abc&phone=0f&cam=https%3A%2F%2F192.168.1.2%3A8443%2F%3Ft%3Da%26b%3D1")
        XCTAssertEqual(GuestLinkRules.phonePage("https://x.test/room/#abc", code: "0f", camera: nil), "https://x.test/room/#abc&phone=0f")
    }

    func testItsRowHasItsMicrophoneAndStoppingIt() {
        XCTAssertEqual(GuestLinkRules.phoneMenu(hasMic: true, micOn: false, takesPrivate: true), [.turnMicOn, .stopCamera, .message])
        XCTAssertEqual(GuestLinkRules.phoneMenu(hasMic: true, micOn: true, takesPrivate: false), [.turnMicOff, .stopCamera])
        XCTAssertEqual(GuestLinkRules.phoneMenu(hasMic: false, micOn: false, takesPrivate: false), [.stopCamera])
    }

    func testItsKeyNamesTheSameCameraEveryTimeAndOnlyTheNewestAreKept() {
        let key = GuestLinkRules.newPhoneCode()
        XCTAssertEqual(GuestLinkRules.phoneUID(key), GuestLinkRules.phoneUID(key))
        XCTAssertNotEqual(GuestLinkRules.phoneUID(key), GuestLinkRules.phoneUID(GuestLinkRules.newPhoneCode()))
        XCTAssertFalse(GuestLinkRules.phoneUID(key).contains(key), "what a room keeps does not let anyone in")
        XCTAssertEqual(SecondCameraRules.source(uid: GuestLinkRules.phoneUID(key)), .phone)
        XCTAssertEqual(GuestLinkRules.keptPhoneKeys(["a", "b", "c", "d"], adding: "e"), ["b", "c", "d", "e"])
        XCTAssertEqual(GuestLinkRules.keptPhoneKeys(["a", "b"], adding: "a"), ["b", "a"])
    }

    /// Nobody hears it: it is sent nothing, and its voice goes to the recording alone.
    func testItsSoundGoesToTheRecordingAlone() {
        final class Stand: GuestHostAudio {
            var played: [[Int16]] = []
            func start() throws {}
            func stop() {}
            func voice() -> [Int16] { [Int16](repeating: 100, count: GuestLinkRules.blockSamples) }
            func play(_ block: [Int16]) { played.append(block) }
        }
        let stand = Stand()
        var opened = 0
        let sound = GuestSound()
        sound.make = { _ in opened += 1; return stand }
        sound.sharedSound = { [] }
        sound.presenterSound = { [] }
        sound.presenterEars = { [] }
        var mixed: [[Float]] = [], phones: [[Float]] = [], own: [UInt32] = []
        sound.recordMix = { samples, _ in mixed.append(samples) }
        sound.recordHere = { _, samples, _ in phones.append(samples) }
        sound.recordGuest = { id, _, _ in own.append(id) }
        sound.hearsHost = false
        sound.follow(microphone: "")
        sound.start()
        defer { sound.stop() }
        XCTAssertEqual(opened, 0, "a phone alone needs no microphone of this Mac\u{2019}s")
        sound.hearsHost = true
        XCTAssertEqual(opened, 1)
        let phone = GuestLinkRules.firstID, guest = GuestLinkRules.firstID + 1
        sound.mark(phone, here: true)
        sound.silence(phone, true)
        sound.heard(phone, block(3200))
        sound.beat(at: 1)
        XCTAssertEqual(phones.count, 0, "off to begin with: nothing of it is kept")
        sound.silence(phone, false)
        sound.heard(phone, block(3200))
        sound.beat(at: 2)
        XCTAssertEqual(phones.first?.count, GuestLinkRules.blockSamples)
        XCTAssertEqual(own.count, 0)
        XCTAssertEqual(mixed.count, 0)
        XCTAssertEqual(sound.mix(for: phone), block(0))
        XCTAssertEqual(sound.mix(for: guest).first, 100, "a guest hears the host, not the phone")
        XCTAssertFalse(stand.played.contains(block(3200)), "never played on this Mac")
    }
}
