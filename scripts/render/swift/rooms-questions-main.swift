// Every question in the table over the room at the smallest window, then the ones asked where they stand (the line
// above the picture, the door, the share card, a new screen, Stop on the folded bar), each drawn by its own view.
import SwiftUI

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments[1])

    @MainActor func write(_ name: String, _ view: AnyView, _ size: CGSize = RoomsLayout.smallestWindow) {
        RoomsRender.write(view, size: size, dark: false, to: out.appendingPathComponent(name + ".png"))
    }

    let room = SampleRoomStore(state: "room-on-your-own")
    for (id, prompt) in RoomPrompt.table {
        write("q-" + id, AnyView(ZStack {
            RoomsScreen(store: room).roomsMenuHost()
            RoomsDialog(prompt) { _ in }
        }))
    }

    let actions = room.actions
    let wide = CGSize(width: 900, height: 90)
    let cards = [("i-share", RoomShareCard(title: RoomShareAsk.question, what: "Keynote", main: .share, others: [.notNow])),
                 ("i-share-record", RoomShareCard(title: RoomShareAsk.withRecording, what: "Keynote", main: .start,
                                                  others: [.recordWithout, .notNow])),
                 ("i-share-failed", RoomShareCard(title: RoomShareAsk.failedTitle, main: .recordWithout, others: [.notNow]))]
    for (name, card) in cards {
        write(name, AnyView(RoomShareAskCard(card: card) { _ in }), CGSize(width: 460, height: 300))
    }

    let folded = SampleRoomStore(state: "displays-you-share-your-screen")
    if let base = folded.current {
        @MainActor func bar(_ name: String, _ change: (inout RoomModel) -> Void) {
            var model = base
            change(&model)
            write(name, AnyView(ZStack(alignment: .bottom) {
                Brand.stageDark
                SharingBar(model: model, actions: folded.actions).padding(.bottom, 26)
            }))
        }
        bar("i-bar-stop") { $0.sheet = .stopRecording(title: RoomSheet.stopTitle, text: RoomSheet.stopWords(seconds: 724)) }
        bar("i-bar-slide-show") { $0.slideShowOffer = true }
        bar("i-bar-laptop") { $0.laptopAsking = "Maya" }
        bar("i-bar-screen") {
            var audience = RoomAudience()
            audience.ask = DisplayAsk(id: "1", name: "LG TV")
            audience.displays = [RoomAudienceDisplay(id: "1", name: "LG TV")]
            $0.audience = audience
        }
    }

}
