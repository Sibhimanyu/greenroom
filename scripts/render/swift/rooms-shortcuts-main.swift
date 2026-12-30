// The Keyboard shortcuts card in each of its states, and More with its keys, on sample values.
import SwiftUI

private let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")

@MainActor private func write(_ name: String, sizes: [CGSize] = [RoomsLayout.window], _ view: () -> AnyView) {
    for size in sizes {
        let suffix = size == RoomsLayout.window ? "" : "-small"
        RoomsRender.write(view(), size: size, dark: false, to: out.appendingPathComponent(name + suffix + ".png"))
    }
}

@MainActor private func card(_ name: String, _ page: RoomsShortcutPage, asks: Bool = false,
                             sizes: [CGSize] = [RoomsLayout.window]) {
    var values = RoomsSettingsValues.sample
    values.keys = page
    write(name, sizes: sizes) {
        AnyView(RoomsSettingsView(values: values, actions: RoomsSettingsActions(), meter: RoomsSettingsMeter(),
                                  dialog: .shortcuts, asksReset: asks, picture: { AnyView(Brand.quietDeep) }))
    }
}

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    UserDefaults.standard.register(defaults: [RoomsSurface.key: true])
    let usual = Dictionary(uniqueKeysWithValues: RoomKey.allCases.map { ($0, RoomShortcutRules.usual($0)) })
    var cleared = usual
    cleared[.faces] = nil
    let rectangle = Dictionary(uniqueKeysWithValues: [RoomKey.mute, .camera, .faces, .chat].map { ($0, "Used by Rectangle") })

    card("list", .of(usual), sizes: [RoomsLayout.window, RoomsLayout.smallestWindow])
    card("recording", .of(cleared, recording: .camera))
    card("refused", .of(usual, recording: .camera, refused: "\u{2303}\u{2325}D is already \u{201C}Mute\u{201D}."))
    card("voiceover", .of(usual, voiceOver: true))
    card("off-rows", .of(usual, off: rectangle.merging([.record: "Used by another app"]) { a, _ in a }, wispr: true),
         sizes: [RoomsLayout.window, RoomsLayout.smallestWindow])
    card("switch-off", .of(usual, anywhere: false))
    card("put-back", .of(usual), asks: true)

    var model = SampleRoomStore(state: "after-room-settings").current!
    // Sharing with others here, so More lists Faces.
    model.iAmSharing = true
    write("more", sizes: [CGSize(width: 420, height: 620)]) {
        AnyView(RoomMoreMenu(model: model, actions: RoomActions(), folded: [.people])
            .environment(\.roomsKeys, usual.mapValues(\.glyphs))
            .frame(maxWidth: .infinity, maxHeight: .infinity))
    }
    // The clips' keys, as the Record menu and the recording card show them.
    let rows = roomsBarRows(RoomBarMenus.clipChoices(RoomActions(), keys: usual.mapValues(\.glyphs)),
                            level: { _ in nil }, bars: { _ in })
    write("clips", sizes: [CGSize(width: 420, height: 320)]) {
        RoomsMenus.shared.show(name: RoomClipRules.title, rows: rows, from: CGRect(x: 60, y: 40, width: 1, height: 1))
        return AnyView(Color.clear.roomsMenuHost())
    }
    exit(0)
}
