// A video deleted in WorkDrive or YouTube (day 30), with made-up words: the list, the Send card, and the page of one
// that is only in the cloud.
import SwiftUI

/// The sample list, with one card or page up.
@MainActor private final class Gone: RoomStore {
    let layoutDoor = RoomLayoutDoor()
    let base = SampleRoomStore(state: "open-a-few-rooms")
    var page = RoomsPage.recordings
    var send: RoomSend?
    var watch: RoomWatch?
    var recordings: [RoomRecording] = []
    var rooms: [SavedRoom] { base.rooms }
    var current: RoomModel? { nil }
    var actions: RoomActions { base.actions }
    func open(_ id: SavedRoom.ID) {}
    func close() {}
    var list: RoomsList { base.list }
    var roomRecordings: [RoomRecording] { [] }
    var deleteQuestion: RoomDeleteQuestion? { nil }
    var pastQuestions: RoomPastPage? { nil }
}

MainActor.assumeIsolated {
    _ = NSApplication.shared
    UserDefaults.standard.register(defaults: [RoomsSurface.key: true])
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    func row(_ id: String, _ name: String, _ place: String, gone: Bool = false, again: Bool = false,
             cloudOnly: Bool = false) -> RoomRecording {
        RoomRecording(id: id, name: name, when: "Today, 10:16", length: "48:20", place: place, still: .you,
                      cloudOnly: cloudOnly, gone: gone, offersUploadAgain: again,
                      watchable: !(cloudOnly && gone))
    }
    let rows = [row("r1", "Monday morning", RoomGoneRules.cloudWords, gone: true, again: true),
                row("r2", "Town hall", RoomGoneRules.youtubeWords, gone: true),
                row("r3", "Maya\u{2019}s room", "3 people can watch"),
                row("cloud:4", "Podcast with Maya", RoomGoneRules.cloudWords, gone: true, cloudOnly: true)]
    var card = RoomSend(name: "Monday morning", stage: .blocked(RoomGoneRules.cloudWords))
    card.offersUploadAgain = true
    card.people = [.init(email: "maya@example.com", state: RoomGoneRules.keepsAccess),
                   .init(email: "omar@example.com", state: RoomGoneRules.keepsAccess)]
    var youtube = RoomSend(name: "Town hall")
    youtube.youtubeGone = true
    youtube.link = "https://example.test/session/?id=1"
    youtube.people = [.init(email: "maya@example.com", state: "Can watch")]
    var away = RoomWatch(recording: rows[3], problem: .cloudOnly)
    away.gone = RoomGoneRules.cloudWords

    @MainActor func write(_ name: String, _ store: Gone, size: CGSize = RoomsLayout.window) {
        RoomsRender.write(AnyView(RoomsScreen(store: store).roomsMenuHost()), size: size, dark: false,
                          to: out.appendingPathComponent(name + ".png"))
    }
    let list = Gone()
    list.recordings = rows
    write("1-list", list)
    write("1-list-small", list, size: RoomsLayout.smallestWindow)
    let sending = Gone()
    sending.recordings = rows
    sending.send = card
    write("2-send-card", sending)
    write("2-send-card-small", sending, size: RoomsLayout.smallestWindow)
    sending.send = youtube
    write("3-send-card-youtube", sending)
    let watching = Gone()
    watching.page = .watch
    watching.watch = away
    write("4-only-in-the-cloud", watching)
}
