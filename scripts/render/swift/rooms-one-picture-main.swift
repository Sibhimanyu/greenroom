// "Participants see": the Share menu, its page each way, the sharing bar with One picture on, Room settings and the
// layout editor for it. Sample data only.
import SwiftUI

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    @MainActor func draw(_ name: String, _ view: some View, size: CGSize = RoomsLayout.window) {
        RoomsRender.write(AnyView(view.roomsMenuHost()), size: size, dark: false, to: out.appendingPathComponent(name + ".png"))
    }
    var own = RoomOwnLayout(id: "mine", name: "Slides and me", parts: RoomPictureLayout.Preset.column.parts)
    own.forPicture = true
    let store = SampleRoomStore(state: "room-share-menu")
    var model = store.current!
    var see = RoomPeopleSeeShown(own: [own])
    @MainActor func shown(_ change: (inout RoomPeopleSeeShown) -> Void) {
        change(&see)
        model.peopleSee = see
    }
    let size = RoomsLayout.window
    let from = CGRect(x: size.width / 2, y: size.height - 80, width: 40, height: 44)
    @MainActor func menu(_ name: String, page: String) {
        let entries = RoomBarMenus.entries(.share, model: model, actions: RoomActions())
        RoomsMenus.shared.show(name: "Sharing choices", rows: roomsBarRows(entries, level: { _ in nil }, bars: { _ in }), from: from)
        if !page.isEmpty { RoomsMenus.shared.page = page }
        draw(name, RoomsScreen(store: SampleRoomStore(state: "room-on-your-own")))
        RoomsMenus.shared.close()
    }
    shown { _ in }
    menu("menu-row", page: "")
    menu("menu-screen-and-camera", page: "peopleSee")
    shown { $0.onePicture = true }
    menu("menu-one-picture", page: "peopleSee")
    shown { $0.layout = "beside"; $0.blurry = true }
    menu("menu-blurry-and-beside", page: "peopleSee")

    var sharing = model
    sharing.iAmSharing = true
    for (name, on) in [("bar-screen-and-camera", false), ("bar-one-picture", true)] {
        sharing.peopleSee?.onePicture = on
        draw(name, SharingBar(model: sharing, actions: RoomActions(), picture: Color.black).padding(24),
             size: CGSize(width: 760, height: 120))
    }

    var page = model.settingsPage
    page.room.setup = page.room.setup ?? RoomSetup()
    page.room.setup?.onePicture = true
    page.room.setup?.pictureLayout = "beside"
    page.room.setup?.ownLayouts = [own]
    page.videoSmall = true
    draw("settings-one-picture", RoomSettingsView(page: page, actions: RoomActions(), asked: nil, onClose: {}),
         size: CGSize(width: 460, height: 2000))

    let request = RoomLayoutEditRequest.make(.picture("beside"), room: model.room.id, own: [], screen: true, others: 1,
                                             secondCamera: true)
    draw("editor", RoomLayoutEditorPage(editor: RoomLayoutEditorModel(request), actions: RoomActions(), close: {}))
}
