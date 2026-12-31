// Worker E: the recordings list, a room's own list, the Saved card, the Watch page, and room settings. The floor plan and the room are other workers', so plain stand-ins fill their places. Owned by worker E.
import SwiftUI

@MainActor private func draw(_ store: SampleRoomStore) -> AnyView {
    let actions = store.actions
    if store.page == .recordings {
        return AnyView(RecordingsPage(recordings: store.recordings, actions: actions))
    }
    if let watch = store.watch {
        return AnyView(RoomWatchPage(watch: watch, actions: actions))
    }
    guard let model = store.current else { return AnyView(Text("no room")) }
    let card: AnyView?
    switch model.card {
    case .recordings: card = AnyView(RoomRecordingsCard(recordings: store.roomRecordings, actions: actions))
    case .saved: card = model.justSaved.map { AnyView(SavedCard(saved: $0, actions: actions)) }
    default: card = nil
    }
    if let card {
        return AnyView(HStack(spacing: RoomsLayout.gap) {
            SamplePicture(model: model)
                .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous))
            card.frame(width: RoomsLayout.panelMax)
        }
        .padding(.horizontal, RoomsLayout.edge)
        .padding(.bottom, RoomsLayout.edge)
        .padding(.top, RoomsLayout.titleBar))
    }
    switch store.page {
    case .roomSettings:
        return AnyView(RoomSettingsView(page: model.settingsPage, actions: actions, onClose: {}).frame(width: RoomsLayout.panelMax))
    default:
        return AnyView(Text("nothing of worker E\u{2019}s"))
    }
}

/// Pages that are a press away from a named state.
private let presses: [(name: String, from: String, press: @MainActor (SampleRoomStore) -> Void)] = [
    ("watch", "after-all-recordings", { $0.actions.watch("r1") }),
    ("watch-cloud", "after-all-recordings", { $0.actions.watch("r4") }),
    ("saved", "room-on-your-own", { $0.actions.record(); $0.actions.stop() }),
]

MainActor.assumeIsolated {
    let states = ["after-all-recordings", "after-past-sessions", "after-nothing-here", "after-room-settings"]
    let asked = (ProcessInfo.processInfo.environment["ROOMS_STATES"] ?? "").split(separator: " ").map(String.init)
    let named = asked.filter { SampleState.named($0) != nil }
    if asked.isEmpty || !named.isEmpty {
        RoomsRender.run(states, draw: draw)
    }
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
    for extra in presses where asked.isEmpty || asked.contains(extra.name) {
        let store = SampleRoomStore(state: extra.from)
        extra.press(store)
        for size in [RoomsLayout.window, RoomsLayout.smallestWindow] {
            let name = extra.name + (size == RoomsLayout.window ? "" : "-small")
            RoomsRender.write(draw(store), size: size, dark: false, to: out.appendingPathComponent(name + ".png"))
        }
    }
    // Room settings\u{2019} own pages: "Same as the Mac" and one more microphone, what is behind you, the count down,
    // and a screen told "Not now".
    let settings: [(String, RoomSetupPart)] = [("settings-you", .you), ("settings-recording", .recording),
                                               ("settings-audience", .audience)]
    for (base, part) in settings {
        for size in [RoomsLayout.window, RoomsLayout.smallestWindow] {
            let name = base + (size == RoomsLayout.window ? "" : "-small")
            guard asked.isEmpty || asked.contains(base) else { continue }
            let store = SampleRoomStore(state: "after-room-settings")
            guard var room = store.current?.room else { continue }
            room.micUID = ""
            var setup = RoomSetup()
            setup.uses = RoomScreenUses(audience: true)
            setup.laptop = "Maya"
            setup.screens = [ScreenAnswer(identity: ScreenIdentity(uuid: "tv", name: "LG TV"), show: .nothing)]
            room.setup = setup
            var page = RoomSetupPage(room: room)
            page.cameras = [RoomDeviceChoice(id: "c1", name: "FaceTime HD Camera"), RoomDeviceChoice(id: "c2", name: "Logitech Brio")]
            page.mics = [RoomDeviceChoice(id: "m1", name: "MacBook Pro Microphone"), RoomDeviceChoice(id: "m2", name: "Shure MV7")]
            page.extraMics = [RoomDeviceChoice(id: "m2", name: "Also Shure MV7", isChosen: true)]
            page.countdown = 5
            page.background = RoomBackground(kind: "blur")
            page.hasOwnPicture = true
            let view = RoomSettingsView(page: page, actions: store.actions, part: part, onClose: {})
                .frame(width: RoomsLayout.panelMax)
                .padding(.vertical, RoomsLayout.edge)
            RoomsRender.write(AnyView(view), size: size, dark: false, to: out.appendingPathComponent(name + ".png"))
        }
    }
    for state in ["new", "people", "uploading", "preparing", "connect", "signedOut", "blocked", "anyoneOffered", "anyone", "edited", "full",
                  "owed", "owedStopped", "several", "unkept", "anyoneStuck"] {
        let name = "send-\(state)"
        guard asked.isEmpty || asked.contains(name) else { continue }
        for size in [RoomsLayout.window, RoomsLayout.smallestWindow] {
            let store = SampleRoomStore(state: "after-all-recordings")
            store.actions.watch("r1")
            store.actions.openSend("r1")
            guard var send = store.send, let watch = store.watch else { continue }
            var filled = SampleRoomStore.sampleSend(send, state)
            filled.name = send.name
            send = filled
            let view = ZStack {
                RoomWatchPage(watch: watch, actions: store.actions)
                RoomSendCard(send: send, actions: store.actions)
            }
            RoomsRender.write(AnyView(view), size: size, dark: false,
                              to: out.appendingPathComponent(name + (size == RoomsLayout.window ? "" : "-small") + ".png"))
        }
    }
    // The Delete questions of a shared recording and room, with the words the app uses.
    let watched = RoomStillWatched(people: 3)
    let lead = "Monday morning, today, 10:16, goes to the Trash.\n\n"
    let questions: [(String, RoomDeleteQuestion)] = [
        ("delete-shared", RoomDeleteQuestion(title: "Delete this recording?", text: lead + (watched.deletingARecording() ?? ""),
                                             button: RoomStillWatched.keepSharingButton,
                                             stopButton: RoomStillWatched.stopButton)),
        ("delete-room-shared", RoomDeleteQuestion(
            title: "Delete Monday class room?",
            text: "Its guest link stops working. Its 4 recordings stay in Recordings. You can bring it back for 30 days.\n\n"
                + (watched.deletingARoom(recordings: 4) ?? ""),
            button: RoomStillWatched.keepSharingButton, stopButton: RoomStillWatched.stopButton)),
        ("delete-not-stopped", RoomStillWatched.notStopped("The internet connection appears to be offline.")),
    ]
    for (name, question) in questions where asked.isEmpty || asked.contains(name) {
        let store = SampleRoomStore(state: "after-all-recordings")
        for size in [RoomsLayout.window, RoomsLayout.smallestWindow] {
            let view = ZStack {
                RecordingsPage(recordings: store.recordings, actions: store.actions)
                DeleteSheet(question: question, actions: store.actions)
            }
            RoomsRender.write(AnyView(view), size: size, dark: false,
                              to: out.appendingPathComponent(name + (size == RoomsLayout.window ? "" : "-small") + ".png"))
        }
    }
    for problem in RoomWatchProblem.allCases {
        let name = "watch-\(problem.rawValue)"
        guard asked.isEmpty || asked.contains(name) else { continue }
        let store = SampleRoomStore(state: "after-all-recordings")
        store.actions.watch("r1")
        guard var watch = store.watch else { continue }
        watch.problem = problem
        if problem == .cloudOnly || problem == .downloading { watch.recording.cloudOnly = true }
        if problem == .downloading { watch.note = "40%" }
        RoomsRender.write(AnyView(RoomWatchPage(watch: watch, actions: store.actions)), size: RoomsLayout.window,
                          dark: false, to: out.appendingPathComponent(name + ".png"))
    }

    // Only in the cloud, with its link for anyone still on.
    if asked.isEmpty || asked.contains("watch-cloud-anyone") {
        for size in [RoomsLayout.window, RoomsLayout.smallestWindow] {
            let store = SampleRoomStore(state: "after-all-recordings")
            store.actions.watch("r1")
            guard var watch = store.watch else { continue }
            watch.problem = .cloudOnly
            watch.recording.cloudOnly = true
            watch.anyoneLine = "The link could not be turned off. Anyone with it can still watch. Try again when you are online."
            let name = "watch-cloud-anyone" + (size == RoomsLayout.window ? "" : "-small")
            RoomsRender.write(AnyView(RoomWatchPage(watch: watch, actions: store.actions)), size: size, dark: false,
                              to: out.appendingPathComponent(name + ".png"))
        }
    }

    // The library's own states: Find open, Recently deleted and the two menus.
    for size in [RoomsLayout.window, RoomsLayout.smallestWindow] {
        @MainActor func write(_ name: String, _ view: some View) {
            guard asked.isEmpty || asked.contains(name) else { return }
            RoomsRender.write(AnyView(view), size: size, dark: false,
                              to: out.appendingPathComponent(name + (size == RoomsLayout.window ? "" : "-small") + ".png"))
        }
        let store = SampleRoomStore(state: "after-all-recordings")
        write("find-none", RecordingsPage(recordings: store.recordings, actions: store.actions, find: "zebra"))
        let many = (0..<6).flatMap { round in store.recordings.map { one in
            var one = one
            one.id += "-\(round)"
            one.people = ["You", "Maya"]
            return one
        } }
        write("find-many", RecordingsPage(recordings: many, actions: store.actions, find: "maya"))

        var list = store.list
        list.deleted = [("New room", "today"), ("New room", "yesterday"),
                        ("Monday class", "9 Dec"), ("Parents\u{2019} evening", "2 Dec")]
            .enumerated().map { RoomsDeleted(id: UUID(), name: $0.element.0, line: "Deleted \($0.element.1)",
                                             photo: ["auditorium", "chalkboard", "round-table", "laptop"][$0.offset]) }
        let rooms = RoomsListView(list: list, actions: store.actions)
        write("recently-deleted", rooms.environment(\.roomsPerson, "Sam Lee"))
        var one = list
        one.cards = []
        one.isFirstTime = true
        one.isMany = false
        write("recently-deleted-1", RoomsListView(list: one, actions: store.actions).environment(\.roomsPerson, "Sam Lee"))
        var twelve = list
        twelve.cards = (0..<11).map { index in
            var card = list.cards[index % list.cards.count]
            card.room.id = UUID()
            return card
        }
        twelve.isMany = true
        write("recently-deleted-12", RoomsListView(list: twelve, actions: store.actions).environment(\.roomsPerson, "Sam Lee"))
        RoomsMenus.shared.show(name: "Recently deleted", rows: rooms.deletedRows(),
                               from: CGRect(x: size.width - 240, y: size.height < 700 ? 362 : 446, width: 126, height: 28))
        write("recently-deleted-menu", rooms.environment(\.roomsPerson, "Sam Lee").roomsMenuHost())
        RoomsMenus.shared.page = list.deleted[1].id.uuidString
        write("recently-deleted-page", rooms.environment(\.roomsPerson, "Sam Lee").roomsMenuHost())
        RoomsMenus.shared.close()
        for (name, question) in [("recently-deleted-ask", RoomDeleteQuestion(
                title: "Delete New room for good?",
                text: "Its settings, its own pictures and its link go, and cannot be brought back. Its recordings stay in Recordings.",
                button: "Delete for good")),
            ("recently-deleted-ask-all", RoomDeleteQuestion(
                title: "Delete 4 rooms for good?",
                text: "Their settings and their links go, and cannot be brought back. No recordings are deleted.",
                button: "Delete all for good"))] {
            write(name, rooms.environment(\.roomsPerson, "Sam Lee").overlay { RoomsDialog(question.prompt) { _ in } })
        }

    }
}
