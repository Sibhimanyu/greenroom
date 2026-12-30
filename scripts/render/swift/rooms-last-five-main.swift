// Keep the last 5 minutes: its row in Room settings, the clip menu with nothing recording, and a clip with no
// recording above it in Recordings. Sample data only.
import SwiftUI

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    @MainActor func draw(_ name: String, _ view: some View, size: CGSize = RoomsLayout.window) {
        RoomsRender.write(AnyView(view.roomsMenuHost()), size: size, dark: false, to: out.appendingPathComponent(name + ".png"))
    }
    let store = SampleRoomStore(state: "after-all-recordings")
    var rows = store.recordings
    rows[0].name = RoomClipRules.name(seconds: 120)
    rows[0].length = "02:00"
    rows[0].clips = 0
    draw("clip-card", RecordingsPage(recordings: rows, actions: store.actions))

    let open = SampleRoomStore(state: "room-record-menu")
    var model = open.current!
    model.keepsClips = true
    model.recording = nil
    let entries = RoomBarMenus.entries(.record, model: model, actions: RoomActions())
    let size = RoomsLayout.window
    let from = CGRect(x: size.width / 2, y: size.height - 80, width: 40, height: 44)
    for (name, page) in [("clip-menu", ""), ("clip-menu-lengths", "clip")] {
        RoomsMenus.shared.show(name: "Recording choices", rows: roomsBarRows(entries, level: { _ in nil }, bars: { _ in }), from: from)
        if !page.isEmpty { RoomsMenus.shared.page = page }
        draw(name, RoomsScreen(store: SampleRoomStore(state: "room-on-your-own")))
        RoomsMenus.shared.close()
    }

    var page = model.settingsPage
    page.room.keepsLastFive = nil
    draw("settings-row", RoomSettingsView(page: page, actions: RoomActions(), asked: nil, onClose: {}),
         size: CGSize(width: 460, height: 1400))
}
