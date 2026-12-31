// A recording to YouTube (day 31), with made-up words: the rows, the upload card in each state, and the Watch page.
import SwiftUI

/// The sample list, with one card or page up.
@MainActor private final class Tube: RoomStore {
    let layoutDoor = RoomLayoutDoor()
    let base = SampleRoomStore(state: "open-a-few-rooms")
    var page = RoomsPage.recordings
    var send: RoomSend?
    var youtubeCard: RoomYouTubeCard?
    var watch: RoomWatch?
    var recordings: [RoomRecording] = []
    var rooms: [SavedRoom] { base.rooms }
    var current: RoomModel? { nil }
    var actions: RoomActions { base.actions }
    func open(_ id: SavedRoom.ID) {}
    func close() {}
    var list: RoomsList { base.list }
    var roomRecordings: [RoomRecording] { [] }
    var deleteQuestion: RoomDeleteQuestion?
    var pastQuestions: RoomPastPage? { nil }
}

MainActor.assumeIsolated {
    _ = NSApplication.shared
    UserDefaults.standard.register(defaults: [RoomsSurface.key: true])
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    func row(_ id: String, _ name: String, _ state: RoomYouTube.State, place: String = "On this Mac") -> RoomRecording {
        RoomRecording(id: id, name: name, when: "Today, 10:16", length: "48:20", place: place, still: .you,
                      gone: state == .deleted, youtube: RoomYouTube(state: state, connected: true))
    }
    let rows = [row("r1", "Monday morning", .uploading(40), place: "3 people can watch"),
                row("r2", "Town hall", .preparing),
                row("r3", "Maya\u{2019}s room", .done(URL(string: "https://youtu.be/x")!), place: "In your cloud"),
                row("r4", "Podcast with Maya", .failed("The upload couldn\u{2019}t reach YouTube. The connection kept dropping. Check the internet connection and try again.")),
                row("r5", "Office hours", .deleted, place: RoomGoneRules.youtubeWords)]
    var card = RoomYouTubeCard(id: "r1", name: "Monday morning", title: "Monday morning")
    card.description = "Recorded with Greenroom on 31 December 2026."
    card.channels = [.init(id: "a", name: "Maya Rao")]
    card.channelID = "a"

    @MainActor func write(_ name: String, _ store: Tube, size: CGSize = RoomsLayout.window) {
        RoomsRender.write(AnyView(RoomsScreen(store: store).roomsMenuHost()), size: size, dark: false,
                          to: out.appendingPathComponent(name + ".png"))
    }
    @MainActor func cards(_ name: String, _ card: RoomYouTubeCard) {
        let store = Tube()
        store.recordings = rows
        store.youtubeCard = card
        write(name, store)
        write(name + "-small", store, size: RoomsLayout.smallestWindow)
    }
    let list = Tube()
    list.recordings = rows
    write("1-rows", list)
    write("1-rows-small", list, size: RoomsLayout.smallestWindow)
    cards("2-card", card)
    var many = card
    many.channels.append(.init(id: "b", name: "Town hall"))
    many.edited = true
    many.deleted = true
    many.problem = "That YouTube channel isn\u{2019}t connected. Maya Rao isn\u{2019}t connected."
    cards("3-card-everything", many)
    var connect = card
    connect.stage = .connect(waiting: false)
    cards("4-connect", connect)
    connect.stage = .connect(waiting: true)
    cards("5-waiting", connect)
    connect.stage = .signedOut
    cards("6-signed-out", connect)
    RoomsRender.write(AnyView(ZStack { Brand.ground
        RoomYouTubeCardView(card: card, actions: RoomActions(), tried: true) }), size: RoomsLayout.window, dark: false,
                      to: out.appendingPathComponent("7-card-missing.png"))
    let watching = Tube()
    watching.page = .watch
    watching.watch = RoomWatch(recording: rows[0])
    write("8-watch", watching)
    write("8-watch-small", watching, size: RoomsLayout.smallestWindow)
    watching.watch = RoomWatch(recording: rows[3])
    write("9-watch-failed-small", watching, size: RoomsLayout.smallestWindow)
    let stopping = Tube()
    stopping.recordings = rows
    stopping.deleteQuestion = RoomYouTubeRules.stopQuestion("Monday morning")
    write("10-stop-question", stopping)
}
