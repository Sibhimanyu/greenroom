// The participants' and Faces windows, off screen on sample data.
import SwiftUI

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    let store = SampleRoomStore(state: "room-remote-people")
    var model = store.current!
    model.peopleIsOut = true
    var look = RoomSeenLook()
    look.pill = .onlyYou
    for (name, size) in [("list", RoomChatPlacement.size), ("list-small", RoomChatPlacement.smallest)] {
        RoomsRender.write(AnyView(RoomPanelWindowPage(panel: .people, model: model, actions: store.actions).roomsMenuHost()
            .environment(\.roomsSeen, RoomsSeen(look: look))),
                          size: size, dark: false, to: out.appendingPathComponent(name + ".png"))
    }
    // The upload in the title bar.
    let stages: [(String, RoomUpload.Stage)] = [("starting", .starting), ("going", .going(percent: 40)),
                                                ("waiting", .waiting("Waiting for Wi-Fi")), ("done", .done), ("stopped", .stopped("No internet."))]
    RoomsRender.write(AnyView(VStack(spacing: 0) {
        ForEach(stages, id: \.0) { _, stage in
            RoomsHomeBar(page: .rooms, actions: store.actions)
                .environment(\.roomsUpload, RoomsUpload(shown: RoomUpload(id: "a", name: "Design weekly", stage: stage)))
        }
    }.roomsMenuHost()), size: CGSize(width: 980, height: 340), dark: false, to: out.appendingPathComponent("upload.png"))
}
