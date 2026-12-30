import XCTest

/// Greenroom Rooms, setting up and joining: a press for a guest, the access card, who is here, trouble and notices.
final class RoomJoiningTests: XCTestCase {

    // MARK: The crash: "Try again" or "A guest" with a lapsed account

    func testNoStateOfTheGuestsLeadsBackToThePressThatStartedIt() {
        let starts: [RoomGuests] = [.failed, .dropped, .notBack, .wanted(thenRecord: false), .none]
        for start in starts {
            // A press for a guest: what `addGuest` does, then the one step `joinGuests` takes.
            var guests = start
            if !guests.canTry && !guests.inFlight { guests = .wanted(thenRecord: false) }
            let step = RoomPeopleRules.join(guests, .needsAccount)
            XCTAssertEqual(step, guests.canTry ? .showGuestPage : .nothing, "\(start)")
        }
    }

    func testTheStoreNeverPressesAddAGuestFromInsideAPress() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let store = try String(contentsOf: root.appendingPathComponent("App/UI/Rooms/Live/RoomEntrance.swift"), encoding: .utf8)
        let from = try XCTUnwrap(store.range(of: "func joinGuests()"))
        let to = try XCTUnwrap(store.range(of: "func carryOnWaiting", range: from.upperBound..<store.endIndex))
        XCTAssertFalse(store[from.lowerBound..<to.lowerBound].contains("openAdd"))
    }

    // MARK: The access card

    func testTheCardDoesNotComeBackWhileMacOSIsAsking() {
        XCTAssertEqual(RoomAccessAsk.none.opening(undetermined: true).next, .card)
        XCTAssertEqual(RoomAccessAsk.asking.opening(undetermined: true).next, .asking)
        XCTAssertFalse(RoomAccessAsk.asking.opening(undetermined: true).goOn)
        XCTAssertFalse(RoomAccessAsk.asking.mayTry(undetermined: true))
        XCTAssertFalse(RoomAccessAsk.card.mayTry(undetermined: true))
        // Answered, here or on Settings: the card goes and the room opens.
        XCTAssertTrue(RoomAccessAsk.card.mayTry(undetermined: false))
        XCTAssertEqual(RoomAccessAsk.card.opening(undetermined: false).next, .none)
        XCTAssertTrue(RoomAccessAsk.asking.opening(undetermined: false).goOn)
    }

    // MARK: Who is here, and quitting

    func testEveryoneCountsAsSomeoneHere() {
        XCTAssertTrue(RoomPeopleHere().isEmpty)
        for here in [RoomPeopleHere(guests: ["A"]), RoomPeopleHere(waiting: ["A"]),
                     RoomPeopleHere(laptops: ["A"]), RoomPeopleHere(helpers: ["A"])] {
            XCTAssertFalse(here.isEmpty)
            XCTAssertEqual(here.names, ["A"])
        }
    }

    func testQuitSaysWhatItEnds() {
        let quiet = RoomSessionRules.quitQuestion(recording: false, disconnects: ["Maya", "Sam"], uploading: false)
        XCTAssertEqual(quiet.title, "End the meeting and quit?")
        XCTAssertEqual(quiet.text, "Maya and Sam will be disconnected.")
        XCTAssertEqual(quiet.buttons, ["End meeting and quit", "Cancel"])
        let rolling = RoomSessionRules.quitQuestion(recording: true, disconnects: [], uploading: false)
        XCTAssertEqual(rolling.text, "The recording is saved first.")
        XCTAssertEqual(rolling.buttons, ["Quit", "Keep recording"])
    }

    // MARK: Why guests can't join

    func testTheReasonIsPlainAndNeverACode() {
        func why(_ text: String, online: Bool = true, ready: Bool = true) -> String {
            RoomPeopleRules.whyNoGuests(text, online: online, accountReady: ready, plain: ["Another meeting is running."])
        }
        XCTAssertEqual(why("Error 63", online: false), RoomPeopleRules.noInternetForGuests)
        XCTAssertEqual(why("Invalid access token (124)"), RoomGuestLink.accountRanOut)
        XCTAssertEqual(why("anything", ready: false), RoomGuestLink.accountRanOut)
        XCTAssertEqual(why("Another meeting is running."), "Another meeting is running.")
        XCTAssertEqual(why("ZoomSDKError 3001"), RoomPeopleRules.busyForGuests)
    }

    // MARK: Trouble

    func testASilentMicrophoneOffersAnotherButNotWhileMuted() {
        var trouble = RoomTrouble()
        var facts = RoomTrouble.Facts(micSilent: true, otherMic: "MacBook Pro")
        let line = trouble.problem(facts)
        XCTAssertEqual(line?.text, "Your microphone is silent")
        XCTAssertEqual(line?.button, "Use MacBook Pro")
        XCTAssertEqual(line?.second, "It\u{2019}s fine")
        facts.muted = true
        XCTAssertNil(trouble.problem(facts))
    }

    func testALinePutAwayStaysAwayUntilItHappensAgain() {
        var trouble = RoomTrouble()
        let offline = RoomTrouble.Facts(online: false)
        XCTAssertEqual(trouble.problem(offline)?.kind, .offline)
        trouble.dismiss(.offline)
        XCTAssertNil(trouble.problem(offline))
        XCTAssertNil(trouble.problem(.init()))
        XCTAssertEqual(trouble.problem(offline)?.kind, .offline)
    }

    func testAGuestWhoDropsKeepsTheirSeatForAWhile() {
        var trouble = RoomTrouble()
        func at(_ now: TimeInterval, _ guests: [String], online: Bool = true) -> RoomProblem? {
            trouble.problem(.init(online: online, up: true, guests: guests, now: now))
        }
        XCTAssertNil(at(0, ["Maya"]))
        XCTAssertEqual(at(1, [])?.text, "Maya is no longer here. They can come back with the same link.")
        XCTAssertNil(at(2, ["Maya"]))
        XCTAssertNotNil(at(3, []))
        XCTAssertNil(at(3 + RoomTrouble.goneFor, []))
        // Being removed is not a lost connection.
        XCTAssertNil(at(100, ["Maya"]))
        trouble.removed("Maya")
        XCTAssertNil(at(101, []))
        // Our own network going is not theirs.
        XCTAssertNil(at(102, ["Sam"]))
        XCTAssertEqual(at(103, [], online: false)?.kind, .offline)
        XCTAssertNil(at(104, ["Sam"]))
    }

    // MARK: The card and notices

    func testThePersonCardSpeaksOfThemAndTheRoleIsItsSwitch() {
        let maya = RoomPerson(id: "zoom:1", name: "Maya Rao", tint: .wheat, place: "Guest", menu: [.mute, .showOnly, .remove])
        XCTAssertEqual(maya.cardEntries.map(maya.cardTitle), ["Mute Maya", "Record only Maya", "Remove from the room"])
        let helper = RoomPerson(id: "crew:1", name: "Sam", tint: .honey, pass: .crew, place: "Helping you",
                                menu: [.makeModerator, .remove])
        XCTAssertTrue(helper.canRun)
        XCTAssertEqual(helper.cardEntries, [.remove])
    }

    func testARoomSendsItsOwnWordsOrNothing() {
        let was = RoomQuiet.roomIsOpen
        defer { RoomQuiet.roomIsOpen = was }
        RoomQuiet.roomIsOpen = true
        XCTAssertNil(RoomQuiet.notification("Recording started", "x", front: true))
        XCTAssertEqual(RoomQuiet.notification("Recording started", "\u{2318}R stops it.", front: false)?.body,
                       "Greenroom is recording.")
        let blank = RoomQuiet.notification("Screen sharing is blank", "Check Settings \u{2192} Workspaces.", front: true)
        XCTAssertEqual(blank?.body.contains("Workspaces"), false)
        XCTAssertNil(RoomQuiet.notification("Zoom reconnected", "x", front: false))
        RoomQuiet.roomIsOpen = false
        XCTAssertEqual(RoomQuiet.notification("Recording started", "x", front: true)?.body, "x")
    }

    // MARK: Closing the window

    func testLeaveItRunningIsOnlyOfferedWithSomethingToComeBackTo() {
        for here in [RoomPeopleHere(guests: ["Maya"]), RoomPeopleHere(laptops: ["Maya"]), RoomPeopleHere(helpers: ["Maya"])] {
            let asked = RoomSessionRules.closeQuestion(recording: false, here: here)
            XCTAssertEqual(asked.choices.map(\.rawValue), ["End", "Keep it running", "Cancel"])
            XCTAssertEqual(asked.text, "Maya will be disconnected. Or keep it running in the small bar.")
        }
        // Only someone at the door: closing loses nothing of yours.
        let door = RoomSessionRules.closeQuestion(recording: false, here: RoomPeopleHere(waiting: ["Maya"]))
        XCTAssertEqual(door.choices, [.end, .stay])
        XCTAssertEqual(door.text, "Maya will be disconnected.")
        let rolling = RoomSessionRules.closeQuestion(recording: true, here: RoomPeopleHere(waiting: ["Maya"]))
        XCTAssertEqual(rolling.choices, [.end, .leave, .stay])
        XCTAssertTrue(rolling.text.contains("Your recording is saved first."))
        // Escape stays.
        XCTAssertEqual(RoomAskFirst.closeWindow(title: "", text: "", choices: rolling.choices).escape, 2)
        XCTAssertEqual(RoomAskFirst.closeWindow(title: "", text: "", choices: door.choices).escape, 1)
    }

    // MARK: Connecting, waiting and pressing

    func testSigningInComesBeforeConnect() {
        XCTAssertEqual(RoomPeopleRules.connect(signedIn: false), .signIn)
        XCTAssertEqual(RoomPeopleRules.connect(signedIn: true), .connections)
    }

    func testARoomWaitsForTheLastOneToBeSaved() {
        func opens(asked: Bool = false, failed: Bool = false, open: Bool = false,
                   busy: Bool = false) -> Bool {
            RoomPeopleRules.opensNow(asked: asked, failed: failed, access: .none, undetermined: false,
                                     roomIsOpen: open, lastRoomBusy: busy)
        }
        XCTAssertFalse(opens(busy: true))
        XCTAssertEqual(RoomPeopleRules.busy(up: false, waitingForTheLastRoom: true, saving: false,
                                            takeBusy: false, notice: nil), "Just a moment")
        XCTAssertTrue(opens())
        XCTAssertFalse(opens(asked: true))
        XCTAssertFalse(opens(failed: true))
                XCTAssertFalse(opens(open: true))
    }

    func testARefusedMicrophoneLeadsToWhereItIsAllowed() {
        XCTAssertEqual(RoomPeopleRules.micPress(on: true, blocked: true), .openSettings)
        XCTAssertEqual(RoomPeopleRules.micPress(on: false, blocked: true), .set(false))
        XCTAssertEqual(RoomPeopleRules.micPress(on: true, blocked: false), .set(true))
        var trouble = RoomTrouble()
        let line = trouble.problem(.init(micBlocked: true, micSilent: true))
        XCTAssertEqual(line?.kind, .micBlocked)
        XCTAssertEqual(line?.button, RoomTrouble.micBlockedButton)
        XCTAssertNil(trouble.problem(.init()))
    }

    func testNotNowAndTurnAwayForEveryKindOfPerson() {
        let ids: [(String, RoomDoor.Way, String)] = [("direct:a1", .direct, "a1"), ("zoom:7", .call, "7"),
                                                     ("laptop:L", .laptop, "L"), ("crew:H", .helper, "H")]
        for (id, way, key) in ids {
            XCTAssertEqual(RoomDoor.way(id)?.way, way)
            XCTAssertEqual(RoomDoor.way(id)?.key, key)
            let knock = RoomKnock(id: id, name: "Maya", detail: "Waiting to come in")
            var door = RoomDoor()
            func sorted(_ there: [RoomKnock]) -> (asked: [RoomKnock], waiting: [RoomKnock]) {
                var asked = there
                let waiting = door.sort(&asked)
                return (asked, waiting)
            }
            XCTAssertEqual(sorted([knock]).asked, [knock], id)
            door.notNow(id)
            XCTAssertEqual(sorted([knock]).asked, [], id)
            XCTAssertEqual(sorted([knock]).waiting, [knock], id)
            // Turned away, or let in, from the list: the answer ends the waiting.
            door.answered(id)
            XCTAssertEqual(door.later, [], id)
            door.notNow(id)
            _ = sorted([])
            XCTAssertEqual(sorted([knock]).asked, [knock], "they left and knocked again: \(id)")
        }
        XCTAssertNil(RoomDoor.way("you"))
    }

    func testTryAgainNeverEndsTheCodesPeopleHold() {
        func retry(here: Bool, crew: Bool = false, code: Bool = false, on: Bool = false, rolling: Bool = false)
            -> RoomPeopleRules.Retry {
            RoomPeopleRules.retry(peopleHere: here, crewAsked: crew, hadCode: code, questionsOn: on, recording: rolling)
        }
        XCTAssertEqual(retry(here: false), .init(restart: true, openQuestions: false))
        XCTAssertEqual(retry(here: false, crew: true), .init(restart: true, openQuestions: true))
        XCTAssertEqual(retry(here: true, code: true), .init(restart: false, openQuestions: true))
        XCTAssertEqual(retry(here: true, on: true), .init(restart: false, openQuestions: false))
        XCTAssertEqual(retry(here: true, on: true, rolling: true), .init(restart: false, openQuestions: true))
    }

    func testAPhoneAddedWhileTheRoomOpensIsAskedForOnce() {
        var phone = RoomLater()
        XCTAssertFalse(phone.take(roomIsOpen: true))
        phone.want()
        XCTAssertFalse(phone.take(roomIsOpen: false))
        XCTAssertTrue(phone.take(roomIsOpen: true))
        XCTAssertFalse(phone.take(roomIsOpen: true))
    }

    // MARK: Each notice: when it comes, when it goes

    func testNoInternetAndTheLostCallComeAndGo() {
        var trouble = RoomTrouble()
        XCTAssertEqual(trouble.problem(.init(recording: true, online: false, hasGuests: true))?.text,
                       "No internet. You\u{2019}re still recording. Participants can\u{2019}t hear you.")
        XCTAssertNil(trouble.problem(.init()))
        XCTAssertEqual(trouble.problem(.init(reconnecting: true))?.kind, .remoteLost)
        XCTAssertNil(trouble.problem(.init()))
    }

    func testAnUnpluggedCameraComesAndGoes() {
        var trouble = RoomTrouble()
        XCTAssertEqual(trouble.problem(.init(cameraGone: "Studio Display"))?.text,
                       "Studio Display is unplugged. Plug it back in, or pick another camera.")
        XCTAssertNil(trouble.problem(.init()))
    }

    func testASilentMicrophoneGoesWhenSoundComesBack() {
        var trouble = RoomTrouble()
        XCTAssertEqual(trouble.problem(.init(micSilent: true))?.button, "It\u{2019}s fine")
        XCTAssertNil(trouble.problem(.init()))
    }

    func testSomeoneGoneIsSaidForAMinuteAndSeveralAreOneLine() {
        var trouble = RoomTrouble()
        func at(_ now: TimeInterval, _ guests: [String], inCall: Bool = true) -> RoomProblem? {
            trouble.problem(.init(up: true, inCall: inCall, guests: guests, now: now))
        }
        XCTAssertNil(at(0, ["Maya", "Sam", "Ana"]))
        XCTAssertEqual(at(1, [])?.text, "3 people are no longer here. They can come back with the same link.")
        XCTAssertEqual(at(2, ["Sam", "Ana"])?.text, "Maya is no longer here. They can come back with the same link.")
        XCTAssertEqual(at(2, ["Sam", "Ana"])?.button, "OK")
        XCTAssertNil(at(61, ["Sam", "Ana"]))
        XCTAssertNotNil(at(62, ["Sam"]))
        trouble.dismiss(.guestLost)
        XCTAssertNil(at(63, ["Sam"]))
        // The call ending takes everyone in it: nothing to say about each.
        XCTAssertNil(at(64, [], inCall: false))
        XCTAssertNil(at(65, [], inCall: false))
    }

    private typealias Slot = (name: String, put: (inout RoomLines) -> Void)

    /// Every line there is, most pressing first. A name ending in "!" has nothing to press.
    private var slots: [Slot] {
        func line(_ kind: RoomProblem.Kind, _ name: String, _ button: String = "OK") -> RoomProblem {
            RoomProblem(kind: kind, text: name, button: button)
        }
        return [
            ("stopped", { $0.stopped = line(.recordFailed, "stopped") }),
            ("mic blocked", { $0.trouble.append(line(.micBlocked, "mic blocked", "Open")) }),
            ("take failed", { $0.takeFailed = line(.recordFailed, "take failed", "Try again") }),
            ("nearly full", { $0.nearlyFull = line(.diskNearlyFull, "nearly full", "Free up space") }),
            ("guests", { $0.guests = line(.remoteLost, "guests", "Try again") }),
            ("mic silent", { $0.trouble.append(line(.micSilent, "mic silent", "Use it")) }),
            ("folder", { $0.folder = line(.recordFailed, "folder") }),
            ("woke", { $0.woke = line(.recordFailed, "woke") }),
            ("camera", { $0.trouble.append(line(.cameraGone, "camera")) }),
            ("offline", { $0.trouble.append(line(.offline, "offline")) }),
            ("guests lost", { $0.trouble.append(line(.remoteLost, "guests lost")) }),
            ("gone", { $0.trouble.append(line(.guestLost, "gone")) }),
            ("guest sound!", { $0.guestSound = line(.recordFailed, "guest sound!", "") }),
        ]
    }

    func testEveryPairOfLinesIsSaidInOrder() {
        for (i, first) in slots.enumerated() {
            for second in slots.dropFirst(i + 1) {
                for pair in [[first, second], [second, first]] {
                    var lines = RoomLines()
                    pair.forEach { $0.put(&lines) }
                    XCTAssertEqual(lines.first?.text, first.name, "\(first.name) and \(second.name)")
                }
            }
        }
        XCTAssertNil(RoomLines().first)
    }

    func testALineThatOnlyInformsNeverHidesAButton() {
        var lines = RoomLines()
        lines.guestSound = RoomProblem(kind: .recordFailed, text: "guest sound", button: "")
        XCTAssertEqual(lines.first?.text, "guest sound")
        lines.trouble = [RoomProblem(kind: .offline, text: "offline", button: "OK")]
        XCTAssertEqual(lines.first?.text, "offline")
    }

    func testTheSharingBarSaysThemInTheSameOrder() {
        var m = RoomModel(room: SampleData.newRoom())
        m.toast = RoomToast(text: "Marked", button: "OK")
        m.problem = RoomProblem(kind: .recordFailed, text: "guest sound", button: "")
        XCTAssertEqual(RoomBarCard.current(m, seenQuestions: []), .message(m.toast!))
        m.problem = RoomProblem(kind: .micBlocked, text: "mic", button: "Open")
        XCTAssertEqual(RoomBarCard.current(m, seenQuestions: []), .problem("mic", button: "Open"))
        m.toast = nil
        m.problem = RoomProblem(kind: .recordFailed, text: "guest sound", button: "")
        XCTAssertEqual(RoomBarCard.current(m, seenQuestions: []), .problem("guest sound", button: nil))
        RoomShareWatch.sayRefused(&m)
        XCTAssertEqual(m.problem?.kind, .shareRefused, "a line with nothing to press makes way")
    }

    func testAButtonPutsAwayTheLineItIsOnAndNoOther() {
        func put(_ kind: RoomProblem.Kind, _ text: String) -> RoomLines.Dismissal {
            RoomLines.dismissal(of: RoomProblem(kind: kind, text: text, button: "OK"),
                                stopped: "stopped", folder: "folder", wake: "woke")
        }
        XCTAssertEqual(put(.diskNearlyFull, "Disk space for 3 more minutes"), .space, "Later, with other words waiting behind")
        XCTAssertEqual(put(.diskNearlyFull, "stopped"), .stopped)
        XCTAssertEqual(put(.recordFailed, "folder"), .folder)
        XCTAssertEqual(put(.recordFailed, "woke"), .wake)
        XCTAssertEqual(put(.offline, "No internet."), .trouble(.offline))
        XCTAssertEqual(put(.shareRefused, "Participants can\u{2019}t see your screen."), .nothing)
    }

    func testTheGuestPageSaysWhatIsMissingFirst() {
        func page(call: Bool = false, ready: Bool = true, failed: Bool = false, link: String? = nil) -> RoomGuestPage {
            RoomPeopleRules.guestPage(isCall: call, accountReady: ready, failed: failed, why: nil, link: link, copied: false)
        }
        XCTAssertEqual(page(ready: false, failed: true), .needsAccount)
        XCTAssertEqual(page(failed: true), .failed(RoomPeopleRules.guestFailed))
        XCTAssertEqual(page(), .gettingLink)
        XCTAssertEqual(page(call: true, ready: false, link: "l"), .ready(link: "l", copied: false))
    }

    func testWhatRoomsSaysOfARecordingAndOfDiskSpace() {
        XCTAssertEqual(RoomPeopleRules.savedWords(room: "Room 1", seconds: 72), "Room 1 is saved, 1:12")
        XCTAssertEqual(RoomRecordingRules.nearlyFullWords(12), "Disk space for 12 more minutes")
    }

    // MARK: Where tonight's changes meet

    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    /// From `start` to the next line that closes a member.
    private func body(_ start: String, in source: String) throws -> String {
        let from = try XCTUnwrap(source.range(of: start), start)
        let to = try XCTUnwrap(source.range(of: "\n    }\n", range: from.upperBound..<source.endIndex))
        return String(source[from.lowerBound..<to.upperBound])
    }

    private func storedValues(_ source: String) -> [String] {
        let pattern = try! NSRegularExpression(
            pattern: "^    (?:@Published )?(?:private(?:\\(set\\))? )?(?:lazy )?var (\\w+)(.*)$", options: .anchorsMatchLines)
        return pattern.matches(in: source, range: NSRange(source.startIndex..., in: source)).compactMap {
            let name = String(source[Range($0.range(at: 1), in: source)!])
            let rest = String(source[Range($0.range(at: 2), in: source)!])
            // A computed value ends in a brace with nothing assigned.
            return rest.range(of: "^\\s*(:[^={]*)?\\{", options: .regularExpression) != nil ? nil : name
        }
    }

    private func set(_ name: String, in text: String) -> Bool {
        text.range(of: "(?<![\\w.])\(name) = ", options: .regularExpression) != nil
    }

    /// Opening room B finds nothing of room A. A visit's values are `RoomVisitState`, made new at each open
    /// (RoomVisitTests); the store is the app's alone, so its source is read for what it keeps itself.
    func testEveryValueOfTheOpenRoomIsSetAgainForTheNextOne() throws {
        let store = try source("App/UI/Rooms/Live/LiveRoomStore.swift")
        let visit = try source("App/UI/Rooms/Live/RoomVisit.swift")
        XCTAssertTrue(try body("    func open(_ id: SavedRoom.ID) -> Bool {", in: visit).contains("state = RoomVisitState()"))
        let reset = try body("    func open(_ id: SavedRoom.ID) {", in: store) + (try body("    func roomGone() {", in: store))
        let appLife: Set<String> = ["library", "current", "list", "page", "openID", "bag", "owners", "cameras",
                                    "microphones", "makingLinks", "settingsFrom", "settingsPart", "controls",
                                    "shelf", "audience", "chat", "visit",
                                    "peopleWindow", "recordingView", "panelWindows",   // the app's, each emptied by its end()
                                    "shareKept",   // the same
                                    "cameraAccess",   // its card is put away by forget()
                                    "helpers",   // holds only its refresh; what it shows is the visit's
                                    "guestMail",   // holds nothing
                                    "laptops",     // what it remembers is the visit's
                                    "entrance",    // the same
                                    "linkPresses", // of rooms on the list
                                    "taking",      // the visit's
                                    "beat",        // the same
                                    "panels",      // the visit's; its question is dropped at open and leave
                                    "lists", "bar", "questions",   // hold nothing of a room
                                    "setup",       // its list's room is dropped at open
                                    "saying",      // forgotten at open and leave
                                    "reacting",    // the app\u{2019}s, emptied by its end()
                                    "past",        // each room's own book; its panel is put away at open and leave
                                    "faces",       // the app\u{2019}s, emptied by RoomLife (RoomFaceTests)
                                    "closer"]      // the visit's
        // What holds the rest is told by `RoomLife`, each owned where it is made (RoomLifeTests).
        let values = storedValues(store)
        XCTAssertGreaterThan(values.count, 10, "the values were not found")
        for name in values where !appLife.contains(name) {
            XCTAssertTrue(set(name, in: reset), "\(name) is carried from one room into the next")
        }
        let chat = try source("App/UI/Rooms/Live/LiveRoomChat.swift")
        let end = try body("    func end() {", in: chat)
        let chatLife: Set<String> = ["changed", "roomFolded", "helpers", "presenters",   // `presenters` is emptied by forget()
                                     "callFiles"]   // stopped line by line by `ways.end()`, in endFiles()
        XCTAssertTrue(end.contains("presenters?.forget()"), "a presenter\u{2019}s conversation is carried from one room into the next")
        for name in storedValues(String(chat[chat.range(of: "final class LiveRoomChat {")!.lowerBound...]))
        where !chatLife.contains(name) {
            XCTAssertTrue(set(name, in: end), "chat: \(name)")
        }
    }

    func testADeadDirectLineIsSaidWithAWayOn() {
        let line = RoomPeopleRules.directLineDown(gaveUp: true, isCall: false, hasLink: true, accountReady: true)
        XCTAssertEqual(line?.button, "Try again")
        XCTAssertEqual(line.flatMap { RoomPeopleRules.fix(for: $0.kind) }, .guests)
        XCTAssertNil(RoomPeopleRules.directLineDown(gaveUp: false, isCall: false, hasLink: true, accountReady: true))
        XCTAssertNil(RoomPeopleRules.directLineDown(gaveUp: true, isCall: true, hasLink: true, accountReady: true))
        XCTAssertNil(RoomPeopleRules.directLineDown(gaveUp: true, isCall: false, hasLink: false, accountReady: true))
    }

    func testEveryRoomValueOfTheEngineIsClearedForTheNextRoom() throws {
        let coordinator = try source("App/CoordinatorController.swift")
        let room = try source("App/CoordinatorController+Room.swift")
        let people = try source("App/CoordinatorController+RoomPeople.swift")
        let opening = try body("    private func forgetLastRoomsWords() {", in: room)
            + (try body("    func openSoloRoom(", in: room)) + (try body("    func forgetRoomPeople() {", in: people))
            + (try body("    func resetRoomOff() {", in: room))   // the didSet below calls it, at every open and close
        let onOpen = try XCTUnwrap(coordinator.range(of: "@Published var roomIsOpen = false"))
        let didSet = String(coordinator[onOpen.lowerBound...].prefix(700))
        XCTAssertTrue(didSet.contains("resetRoomOff()"))
        // Things still being done for the room before, and what is the app's.
        let lasting: Set<String> = ["roomIsOpen", "roomSpaceWatch", "roomWakeObserver", "roomSleepObserver", "roomClosingFolders", "roomLinks",
                                    "roomLinkSay", "roomServicesClosing", "roomSharedWindow", "roomDevicesAsked",
                                    "roomTakeFile",
                                    "roomHereLooked"]
        let declared = try NSRegularExpression(pattern: "^    (?:@Published )?var (room\\w+)", options: .anchorsMatchLines)
        let names = declared.matches(in: coordinator, range: NSRange(coordinator.startIndex..., in: coordinator))
            .map { String(coordinator[Range($0.range(at: 1), in: coordinator)!]) }
        XCTAssertGreaterThan(names.count, 25)
        for name in names where !lasting.contains(name) {
            XCTAssertTrue(set(name, in: opening) || set(name, in: didSet), "\(name) is carried into the next room")
        }
    }

    func testCloseOnACardAndChooseAnotherDoWhatTheySay() throws {
        let saying = try source("App/UI/Rooms/Live/RoomSaying.swift")
        let panels = try source("App/UI/Rooms/Live/RoomPanels.swift")
        let close = try XCTUnwrap(panels.range(of: "a.closeCard = "))
        XCTAssertTrue(panels[close.lowerBound...].prefix(200).contains("person = nil"))
        XCTAssertTrue(try body("    private func toastButton() {", in: saying).contains("chooseOneWindow()"))
    }

    func testThePoppedChatRedrawsForTheAudienceScreen() throws {
        let chat = try source("App/UI/Rooms/Live/LiveRoomChat.swift")
        XCTAssertTrue(try body("    func present(_ model: RoomModel", in: chat).contains("shown.onAudience == onAudience"))
    }

    func testTheTimePillGoesToTheRoomWithItsCard() {
        XCTAssertTrue(RoomPeopleRules.recordingCardOpens(page: .roomSettings, showing: true))
        XCTAssertTrue(RoomPeopleRules.recordingCardOpens(page: .room, showing: false))
        XCTAssertFalse(RoomPeopleRules.recordingCardOpens(page: .room, showing: true))
    }

    func testAFoldedRoomReadsNothing() {
        XCTAssertFalse(RoomChatRules.canBeRead(popped: false, roomHidden: true))
        XCTAssertTrue(RoomChatRules.canBeRead(popped: true, roomHidden: true))
        XCTAssertTrue(RoomChatRules.canBeRead(popped: false, roomHidden: false))
    }

    func testBackGoesToRecordingsUnlessTheRoomOpenedIt() {
        XCTAssertEqual(RoomPeopleRules.watchBack(from: .room), .room)
        XCTAssertEqual(RoomPeopleRules.watchBack(from: .roomSettings), .room)
        for page in [RoomsPage.recordings, .rooms, .settings, .folded] {
            XCTAssertEqual(RoomPeopleRules.watchBack(from: page), .recordings, page.rawValue)
        }
    }

    func testTheCallLinkStandsInForARoomLinkThatCantBeMade() {
        func falls(adding: Bool = true, one: Bool = true, gaveUp: Bool = true, call: Bool = false,
                   guests: RoomGuests = .none) -> Bool {
            RoomPeopleRules.fallsBackToTheCall(addingGuest: adding, oneLink: one, gaveUp: gaveUp, isCall: call, guests: guests)
        }
        XCTAssertTrue(falls())
        XCTAssertFalse(falls(adding: false))
        XCTAssertFalse(falls(one: false))
        XCTAssertFalse(falls(gaveUp: false))
        XCTAssertFalse(falls(call: true))
        XCTAssertFalse(falls(guests: .failed), "a failure waits for Try again")
    }

    func testPeopleOnTheirWayToTheCallHaveNotGone() {
        var trouble = RoomTrouble()
        func at(_ now: TimeInterval, _ guests: [String], moving: [String] = []) -> RoomProblem? {
            trouble.problem(.init(up: true, guests: guests, moving: moving, now: now))
        }
        XCTAssertNil(at(0, ["Maya"]))
        XCTAssertNil(at(1, [], moving: ["Maya"]))
        XCTAssertNil(at(2, ["Maya"]))
        XCTAssertNotNil(at(3, []))
    }

    /// A guest is a guest wherever they are: the one link's rows say nothing else.
    func testAGuestByTheRoomsOwnLinkReadsAsAnyGuest() throws {
        let link = try source("App/GuestLink/CoordinatorController+OneLink.swift")
        XCTAssertTrue(try body("    func writeOneLink(", in: link).contains("place: RoomRole.participant.word, isRemote: true"))
    }

    // MARK: Without a camera

    func testARoomThatCannotUseTheCameraSaysWhichAndOffersToCarryOn() throws {
        XCTAssertNil(RoomCameraTrouble.now(hasCamera: true, refused: false, busy: nil))
        XCTAssertEqual(RoomCameraTrouble.now(hasCamera: false, refused: true, busy: nil), .missing)
        XCTAssertEqual(RoomCameraTrouble.now(hasCamera: true, refused: true, busy: "Desk camera"), .refused)
        XCTAssertEqual(RoomCameraTrouble.now(hasCamera: true, refused: false, busy: "Desk camera"), .inUse("Desk camera"))
        let cards = [RoomCameraTrouble.refused, .missing, .inUse("Desk camera")].map(\.card)
        XCTAssertEqual(Set(cards.map(\.title)).count, 3)
        XCTAssertEqual(cards[2].title, "Your camera is in use")
        XCTAssertEqual(cards.map(\.button), ["Open Camera settings", "Try again", "Try again"])
        for card in cards {
            XCTAssertEqual(card.kind, .cameraBlocked)
            XCTAssertEqual(card.second, "Carry on without a camera")
        }
    }

    func testTheCameraCardTakesTheBarAwayButNeverFromARollingTake() {
        var model = RoomModel(room: SampleData.newRoom())
        model.notice = RoomCameraTrouble.missing.card
        XCTAssertFalse(model.showsControls)
        model.countdown = 3
        XCTAssertTrue(model.showsControls)
    }

    func testTheChoiceToDoWithoutACameraIsKeptWithTheRoom() throws {
        var room = SampleData.newRoom()
        XCTAssertFalse(room.withoutCamera)
        let old = try JSONEncoder().encode(room)
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: old) as? [String: Any])
        fields.removeValue(forKey: "withoutCamera")
        let read = try JSONDecoder().decode(SavedRoom.self, from: JSONSerialization.data(withJSONObject: fields))
        XCTAssertFalse(read.withoutCamera, "a room saved before this reads as it was")
        room.withoutCamera = true
        XCTAssertTrue(try JSONDecoder().decode(SavedRoom.self, from: JSONEncoder().encode(room)).withoutCamera)
    }

    func testARefusedMicrophoneNeverHoldsUpATake() throws {
        let probe = try source("App/CoordinatorController+SoundCheck.swift")
        let from = try XCTUnwrap(probe.range(of: "func startSoundProbe()"))
        XCTAssertTrue(probe[from.upperBound...].prefix(500)
            .contains("if roomIsOpen, AVCaptureDevice.authorizationStatus(for: .audio) != .authorized { return nil }"))
        let engine = try source("App/CoordinatorController+Room.swift")
        XCTAssertTrue(engine.contains("if opening.withoutCamera {"))
        XCTAssertTrue(engine.contains("setLiveCameraState(.off)"))
    }

    // MARK: The first ten minutes

    func testNothingIsAskedForARoomThatCannotOpen() {
        func left(_ cameraAsked: Bool, _ cameraAllowed: Bool, _ micAsked: Bool) -> Bool {
            RoomAccessAsk.undetermined(cameraAsked: cameraAsked, cameraAllowed: cameraAllowed, micAsked: micAsked)
        }
        XCTAssertTrue(left(false, false, false))
        XCTAssertTrue(left(true, true, false), "the camera is allowed: the microphone is still to ask")
        XCTAssertFalse(left(true, false, false), "the camera is refused: the microphone is not asked for")
        XCTAssertFalse(left(true, true, true))
        var model = RoomModel(room: SampleData.newRoom())
        XCTAssertTrue(model.showsControls)
        model.notice = RoomPictureNotice(kind: .cameraBlocked, title: "", text: "")
        XCTAssertFalse(model.showsControls)
        model.notice = RoomPictureNotice(kind: .failed, title: "", text: "")
        XCTAssertTrue(model.showsControls, "another camera may be what mends it")
    }

    func testARoomWithALinkSaysWhenNobodyCanGetInByIt() throws {
        func line(waiting: Bool = true, link: Bool = true, ready: Bool = false, signedIn: Bool = true) -> RoomProblem? {
            RoomPeopleRules.guestsShutOut(waiting: waiting, hasLink: link, accountReady: ready, signedIn: signedIn)
        }
        XCTAssertNil(line(waiting: false))
        XCTAssertNil(line(link: false), "a room that never had guests asks for nothing")
        XCTAssertNil(line(ready: true))
        let ranOut = try XCTUnwrap(line()), signedOut = try XCTUnwrap(line(signedIn: false))
        XCTAssertEqual(ranOut.text, RoomGuestLink.accountRanOut)
        XCTAssertEqual(signedOut.button, "Sign in")
        for problem in [ranOut, signedOut] {
            XCTAssertTrue(RoomPeopleRules.isShutOut(problem))
            XCTAssertEqual(problem.second, "Later")
        }
        XCTAssertFalse(RoomPeopleRules.isShutOut(try XCTUnwrap(RoomGuests.dropped.problem)))
    }
}
