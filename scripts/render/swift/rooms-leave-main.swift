// The bar of a room left running (day 28): nobody is sharing. As LiveRoomSharing hands it over.
import SwiftUI

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    for (name, state) in [("alone", "room-on-your-own"), ("people", "room-remote-people"),
                          ("recording", "room-recording")] {
        guard var model = SampleRoomStore(state: state).current else { fatalError("no sample \(state)") }
        model.hides.insert(.fold)
        model.iAmSharing = false
        model.drawing = nil
        RoomsRender.write(AnyView(VStack {
            Spacer()
            SharingBar(model: model, actions: RoomActions(), picture: SamplePicture(model: model)).padding(.bottom, 26)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)), size: CGSize(width: 920, height: 320), dark: false,
                          to: out.appendingPathComponent("bar-\(name).png"))
    }

    // Full screen on the shared display: your view, and the card everyone else gets in the screen\u{2019}s place.
    for size in [RoomsLayout.window, RoomsLayout.smallestWindow] {
        let small = size == RoomsLayout.window ? "" : "-small"
        RoomsRender.write(AnyView(RoomsScreen(store: Filled()).roomsMenuHost()), size: size, dark: false,
                          to: out.appendingPathComponent("full-yours\(small).png"))
    }
    var cover = StageScreenCover()
    _ = cover.set(true, at: 0)
    let screen = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 1440, height: 900))
    if let card = cover.over(screen, at: 10), let image = CIContext().createCGImage(card, from: screen.extent),
       let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
        try? png.write(to: out.appendingPathComponent("full-everyone.png"))
    }
}

/// The sample room, sharing, with its window filling the shared screen.
@MainActor private final class Filled: RoomStore {
    let layoutDoor = RoomLayoutDoor()
    let base = SampleRoomStore(state: "room-on-your-own")
    var rooms: [SavedRoom] { base.rooms }
    var current: RoomModel? {
        var model = base.current
        model?.screenFilled = CGRect(x: 0, y: 0, width: 1, height: 1)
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
    var deleteQuestion: RoomDeleteQuestion? { base.deleteQuestion }
}
