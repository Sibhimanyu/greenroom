// Joining, notices and people: the states no sample has, drawn through the real screen.
import SwiftUI

@MainActor final class OneState: RoomStore {
    let layoutDoor = RoomLayoutDoor()
    let rooms: [SavedRoom] = []
    let current: RoomModel?
    let page: RoomsPage
    let list: RoomsList
    var actions: RoomActions { RoomActions() }
    var roomRecordings: [RoomRecording] { [] }
    var recordings: [RoomRecording] { [] }
    var watch: RoomWatch? { nil }
    var send: RoomSend? { nil }
    var deleteQuestion: RoomDeleteQuestion?
    func open(_ id: SavedRoom.ID) {}
    func close() {}

    init(model: RoomModel?, list: RoomsList, question: RoomDeleteQuestion? = nil) {
        current = model
        self.list = list
        page = model == nil ? .rooms : .room
        deleteQuestion = question
    }
}

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let asked = (ProcessInfo.processInfo.environment["ROOMS_STATES"] ?? "").split(separator: " ").map(String.init)
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    let base = SampleRoomStore(state: "open-a-few-rooms")
    let maya = RoomPerson(id: "zoom:1", name: "Maya Rao", tint: .wheat, place: "Participant", isRemote: true,
                          menu: [.mute, .showOnly, .message, .remove])
    let sam = RoomPerson(id: "crew:1", name: "Sam", tint: .honey, pass: .crew, place: "Moderator",
                         menu: [.makeOperator, .remove])
    let savedRoom = base.list.next.room
    func room(_ change: (inout RoomModel) -> Void) -> RoomModel {
        var m = RoomModel(room: savedRoom)
        m.people = [RoomPerson(id: "you", name: "You", tint: .sage, place: "This Mac", isYou: true), maya, sam]
        change(&m)
        return m
    }
    func line(_ facts: RoomTroubleSample) -> RoomProblem {
        RoomProblem(kind: facts.kind, text: facts.text, button: facts.button, second: facts.second)
    }
    var banner = base.list
    banner.savedWords = "Monday class is saved, 48:20"

    let states: [(String, RoomModel?, RoomsList, RoomDeleteQuestion?)] = [
        ("silent", room { $0.problem = line(.init(.micSilent, "Your microphone is silent", "Use MacBook Pro", "It\u{2019}s fine")) }, base.list, nil),
        ("lost", room { $0.problem = line(.init(.guestLost, "Maya is no longer here. They can come back with the same link.", "OK")) }, base.list, nil),
        ("lost-several", room { $0.problem = line(.init(.guestLost, "3 people are no longer here. They can come back with the same link.", "OK")) }, base.list, nil),
        ("add-choose", room { $0.add = RoomAddState(panel: .choose) }, base.list, nil),
        ("add-ready", room { $0.add = RoomAddState(panel: .participant, guest: .ready(link: "https://greenroom.app/j/4821", copied: false)) }, base.list, nil),
        ("add-help-signedout", room { $0.add = RoomAddState(panel: .moderator, helper: RoomHelperPage(signedOut: "Sign in to Greenroom to invite them.")) }, base.list, nil),
        ("disk", room { $0.problem = line(.init(.diskNearlyFull, "Room for 12 more minutes", "Free up space", "Later")) }, base.list, nil),
        ("micblocked", room {
            $0.micBlocked = true; $0.micOn = false
            $0.problem = line(.init(.micBlocked, "Greenroom can’t hear you.", "Open Microphone settings"))
        }, base.list, nil),
        ("person", room { $0.personOpen = "zoom:1"; $0.cardOpen = true }, base.list, nil),
        ("helper-card", room { $0.personOpen = "crew:1"; $0.cardOpen = true }, base.list, nil),
        ("askleave", room { _ in }, base.list,
         RoomDeleteQuestion(title: "Remove Maya Rao?", text: "They are out right away. To come back, they have to ask you.",
                            button: "Remove", keep: "Cancel")),
        ("helper", room { $0.add = RoomAddState(panel: .operatorRole, helper: RoomHelperPage(canRun: true, rows: [RoomInvitedRow(id: "1", who: "sam@example.com", role: .operatorRole, status: RoomHelperRules.notJoined)])) }, base.list, nil),
        ("nosign", room { $0.add = RoomAddState(panel: .participant, guest: .needsAccount) }, base.list, nil),
        ("nosign-signedout", room { $0.add = RoomAddState(panel: .participant, guest: .needsAccount, guestNeedsSignIn: true) }, base.list, nil),
        ("waiting", room { $0.cardOpen = true; $0.waiting = [RoomKnock(id: "zoom:2", name: "Omar", detail: "Waiting to come in")] }, base.list, nil),
        ("saved", room { $0.justSaved = RoomSavedTake(seconds: 2900, line: "Monday class, today 10:16", id: "x") }, base.list, nil),
        ("saved2", nil, banner, nil),
        ("helper-note", room { $0.helperNotes = [RoomHelperNote(id: "1", from: "Ada", text: "The mic is muted")] }, base.list, nil),
        ("helper-notes", room { $0.helperNotes = ["The mic is muted, the room cannot hear you. It has been like that since the second question started.",
                                                  "Still muted", "Now?"].enumerated().map { RoomHelperNote(id: "\($0.offset)", from: "Ada", text: $0.element) } }, base.list, nil),
        ("helper-refused", room { $0.helperNotes = [RoomHelperNote(id: "r", text: "Two operators are already in.")] }, base.list, nil),
        ("operator-taken-add", room { $0.add = RoomAddState(panel: .choose, helper: RoomHelperPage(runTaken: RoomHelperRules.seatsTaken)) }, base.list, nil),
        ("operator-taken-card", room {
            $0.people[2].runTaken = RoomHelperRules.seatsTaken
            $0.personOpen = "crew:1"; $0.cardOpen = true
        }, base.list, nil),
    ]
    for (name, here, recording) in [("closewindow", RoomPeopleHere(guests: ["Maya"]), true),
                                    ("closewindow-door", RoomPeopleHere(waiting: ["Omar"]), false)]
    where asked.isEmpty || asked.contains(name) {
        let question = RoomSessionRules.closeQuestion(recording: recording, here: here)
        RoomsRender.write(AnyView(RoomsDialogCard(RoomAskFirst.closeWindow(title: "Close Monday class?", text: question.text,
                                                                           choices: question.choices)) { _ in }),
                          size: CGSize(width: 620, height: 320), dark: false, to: out.appendingPathComponent(name + ".png"))
    }
    // The first ten minutes, and an account that ran out between two visits.
    @MainActor func both(_ name: String, _ view: () -> AnyView) {
        guard asked.isEmpty || asked.contains(name) else { return }
        for size in [RoomsLayout.window, RoomsLayout.smallestWindow] {
            RoomsMenus.shared.close()
            let suffix = size == RoomsLayout.window ? "" : "-small"
            RoomsRender.write(view(), size: size, dark: false, to: out.appendingPathComponent(name + suffix + ".png"))
        }
    }
    // The line on the slim bar, while you share.
    both("helper-bar") {
        var m = room { $0.helperNotes = [RoomHelperNote(id: "1", from: "Ada", text: "The mic is muted"),
                                         RoomHelperNote(id: "2", from: "Ada", text: "Still muted"),
                                         RoomHelperNote(id: "3", from: "Ada", text: "Now?")] }
        m.iAmSharing = true
        return AnyView(VStack {
            Spacer()
            SharingBar(model: m, actions: RoomActions(), picture: SamplePicture(model: m)).padding(.bottom, 26)
        }.frame(maxWidth: .infinity))
    }
    both("first-welcome") { AnyView(RoomsSetupView(flow: RoomsSetupFlow(progress: RoomsSetupProgress(), facts: RoomsSetupFacts()), name: "Maya\u{2019}s room")) }
    for (name, state) in [("first-blocked", "trouble-camera-blocked"), ("first-list", "open-first-time"),
                          ("first-norecordings", "after-nothing-here"), ("first-recordings", "after-all-recordings")] {
        both(name) { AnyView(RoomsScreen(store: SampleRoomStore(state: state)).roomsMenuHost()) }
    }
    both("first-access") {
        var m = RoomModel(room: savedRoom)
        m.phase = .opening
        m.people = [RoomPerson(id: "you", name: "You", tint: .sage, place: "This Mac", isYou: true)]
        return AnyView(ZStack {
            RoomsScreen(store: OneState(model: m, list: base.list)).roomsBehind(true)
            RoomsAccessCard(goOn: {}, notNow: {})
        })
    }
    both("first-watch") {
        let store = SampleRoomStore(state: "after-all-recordings")
        store.actions.watch("r1")
        return AnyView(RoomsScreen(store: store))
    }
    both("ranout-settings") {
        var values = RoomsSettingsValues.sample
        values.guestsConnected = false
        values.guestsRanOut = true
        return AnyView(RoomsSettingsSample(values: values, picker: nil, dialog: nil).roomsMenuHost())
    }
    let ranOut: [(String, RoomModel)] = [
        ("ranout-add", room { $0.add = RoomAddState(panel: .participant, guest: .needsAccount, guestAccountRanOut: true) }),
        ("ranout-failed", room {
            $0.add = RoomAddState(panel: .participant, guest: .failed(RoomGuestLink.accountRanOut), guestAccountRanOut: true)
        }),
        ("ranout-signedout", room {
            $0.add = RoomAddState(panel: .participant, guest: .needsAccount, guestNeedsSignIn: true, guestWasSignedIn: true)
        }),
        ("ranout-line", room { m in
            m.people = [m.people[0]]
            m.problem = RoomPeopleRules.guestsShutOut(waiting: true, hasLink: true, accountReady: false, signedIn: true)
        }),
        ("ranout-line-signedout", room { m in
            m.people = [m.people[0]]
            m.problem = RoomPeopleRules.guestsShutOut(waiting: true, hasLink: true, accountReady: false, signedIn: false)
        }),
    ]
    for (name, model) in ranOut {
        both(name) { AnyView(RoomsScreen(store: OneState(model: model, list: base.list)).roomsMenuHost()) }
    }
    // Without a camera: the card's three reasons, and the room that carries on.
    let you = RoomPerson(id: "you", name: "You", tint: .sage, place: "This Mac", isYou: true)
    func alone(_ change: (inout RoomModel) -> Void) -> RoomModel {
        room { m in m.people = [you]; change(&m) }
    }
    func off(_ m: inout RoomModel) {
        m.cameraOn = false
    }
    let noCamera: [(String, RoomModel)] = [
        ("nocam-refused", alone { $0.notice = RoomCameraTrouble.refused.card }),
        ("nocam-missing", alone { $0.notice = RoomCameraTrouble.missing.card }),
        ("nocam-inuse", alone { $0.notice = RoomCameraTrouble.inUse("FaceTime HD Camera").card }),
        ("nocam-room", alone { off(&$0) }),
        ("nocam-room-nomic", alone {
            off(&$0); $0.micBlocked = true; $0.micOn = false
            $0.problem = line(.init(.micBlocked, "Greenroom can\u{2019}t hear you.", "Open Microphone settings"))
        }),
    ]
    for (name, model) in noCamera {
        both(name) { AnyView(RoomsScreen(store: OneState(model: model, list: base.list)).roomsMenuHost()) }
    }
    for (name, model, list, question) in states where asked.isEmpty || asked.contains(name) {
        for size in [RoomsLayout.window, RoomsLayout.smallestWindow] {
            RoomsMenus.shared.close()
            let suffix = size == RoomsLayout.window ? "" : "-small"
            RoomsRender.write(AnyView(RoomsScreen(store: OneState(model: model, list: list, question: question)).roomsMenuHost()),
                              size: size, dark: false, to: out.appendingPathComponent(name + suffix + ".png"))
        }
    }
}

struct RoomTroubleSample {
    let kind: RoomProblem.Kind
    let text, button: String
    let second: String?
    init(_ kind: RoomProblem.Kind, _ text: String, _ button: String, _ second: String? = nil) {
        (self.kind, self.text, self.button, self.second) = (kind, text, button, second)
    }
}
