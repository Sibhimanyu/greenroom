// Day 29: is the room's call on. The chip, its card and the bar's row, in every state.
import SwiftUI

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    let link = "https://us05web.zoom.us/j/82916390348?pwd=abcdef"
    let now = Date()

    var on = RoomCallStatus(state: .on, since: now.addingTimeInterval(-12 * 60 - 5), people: 4, waiting: 2, direct: 1,
                            link: link, meetingID: "829 1639 0348", account: "maya.rao@example.com",
                            endsAt: now.addingTimeInterval(4 * 60))
    var alone = RoomCallStatus(state: .on, since: now, link: link, meetingID: "829 1639 0348")
    alone.linkCopied = true
    var again = on
    again.state = .reconnecting
    again.waiting = 0
    let starting = RoomCallStatus(state: .starting, link: link, meetingID: "829 1639 0348")
    let off = RoomCallStatus(state: .off, direct: 1, why: RoomCallEnd.timeLimit.words, again: RoomCallWords.restart)
    let elsewhere = RoomCallStatus(state: .off, why: RoomCallEnd.anotherMeeting.words, again: RoomCallWords.restart)
    let refused = RoomCallStatus(state: .off, why: "This account isn\u{2019}t allowed to start a call right now.",
                                 again: "Try again")
    on.idCopied = false

    @MainActor func base(_ status: RoomCallStatus?, name: String?) -> RoomModel {
        guard var m = SampleRoomStore(state: "room-remote-people").current else { fatalError("no sample") }
        m.problem = nil
        m.toast = nil
        if let name { m.room.name = name }
        m.callStatus = status
        return m
    }
    let long = "Year 11 Physics with Mr Narayanan, Tuesday afternoons in the lab"
    let states: [(String, RoomCallStatus?)] = [("on", on), ("alone", alone), ("reconnecting", again), ("starting", starting),
                                               ("off", off), ("elsewhere", elsewhere), ("refused", refused), ("none", nil)]
    for (name, status) in states {
        for (width, size) in [("wide", RoomsLayout.window), ("narrow", RoomsLayout.smallestWindow)] {
            for (kind, title) in [("", nil as String?), ("-long", long)] where status != nil || kind.isEmpty {
                RoomsRender.write(AnyView(RoomsScreen(store: Fixed(base(status, name: title))).roomsMenuHost()), size: size,
                                  dark: false, to: out.appendingPathComponent("chip-\(name)-\(width)\(kind).png"))
            }
        }
        guard let status else { continue }
        let model = base(status, name: nil)
        do {
            RoomCallCard.show(status, RoomActions(), from: CGRect(x: 20, y: 0, width: 0, height: 8), in: nil,
                              owner: UUID())
            RoomsRender.write(AnyView(Color.clear.roomsMenuHost()), size: CGSize(width: 380, height: 470), dark: false,
                              to: out.appendingPathComponent("card-\(name).png"))
            RoomsMenus.shared.close()
        }
    }
    for (name, status, title) in [("before", nil as RoomCallStatus?, nil as String?), ("on", on, nil), ("grey", off, nil),
                                  ("long", on, long)] {
        let bar = RoomTitleBar(model: base(status, name: title), actions: RoomActions())
            
        for scale in [1, 2] {
            writeBar(AnyView(bar), scale: scale, to: out.appendingPathComponent("bar-\(name)-\(scale)x.png"))
        }
    }
    // With the middle of the bar taken: recording and sharing.
    for (width, size) in [("wide", RoomsLayout.window), ("narrow", RoomsLayout.smallestWindow)] {
        var busy = base(again, name: long)
        busy.recording = RoomTake(seconds: 754)
        busy.iAmSharing = true
        RoomsRender.write(AnyView(RoomsScreen(store: Fixed(busy)).roomsMenuHost()), size: size, dark: false,
                          to: out.appendingPathComponent("chip-busy-\(width).png"))
    }
    for (name, status) in [("on", on), ("off", off)] {
        var bar = base(status, name: nil)
        bar.hides.insert(.fold)
        bar.menuOpen = true
        bar.drawing = nil
        RoomsRender.write(AnyView(VStack {
            Spacer()
            SharingBar(model: bar, actions: RoomActions(), picture: SamplePicture(model: bar)).padding(.bottom, 26)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)), size: CGSize(width: 920, height: 660), dark: false,
                          to: out.appendingPathComponent("bar-more-\(name).png"))
    }
}

/// The title bar alone, at so many pixels a point, through a window that is never shown.
@MainActor private func writeBar(_ view: AnyView, scale: Int, to url: URL) {
    let size = CGSize(width: 900, height: 56)
    let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(Brand.surface)
        .roomsBase().environment(\.roomsSolid, true).environment(\.roomsWindowDots, true))
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered,
                          defer: false)
    window.contentView = host
    host.frame = NSRect(origin: .zero, size: size)
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.15))
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale,
                                     pixelsHigh: Int(size.height) * scale, bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                                     bitsPerPixel: 0) else { fatalError("no picture") }
    rep.size = size
    host.cacheDisplay(in: host.bounds, to: rep)
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
}

/// One model, drawn as it is.
@MainActor private final class Fixed: RoomStore {
    let layoutDoor = RoomLayoutDoor()
    let base = SampleRoomStore(state: "room-remote-people")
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
