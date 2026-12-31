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
    let knock = RoomKnock(id: "door:1", name: "Asha Rao", detail: "asha@example.com")
    let helper = RoomKnock(id: "door:2", name: "Asha Rao", detail: RoomHelperCodeRules.couldNotLetIn,
                           helper: RoomKnockHelper(want: .operatorRole, failed: true))
    let wide = CGSize(width: 900, height: 90)
    write("i-slide-show", AnyView(SlideShowOffer(actions: actions)), wide)
    write("i-laptop", AnyView(LaptopOffer(name: "Maya", actions: actions)), wide)
    write("i-cable", AnyView(CableOffer(name: "Maya", actions: actions)), wide)
    write("i-door", AnyView(DoorNotice(knock: knock, actions: actions)), CGSize(width: 420, height: 100))
    write("i-door-helper", AnyView(DoorNotice(knock: helper, actions: actions)), CGSize(width: 420, height: 150))
    write("i-door-card", AnyView(KnockCard(knock: knock, actions: actions).padding(20).background(Brand.honey)),
          CGSize(width: 340, height: 420))
    write("i-door-card-helper", AnyView(KnockCard(knock: helper, others: 2, actions: actions).padding(20)
        .background(Brand.honey)), CGSize(width: 340, height: 480))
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
                SharingBar(model: model, actions: folded.actions, picture: SamplePicture(model: model)).padding(.bottom, 26)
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
    var asking = room.current
    var audience = RoomAudience()
    audience.ask = DisplayAsk(id: "1", name: "LG TV")
    asking?.audience = audience
    if let asking {
        write("i-screen-card", AnyView(Color.clear.screenQuestion(asking, actions: actions, inRoom: true)),
              CGSize(width: 520, height: 420))
    }
}
