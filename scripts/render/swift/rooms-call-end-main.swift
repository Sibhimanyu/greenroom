// Day 29: the lines about a call\u{2019}s end, in the room and on the bar.
import SwiftUI

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments[1])

    @MainActor func base(_ state: String) -> RoomModel {
        guard var m = SampleRoomStore(state: state).current else { fatalError("no sample \(state)") }
        m.problem = nil
        m.toast = nil
        return m
    }
    var shots: [(String, RoomModel)] = []
    for (name, end) in [("time-limit", RoomCallEnd.timeLimit), ("lost", .connectionLost), ("elsewhere", .endedElsewhere)] {
        var m = base("room-on-your-own")
        m.problem = RoomGuests.dropped.problem(after: end)
        shots.append((name, m))
    }
    var restarting = base("room-on-your-own")
    restarting.problem = RoomGuests.comingBack.problem
    shots.append(("restarting", restarting))
    var warning = base("room-remote-people")
    warning.callEnding = RoomCallEnding(text: RoomCallWarning.words(300), press: .tell)
    shots.append(("warning", warning))
    var on = base("room-remote-people")
    on.callOnAgain = true
    shots.append(("on-again", on))
    var unseen = base("room-on-your-own")
    unseen.iAmSharing = true
    unseen.screenUnseen = true
    unseen.problem = RoomGuests.dropped.problem(after: .timeLimit)
    shots.append(("unseen-share", unseen))

    for (name, model) in shots {
        RoomsRender.write(AnyView(RoomsScreen(store: Fixed(model)).roomsMenuHost()), size: RoomsLayout.window, dark: false,
                          to: out.appendingPathComponent("room-\(name).png"))
        var bar = model
        bar.hides.insert(.fold)
        bar.drawing = nil
        RoomsRender.write(AnyView(VStack {
            Spacer()
            SharingBar(model: bar, actions: RoomActions(), picture: SamplePicture(model: bar)).padding(.bottom, 26)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)), size: CGSize(width: 920, height: 320), dark: false,
                          to: out.appendingPathComponent("bar-\(name).png"))
    }
}

/// One model, drawn as it is.
@MainActor private final class Fixed: RoomStore {
    let layoutDoor = RoomLayoutDoor()
    let base = SampleRoomStore(state: "room-on-your-own")
    let model: RoomModel
    init(_ model: RoomModel) { self.model = model }
    var rooms: [SavedRoom] { base.rooms }
    var current: RoomModel? { model }
    var actions: RoomActions { base.actions }
    func open(_ id: SavedRoom.ID) {}
    func close() {}
    var page: RoomsPage { base.page }
    var list: RoomsList { base.list }
    var roomRecordings: [RoomRecording] { base.roomRecordings }
    var recordings: [RoomRecording] { base.recordings }
    var watch: RoomWatch? { base.watch }
    var send: RoomSend? { base.send }
    var deleteQuestion: RoomDeleteQuestion? { base.deleteQuestion }
}
