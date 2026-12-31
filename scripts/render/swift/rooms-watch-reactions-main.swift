// The Watch page's reactions graph: closed, open, and with the pointer on it. Sample data only.
import SwiftUI

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    UserDefaults.standard.register(defaults: [RoomsSurface.key: true])
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    let store = SampleRoomStore(state: "after-all-recordings")
    store.actions.watch(store.recordings[0].id)
    var watch = store.watch!
    // Made up: a few waves of reactions over the recording.
    watch.reactions = [(60.0, 3), (130, 1), (370, 5), (380, 9), (390, 4), (760, 2), (950, 6), (960, 12), (970, 7),
                       (1180, 1), (1600, 3), (1610, 4), (2100, 2), (2290, 8), (2300, 5), (2820, 6)].map {
        RoomWatchReaction(seconds: $0.0, counts: ["\u{1F44F}": $0.1, "\u{2764}\u{FE0F}": $0.1 / 2, "\u{1F389}": $0.1 / 5]
            .filter { $0.value > 0 })
    }
    for (name, open, pointer) in [("closed", false, nil), ("open", true, nil), ("hover", true, 962.0),
                                  ("hover-start", true, 61.0), ("hover-end", true, 2826.0)] as [(String, Bool, Double?)] {
        UserDefaults.standard.set(open, forKey: "roomsWatchReactions")
        for size in [RoomsLayout.window, RoomsLayout.smallestWindow] {
            let small = size == RoomsLayout.window ? "" : "-small"
            RoomsRender.write(AnyView(RoomWatchPage(watch: watch, actions: store.actions, reactionPointer: pointer)
                .roomsMenuHost()), size: size, dark: false, to: out.appendingPathComponent(name + small + ".png"))
        }
    }
    UserDefaults.standard.removeObject(forKey: "roomsWatchReactions")
}
