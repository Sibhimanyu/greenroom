// "Share your screen?" over the room\u{2019}s picture, on sample data. The still is a drawn stand-in: no capture.
import SwiftUI

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    RoomShareStills.live = { _ in AnyView(SampleSlide(scale: 0.2)) }
    let builtIn = RoomShareDisplay(id: "in", name: "Built-in display", isMain: true)
    let keynote = RoomWindowChoice(id: "7", app: "Keynote", title: "Quarterly review", appID: "k")
    let facts = RoomShareFacts(displays: [builtIn], windows: [keynote])
    let screen = RoomKeptShare(what: .screen, display: "in", name: "Built-in display")
    let gone = RoomKeptShare(what: .screen, display: "tv", name: "LG TV")
    let deck = RoomKeptShare(what: .window, appID: "k", app: "Keynote", title: "Quarterly review")

    func ask(_ kept: RoomKeptShare, record: Bool, _ facts: RoomShareFacts) -> RoomShareAsk {
        RoomShareAsk.opening(kept, record: record, facts: facts)!
    }
    var closed = facts
    closed.windows = []
    var sharing = facts
    sharing.sharing = true
    var waiting = ask(screen, record: true, facts)
    _ = waiting.press(.start, facts: facts)
    _ = waiting.tried(sharing, at: 0)
    var failed = waiting
    _ = failed.follow(sharing, at: 6)

    var live = sharing
    live.live = true
    var recordOnly = ask(screen, record: true, facts)
    _ = recordOnly.follow(live, at: 0)

    let cards: [(String, RoomShareCard)] = [
        ("ask", ask(screen, record: false, facts).card(facts)!),
        ("ask-record", ask(screen, record: true, facts).card(facts)!),
        ("unplugged", ask(gone, record: false, facts).card(facts)!),
        ("window-closed", ask(deck, record: true, closed).card(closed)!),
        ("waiting", waiting.card(sharing)!),
        ("failed", failed.card(sharing)!),
        ("start-recording", recordOnly.card(live)!),
    ]
    returnKeyProof(cards[1].1)
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    @MainActor func draw(_ name: String, _ store: SampleRoomStore, _ card: RoomShareCard) {
        for size in [RoomsLayout.window, RoomsLayout.smallestWindow] {
            let small = size == RoomsLayout.window ? "" : "-small"
            RoomsRender.write(AnyView(RoomsScreen(store: Shown(base: store, card: card)).roomsMenuHost()), size: size,
                              dark: false, to: out.appendingPathComponent(name + small + ".png"))
        }
    }
    for (name, card) in cards {
        draw(name, SampleRoomStore(state: "room-on-your-own"), card)
    }
    // With somebody at the door: a pill in the title bar, never a second card.
    draw("with-the-door", SampleRoomStore(state: "room-remote-people"), cards[1].1)

    // Folded to the bar, and on another page: the question goes where the person is.
    draw("folded", SampleRoomStore(state: "room-folded"), cards[1].1)
    draw("folded-start", SampleRoomStore(state: "room-folded"), recordOnly.card(live)!)
    for (name, page) in [("elsewhere", RoomsPage.recordings), ("elsewhere-settings", .settings)] {
        let store = Shown(base: SampleRoomStore(state: "room-on-your-own"), card: cards[1].1, on: page)
        RoomsRender.write(AnyView(RoomsScreen(store: store).roomsMenuHost()), size: RoomsLayout.smallestWindow,
                          dark: false, to: out.appendingPathComponent(name + ".png"))
    }

    // "Is back": the one message place, in the room and above the folded bar.
    let back = RoomToast(text: RoomShareAgain.words(RoomKeptShare(what: .screen, display: "tv", name: "LG TV")),
                         button: RoomShareAgain.button, second: RoomShareAgain.notNow)
    let window = RoomToast(text: RoomShareAgain.words(deck), button: RoomShareAgain.button, second: RoomShareAgain.notNow)
    for (name, state, toast) in [("again", "room-on-your-own", back), ("again-window", "room-on-your-own", window),
                                 ("again-folded", "room-folded", back), ("again-remote", "room-remote-people", back)] {
        for size in [RoomsLayout.window, RoomsLayout.smallestWindow] {
            let store = Shown(base: SampleRoomStore(state: state), card: nil, toast: toast)
            RoomsRender.write(AnyView(RoomsScreen(store: store).roomsMenuHost()), size: size, dark: false,
                              to: out.appendingPathComponent(name + (size == RoomsLayout.window ? "" : "-small") + ".png"))
        }
    }

    // Room settings.
    var room = SampleRoomStore(state: "room-on-your-own").current!.room
    var setup = room.setup ?? RoomSetup()
    setup.share = screen
    room.setup = setup
    RoomsRender.write(AnyView(RoomSettingsView(page: RoomSetupPage(room: room), actions: RoomActions(), onClose: {})
        .frame(width: RoomsLayout.panelMax)), size: CGSize(width: RoomsLayout.panelMax, height: 900), dark: false,
                      to: out.appendingPathComponent("settings.png"))
}

/// Return in the chat\u{2019}s message box, with the card up in the real room screen, presses nothing on the card.
@MainActor private func returnKeyProof(_ card: RoomShareCard) {
    let store = Shown(base: SampleRoomStore(state: "room-chat"), card: card)
    let host = NSHostingView(rootView: RoomsScreen(store: store).roomsMenuHost()
        .frame(width: RoomsLayout.window.width, height: RoomsLayout.window.height))
    let window = KeyWindow(contentRect: NSRect(origin: .zero, size: RoomsLayout.window), styleMask: [.borderless],
                           backing: .buffered, defer: false)
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    func field(_ view: NSView) -> NSView? {
        if (view as? NSTextField)?.isEditable == true || (view as? NSTextView)?.isEditable == true { return view }
        return view.subviews.lazy.compactMap(field).first
    }
    guard let box = field(host), window.makeFirstResponder(box) else { fatalError("no message box to type in") }
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                               windowNumber: window.windowNumber, context: nil, characters: "\r",
                               charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
    if !window.performKeyEquivalent(with: key) { window.sendEvent(key) }
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    print("Return in the message box: the card was pressed \(store.pressed.count) times")
    if !store.pressed.isEmpty { exit(3) }
}

/// Never shown; it only says it is the one typed in.
private final class KeyWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var isKeyWindow: Bool { true }
}

/// The sample room with the question on it.
@MainActor private final class Shown: RoomStore {
    let layoutDoor = RoomLayoutDoor()
    let base: SampleRoomStore
    let card: RoomShareCard?
    let toast: RoomToast?
    private let shownPage: RoomsPage?
    init(base: SampleRoomStore, card: RoomShareCard?, on page: RoomsPage? = nil, toast: RoomToast? = nil) {
        self.toast = toast
        shownPage = page
        self.base = base
        self.card = card
    }
    var rooms: [SavedRoom] { base.rooms }
    var current: RoomModel? {
        var model = base.current
        model?.shareAsk = card
        if let toast {
            model?.toast = toast
            model?.knocks = []
            model?.questions = []
        }
        return model
    }
    private(set) var pressed: [RoomShareChoice] = []
    var actions: RoomActions {
        var actions = base.actions
        actions.shareAsk = { [unowned self] in pressed.append($0) }
        return actions
    }
    func open(_ id: SavedRoom.ID) {}
    func close() {}
    var page: RoomsPage { shownPage ?? base.page }
    var list: RoomsList { base.list }
    var roomRecordings: [RoomRecording] { base.roomRecordings }
    var recordings: [RoomRecording] { base.recordings }
    var watch: RoomWatch? { base.watch }
    var send: RoomSend? { base.send }
    var deleteQuestion: RoomDeleteQuestion? { base.deleteQuestion }
}
