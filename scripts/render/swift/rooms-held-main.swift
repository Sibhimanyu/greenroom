// Sessions with no full video: their rows, the room's card, and the Watch page over their clips. Sample data only.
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
    var rows = Array(store.recordings.prefix(2))
    rows += [
        RoomRecording(id: "held:/a", name: "Town hall", when: "12 December, 11:00", roomName: "Town hall", holds: "2 clips"),
        RoomRecording(id: "held:/b", name: "Hall talk", when: "9 December, 10:00", watchable: false, holds: "Notes and chat"),
        RoomRecording(id: "held:/c", name: "Weekly review", when: "2 December, 16:00", watchable: false, holds: "Transcript"),
        RoomRecording(id: "held:/d", name: "Earlier recordings", when: "3 November, 9:12", deleteBlocked: "Delete these in Finder.",
                      holds: "3 videos and 1 clip"),
        RoomRecording(id: "obs", name: "OBS take", when: "1 November, 9:00", problem: .otherPlayer),
    ]
    draw("rows", RecordingsPage(recordings: rows, actions: store.actions))
    draw("card", RoomRecordingsCard(recordings: Array(rows.suffix(5)), actions: store.actions)
        .frame(width: 320).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing))

    var watch = RoomWatch(recording: rows[2], backTitle: "Recordings")
    let video = URL(fileURLWithPath: ProcessInfo.processInfo.environment["HELD_CLIP"] ?? "/made-up/1.mp4")
    watch.clips = [RoomClipRow(id: "1", at: "", length: "", file: video,
                               title: "Clip 11-05-00 (2 min)"),
                   RoomClipRow(id: "2", at: "", length: "", file: video,
                               title: "Clip 11-31-00 (2 min)")]
    watch.isRead = true
    draw("watch-clips", RoomWatchPage(watch: watch, actions: store.actions))
    var mkv = RoomWatch(recording: rows[6], backTitle: "Recordings", problem: .otherPlayer)
    mkv.file = URL(fileURLWithPath: "/made-up/obs.mkv")
    draw("watch-mkv", RoomWatchPage(watch: mkv, actions: store.actions))
}
