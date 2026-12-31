// A recording\u{2019}s clips: its Watch page, its row, and the press that saves one. Sample data only.
import SwiftUI

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    @MainActor func draw(_ name: String, _ view: some View) {
        for size in [RoomsLayout.window, RoomsLayout.smallestWindow] {
            let small = size == RoomsLayout.window ? "" : "-small"
            RoomsRender.write(AnyView(view.roomsMenuHost()), size: size, dark: false,
                              to: out.appendingPathComponent(name + small + ".png"))
        }
    }
    let store = SampleRoomStore(state: "after-all-recordings")
    var rows = store.recordings
    rows[0].clips = 2
    rows[1].clips = 1
    rows[1].note = RoomShownRules.endedEarlyLine
    draw("rows", RecordingsPage(recordings: rows, actions: store.actions))

    let watching = SampleRoomStore(state: "after-all-recordings")
    watching.actions.watch(rows[0].id)
    var watch = watching.watch!
    draw("watch-0", RoomWatchPage(watch: watch, actions: watching.actions))
    // The file is never opened: a ready row only needs one to show Play.
    let video = URL(fileURLWithPath: "/made-up/Clip.mp4")
    watch.clips = [RoomClipRow(id: "1", at: "14:10", length: "2 minutes", file: video),
                   RoomClipRow(id: "2", at: "31:05", length: "2 minutes", state: .making)]
    draw("watch-2", RoomWatchPage(watch: watch, actions: watching.actions))
    watch.dots.append(RoomWatchDot(seconds: 700, words: "Slower on the second part, please.", isFeedback: true, by: "Maya"))
    watch.clips[1].state = .failed
    draw("watch-with-feedback", RoomWatchPage(watch: watch, actions: watching.actions))
    // The press, on the recording card and in the Record menu.
    for (name, state) in [("card", "room-recording-what"), ("menu", "room-record-menu")] {
        draw(name, RoomsScreen(store: SampleRoomStore(state: state)))
    }
    // "Save a clip" opened to its three choices, from the Record menu.
    let recording = SampleRoomStore(state: "room-recording").current!
    let entries = RoomBarMenus.entries(.record, model: recording, actions: RoomActions())
    for (size, small) in [(RoomsLayout.window, ""), (RoomsLayout.smallestWindow, "-small")] {
        RoomsMenus.shared.show(name: "While recording", rows: roomsBarRows(entries, level: { _ in nil }, bars: { _ in }),
                               from: CGRect(x: size.width / 2, y: size.height - 80, width: 40, height: 44))
        RoomsMenus.shared.page = "clip"
        RoomsRender.write(AnyView(RoomsScreen(store: SampleRoomStore(state: "room-recording")).roomsMenuHost()), size: size,
                          dark: false, to: out.appendingPathComponent("choices" + small + ".png"))
        RoomsMenus.shared.close()
    }
}
