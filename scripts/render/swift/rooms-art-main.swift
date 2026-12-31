// Every screen that has one of the brand's pictures, and the background tiles, on sample values.
import SwiftUI

private let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")

@MainActor private func both(_ name: String, sizes: [CGSize] = [RoomsLayout.window, RoomsLayout.smallestWindow],
                             _ view: () -> AnyView) {
    for size in sizes {
        for dark in [false, true] {
            let suffix = (dark ? "-dark" : "") + (size == sizes.first ? "" : "-small")
            RoomsRender.write(view(), size: size, dark: dark, to: out.appendingPathComponent(name + suffix + ".png"))
        }
    }
}

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    // A render is built as a release is, so the switch is set for it, before anything asks.
    UserDefaults.standard.register(defaults: [RoomsSurface.key: true])
    both("welcome") { AnyView(RoomsSetupView(flow: RoomsSetupFlow(progress: RoomsSetupProgress(), facts: RoomsSetupFacts()), name: "Maya\u{2019}s room")) }
    both("no-recordings") {
        AnyView(RecordingsPage(recordings: [], actions: SampleRoomStore(state: "after-nothing-here").actions))
    }

    // The people on your second display with nobody here, big and small.
    both("nobody", sizes: [CGSize(width: 720, height: 520), CGSize(width: 320, height: 260)]) {
        AnyView(PeoplePiece(content: RoomPeopleWindowContent(), actions: RoomActions()))
    }

    // The room cards.
    for state in ["open-a-few-rooms", "open-many-rooms"] {
        let store = SampleRoomStore(state: state)
        both(state) { AnyView(RoomsListView(list: store.list, actions: store.actions).environment(\.roomsPerson, "Sam Lee")) }
    }

    var values = RoomsSettingsValues.sample
    let chosen = CameraBackgroundPreset.shown("studio")
    var tiles = [RoomsSettingsChoice(id: "normal", name: "As it is"), RoomsSettingsChoice(id: "blur", name: "Blurred")]
    for preset in CameraBackgroundPreset.offered {
        tiles.append(RoomsSettingsChoice(id: preset.rawValue, name: preset.label, isChosen: preset.rawValue == chosen))
    }
    tiles.append(RoomsSettingsChoice(id: "own", name: "Choose a picture\u{2026}"))
    values.backgrounds = tiles
    both("settings") {
        AnyView(RoomsSettingsView(values: values, actions: RoomsSettingsActions(), meter: RoomsSettingsMeter(),
                                  picture: { AnyView(Brand.quietDeep) }))
    }
    let model = SampleRoomStore(state: "after-room-settings").current!
    both("room-settings", sizes: [CGSize(width: RoomsLayout.panelMax, height: 800), CGSize(width: RoomsLayout.panelMax, height: 600)]) {
        var page = model.settingsPage
        page.background = RoomBackground(kind: "image", picture: "ocean")
        return AnyView(RoomSettingsView(page: page, actions: RoomActions(), asked: .you, onClose: {}))
    }

    // The audience screen with nothing on it, as the projector is handed it.
    Task { @MainActor in
        var content = AudienceScreenContent(parts: [], roomName: "Office catch-up")
        content.page = CGSize(width: 1920, height: 1080)
        content.hall = await RoomsArt.auditorium.decoded(longSide: RoomsArt.widest).map { RoomScreenPicture(id: "hall", image: $0) }
        for (name, room) in [("audience", "Office catch-up"), ("audience-long", "Quarterly planning with everyone from the Chennai office")] {
            content.roomName = room
            let image = RoomAudienceFeed.picture(of: AudienceScreenView(content: content, layer: .under), size: content.page)!
            try? CIContext().writePNGRepresentation(of: image, to: out.appendingPathComponent(name + ".png"),
                                                    format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        }
        exit(0)
    }
    RunLoop.main.run(until: Date().addingTimeInterval(10))
}
