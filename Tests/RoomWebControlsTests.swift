import XCTest

/// The room\u{2019}s controls on the web: what the snapshot says, and what a press does with the room\u{2019}s own actions.
@MainActor final class RoomWebControlsTests: XCTestCase {
    func testOpenQuestionsStayWhenThereAreTooManyToSend() {
        func q(_ n: Int, _ status: QuestionStatus) -> AudienceQuestion {
            AudienceQuestion(id: "q\(n)", text: "t", name: "", votes: 0, status: status, created: String(format: "2026-01-01T10:%02d:%02dZ", n / 60, n % 60))
        }
        // The two oldest are still open; 150 newer ones are dealt with.
        let all = [q(0, .new), q(1, .shown)] + (2..<152).map { q($0, $0 % 2 == 0 ? .answered : .hidden) }
        let sent = CoHostRules.questionsToSend(all, openFirst: true)
        XCTAssertEqual(sent.count, CoHostRules.maxQuestions)
        XCTAssertEqual(sent.suffix(2).map(\.id), ["q1", "q0"])
        XCTAssertEqual(sent.first?.id, "q151")
        XCTAssertEqual(sent.map(\.created), sent.map(\.created).sorted(by: >))
        XCTAssertFalse(CoHostRules.questionsToSend(all, openFirst: false).contains { $0.id == "q0" })
        XCTAssertEqual(CoHostRules.questionsToSend(Array(all.prefix(50)), openFirst: true).count, 50)
    }

    /// The page offers the audience screen\u{2019}s picture only while this Mac draws that screen.
    func testTheAudiencePictureIsOfferedOnlyWhileThisMacDrawsTheScreen() {
        var m = room()
        XCTAssertEqual(controls(m).previews, ["recording"])
        m.audience?.isOn = true
        XCTAssertEqual(controls(m).previews, ["recording"], "a presenter\u{2019}s laptop has it")
        m.audience?.drawnHere = true
        XCTAssertEqual(controls(m).previews, ["recording", "audience"])
        m.phase = .opening
        XCTAssertEqual(controls(m).previews, ["recording"])
    }

    private typealias Command = CoHostRules.RoomCommand

    private var did: [String] = []
    private var sends = true
    private var authors: [String] = []

    private var actions: RoomActions {
        var a = RoomActions()
        a.setMic = { self.did.append("mic \($0)") }
        a.letIn = { self.did.append("let in \($0)") }
        a.letAllIn = { self.did.append("let all \($0.joined(separator: " "))") }
        a.notNow = { self.did.append("not now \($0)") }
        a.muteEveryone = { self.did.append("mute everyone") }
        a.setLocked = { self.did.append("locked \($0)") }
        a.setOnlyYouShare = { self.did.append("only you \($0)") }
        a.removeConfirmed = { self.did.append("remove \($0)") }
        a.shareStep = { self.did.append("share \($0)") }
        a.stopShare = { self.did.append("stop share") }
        a.recordSeparately = { self.did.append("separate \($0)") }
        a.chooseRecordingMode = { self.did.append("layout \($0.kept)") }
        a.audience.turnOn = { self.did.append("audience on \($0)") }
        a.audience.turnOff = { self.did.append("audience off") }
        a.audience.turnOffLaptop = { self.did.append("audience off laptop") }
        a.audience.press = { self.did.append("part \($0.rawValue)") }
        a.sayToEveryone = { self.did.append("say \($0)"); return self.sends }
        a.sayToEveryoneAs = { self.did.append("say \($0)"); self.authors.append($1); return self.sends }
        a.setQuestionsConfirmed = { self.did.append("questions \($0)") }
        a.cancelCountdown = { self.did.append("cancel countdown") }
        a.markMoment = { self.did.append("mark") }
        a.confirmClose = { self.did.append("close") }
        a.toastButton = { self.did.append("first button") }
        a.toastSecondButton = { self.did.append("second button") }
        // Presses that ask on the Mac: the web never goes this way.
        a.askToClose = { XCTFail("asked on the Mac") }
        // Sound, camera and stopping the second camera (the page asks first) ask nothing on the Mac; the rest of a
        // person\u{2019}s menu is never pressed from the web.
        a.personMenu = { person, entry in
            guard [.mute, .askUnmute, .stopVideo, .askVideo, .stopCamera].contains(entry) else { return XCTFail("asked on the Mac") }
            self.did.append("\(person) \(entry)")
        }
        a.switchQuestions = { XCTFail("asked on the Mac") }
        return a
    }

    /// A room with everything going on.
    private func room() -> RoomModel {
        var m = RoomModel(room: SavedRoom(name: "Hall"))
        m.phase = .live
        m.offersSecurity = true
        m.recording = RoomTake(seconds: 5, paused: false)
        m.people = [
            RoomPerson(id: "you", name: "You", tint: .sage, place: "This Mac", isYou: true),
            RoomPerson(id: "phone-1", name: "Ada\u{2019}s iPhone", tint: .oat, place: "Phone", isYourDevice: true, menu: [.remove]),
            RoomPerson(id: "zoom:1", name: "Maya", tint: .oat, place: "Participant", isRemote: true, menu: [.mute, .remove]),
            RoomPerson(id: "direct:k/2", name: "Noor", tint: .oat, place: "Participant", isRemote: true, micOn: false, menu: [.remove]),
            RoomPerson(id: "crew:op", name: "Priya", tint: .oat, pass: .crew, place: "Operator", menu: [.makeModerator, .remove]),
            RoomPerson(id: "crew:mod", name: "Omar", tint: .oat, pass: .crew, place: "Moderator", menu: [.makeOperator, .remove]),
            RoomPerson(id: "crew:web", name: "Ada", tint: .oat, pass: .crew, place: "You, controlling from the web", menu: [.remove]),
        ]
        m.callMutable = true
        m.people.append(RoomPerson(id: "zoom:3", name: "Elif", tint: .oat, place: "Participant", isRemote: true, menu: [.mute, .remove]))
        m.knocks = [RoomKnock(id: "zoom:8", name: "Ravi", detail: ""), RoomKnock(id: "laptop:a", name: "Sam", detail: ""),
                    RoomKnock(id: "crew:b", name: "Lee", detail: ""), RoomKnock(id: "direct:z", name: "Kim", detail: "")]
        m.waiting = [RoomKnock(id: "zoom:9", name: "Ben", detail: "")]
        m.room.setup = { var s = RoomSetup(); s.share = RoomKeptShare(what: .screen, display: "d1", name: "Keynote"); return s }()
        var audience = RoomAudience()
        audience.displays = [RoomAudienceDisplay(id: "tv", name: "TV")]
        audience.offered = [.room, .chat]
        audience.lit = [.room]
        m.audience = audience
        m.toast = RoomToast(text: Self.back, button: RoomShareAgain.button, second: RoomShareAgain.notNow)
        return m
    }

    private static let back = "LG TV is back."

    private let facts = RoomShareFacts(displays: [RoomShareDisplay(id: "d1", name: "Keynote", isMain: true)])

    private func controls(_ m: RoomModel, facts: RoomShareFacts? = nil) -> CoHostRules.WebRoom {
        RoomWebControls.make(m, hostName: "Ada", share: RoomWebControls.share(m, facts: facts ?? self.facts))
    }

    @discardableResult
    private func press(_ command: Command, _ role: String = "operator", owner: Bool = true, in model: RoomModel? = nil) -> CoHostRules.RoomOutcome {
        let m = model ?? room()
        return RoomWebControls.perform(command, from: .init(role: role, owner: owner), model: m, hostName: "Ada",
                                       share: RoomWebControls.share(m, facts: facts), actions: actions)
    }

    private static let secondRow = RoomPerson(id: RoomSecondCameraRules.person, name: "Logi", tint: .oat,
                                              place: "Your second camera", isYourDevice: true, isSecondCamera: true,
                                              menu: [.stopCamera])

    /// Every action, with what the full room allows it to say, and what it does.
    private func every() -> [(Command, String)] {
        let now = controls(room())
        var sharing = room()
        sharing.iAmSharing = true
        var counting = room()
        counting.countdown = 2
        return [
            (.mic(false), "mic false"), (.door(allow: true, ids: ["zoom:8"]), "let in zoom:8"), (.muteEveryone, "mute everyone"),
            (.lock(true), "locked true"), (.onlyHostShares(true), "only you true"),
            (.remove("zoom:1"), "remove zoom:1"), (.personMedia("zoom:1", "mute"), "zoom:1 mute"),
            (.shareStart(now.share!.id), "share screen(\"d1\")"), (.shareStop, "stop share"),
            (.layout("auto"), "layout auto"), (.audience(true), "audience on tv"), (.audiencePart("chat", true), "part chat"),
            (.chat("Hi"), "say Hi"), (.questions(false), "questions false"), (.cancelCountdown, "cancel countdown"),
            (.mark, "mark"), (.close(now.close!.token), ""),
            (.shareAgain(Self.back), "first button"), (.shareAgainNotNow(Self.back), "second button"),
            (.stopSecondCamera, "second-camera stopCamera"),
        ]
    }

    private func model(for command: Command) -> RoomModel {
        var m = room()
        if command == .shareStop { m.iAmSharing = true }
        if command == .cancelCountdown { m.countdown = 2 }
        if command == .stopSecondCamera { m.people.append(Self.secondRow) }
        return m
    }

    /// The names, arguments and limits the service checks too (`rooms-controls.test.js` reads the same file).
    func testTheMacAndTheServiceShareOneListOfRoomCommands() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("server/questions/test/rooms-actions-fixtures.json")
        let shared = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let commands = try XCTUnwrap(shared["commands"] as? [String: [String: Any]])
        XCTAssertEqual(commands.count, 33)
        for (type, want) in commands {
            let command = Command.decode(type: type, args: try XCTUnwrap(want["args"] as? [String: Any]))
            XCTAssertNotNil(command, type)
            XCTAssertEqual(command?.needs.can, want["can"] as? String, type)
            let who = command.map { [.moderator: "mod", .operatorRole: "op", .owner: "owner"][$0.needs.who] }
            XCTAssertEqual(who, want["who"] as? String, type)
            var wrong = try XCTUnwrap(want["wrong"] as? [String: Any])
            let wrongType = try XCTUnwrap(wrong.removeValue(forKey: "type") as? String)
            XCTAssertNil(Command.decode(type: wrongType, args: wrong), "\(type) takes its wrong example")
        }
        let limits = try XCTUnwrap(shared["limits"] as? [String: Int])
        let door = try XCTUnwrap(limits["door"]), chat = try XCTUnwrap(limits["chat"]), again = try XCTUnwrap(limits["again"])
        for (over, taken) in [(0, true), (1, false)] {
            let ids = (0..<door + over).map { "d\($0)" }
            XCTAssertEqual(Command.decode(type: "door", args: ["allow": true, "ids": ids]) != nil, taken, "door")
            let text = String(repeating: "x", count: chat + over)
            XCTAssertEqual(Command.decode(type: "chatSend", args: ["text": text]) != nil, taken, "chat")
            let words = String(repeating: "x", count: again + over)
            XCTAssertEqual(Command.decode(type: "shareAgain", args: ["words": words]) != nil, taken, "again")
        }
        for choice in try XCTUnwrap(shared["shareChoices"] as? [String]) {
            XCTAssertNotNil(Command.decode(type: "shareAnswer", args: ["askId": "q1", "choice": choice]), choice)
        }
    }

    func testEveryRoleAndEveryAction() {
        let moderators: Set<String> = ["door", "remove", "chat"]
        for (command, does) in every() {
            for (role, owner) in [("operator", true), ("operator", false), ("moderator", false), ("", false)] {
                did = []
                let outcome = press(command, role, owner: owner, in: model(for: command))
                let word = command.needs.can
                let allowed = owner || (role == "operator" && word != "close") || moderators.contains(word)
                if allowed {
                    XCTAssertEqual(outcome, word == "close" ? .close : .done, "\(word) \(role) \(owner)")
                    XCTAssertEqual(did, does.isEmpty ? [] : [does], "\(word) \(role) \(owner)")
                } else {
                    XCTAssertEqual(outcome, .refused(word == "close" ? RoomWebControls.hostOnly : RoomWebControls.operatorOnly),
                                   "\(word) \(role) \(owner)")
                    XCTAssertEqual(did, [], "\(word) \(role) \(owner)")
                }
            }
        }
    }

    // MARK: The second camera

    func testTheSecondCameraHasAStopAndAPairedPhoneIsOnlyAPhone() {
        var m = room()
        func row(_ id: String) -> CoHostRules.WebRoom.Person? { controls(m).people?.first { $0.id == id } }
        XCTAssertEqual(row("phone-1")?.device, "phone")
        XCTAssertNil(row("phone-1")?.stop)
        XCTAssertNil(row("zoom:1")?.device)
        XCTAssertFalse(controls(m).can.contains("stopSecondCamera"))
        XCTAssertEqual(press(.stopSecondCamera, in: m), .refused(RoomWebControls.cannot))
        // Your phone by the code, its camera still off: it is the second camera and nothing else.
        m.people.append(RoomPerson(id: "direct:p1", name: "iPhone", tint: .oat, place: RoomSecondCameraRules.heading,
                                   isYourDevice: true, menu: [.turnMicOn, .stopCamera]))
        XCTAssertEqual(row("direct:p1")?.device, "camera")
        XCTAssertEqual(row("direct:p1")?.stop, true)
        XCTAssertTrue(controls(m).can.contains("stopSecondCamera"))
        did = []
        XCTAssertEqual(press(.stopSecondCamera, in: m), .done)
        XCTAssertEqual(did, ["direct:p1 stopCamera"])
    }

    // MARK: Who wrote it

    func testAHelpersLineCarriesTheirNameAndYoursDoesNot() {
        let m = room()
        func say(_ sender: CoHostRules.RoomSender) {
            _ = RoomWebControls.perform(.chat("Hi"), from: sender, model: m, hostName: "Ada", share: nil, actions: actions)
        }
        say(.init(role: "operator", owner: true, name: "Ada"))
        XCTAssertEqual(authors, [], "yours is yours")
        say(.init(role: "moderator", name: "Maya"))
        say(.init(role: "operator", name: "Omar"))
        say(.init(role: "moderator", name: String(repeating: "a", count: 60)))
        XCTAssertEqual(Array(authors.prefix(2)), ["Maya (Moderator)", "Omar (Operator)"])
        XCTAssertTrue(authors[2].hasSuffix(" (Moderator)"))
        XCTAssertEqual(authors[2].utf16.count, 40, "a page shows 40; the role is never cut off")
    }

    // MARK: What the Mac could not do

    private func outcome(_ command: Command, _ change: (inout RoomModel) -> Void) -> CoHostRules.RoomOutcome {
        let m = model(for: command)
        var after = m
        change(&after)
        return RoomWebControls.perform(command, from: .init(role: "operator", owner: true), model: m, hostName: "Ada",
                                       share: RoomWebControls.share(m, facts: facts), actions: actions) { after }
    }

    private func said(_ words: String, button: String = "OK", passes: Bool = false) -> (inout RoomModel) -> Void {
        { m in
            m.toastsSaid += 1
            m.lastToast = RoomToast(text: words, button: button, passes: passes)
        }
    }

    func testAPressThatFailedAnswersWithTheMacsWords() {
        let letIn = "Ravi couldn\u{2019}t be let in. Try again."
        XCTAssertEqual(outcome(.door(allow: true, ids: ["zoom:8"]), said(letIn)), .refused(letIn))
        XCTAssertEqual(outcome(.door(allow: true, ids: ["zoom:8", "direct:z"]), said(letIn)), .refused(letIn))
        XCTAssertEqual(outcome(.muteEveryone, said("Everyone couldn\u{2019}t be muted.")), .refused("Everyone couldn\u{2019}t be muted."))
        XCTAssertEqual(outcome(.mark, said("That moment couldn\u{2019}t be saved. Mark it again.")),
                       .refused("That moment couldn\u{2019}t be saved. Mark it again."))
        XCTAssertEqual(outcome(.mark, said("Marked at 00:05.")), .done)
        XCTAssertEqual(outcome(.shareStart(controls(room()).share!.id), said("No screen.", button: "Open Settings")), .refused("No screen."))
        XCTAssertEqual(outcome(.audiencePart("chat", true), said("No.")), .refused("No."))
    }

    func testGoodNewsAndOldWordsAreNotFailures() {
        XCTAssertEqual(outcome(.muteEveryone, said("Recording.", passes: true)), .done)
        XCTAssertEqual(outcome(.audiencePart("chat", true), said("The screen came on.", button: "Turn off")), .done)
        XCTAssertEqual(outcome(.muteEveryone, { $0.lastToast = RoomToast(text: "old", button: "OK") }), .done)
        XCTAssertEqual(outcome(.shareStop, said("anything")), .done)
    }

    func testAPressSeenNotToHaveHappenedSaysSo() {
        XCTAssertEqual(outcome(.audience(true), { $0.audience?.note = "Unplugged." }), .refused("Unplugged."))
        XCTAssertEqual(outcome(.audience(true), { $0.audience?.isOn = true }), .done)
        XCTAssertEqual(outcome(.cancelCountdown, { _ in }), .refused(RoomWebControls.cannot))
        XCTAssertEqual(outcome(.cancelCountdown, { $0.countdown = nil }), .done)
        XCTAssertEqual(outcome(.door(allow: true, ids: ["direct:z"]), { $0.add = RoomAddState(panel: .participant) }),
                       .refused(RoomLetAll.said(failed: ["Kim"])!), "only the Mac\u{2019}s guest page says why")
    }

    func testWhatIsKnownLaterStaysOnThePageUntilTheNextPress() {
        let m = room()
        var failed = m
        failed.problem = RoomProblem(kind: .shareRefused, text: "Participants can\u{2019}t see your screen.", button: "Stop sharing")
        var later = RoomWebSaid()
        later.pressed(.shareStart("s"), before: m, outcome: .done, at: 0)
        XCTAssertNil(later.follow(m, at: 1))
        XCTAssertEqual(later.follow(failed, at: 5), failed.problem?.text)
        XCTAssertEqual(later.follow(m, at: 500), failed.problem?.text, "until the next press")
        later.pressed(.mic(true), before: m, outcome: .done, at: 501)
        XCTAssertNil(later.follow(failed, at: 502), "another press, nothing of the old one")
        later.pressed(.shareStart("s"), before: m, outcome: .done, at: 600)
        XCTAssertNil(later.follow(failed, at: 700), "too long after to be that press")
        later.pressed(.shareStart("s"), before: m, outcome: .refused("no"), at: 800)
        XCTAssertNil(later.follow(failed, at: 801), "already answered")
        var door = m
        said("Sam couldn\u{2019}t be let in. Try again.")(&door)
        later.pressed(.door(allow: true, ids: []), before: m, outcome: .done, at: 900)
        XCTAssertEqual(later.follow(door, at: 901), "Sam couldn\u{2019}t be let in. Try again.")
    }

    func testEveryShortMessageIsCounted() {
        var state = RoomVisitState()
        state.toast = RoomToast(text: "a", button: "OK")
        state.toast = nil
        state.toast = RoomToast(text: "a", button: "OK")
        XCTAssertEqual(state.toastsSaid, 2, "the same words twice are heard twice")
        XCTAssertEqual(state.lastToast?.text, "a")
    }

    func testARemovalOrALostGuestIsSaidUntilTheServiceHasIt() {
        for status in [0, 429, 500, 503] { XCTAssertFalse(GuestLinkRules.wasHeard(status: status), "\(status)") }
        for status in [200, 403, 404] { XCTAssertTrue(GuestLinkRules.wasHeard(status: status), "\(status)") }
    }

    func testARoomOpeningTakesNoPressButWhatItLists() {
        var opening = room()
        opening.phase = .opening
        XCTAssertEqual(controls(opening).can, ["close"])
    }

    func testAPressThatNoLongerFitsIsRefused() {
        let m = room()
        var quiet = m
        quiet.recording = nil
        quiet.knocks = []
        quiet.waiting = []
        quiet.micBlocked = true
        quiet.offersSecurity = false
        quiet.questionsSignIn = "Sign in"
        quiet.people = [m.people[0]]
        quiet.audience = nil
        for command: Command in [.mark, .cancelCountdown, .door(allow: true, ids: ["zoom:8"]), .mic(true), .questions(true),
                                 .muteEveryone, .lock(true), .onlyHostShares(false), .remove("zoom:1"), .audience(true), .audiencePart("chat", true), .shareStop] {
            XCTAssertEqual(press(command, in: quiet), .refused(RoomWebControls.cannot), command.logName)
        }
        XCTAssertEqual(press(.door(allow: true, ids: ["zoom:77"])), .refused(RoomWebControls.nobodyWaiting))
        XCTAssertEqual(press(.remove("zoom:77")), .refused(RoomWebControls.gone))
        XCTAssertEqual(press(.shareStart("screen.1")), .refused(RoomWebControls.changed))
        XCTAssertEqual(press(.close("c.old")), .refused(RoomWebControls.changed))
        XCTAssertEqual(press(.layout("person.9")), .refused(RoomWebControls.changed))
        XCTAssertEqual(press(.audiencePart("people", true)), .refused(RoomWebControls.changed))
        XCTAssertEqual(did, [])
        sends = false
        XCTAssertEqual(press(.chat("Hi")), .refused(RoomChatRules.notSentWords))
    }

    func testSettingWhatIsAlreadySoPressesNothing() {
        XCTAssertEqual(press(.audience(false)), .done)
        XCTAssertEqual(press(.audiencePart("room", true)), .done)
        XCTAssertEqual(press(.layout("same")), .done)
        XCTAssertEqual(did, [])
    }

    func testPeopleRolesAndWhoMayBeRemoved() {
        let people = controls(room()).people!
        XCTAssertEqual(people.map(\.name), ["Ada", "Ada\u{2019}s iPhone", "Maya", "Noor", "Priya", "Omar", "Elif"],
                       "not your own console")
        XCTAssertEqual(people.map(\.role), ["", "", "", "", "operator", "moderator", ""])
        XCTAssertEqual(people.map(\.tier), [nil, "team", nil, nil, "team", "team", nil])
        XCTAssertNil(people[1].remove, "your own phone is only listed")
        XCTAssertEqual(people[0].you, true)
        XCTAssertNil(people[0].remove)
        XCTAssertTrue(people[3].id.hasPrefix("x."), "an id the service would not read stands as its hash")
        XCTAssertEqual(press(.remove(people[3].id), "moderator", owner: false), .done)
        XCTAssertEqual(press(.remove("crew:op"), "operator", owner: false), .refused(RoomWebControls.hostRemoves))
        XCTAssertEqual(press(.remove("crew:op")), .done)
        XCTAssertEqual(press(.remove("phone-1")), .refused(RoomWebControls.gone))
        XCTAssertEqual(press(.remove("crew:web")), .refused(RoomWebControls.gone))
        XCTAssertEqual(did, ["remove direct:k/2", "remove crew:op"])
    }

    func testAPersonsSoundAndCameraAreOfferedByTheirMenu() {
        var m = room()
        m.people[2].menu = [.mute, .stopVideo, .remove]
        m.people[3].menu = [.askUnmute, .askVideo, .remove]
        let out = controls(m)
        XCTAssertEqual(out.people!.map(\.sound), [nil, nil, "mute", "ask", nil, nil, "mute"])
        XCTAssertEqual(out.people!.map(\.video), [nil, nil, "stop", "ask", nil, nil, nil])
        XCTAssertTrue(out.can.contains("personMedia"))
        let noor = out.people![3].id
        XCTAssertEqual(press(.personMedia(noor, "askUnmute"), owner: false, in: m), .done)
        XCTAssertEqual(press(.personMedia("zoom:1", "stopVideo"), in: m), .done)
        XCTAssertEqual(press(.personMedia(noor, "mute"), in: m), .refused(RoomWebControls.changed))
        XCTAssertEqual(press(.personMedia("zoom:99", "mute"), in: m), .refused(RoomWebControls.gone))
        XCTAssertEqual(press(.personMedia("zoom:1", "mute"), "moderator", owner: false, in: m), .refused(RoomWebControls.operatorOnly))
        XCTAssertEqual(did, ["direct:k/2 askUnmute", "zoom:1 stopVideo"])
        XCTAssertNil(Command.decode(type: "personMedia", args: ["personId": "zoom:1", "what": "unmute"]))
    }

    func testTheDoorIsTheCallsAndTheLinksAndOnlyThoseNamed() {
        let door = controls(room()).door!
        XCTAssertEqual(door.map(\.name), ["Ravi", "Kim", "Ben"])
        XCTAssertEqual(door.map { $0.waiting == true }, [false, false, true])
        press(.door(allow: true, ids: ["zoom:8", "direct:z", "gone", "laptop:a"]))
        press(.door(allow: false, ids: ["zoom:8"]))
        XCTAssertEqual(did, ["let all zoom:8 direct:z", "not now zoom:8"])
    }

    func testOnlyWhatWasWrittenToEveryoneLeavesTheMac() {
        func line(_ id: String, _ text: String, everyone: Bool, with: String? = nil) -> RoomChatLine {
            var l = RoomChatLine(id: id, name: "Maya", text: text)
            l.toEveryone = everyone
            l.privateWith = with
            return l
        }
        var m = room()
        // A panelist-only or waiting-room line has nobody in `privateWith`.
        m.chat = [line("1", "hello", everyone: true), line("2", "panelists only", everyone: false),
                  line("3", "to you", everyone: false, with: "Maya"), line("4", "odd", everyone: true, with: "Maya"),
                  line("5", "unknown", everyone: false)]
        XCTAssertEqual(controls(m).chat?.map(\.text), ["hello"])
        m.chat = (0..<60).map { line("\($0)", String(repeating: "a", count: 900), everyone: true) }
        XCTAssertEqual(controls(m).chat?.count, 40)
        XCTAssertEqual(controls(m).chat?.first?.id, "20")
        XCTAssertEqual(controls(m).chat?.first?.text.count, 500)
        m.chat = [line("e", String(repeating: "\u{1F600}", count: 500), everyone: true)]
        XCTAssertEqual(controls(m).chat?.first?.text.utf16.count, 500, "the service counts UTF-16")
    }

    func testTheWebNeverSharesAScreenTheRoomIsUsing() {
        var used = facts
        used.displays.append(RoomShareDisplay(id: "d2", name: "Side"))
        used.taken = ["d1"]
        let share = RoomWebControls.share(room(), facts: used)
        XCTAssertEqual(share?.step, .screen("d2"))
        XCTAssertEqual(share?.name, "Side")
        used.taken = ["d1", "d2"]
        XCTAssertNil(RoomWebControls.share(room(), facts: used))
    }

    func testWhatShareWouldStartIsOfferedOnlyWhenNothingHasToBeAsked() {
        var m = room()
        let screen = controls(m)
        XCTAssertEqual(screen.share?.name, "Keynote")
        XCTAssertTrue(screen.can.contains("shareStart"))
        var refused = facts
        refused.allowed = false
        XCTAssertNil(controls(m, facts: refused).share)
        // Another screen under the same name is another thing to show.
        var other = facts
        other.displays = [RoomShareDisplay(id: "d2", name: "TV", isMain: true)]
        XCTAssertNotEqual(controls(m, facts: other).share?.id, screen.share?.id)
        m.room.setup?.share = RoomKeptShare(what: .window, appID: "k", app: "Keynote", title: "Talk")
        XCTAssertNil(controls(m).share, "that window is not open")
        var open = facts
        open.windows = [RoomWindowChoice(id: "7", app: "Keynote", title: "Talk", appID: "k")]
        XCTAssertEqual(controls(m, facts: open).share?.name, "Keynote: Talk")
        m.room.setup = nil
        XCTAssertNil(controls(m).share, "never shared")
        m.iAmSharing = true
        XCTAssertEqual(controls(m).share?.on, true)
        XCTAssertTrue(controls(m).can.contains("shareStop"))
        XCTAssertFalse(controls(m).can.contains("shareStart"))
    }

    func testTheAudienceScreenTurnsOnOnlyWithOneScreenAndNothingToAsk() {
        var m = room()
        m.audience?.displays.append(RoomAudienceDisplay(id: "tv2", name: "TV 2"))
        XCTAssertFalse(controls(m).can.contains("audience"))
        m.audience?.isOn = true
        XCTAssertTrue(controls(m).can.contains("audience"))
        press(.audience(false), in: m)
        XCTAssertEqual(did, ["audience off"])
        m = room()
        let tv = m.audience?.displays.first
        m.audience?.ask = tv.map { DisplayAsk(id: $0.id, name: $0.name) }
        XCTAssertFalse(controls(m).can.contains("audience"))
    }

    func testLayoutsAreTheMacsAndSameAsMyView() {
        let c = controls(room())
        XCTAssertEqual(c.layout, "same")
        XCTAssertEqual(c.layouts?.first, .init(id: "same", title: "Same as my view", group: "main", tiles: []))
        var m = room()
        m.separate = RoomRecordingView(mode: .person(4), people: [.init(id: 4, name: "Maya")])
        XCTAssertEqual(controls(m).layout, "person.4")
        press(.layout("same"), in: m)
        press(.layout("justMe"), in: m)
        XCTAssertEqual(did, ["separate false", "layout justMe"])
        var alone = room()
        alone.people = [alone.people[0]]
        XCTAssertTrue(controls(alone).can.contains("layout"), "every ready-made one is listed, alone or not")
    }

    func testTheCloseWordsAreTheMacsAndTheTokenFollowsWhatIsLost() {
        var m = room()
        let first = controls(m).close!
        XCTAssertEqual(first.title, m.closeSheet.title)
        XCTAssertEqual(first.text, m.closeSheet.text)
        XCTAssertEqual(first.button, m.closeSheet.button)
        m.recording = RoomTake(seconds: 90, paused: false)
        XCTAssertEqual(controls(m).close?.token, first.token, "no ticking time")
        m.disconnectsNames = ["Maya"]
        XCTAssertNotEqual(controls(m).close?.token, first.token)
    }

    // MARK: The wire

    func testTheServicesActionsAreRead() throws {
        func incoming(_ type: String, _ args: String, owner: Bool = false) -> CoHostRules.Incoming? {
            let json = "{\"seq\":1,\"type\":\"action\",\"at\":5,\"data\":{\"id\":\"a\",\"rev\":2,\"type\":\"\(type)\",\(args)"
                + "\"from\":{\"id\":\"u1\",\"name\":\"Priya\"\(owner ? ",\"owner\":true" : "")},\"at\":5}}"
            guard case .action(let a)? = CoHostRules.decodeHostEvent(Data(json.utf8))?.payload else { return nil }
            return a
        }
        let all: [(String, String, Command)] = [
            ("setRoomMic", "\"on\":false,", .mic(false)), ("door", "\"allow\":true,\"ids\":[\"d1\"],", .door(allow: true, ids: ["d1"])),
            ("muteEveryone", "", .muteEveryone), ("removePerson", "\"personId\":\"u2\",", .remove("u2")),
            ("shareStart", "\"shareId\":\"s1\",", .shareStart("s1")), ("shareStop", "", .shareStop),
            ("setRoomLayout", "\"layout\":\"auto\",", .layout("auto")), ("setAudience", "\"on\":true,", .audience(true)),
            ("setAudiencePart", "\"part\":\"chat\",\"on\":true,", .audiencePart("chat", true)),
            ("chatSend", "\"text\":\"Hi all\",", .chat("Hi all")), ("setQuestions", "\"on\":false,", .questions(false)),
            ("cancelCountdown", "", .cancelCountdown), ("roomMark", "", .mark), ("closeRoom", "\"token\":\"t1\",", .close("t1")),
            ("shareAgain", "\"words\":\"LG TV is back.\",", .shareAgain(Self.back)),
            ("shareAgainNotNow", "\"words\":\"LG TV is back.\",", .shareAgainNotNow(Self.back)),
        ]
        for (type, args, command) in all {
            let a = try XCTUnwrap(incoming(type, args), type)
            XCTAssertEqual(a.room, command, type)
            XCTAssertEqual(a.decoded, .refused(CoHostRules.unknownActionError), "everyday Greenroom takes it as before: \(type)")
            XCTAssertEqual([a.fromID, a.fromName], ["u1", "Priya"])
            XCTAssertFalse(a.fromOwner)
        }
        XCTAssertEqual(incoming("closeRoom", "\"token\":\"t1\",", owner: true)?.fromOwner, true)
        XCTAssertNil(incoming("setRoomMic", "\"on\":1,")?.room)
        XCTAssertNil(incoming("chatSend", "\"text\":\"\(String(repeating: "a", count: 501))\",")?.room)
        XCTAssertNil(incoming("record", "")?.room)
        XCTAssertNil(incoming("shareAgain", "")?.room)
    }

    /// "LG TV is back." (`RoomShareAgain`): said on the web while the Mac says it, and only that one can be answered.
    func testShareAgainIsTheMacsLineAndOnlyWhileItIsThere() throws {
        XCTAssertEqual(controls(room()).again, Self.back)
        XCTAssertTrue(controls(room()).can.contains("shareAgain"))
        for toast in [nil, RoomToast(text: "LG TV was unplugged. You\u{2019}re not sharing now.", button: "OK")] {
            var m = room()
            m.toast = toast
            XCTAssertNil(controls(m).again)
            XCTAssertFalse(controls(m).can.contains("shareAgain"))
            XCTAssertEqual(press(.shareAgain(Self.back), in: m), .refused(RoomWebControls.cannot))
        }
        // Another screen came back since the page drew its line.
        XCTAssertEqual(press(.shareAgain("Projector is back.")), .refused(RoomWebControls.changed))
        XCTAssertEqual(press(.shareAgainNotNow("Projector is back.")), .refused(RoomWebControls.changed))
        XCTAssertEqual(did, [])
        // A long window title is cut for the service, and what comes back is what was sent.
        var long = room()
        long.toast?.text = String(repeating: "a", count: 300) + " is back."
        let said = try XCTUnwrap(controls(long).again)
        XCTAssertEqual(said.utf16.count, 200)
        XCTAssertEqual(press(.shareAgain(said), in: long), .done)
        XCTAssertEqual(try state(snapshot(room: true, web: controls(room())))["again"] as? String, Self.back)
    }

    private func snapshot(room: Bool, web: CoHostRules.WebRoom?, questions: [AudienceQuestion] = []) -> CoHostRules.Snapshot {
        var input = CoHostRules.Input()
        input.sessionName = "Hall"
        input.room = room
        input.web = web
        input.questions = questions
        return CoHostRules.snapshot(input, clock: nil, nowMs: 1, thumbs: [:])
    }

    private func state(_ s: CoHostRules.Snapshot) throws -> [String: Any] {
        let body = try XCTUnwrap(CoHostRules.encode(s, rev: 1))
        let o = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        return try XCTUnwrap(o["state"] as? [String: Any])
    }

    func testTheFieldsGoOnlyWithARoomsSnapshot() throws {
        let web = controls(room())
        let sent = try state(snapshot(room: true, web: web))
        XCTAssertEqual(sent["can"] as? [String], web.can)
        XCTAssertEqual(sent["micOn"] as? Bool, true)
        XCTAssertNil(sent["web"])
        let everyday = try state(snapshot(room: false, web: web))
        for key in ["can", "micOn", "door", "people", "share", "layouts", "layout", "audience", "chat", "close", "again"] {
            XCTAssertNil(everyday[key], key)
        }
    }

    /// Bodies for the service\u{2019}s own parser (`ROOM_WEB_STATE` names the file).
    func testATooLargeSnapshotLosesChatFirst() throws {
        var m = room()
        m.chat = (0..<40).map {
            var l = RoomChatLine(id: "\($0)", name: "Maya", text: String(repeating: "\u{1F600}", count: 500))
            l.toEveryone = true
            return l
        }
        let big = controls(m)
        let body = try XCTUnwrap(CoHostRules.encode(snapshot(room: true, web: big), rev: 1))
        XCTAssertLessThanOrEqual(body.count, CoHostRules.stateMaxBytes + 40)
        let sent = try state(snapshot(room: true, web: big))
        XCTAssertEqual((sent["chat"] as? [[String: Any]])?.last?["id"] as? String, "39", "the newest stay")

        var sharing = room()
        sharing.iAmSharing = true
        sharing.countdown = 2
        let bodies = try [big, controls(room()), controls(sharing)].map {
            String(decoding: try XCTUnwrap(CoHostRules.encode(snapshot(room: true, web: $0), rev: 1)), as: UTF8.self)
        }
        if let file = ProcessInfo.processInfo.environment["ROOM_WEB_STATE"] {
            try bodies.joined(separator: "\n").write(toFile: file, atomically: true, encoding: .utf8)
        }
    }

    // MARK: The new presses keep their owners

    func testTheConfirmedPressesAskNothing() {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("webctl-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let engine = FakeRoom()
        let visit = RoomVisit(engine: engine, library: RoomLibrary(folder: home, firstName: "Hall"))
        let id = visit.library.rooms[0].id
        XCTAssertTrue(visit.open(id))
        engine.up()
        let entrance = RoomEntrance(engine: engine, visit: visit)
        let panels = RoomPanels(engine: engine, visit: visit, entrance: entrance)
        var model = room()
        entrance.shown = { model }
        panels.shown = { model }
        entrance.ask = { _, _ in XCTFail("asked on the Mac") }
        var a = RoomActions()
        entrance.wire(&a)
        panels.wire(&a)

        a.removeConfirmed("zoom:1")
        XCTAssertEqual(engine.asked, ["remove 1"])
        a.removeConfirmed("zoom:77")
        XCTAssertEqual(engine.asked, ["remove 1"])

        visit.library.update(id) { $0.questionsOn = true }
        engine.roomQuestionsLostIfOff = 2
        a.setQuestionsConfirmed(true)
        XCTAssertEqual(visit.library.room(id)?.questionsOn, true)
        a.setQuestionsConfirmed(false)
        XCTAssertNil(panels.question)
        XCTAssertEqual(visit.library.room(id)?.questionsOn, false)
        XCTAssertTrue(engine.asked.contains("questions off"))
        model.room.questionsOn = false
    }
}
