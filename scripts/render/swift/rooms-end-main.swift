// End: the room's toolbar wide and narrowest, the sharing bar at rest and asking, the drawing tools and the small
// G's menu. Sample data only.
import SwiftUI

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    @MainActor func draw(_ name: String, _ view: some View, size: CGSize) {
        RoomsRender.write(AnyView(view.roomsMenuHost()), size: size, dark: false, to: out.appendingPathComponent(name + ".png"))
    }
    @MainActor func sample(_ state: String) -> RoomModel { SampleRoomStore(state: state).current! }

    draw("room-wide", RoomsScreen(store: SampleRoomStore(state: "room-remote-people")), size: RoomsLayout.window)
    draw("room-smallest", RoomsScreen(store: SampleRoomStore(state: "room-recording")), size: RoomsLayout.smallestWindow)

    var sharing = sample("room-remote-people")
    sharing.iAmSharing = true
    var take = sample("room-recording")
    take.iAmSharing = true
    for (name, width, model) in [("toolbar-524", 524.0, take), ("toolbar-500", 500.0, take), ("toolbar-narrowest", 450.0, take), ("toolbar-idle-524", 524.0, sample("room-on-your-own"))] {
        draw(name, RoomControls(model: model, actions: RoomActions()).frame(width: width).padding(20),
             size: CGSize(width: width + 40, height: 100))
    }

    let size = CGSize(width: 920, height: 320)
    @MainActor func bar(_ name: String, _ model: RoomModel) {
        draw(name, VStack {
            Spacer()
            SharingBar(model: model, actions: RoomActions(), picture: Color.black, setSmall: { _ in }).padding(.bottom, 26)
        }.frame(maxWidth: .infinity, maxHeight: .infinity), size: size)
    }
    bar("bar-rest", sharing)
    bar("bar-recording", take)
    var asks = take
    asks.sheet = .close
    bar("bar-asking", asks)
    var drawing = take
    drawing.drawing = RoomDrawing(tool: .pen, colors: [RoomDrawColor(name: "Red", red: 0.9, green: 0.2, blue: 0.2)])
    bar("bar-drawing", drawing)
    var dialog = sample("room-remote-people")
    dialog.sheet = .close
    draw("ask-in-room", CloseRoomSheet(model: dialog, actions: RoomActions()), size: CGSize(width: 640, height: 360))

    let rows = RoomGMenu.rows(sharing: true, open: {}, stopShare: {}, end: {})
    RoomsMenus.shared.show(name: "The small G", rows: rows, from: CGRect(x: 32, y: 32, width: 0, height: 0))
    draw("g-menu", Color.clear, size: CGSize(width: 280, height: 220))
    RoomsMenus.shared.close()
}
