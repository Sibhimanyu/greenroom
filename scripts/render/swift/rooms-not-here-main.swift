// Recordings not made here: shared rows and their page, the adopt question, an old report, sending an edit back.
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
        RoomRecording(id: "cloud:1", name: "Hall talk", when: "12 December, 11:00", place: "Shared by Ravi Kumar",
                      cloudOnly: true),
        RoomRecording(id: "cloud:2", name: "Weekly review", when: "2 December, 16:00", place: "Shared with you",
                      cloudOnly: true),
    ]
    let page = RecordingsPage(recordings: rows, actions: store.actions)
    draw("rows", page)

    let watch = RoomWatch(recording: rows[2], backTitle: "Recordings", problem: .cloudOnly, sharedBy: "Ravi Kumar")
    draw("watch-shared", RoomWatchPage(watch: watch, actions: store.actions))

    let waiting = [("Town hall", "12 December, 11:00"), ("Hall talk", "9 December, 10:00"),
                   ("A long name for a recording made on a Tuesday afternoon", "2 December, 16:00"),
                   ("Weekly review", "25 November, 16:00"), ("Onboarding", "18 November, 9:30")]
    let adoption = RoomAdoption(items: waiting.enumerated().map { .init(id: "\($0.offset)", name: $0.element.0, when: $0.element.1) })
    draw("adopt", ZStack { page; RoomAdoptCard(adoption: adoption, actions: store.actions) })

    let report = RoomReport(name: "Maya", lines: RoomReport.lines("""
        # Maya

        Tuesday 12 November, 10:00

        ## A steady talk with a clear opening

        You spoke clearly and kept to time.

        ## What went well

        - A clear opening that said what was coming
        - Questions were answered directly

        ## Scores

        | | Score | |
        |---|---|---|
        | **Pace** | 4/5 | Easy to follow throughout |
        | **Eye contact** | 3/5 | Looked at the slides for long stretches |

        ## Next time

        - Pause after each main point

        ---

        _Typed live during the talk._
        """))
    draw("report", ZStack { page; RoomReportCard(report: report, actions: store.actions) })

    var send = RoomSend(name: "Hall talk")
    send.stage = .blocked("Ravi Kumar shared this with you. You can send your edit back to their recording.")
    send.offersEdit = true
    draw("send-back", ZStack { page; RoomSendCard(send: send, actions: store.actions) })
}
