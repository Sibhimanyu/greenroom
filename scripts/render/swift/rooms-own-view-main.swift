// Your own view with One picture on. The pictures inside are the program's own window frames of made-up people
// (.context/d29-own-view, written by RoomOwnViewPictureTests); the room round them is sample data.
import SwiftUI

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["ROOMS_OWN_VIEW"] ?? "")
    let lines = (try? String(contentsOf: folder.appendingPathComponent("tiles.txt"), encoding: .utf8))?
        .split(separator: "\n") ?? []
    var model = SampleRoomStore(state: "room-on-your-own").current!
    model.iAmSharing = true
    model.notice = nil
    model.peopleSee = RoomPeopleSeeShown(onePicture: true)
    for line in lines {
        let parts = line.split(separator: " ")
        guard parts.count == 5, let image = NSImage(contentsOf: folder.appendingPathComponent("\(parts[0])-after.png")) else { continue }
        let n = parts.dropFirst().compactMap { Double($0) }
        let place = CGRect(x: n[0], y: n[1], width: n[2], height: n[3])
        RoomParticipantsTile.live = { open in AnyView(RoomParticipantsLabel(place: place, open: open)) }
        let room = RoomView(model: model, actions: RoomActions(),
                            picture: { Image(nsImage: image).resizable() }, card: { EmptyView() },
                            bar: { RoomControls(model: model, actions: RoomActions()) })
        RoomsRender.write(AnyView(room), size: RoomsLayout.window, dark: false,
                          to: out.appendingPathComponent("room-\(parts[0]).png"))
    }
}
