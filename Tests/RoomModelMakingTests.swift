import XCTest

/// Given this room and these facts, what is on screen (`RoomModel.make` and its parts).
final class RoomModelMakingTests: XCTestCase {

    private func facts(_ edit: (inout RoomScreenFacts) -> Void) -> RoomScreenFacts {
        var f = RoomScreenFacts()
        edit(&f)
        return f
    }

    private func people(_ f: RoomScreenFacts, hold: RoomShownHold = RoomShownHold()) -> [RoomPerson] {
        var colours = RoomPersonColours()
        return RoomModel.people(f, shownHold: hold, colours: &colours)
    }

    // MARK: People and the door

    func testAloneYouAreTheOnlyOne() {
        let list = people(facts { $0.cameraIsOff = true })
        XCTAssertEqual(list.map(\.id), ["you"])
        XCTAssertFalse(list[0].cameraOn)
    }

    func testEveryoneIsListedInOrderWithTheirPresses() {
        let f = facts {
            $0.isCall = true
            $0.devicesAsked = true
            $0.phones = [.init(uid: "p1", name: "Sam\u{2019}s iPhone", onStage: true, micTurnedOn: true),
                         .init(uid: "p2", name: "Gone", connected: false)]
            $0.laptopAsked = true
            $0.laptops = [.init(slot: 2, name: "")]
            $0.picturedSlots = [2]
            $0.callGuests = [.init(id: 7, name: "Maya", isMuted: false, videoOn: true)]
            $0.shots = ["one-7"]
            $0.crewAsked = true
            $0.crew = [.init(id: "c", name: "Ravi", kind: "phone", label: "", connected: true,
                             role: CoHostRules.roleModerator)]
        }
        let list = people(f)
        XCTAssertEqual(list.map(\.id), ["you", "p1", "laptop:2", "zoom:7", "crew:c"])
        XCTAssertEqual(list[1].menu, [.stopCamera, .turnMicOff, .remove])
        XCTAssertFalse(list[1].micOn, "on, but its sound is not arriving")
        XCTAssertEqual(list[2].name, "Presenter")
        XCTAssertEqual(list[2].menu, [.showScreen, .remove])
        XCTAssertEqual(list[3].menu, [.mute, .stopVideo, .showOnly, .message, .remove])
        XCTAssertEqual(list[4].menu, [.message, .makeOperator, .remove])
        XCTAssertEqual([list[2].tint, list[3].tint, list[4].tint], [.honey, .terracotta, .oat])
    }

    // MARK: Mute everyone

    private func room(_ heard: [String], mutable: Bool) -> RoomModel {
        var m = RoomModel(room: SavedRoom(name: "Hall"))
        m.callMutable = mutable
        m.people = [RoomPerson(id: "you", name: "You", tint: .sage, place: "This Mac", isYou: true)]
            + heard.map { RoomPerson(id: $0, name: $0, tint: .oat, place: "Participant", isRemote: true, menu: [.mute, .remove]) }
        return m
    }

    func testMuteEveryoneIsThereForTwoWhoCanBeHeard() {
        XCTAssertFalse(room([], mutable: true).offersMuteEveryone)
        XCTAssertFalse(room(["zoom:1"], mutable: true).offersMuteEveryone)
        XCTAssertTrue(room(["zoom:1", "zoom:2"], mutable: true).offersMuteEveryone)
        XCTAssertTrue(room(["direct:a", "direct:b"], mutable: false).offersMuteEveryone, "yours to mute without a call")
    }

    func testMuteEveryoneIsNotThereWhenTheCallWouldNotLetYou() {
        XCTAssertFalse(room(["zoom:1", "zoom:2"], mutable: false).offersMuteEveryone)
        XCTAssertFalse(room(["zoom:1", "direct:a", "direct:b"], mutable: false).offersMuteEveryone,
                       "one of them would stay heard")
    }

    func testSomeoneAlreadyMutedIsNotCounted() {
        var m = room(["zoom:1", "zoom:2"], mutable: true)
        m.people[2].menu = [.remove]
        XCTAssertFalse(m.offersMuteEveryone)
    }

    func testALaptopWhoseScreenIsNotArrivingCannotBeShown() {
        let f = facts {
            $0.laptopAsked = true
            $0.laptops = [.init(slot: 1, name: "Maya")]
        }
        XCTAssertEqual(people(f)[1].menu, [.remove])
        var hold = RoomShownHold()
        _ = hold.step([.laptopScreen(1)], at: 0)
        XCTAssertEqual(people(f, hold: hold)[1].menu, [.showScreen, .remove], "held a moment after it went")
    }

    func testOutOfACallNobodyOfTheCallsIsListed() {
        XCTAssertEqual(people(facts { $0.callGuests = [.init(id: 1, name: "Maya")] }).map(\.id), ["you"])
    }

    func testLaptopsAndHelpersAskToComeInOnlyWhereAskedFor() {
        var f = facts {
            $0.laptopKnocks = [Knock(id: "a", label: "Chrome"), Knock(id: "h", label: "Projector", isHop: true)]
            $0.crewRequests = [.init(id: "b", label: "Ravi phone", name: "", kind: "phone")]
        }
        XCTAssertEqual(RoomModel.knocks(f), [])
        f.laptopAsked = true
        f.crewAsked = true
        XCTAssertEqual(RoomModel.knocks(f).map(\.id), ["laptop:a", "crew:b"])
        XCTAssertEqual(RoomModel.knocks(f).map(\.name), ["Chrome", "Ravi phone"])
    }

    func testToldNotNowSomeoneWaitsQuietlyAndADirectGuestCanBeRecordedAlone() {
        var model = RoomModel(room: SavedRoom(name: "Hall"))
        model.people = [RoomPerson(id: "direct:k", name: "Ana", tint: .oat, place: "Participant",
                                   menu: [.mute, .message, .remove])]
        model.knocks = [RoomKnock(id: "direct:x", name: "Sam", detail: ""), RoomKnock(id: "zoom:3", name: "Maya", detail: "")]
        var door = RoomDoor()
        door.notNow("zoom:3")
        door.refused("sam")
        let guestID = GuestLinkRules.firstID + 1
        model.seatDirectGuests(["direct:k": guestID], facts: facts { $0.shots = ["one-\(guestID)"] }, door: &door)
        XCTAssertEqual(model.people[0].menu, [.mute, .showOnly, .message, .remove])
        XCTAssertEqual(model.knocks.map(\.id), ["direct:x"])
        XCTAssertTrue(model.knocks[0].wasTurnedAway)
        XCTAssertEqual(model.waiting.map(\.id), ["zoom:3"])
    }

    // MARK: Recording and trouble

    private func take(_ edit: (inout RoomScreenFacts) -> Void) -> RoomScreenFacts {
        facts {
            $0.isUp = true
            $0.isRecording = true
            $0.micFlow = .init(secondsWithoutSamples: 0, levelDB: -20, gotSamples: true)
            edit(&$0)
        }
    }

    private func line(_ facts: RoomScreenFacts, room: SavedRoom = SavedRoom(name: "Hall"), guests: RoomGuests = .none,
                      why: String? = nil, trouble: [RoomProblem] = [], battery: inout RoomBattery) -> RoomProblem? {
        RoomModel.problemLine(room, facts, guests: guests, guestsWhy: why, trouble: trouble, battery: &battery)
    }

    func testTheTakeSaysWhoIsInItAndWhoseSound() {
        let info = RoomModel.recordingInfo(take {
            $0.isCall = true
            $0.callGuests = [.init(id: 1, name: "Maya")]
            $0.directNames = ["Ana"]
            $0.phones = [.init(uid: "p", name: "Sam Microphone", micTurnedOn: true)]
        }, callVideo: true)
        XCTAssertTrue(info.picture.contains("Maya"), info.picture)
        XCTAssertTrue(info.sounds.contains { $0.text == "Participants\u{2019} voices are not being recorded" })
        XCTAssertEqual(info.sounds.last?.turnOffPhone, "p")
        XCTAssertTrue(info.differs)
    }

    func testAStillLiveMicrophoneIsSaidBeforeAnythingElse() {
        var battery = RoomBattery()
        let f = take {
            $0.micOff = .unconfirmed
            $0.stoppedWords = "Recording stopped."
            $0.onBattery = true
            $0.batteryPercent = 3
        }
        XCTAssertEqual(line(f, battery: &battery)?.kind, .stillHeard)
    }

    func testAFullDiskStopAndANearlyFullOne() {
        var battery = RoomBattery()
        let stopped = line(take { $0.stoppedWords = "Full."; $0.stoppedForSpace = true }, battery: &battery)
        XCTAssertEqual(stopped?.kind, .diskNearlyFull)
        XCTAssertEqual(stopped?.button, "Free up space")
        XCTAssertEqual(stopped?.second, "OK")
        XCTAssertEqual(RoomPeopleRules.fix(for: .diskNearlyFull), .freeSpace)
        let nearly = line(take { $0.spaceMinutes = 1 }, battery: &battery)
        XCTAssertEqual(nearly?.text, "Disk space for 1 more minute")
        XCTAssertEqual(nearly?.second, "Later")
    }

    func testALowBatteryIsSaidOnlyWhileRecording() {
        var battery = RoomBattery()
        let low = take { $0.onBattery = true; $0.batteryPercent = 8 }
        XCTAssertEqual(line(low, battery: &battery)?.kind, .batteryLow)
        var idle = low
        idle.isRecording = false
        XCTAssertNil(line(idle, battery: &battery))
    }

    func testGuestsWhoCouldNotComeSayWhy() {
        var battery = RoomBattery()
        let problem = line(facts { $0.isUp = true }, guests: .failed, why: "No internet.", battery: &battery)
        XCTAssertEqual(problem?.text, "No internet.")
        XCTAssertEqual(problem?.button, "Try again")
    }

    func testAnUnpluggedCameraIsNamedAfterItHasGone() {
        var room = SavedRoom(name: "Hall")
        room.cameraUID = "usb"
        var remembered = (id: "", name: "")
        var f = take { $0.knownCameras = [.init(id: "usb", name: "Desk Camera")] }
        XCTAssertNil(RoomModel.troubleFacts(room, f, camera: &remembered).cameraGone)
        XCTAssertEqual(remembered.name, "Desk")
        f.knownCameras = []
        XCTAssertEqual(RoomModel.troubleFacts(room, f, camera: &remembered).cameraGone, "Desk")
    }

    func testAPairedPhoneThatLosesItsLinkIsNotSaidToBeUnplugged() {
        var room = SavedRoom(name: "Hall")
        room.cameraUID = "phone"
        var remembered = (id: "", name: "")
        var f = take {
            $0.knownCameras = [.init(id: "phone", name: "Maya\u{2019}s iPhone")]
            $0.cameras = $0.knownCameras
        }
        _ = RoomModel.troubleFacts(room, f, camera: &remembered)
        f.cameras = []   // away: it is not offered to pick, and it is still known
        XCTAssertNil(RoomModel.troubleFacts(room, f, camera: &remembered).cameraGone)
    }

    func testASilentMicrophoneOffersTheMacsOwn() {
        var camera = (id: "", name: "")
        let f = take {
            $0.soundVerdict = .notSendingSound
            $0.microphones = [.init(id: "usb", name: "USB Microphone"), .init(id: "built", name: "MacBook Microphone")]
            $0.chosenMicUID = "usb"
        }
        var trouble = RoomTrouble()
        let problem = trouble.problem(RoomModel.troubleFacts(SavedRoom(name: "Hall"), f, camera: &camera))
        XCTAssertEqual(problem?.button, "Use MacBook")
    }

    // MARK: The whole screen

    private func screen(_ facts: RoomScreenFacts, room: SavedRoom = SavedRoom(name: "Hall"), page: RoomsPage = .room,
                        visit: (inout RoomVisitState) -> Void = { _ in }) -> RoomModel {
        var state = RoomVisitState()
        visit(&state)
        var memory = RoomModelMemory()
        return RoomModel.make(room, facts: facts, visit: state, page: page, hides: [], memory: &memory)
    }

    func testARoomThatIsOpeningSaysSoAndCannotRecord() {
        let model = screen(facts { _ in })
        XCTAssertEqual(model.phase, .opening)
        XCTAssertEqual(model.notice?.title, "Opening the room")
        XCTAssertEqual(model.isBusy, "Opening the room")
    }

    func testARecordingRoomShowsItsTimeAndAsksBeforeStopping() {
        let model = screen(take {
            $0.exitAsk = .stopRecording
        }, visit: { $0.lastSeconds = 65 })
        XCTAssertEqual(model.phase, .live)
        XCTAssertEqual(model.recording?.seconds, 65)
        XCTAssertNil(model.notice)
        XCTAssertEqual(model.sheet, .stopRecording(title: "Stop recording?",
                                                  text: "1:05 so far. It is saved, and Record starts a new one."))
    }

    func testTheBarNamesTheDevicesAndAMutedMicrophone() {
        let model = screen(facts {
            $0.isUp = true
            $0.micBlocked = true
            $0.cameras = [.init(id: "c", name: "Desk Camera")]
            $0.mainCameraID = "c"
            $0.systemMicName = "MacBook Pro Microphone"
        })
        XCTAssertFalse(model.micOn)
        XCTAssertEqual(model.people.first?.micOn, false)
        XCTAssertEqual(model.cameraName, "Desk")
        XCTAssertEqual(model.micName, "MacBook Pro")
        XCTAssertEqual(model.micChoices.map(\.name), ["Same as the Mac"])
    }

    func testEndingACallNamesWhoIsDisconnected() {
        let model = screen(facts {
            $0.isUp = true
            $0.isCall = true
            $0.exitAsk = .end
            $0.peopleHere = RoomPeopleHere(guests: ["Maya"])
            $0.callWaiting = [.init(id: 4, name: "Sam")]
        })
        XCTAssertEqual(model.sheet, .endCall(title: "End the call?", text: "Maya will be disconnected."))
        XCTAssertEqual(model.knocks.map(\.id), ["zoom:4"])
        XCTAssertTrue(model.disconnectsRemote)
        XCTAssertTrue(model.callIsOpen)
    }

    /// 27 December: a presenter was on the list, and under them it said nobody had joined.
    func testNobodyHasJoinedOnlyWhileYouAreAlone() {
        func says(_ change: @escaping (inout RoomScreenFacts) -> Void) -> Bool {
            screen(facts { $0.isUp = true; $0.isCall = true; change(&$0) }).nobodyHasJoined
        }
        XCTAssertTrue(says { _ in })
        XCTAssertFalse(says { $0.laptopAsked = true; $0.laptops = [.init(slot: 1, name: "Asha")] })
        XCTAssertFalse(says { $0.callWaiting = [.init(id: 4, name: "Sam")] })
        XCTAssertFalse(screen(facts { _ in }).nobodyHasJoined)
    }

    func testQuestionsSignedOutAskForASignInAndRemovedOnesAreGone() {
        var room = SavedRoom(name: "Hall")
        room.questionsOn = true
        XCTAssertEqual(screen(facts { _ in }, room: room).questionsSignIn, RoomPeopleRules.questionsSignedOut)
        let model = screen(facts {
            $0.signedIn = true
            $0.questions = .init(takesAnytime: true, sessionStarted: true, code: "123456", joinAddress: "x.example", joinLink: "https://x.example/ask/123456",
                                 shownID: "a",
                                 list: [AudienceQuestion(id: "a", text: "Why?", name: "", votes: 1, status: .new, created: ""),
                                        AudienceQuestion(id: "b", text: "No", name: "R", votes: 0, status: .hidden, created: "")])
        }, room: room)
        XCTAssertEqual(model.questions.map(\.id), ["a"])
        XCTAssertEqual(model.questions.first?.asker, "someone")
        XCTAssertEqual(model.questions.first?.isOnScreen, true)
        XCTAssertEqual(model.code, "123456")
        XCTAssertEqual(model.questionsLink, "https://x.example/ask/123456", "the panel shows it as a code to scan")
        XCTAssertNil(model.questionsClash)
    }

    /// A helper got there first: your Show is undone, and the list says why.
    func testAClashOverTheScreenIsSaidWhereTheQuestionsAre() {
        var room = SavedRoom(name: "Hall")
        room.questionsOn = true
        let said = "Meera just showed another question. Press Show again to put yours up."
        let model = screen(facts {
            $0.signedIn = true
            $0.questions = .init(takesAnytime: true, sessionStarted: true, slotNote: said)
        }, room: room)
        XCTAssertEqual(model.questionsClash, said)
    }

    func testAddPeopleWhileRecordingSaysWhyAGuestCannotBeAdded() {
        let model = screen(take { $0.accountReady = true; $0.signedIn = true }, visit: { $0.add = .participant })
        XCTAssertEqual(model.add?.guestBlocked, "Stop recording to add a participant.")
        XCTAssertEqual(model.add?.guestNeedsSignIn, false)
        XCTAssertEqual(model.add?.presenter, .preparing)
    }

    func testASavedTakeWhoseFileHasGoneSaysSo() {
        let model = screen(facts { $0.isUp = true }, visit: {
            $0.saved = (RoomSavedTake(seconds: 5, line: "Hall", id: "/x.mp4"), URL(fileURLWithPath: "/x.mp4"))
        })
        XCTAssertEqual(model.justSaved?.problem, .missing)
    }

    func testRoomSettingsTickTheRoomsOwnCameraAndMicrophone() {
        var room = SavedRoom(name: "Hall")
        room.cameraUID = "c"
        let model = screen(facts {
            $0.cameras = [.init(id: "c", name: "Desk Camera")]
            $0.microphones = [.init(id: "m", name: "USB Microphone")]
        }, room: room, page: .roomSettings)
        XCTAssertEqual(model.setupPage?.cameras.map(\.isChosen), [true])
        XCTAssertEqual(model.setupPage?.mics.map(\.isChosen), [false])
    }

    func testTheOpenRoomsSettingsTickItsOwnBackgroundAndCountdown() {
        var room = SavedRoom(name: "Hall")
        room.setup = RoomSetup()
        room.setup?.background = RoomBackground(kind: "blur", picture: "slate")
        room.setup?.countdown = 5
        XCTAssertEqual(screen(facts { _ in }, room: room, page: .roomSettings).setupPage?.background.kind, "blur")
        XCTAssertEqual(screen(facts { _ in }, room: room, page: .roomSettings).setupPage?.countdown, 5)
        room.setup = nil
        let app = facts { $0.appLook = RoomAppLook(countdown: 3, background: RoomBackground(kind: "Blur")) }
        XCTAssertEqual(screen(app, room: room, page: .roomSettings).setupPage?.background.kind, "blur")
        XCTAssertEqual(screen(app, room: room, page: .roomSettings).setupPage?.countdown, 3)
    }

    func testOnlyRealMicrophonesAreListed() {
        XCTAssertTrue(RoomMicList.isListed(uid: "BuiltInMicrophoneDevice", name: "MacBook Pro Microphone"))
        XCTAssertTrue(RoomMicList.isListed(uid: "AppleUSBAudioEngine:x", name: "Conference Speakerphone"))
        XCTAssertTrue(RoomMicList.isListed(uid: "~:AMS2_Aggregate:0", name: "My two microphones"))
        XCTAssertFalse(RoomMicList.isListed(uid: "BuiltInSpeakerDevice", name: "MacBook Pro Speakers"))
        XCTAssertFalse(RoomMicList.isListed(uid: "CADefaultDeviceAggregate-16479-0", name: "CADefaultDeviceAggregate-16479-0"))
        XCTAssertFalse(RoomMicList.isListed(uid: "x", name: "VPAUAggregateAudioDevice-0x75486"))
    }

    // MARK: What macOS is asked

    @MainActor func testManyReadsAskMacOSOnceAndReadingAgainAsksAgain() {
        var asks = 0
        let kept = RoomAccessKept {
            asks += 1
            return RoomAccessAnswers(micBlocked: asks > 1)
        }
        XCTAssertEqual(asks, 0)
        for _ in 0..<100 { _ = kept.answers.micBlocked }
        XCTAssertEqual(asks, 1)
        kept.readAgain()
        for _ in 0..<100 { _ = kept.answers }
        XCTAssertEqual(asks, 2)
        XCTAssertTrue(kept.answers.micBlocked)
    }

    /// The store and its camera owner are the app's alone, so their source is read for the three moments.
    func testTheStoreReadsAgainAtARoomOpeningTheAppComingForwardAndAfterAsking() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let store = try String(contentsOf: root.appendingPathComponent("App/UI/Rooms/Live/LiveRoomStore.swift"), encoding: .utf8)
        let camera = try String(contentsOf: root.appendingPathComponent("App/UI/Rooms/Live/RoomCameraAccess.swift"), encoding: .utf8)
        let watch = try String(contentsOf: root.appendingPathComponent("App/UI/Rooms/Live/LiveRoomStore+Watch.swift"), encoding: .utf8)
        func after(_ start: String, within: Int, in text: String? = nil) throws {
            let text = text ?? store
            let from = try XCTUnwrap(text.range(of: start), start)
            XCTAssertTrue(text[from.upperBound...].prefix(within).contains("permissions.readAgain()"), start)
        }
        try after("func open(_ id: SavedRoom.ID) {", within: 700)
        try after("func listen() {", within: 300, in: watch)
        try after("private func askForMicrophoneAlone() {", within: 300, in: camera)
        try after("func allow() {", within: 400, in: camera)
    }

    func testFeedbackCountsWhatThePanelHasNotShownAndSaysWhyThereIsNoBox() {
        var m = RoomModel(room: SavedRoom(name: "Hall"))
        XCTAssertFalse(m.tabs.contains(.feedback))
        XCTAssertFalse(m.toolbarButtons.contains(.feedback))
        m.feedback = [RoomFeedbackLine(id: "a", text: "Slower", byline: "Maya, at 0:10"),
                      RoomFeedbackLine(id: "b", text: "Good", byline: "You, at 0:20", mine: true)]
        XCTAssertTrue(m.tabs.contains(.feedback), "there is some, though nobody is helping now")
        XCTAssertTrue(m.toolbarButtons.contains(.feedback))
        XCTAssertEqual(m.pillCount(.feedback), 1, "not your own")
        m.seenFeedback = ["a"]
        XCTAssertEqual(m.pillCount(.feedback), 0)
        m.seenFeedback = []
        m.tab = .feedback
        m.cardOpen = true
        XCTAssertEqual(m.pillCount(.feedback), 0, "the panel is up")

        XCTAssertEqual(m.feedbackNotice?.title, "The recording hasn\u{2019}t started yet.")
        XCTAssertEqual(m.feedbackNotice?.text, "Feedback you write is kept at its moment in the recording.")
        m.recording = RoomTake(seconds: 5, paused: true)
        XCTAssertNil(m.feedbackNotice, "paused takes it too")
        m.recording = nil
        m.recordedThisVisit = true
        XCTAssertEqual(m.feedbackNotice?.title, "The recording has stopped.")
        XCTAssertNil(m.feedbackNotice?.text)
    }
}
