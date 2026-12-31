// Day 28: the host's card above the toolbar, and the Reactions view. Sample data only.
import AppKit
import SwiftUI

@MainActor func draw() {
    _ = NSApplication.shared
    UserDefaults.standard.register(defaults: [RoomsSurface.key: true])
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    func write(_ name: String, _ size: CGSize, _ view: some View) {
        RoomsRender.write(AnyView(view), size: size, dark: false, to: out.appendingPathComponent(name + ".png"))
    }
    let actions = RoomActions()
    func room(_ name: String, _ size: CGSize, _ model: RoomModel, picking: Bool = false) {
        write(name, size, RoomView(model: model, actions: actions,
                                   picture: { SamplePicture(model: model) },
                                   card: { PeoplePanel(model: model, actions: actions) },
                                   bar: { RoomControls(model: model, actions: actions) }))
    }
    var base = SampleRoomStore(state: "room-remote-people").current!
    base.knocks = []
    base.waiting = []
    var card = base
    card.reactCardOpen = true
    room("card", RoomsLayout.window, card)
    room("card-small", RoomsLayout.smallestWindow, card)
    var bar = card
    bar.iAmSharing = true
    // As its window holds it, and with 120 of that window off the right of the screen.
    for (name, off) in [("card-sharing", CGFloat(0)), ("card-sharing-edge", 160)] {
        write(name, CGSize(width: 920, height: 300),
              SharingBar(model: bar, actions: actions, picture: Color.gray)
                .frame(width: 920, height: 284, alignment: .bottom)
                .environment(\.roomBarOverhang, RoomBarOverhang(width: 920, trailing: off)))
    }

    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var feed = RoomReactionFeed()
    feed.add("😮", count: 3, person: "a", at: now, shown: false)
    feed.add("🔥", count: 5, person: nil, at: now + 20, shown: false)
    feed.add("👏", count: 12, person: nil, at: now + 40, shown: true)
    feed.add("❤️", count: 1, person: "b", at: now + 55, shown: true)
    feed.add("👏", count: 2, person: "you", at: now + 60, shown: true)
    var busy = base
    busy.reactionsCardOpen = true
    busy.audienceReactions = true
    busy.recordingReactions = true
    busy.reactionsCame = feed.came
    busy.reactionsIn = feed.rows { ["a": "Asha Rao", "b": "Meera", "you": "You"][$0] ?? $0 }
    busy.recordingReactionCount = 23
    var empty = base
    empty.reactionsCardOpen = true
    empty.audienceReactions = false
    empty.recordingReactions = false
    var everything = busy
    everything.shownReactions.everything = true
    everything.recordingReactionCount = nil
    var long = busy
    long.reactionsIn = feed.rows { _ in "Venkataraghavan Subramanian-Krishnamoorthy" }
    for (name, model) in [("empty", empty), ("busy", busy), ("everything", everything), ("long-names", long)] {
        room(name, RoomsLayout.window, model)
    }
    room("narrow-room", RoomsLayout.smallestWindow, busy)
    func panel(_ name: String, _ size: CGSize, _ model: RoomModel, picking: Bool = false) {
        write(name, size, RoomReactionsTab(model: model, actions: actions, picking: picking)
            .frame(width: size.width, height: size.height).background(Brand.surface))
    }
    panel("panel-busy", CGSize(width: 340, height: 720), busy)
    panel("panel-adding", CGSize(width: 340, height: 720), busy, picking: true)
    panel("panel-narrow", CGSize(width: 260, height: 640), long)
}

MainActor.assumeIsolated { draw() }
