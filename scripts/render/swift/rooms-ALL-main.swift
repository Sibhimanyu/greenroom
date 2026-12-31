// Every sample state through the real screen (`RoomsScreen`), normal and smallest window: the pictures to review.
import SwiftUI

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let asked = (ProcessInfo.processInfo.environment["ROOMS_STATES"] ?? "").split(separator: " ").map(String.init)
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    for name in SampleState.names where asked.isEmpty || asked.contains(name) {
        for size in [RoomsLayout.window, RoomsLayout.smallestWindow] {
            RoomsMenus.shared.close()
            let suffix = size == RoomsLayout.window ? "" : "-small"
            RoomsRender.write(AnyView(RoomsScreen(store: SampleRoomStore(state: name)).roomsMenuHost()), size: size,
                              dark: false, to: out.appendingPathComponent(name + suffix + ".png"))
        }
    }
}
