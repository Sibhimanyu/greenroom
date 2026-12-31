// Day 31, CL: the speaker, the lock and the raised hand. Sample data only.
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
    let speakers = [RoomDeviceChoice(id: "mac", name: "MacBook Pro Speakers"), RoomDeviceChoice(id: "pods", name: "AirPods Pro")]

    var settings = RoomsSettingsValues.sample
    settings.speakers = [.init(id: "", name: "Same as the Mac"), .init(id: "pods", name: "AirPods Pro", isChosen: true)]
    settings.speakerName = "AirPods Pro"
    for (name, size) in [("settings", RoomsLayout.window), ("settings-small", RoomsLayout.smallestWindow)] {
        write(name, size, RoomsSettingsView(values: settings, actions: RoomsSettingsActions(), meter: RoomsSettingsMeter(),
                                            picture: { AnyView(Color.gray) }))
    }

    write("settings-small-no-speaker", RoomsLayout.smallestWindow,
          RoomsSettingsView(values: .sample, actions: RoomsSettingsActions(), meter: RoomsSettingsMeter(), picture: { AnyView(Color.gray) }))

    var room = SavedRoom(name: "Monday review")
    room.speakerUID = "pods"
    var page = RoomSetupPage(room: room)
    page.cameras = [RoomDeviceChoice(id: "a", name: "MacBook Pro Camera"), RoomDeviceChoice(id: "b", name: "Studio Display Camera")]
    page.mics = [RoomDeviceChoice(id: "m", name: "MacBook Pro Microphone")]
    page.speakers = speakers
    write("room-settings-you", CGSize(width: RoomsLayout.panelMax + 40, height: 680),
          RoomSettingsView(page: page, actions: RoomActions(), part: .you, onClose: {})
            .frame(width: RoomsLayout.panelMax, height: 640).padding(20).roomsGround())

    var model = SampleRoomStore(state: "room-remote-people").current!
    model.knocks = []
    model.waiting = []
    model.offersSecurity = true
    func people(_ name: String, _ model: RoomModel) {
        write(name, CGSize(width: 340, height: 620),
              PeoplePanel(model: model, actions: RoomActions()).frame(width: 340, height: 620).background(Brand.surface))
    }
    people("people", model)
    var locked = model
    locked.locked = true
    locked.waitingOutside = 2
    people("people-locked", locked)
    var straight = model
    straight.room.autoAdmit = true
    people("people-come-straight-in", straight)

    let hand = IslandPrompt(title: "Maya raised a hand", detail: HandNoticeWords.detail, help: "",
                            uploadTitle: HandNoticeWords.lower(count: 1), timeout: 10, style: .hand, dismissTitle: "Dismiss")
    let words = RoomsIslandWords.from(.prompt(hand))!
    write("hand", CGSize(width: 500, height: 200),
          RoomsNoticeCard(title: words.title, detail: words.detail, symbol: words.symbol, buttons: words.choices.map(\.label))
            .frame(width: 500, height: 200).roomsGround())
}

MainActor.assumeIsolated { draw() }
