// The room owner's second camera (day 26): the camera button's menu, Room settings' camera part, and a room with two
// of your tiles (the people panel). Sample values only; the room's picture is a stand-in.
import SwiftUI

private let second = RoomSecondCamera(
    choices: [RoomDeviceChoice(id: "c2", name: "Logitech Brio", isChosen: true), RoomDeviceChoice(id: "p1", name: "Desk phone")],
    chosen: "c2", name: "Logitech Brio", isThere: true, call: .sideBySide)

/// `RoomsRender.write`, after scrolling whatever scrolls to its end: the rows a short window hides.
@MainActor private func writeAtTheEnd(_ view: AnyView, size: CGSize, to url: URL) {
    let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(Brand.ground)
        .roomsBase().environment(\.roomsSolid, true))
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
    window.contentView = host
    host.frame = NSRect(origin: .zero, size: size)
    func wait() { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
    func scrolls(_ view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrolls) }
    wait()
    for scroll in scrolls(host) {
        guard let page = scroll.documentView else { continue }
        let end = max(0, page.frame.height - scroll.contentView.bounds.height)
        print("menu: \(Int(page.frame.height)) pt of rows in \(Int(scroll.contentView.bounds.height)) pt")
        scroll.contentView.scroll(to: NSPoint(x: 0, y: page.isFlipped ? end : 0))
        scroll.reflectScrolledClipView(scroll.contentView)
    }
    wait()
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { exit(1) }
    host.cacheDisplay(in: host.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: url)
}

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
    let store = SampleRoomStore(state: "room-on-your-own")
    guard var model = store.current else { exit(1) }
    model.secondCamera = second

    let bar = AnyView(VStack(spacing: 0) {
        Spacer(minLength: 0)
        RoomControls(model: model, actions: store.actions, startMenu: .camera).padding(.bottom, 42)
    }
    .overlay { RoomOverlays(model: model, actions: store.actions) }
    .roomsMenuHost())
    for size in [RoomsLayout.window, RoomsLayout.smallestWindow] {
        let small = size == RoomsLayout.window ? "" : "-small"
        RoomsRender.write(bar, size: size, dark: false, to: out.appendingPathComponent("camera-menu\(small).png"))
    }
    writeAtTheEnd(bar, size: RoomsLayout.smallestWindow, to: out.appendingPathComponent("camera-menu-small-end.png"))

    var page = model.settingsPage
    page.cameras = [RoomDeviceChoice(id: "c1", name: "FaceTime HD Camera", isChosen: true), RoomDeviceChoice(id: "c2", name: "Logitech Brio")]
    page.secondCamera = second
    var waiting = page
    waiting.secondCamera = RoomSecondCamera(choices: [], chosen: "p1", name: "Desk phone", isThere: false, call: .corner)
    for (name, value) in [("settings", page), ("settings-waiting", waiting)] {
        for dark in [false, true] {
            RoomsRender.write(AnyView(RoomSettingsView(page: value, actions: store.actions, part: .you, onClose: {})
                .frame(width: RoomsLayout.panelMax).padding(.vertical, RoomsLayout.edge)),
                size: CGSize(width: RoomsLayout.panelMax + 2 * RoomsLayout.edge, height: 1300), dark: dark,
                to: out.appendingPathComponent("\(name)\(dark ? "-dark" : "").png"))
        }
    }

    var two = model
    let at = two.people.firstIndex(where: \.isYou).map { $0 + 1 } ?? two.people.endIndex
    two.people.insert(RoomPerson(id: RoomSecondCameraRules.person, name: "Logitech Brio", tint: .oat,
                                 place: "Your second camera", isYourDevice: true, isSecondCamera: true,
                                 micOn: false, cameraOn: true, menu: [.stopCamera]), at: at)
    RoomsRender.write(AnyView(GeometryReader { geo in
        HStack {
            Spacer()
            PeoplePanel(model: two, actions: store.actions).frame(width: RoomsLayout.panelMax, height: geo.size.height - 48)
        }
        .padding(RoomsLayout.edge)
    }), size: RoomsLayout.window, dark: false, to: out.appendingPathComponent("people.png"))
}
