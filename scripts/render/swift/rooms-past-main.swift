// "Past questions" (day 30), with made-up words: the Questions tab's row, the rooms list menu, the panel, its search
// that finds nothing, and a delete question.
import SwiftUI

/// The sample room or list, with a past question to show.
@MainActor private final class Kept: RoomStore {
    let layoutDoor = RoomLayoutDoor()
    let base: SampleRoomStore
    var past: RoomPastPage?
    var question: RoomDeleteQuestion?
    init(_ state: String) { base = SampleRoomStore(state: state) }
    var rooms: [SavedRoom] { base.rooms }
    var current: RoomModel? {
        var model = base.current
        model?.hasPastQuestions = true
        return model
    }
    var actions: RoomActions { base.actions }
    func open(_ id: SavedRoom.ID) {}
    func close() {}
    var page: RoomsPage { base.page }
    var list: RoomsList { base.list }
    var roomRecordings: [RoomRecording] { base.roomRecordings }
    var recordings: [RoomRecording] { base.recordings }
    var watch: RoomWatch? { base.watch }
    var send: RoomSend? { base.send }
    var deleteQuestion: RoomDeleteQuestion? { question }
    var pastQuestions: RoomPastPage? { past }
}

MainActor.assumeIsolated {
    _ = NSApplication.shared
    UserDefaults.standard.register(defaults: [RoomsSurface.key: true])
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    let now = Date()
    func ask(_ id: Int, _ words: String, _ name: String, _ votes: Int, days: Int, answered: Bool = false) -> RoomPastQuestion {
        RoomPastQuestion(id: "\(id)", words: words, name: name,
                         asked: RoomPastBook.text(now.addingTimeInterval(Double(-days) * 86400 - Double(id))),
                         votes: votes, state: answered ? "answered" : "waiting")
    }
    let some = [ask(1, "Will the slides be shared after the talk?", "Ravi", 7, days: 0, answered: true),
                ask(2, "Does this work with a phone as the camera?", "", 2, days: 0),
                ask(3, "How long are the recordings kept?", "Maya", 0, days: 1),
                ask(4, "Can we have the reading list again, please? The one from the start with the three books on it.", "Omar", 4, days: 21)]
    let many = some + (5...18).map { ask($0, "A made-up question number \($0)?", "", 0, days: 30) }
    func panel(_ list: [RoomPastQuestion], canAsk: Bool) -> RoomPastPage {
        RoomPastPage(room: "Hall", days: RoomPastRules.days(list, now: now, calendar: .current), canAsk: canAsk, askedAgain: ["2"])
    }
    @MainActor func write(_ name: String, _ view: AnyView, size: CGSize = RoomsLayout.window) {
        RoomsRender.write(view, size: size, dark: false, to: out.appendingPathComponent(name + ".png"))
    }
    @MainActor func screen(_ store: Kept) -> AnyView { AnyView(RoomsScreen(store: store).roomsMenuHost()) }

    let room = Kept("room-questions-before-recording")
    write("1-questions-tab-row", screen(room))
    write("1-questions-tab-row-small", screen(room), size: RoomsLayout.smallestWindow)

    // The list's menu, as its card draws it.
    let list = SampleRoomStore(state: "open-a-few-rooms").list
    var marked = list
    let card = list.cards.first?.room ?? list.next.room
    marked.asked = [card.id]
    let menu = RoomsListView(list: marked, actions: RoomActions()).menu(card)
    write("2-rooms-list-menu", AnyView(RoomsMenuCard(open: RoomsMenus.Open(name: "More", rows: menu, width: 280, anchor: .zero), rows: menu,
                                                     page: nil, width: 280, height: 520)), size: CGSize(width: 320, height: 560))

    let inRoom = Kept("room-questions-before-recording")
    inRoom.past = panel(some, canAsk: true)
    write("3-panel-open-room", screen(inRoom))
    write("3-panel-open-room-small", screen(inRoom), size: RoomsLayout.smallestWindow)
    let fromList = Kept("open-a-few-rooms")
    fromList.past = panel(many, canAsk: false)
    write("4-panel-from-list-with-search", screen(fromList))
    write("5-empty-search", AnyView(PastQuestionsPanel(page: panel(many, canAsk: false), actions: RoomActions(), search: "zebra")
        .padding(RoomsSpace.x4)), size: CGSize(width: 420, height: 560))
    let deleting = Kept("open-a-few-rooms")
    deleting.past = panel(some, canAsk: false)
    deleting.question = RoomAskFirst.deleteAllPast(4, room: "Hall")
    write("6-delete-question", screen(deleting))
}
