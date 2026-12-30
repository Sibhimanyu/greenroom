// W-settings: the Settings page, the first run and the room's settings card. Sample values only.
import SwiftUI

/// The sample store with the hard values put over it: long names, many rows, none.
@MainActor private final class HardStore: RoomStore {
    let layoutDoor = RoomLayoutDoor()
    let inner: SampleRoomStore
    var list: RoomsList
    var current: RoomModel?
    var recordings: [RoomRecording]
    var watch: RoomWatch?

    init(_ state: String, change: @MainActor (HardStore) -> Void) {
        inner = SampleRoomStore(state: state)
        list = inner.list
        current = inner.current
        recordings = inner.recordings
        watch = inner.watch
        change(self)
    }

    var rooms: [SavedRoom] { inner.rooms }
    var actions: RoomActions { inner.actions }
    var page: RoomsPage { inner.page }
    var roomRecordings: [RoomRecording] { Array(recordings.prefix(12)) }
    var send: RoomSend? { inner.send }
    var deleteQuestion: RoomDeleteQuestion? { inner.deleteQuestion }
    func open(_ id: SavedRoom.ID) {}
    func close() {}
}

private let longName = "Quarterly all-hands rehearsal with the whole Chennai and Bengaluru teams"
private let longWord = "Donaudampfschifffahrtsgesellschaftskapit\u{E4}nsversammlung"
private let longPerson = "Priyadarshini Venkataraghavan-Krishnamurthy"

MainActor.assumeIsolated {
    func page(_ picker: RoomsSettingsView.Picker? = nil, _ dialog: RoomsSettingsView.Dialog? = nil,
              _ change: (inout RoomsSettingsValues) -> Void = { _ in }) -> AnyView {
        var values = RoomsSettingsValues.sample
        change(&values)
        return AnyView(RoomsSettingsSample(values: values, picker: picker, dialog: dialog).roomsMenuHost())
    }
    let knock = RoomKnock(id: "maya", name: "Maya", detail: "Waiting to come in")
    let states: [(String, () -> AnyView)] = [
        ("set", { page() }),
        ("set-live", { page { $0.picture = .room; $0.recording = "Recording 12:04"; $0.signOutBlocked = "Close the room first, then sign out." } }),
        ("set-signed-out", { page { $0.account = .signedOut(problem: nil); $0.guestsConnected = false; $0.copiesToCloud = nil
            $0.picture = .needsAccess } }),
        ("set-signing-in", { page { $0.account = .signingIn(code: "K7Q2"); $0.picture = .blocked; $0.micBlocked = true } }),
        ("set-background", { page(.background) }),
        ("set-keys", { page(nil, .shortcuts) }),
        ("set-signout", { page(nil, .signOut) }),
        ("set-about", { page(nil, .about) }),
        ("welcome", { AnyView(RoomsSetupView(flow: RoomsSetupFlow(progress: RoomsSetupProgress(), facts: RoomsSetupFacts()), name: "Maya\u{2019}s room")) }),
        ("perms", { AnyView(VStack(spacing: 0) {
            RoomsTitleBar { RoomsBackButton(title: "Maya\u{2019}s room", action: {}) } center: { EmptyView() } trailing: { EmptyView() }
            RoundedRectangle(cornerRadius: RoomsCorner.panel).fill(Brand.quiet).padding([.horizontal, .bottom], RoomsLayout.edge)
        }.overlay { RoomsAccessCard(goOn: {}, notNow: {}) }) }),
        ("roomset", {
            let store = SampleRoomStore(state: "after-room-settings")
            return AnyView(RoomsScreen(store: store))
        }),
        ("door-card", { AnyView(page().overlay(alignment: .bottomTrailing) {
            DoorNotice(knock: knock, actions: RoomActions()).padding(RoomsSpace.x6) }) }),
        // Someone waits while another card is up: the title bar says so.
        ("door-pill", {
            let store = SampleRoomStore(state: "room-everyone")
            var model = store.current!
            model.knocks = [knock]
            model.cardOpen = true
            return AnyView(RoomView(model: model, actions: store.actions,
                                    picture: { SamplePicture(model: model) },
                                    card: { PeoplePanel(model: model, actions: store.actions) },
                                    bar: { RoomControls(model: model, actions: store.actions) }))
        }),
        ("bar-screen", {
            var model = SampleRoomStore(state: "room-on-your-own").current!
            var audience = RoomAudience()
            audience.ask = DisplayAsk(id: "lg", name: "LG TV")
            audience.hasNewScreen = true
            model.audience = audience
            return AnyView(SharingBar(model: model, actions: RoomActions(), picture: RoomsPhotoFill(index: 1))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).padding(RoomsSpace.x5))
        }),
    ]
    // One to nine people, long names among them, with and without the People card: nobody may be under the bar.
    var crowd = states
    for count in 1...9 {
        for open in [false, true] {
            crowd.append(("tiles-\(count)" + (open ? "-card" : ""), {
                let store = SampleRoomStore(state: "room-everyone")
                var model = store.current!
                let you = model.people[0], guest = model.people[1]
                let names = ["Nila", "Omar", "Maximilian Featherstonehaugh", "Lee", "Priyadarshini Venkataraghavan",
                             "Ana", "Jo", "Bartholomew"]
                var book = RoomPersonColours()
                model.people = [you] + (0 ..< count - 1).map { i in
                    var one = guest
                    one.id = "g\(i)"
                    one.name = names[i]
                    one.tint = book.tint(for: names[i])
                    return one
                }
                // Alone with nothing shared, the picture is your camera: the sample's slide would be cut off.
                if count == 1 { model.sample.recordingLayout = "just-you" }
                model.cardOpen = open
                return AnyView(RoomView(model: model, actions: store.actions,
                                        picture: { SamplePicture(model: model) },
                                        card: { PeoplePanel(model: model, actions: store.actions) },
                                        bar: { RoomControls(model: model, actions: store.actions) }))
            }))
        }
    }
    // The room with the audience screen's card, and with the question a new screen asks.
    for (name, asking) in [("aud", false), ("plug", true)] {
        crowd.append((name, {
            let store = SampleRoomStore(state: "room-on-your-own")
            var model = store.current!
            var audience = RoomAudience(displays: [RoomAudienceDisplay(id: "lg", name: "LG TV")])
            audience.displayID = "lg"
            audience.isOn = !asking
            // Questions off and nobody in the chat.
            audience.offered = [.sharedScreen, .people]
            audience.lit = [.sharedScreen]
            audience.isCardOpen = true
            audience.asked = true
            if asking { audience.ask = audience.displays.first.map { DisplayAsk(id: $0.id, name: $0.name) } }
            model.audience = audience
            return AnyView(RoomView(model: model, actions: store.actions,
                                    picture: { SamplePicture(model: model) },
                                    card: { PeoplePanel(model: model, actions: store.actions) },
                                    bar: { RoomControls(model: model, actions: store.actions) }))
        }))
    }
    // The countdown on the picture.
    crowd.append(("count", {
        let store = SampleRoomStore(state: "room-on-your-own")
        var model = store.current!
        model.countdown = 3
        return AnyView(RoomView(model: model, actions: store.actions, picture: { SamplePicture(model: model) },
                                card: { EmptyView() }, bar: { RoomControls(model: model, actions: store.actions) }))
    }))
    // Three tabs on the People card, the narrow window included.
    crowd.append(("tabs", {
        AnyView(RoomCardHeader(tabs: [.people, .chat, .feedback], chosen: .feedback, onClose: {})
            .padding(RoomsSpace.x3).frame(width: 320).background(Brand.quiet))
    }))
    // Every line said over the room, and every no-camera card, side by side: one family.
    crowd.append(("lines", {
        AnyView(VStack(spacing: RoomsSpace.x3) {
            PictureProblem(problem: RoomProblem(kind: .batteryLow, text: "Battery at 12%. Plug in to keep recording.", button: "OK"), actions: RoomActions())
            SlideShowOffer(actions: RoomActions())
            RoomsShortMessage(text: "New guest link copied.", button: "OK", action: {})
            HStack(spacing: RoomsSpace.x3) {
                ForEach([RoomCameraTrouble.refused, .missing, .inUse("FaceTime HD Camera")], id: \.card.title) { trouble in
                    PictureMessage(notice: trouble.card, actions: RoomActions()).background(Brand.quietDeep)
                }
            }
        }.padding(RoomsSpace.x5))
    }))
    crowd.append(("alone", {
        AnyView(RoomsScreen(store: SampleRoomStore(state: "room-on-your-own")))
    }))
    func screen(_ state: String, _ change: @escaping @MainActor (HardStore) -> Void) -> () -> AnyView {
        { MainActor.assumeIsolated { AnyView(RoomsScreen(store: HardStore(state, change: change)).roomsMenuHost()) } }
    }
    @MainActor func longRooms(_ store: HardStore) {
        store.list.next.room.name = longName
        store.list.savedWords = "\(longName) is saved, 1:48:20"
        for i in store.list.cards.indices { store.list.cards[i].room.name = i % 2 == 0 ? longWord : longName }
    }
    @MainActor func many(_ store: HardStore) {
        let one = store.recordings
        store.recordings = (0 ..< 40).map { i in
            var next = one[i % one.count]
            next.id = "m\(i)"
            next.name = i % 2 == 0 ? longName : longWord
            next.place = "3 people can watch"
            next.length = "1:48:20"
            return next
        }
    }
    crowd.append(("hard-home", screen("open-a-few-rooms", longRooms)))
    crowd.append(("hard-home-many", screen("open-many-rooms", longRooms)))
    crowd.append(("hard-recs", screen("after-all-recordings", many)))
    crowd.append(("hard-recs-none", screen("after-all-recordings", { $0.recordings = [] })))
    crowd.append(("hard-watch", screen("after-all-recordings", { _ in })))
    crowd.append(("hard-roomrecs", screen("after-past-sessions", { many($0); $0.current?.room.name = longName })))
    crowd.append(("hard-room", screen("room-hall-with-questions", { store in
        store.current?.room.name = longName
        if var model = store.current {
            for i in model.people.indices where !model.people[i].isYou { model.people[i].name = longPerson }
            for i in model.questions.indices { model.questions[i].text = "\(longWord) \(model.questions[i].text) \(longName)?" }
            store.current = model
        }
    })))
    // A question on the picture, over a shared screen: the slide’s heading stays clear.
    crowd.append(("q", screen("room-hall-with-questions", { _ in })))
    crowd.append(("hard-door", screen("room-on-your-own", { store in
        store.current?.room.name = longName
        store.current?.knocks = [RoomKnock(id: "p", name: longPerson, detail: "From your guest link")]
    })))
    crowd.append(("hard-close", screen("room-close-sheet", { $0.current?.room.name = longName })))
    crowd.append(("hard-roomset", screen("after-room-settings", { $0.current?.room.name = longName })))
    crowd.append(("hard-settings", { page {
        $0.account = .signedIn(name: longPerson, email: "priyadarshini.venkataraghavan.krishnamurthy@example.com")
        $0.cameraName = "Sony Alpha 7 IV (USB streaming, 4K)"
        $0.micName = "\(longPerson)\u{2019}s AirPods Pro"
    } }))
    crowd.append(("saved", screen("open-a-few-rooms", { $0.list.savedWords = "Monday morning is saved, 48:20" })))
    crowd.append(("recs-empty", screen("after-all-recordings", { $0.recordings = [] })))
    // Menus and dialogs, opened by a state set here and never by a press.
    @MainActor func menu(_ name: String, _ header: [String] = [], _ rows: [RoomsMenuRow], _ anchor: CGRect) {
        RoomsMenus.shared.show(name: name, header: header, rows: rows, from: anchor)
    }
    func opened(_ state: String, _ change: @escaping @MainActor (SampleRoomStore) -> Void) -> () -> AnyView {
        { MainActor.assumeIsolated {
            let store = SampleRoomStore(state: state)
            change(store)
            return AnyView(RoomsScreen(store: store).roomsMenuHost())
        } }
    }
    crowd.append(("m-roommenu", opened("open-a-few-rooms") { store in
        let view = RoomsListView(list: store.list, actions: store.actions)
        menu("More", [], view.menu(store.list.next.room), CGRect(x: 330, y: 500, width: 0, height: 0))
    }))
    crowd.append(("m-avatar", opened("open-a-few-rooms") { store in
        menu("Settings and account", ["Sibhimanyu V", "Signed in"],
             RoomsAvatarMenu.rows(store.actions, signedIn: true, roomIsOpen: false),
             CGRect(x: 1120, y: 14, width: 36, height: 36))
    }))
    crowd.append(("m-recmenu", opened("after-all-recordings") { store in
        menu("More", [], roomsRecordingRows(store.recordings[0], actions: store.actions) {},
             CGRect(x: 1096, y: 156, width: 36, height: 36))
    }))
    crowd.append(("m-watchmenu", opened("after-all-recordings") { store in
        store.actions.watch(store.recordings[0].id)
        guard let watch = store.watch else { return }
        menu("More", [], RoomWatchPage(watch: watch, actions: store.actions).more(),
             CGRect(x: 1096, y: 680, width: 52, height: 42))
    }))
    crowd.append(("m-newlink", { MainActor.assumeIsolated {
        AnyView(RoomsScreen(store: SampleRoomStore(state: "room-on-your-own")).roomsBehind(true)
            .overlay { RoomsDialogCard(RoomAskFirst.newLink) { _ in } })
    } }))
    crowd.append(("m-delrec", opened("after-all-recordings") { $0.actions.deleteRecording($0.recordings[0].id) }))
    crowd.append(("m-delroom", opened("after-room-settings") { $0.actions.setup.delete() }))
    crowd.append(("m-enter", { MainActor.assumeIsolated {
        RoomsOpening.shared.animates = true
        RoomsOpening.shared.enter(photo: nil, from: CGRect(x: 90, y: 120, width: 400, height: 260))
        RoomsOpening.shared.animates = false
        return AnyView(RoomsScreen(store: SampleRoomStore(state: "room-on-your-own")).roomsOpeningOverlay())
    } }))
    let asked = (ProcessInfo.processInfo.environment["ROOMS_STATES"] ?? "").split(separator: " ").map(String.init)
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    // A very tall and a very wide window as well, for the room.
    for (name, make) in crowd where asked.isEmpty || asked.contains(name) {
        var sizes = [RoomsLayout.window, RoomsLayout.smallestWindow]
        if name.hasPrefix("tiles-") || name == "alone" { sizes += [CGSize(width: 900, height: 1300), CGSize(width: 2000, height: 700)] }
        if name.hasPrefix("hard-") || name == "alone" || name == "tiles-9" { sizes.append(CGSize(width: 2560, height: 1415)) }
        for size in sizes {
            let suffix = size == RoomsLayout.window ? "" : size == RoomsLayout.smallestWindow ? "-small"
                : size.width > 2500 ? "-large" : size.height > size.width ? "-tall" : "-wide"
            RoomsMenus.shared.close()
            RoomsRender.write(make(), size: size, dark: false, to: out.appendingPathComponent(name + suffix + ".png"))
        }
    }
}
