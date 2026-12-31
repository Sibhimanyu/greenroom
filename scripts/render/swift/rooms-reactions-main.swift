// Day 28: emoji on tiles and rows, hands, and the counted emoji at the room's edge. Sample data only.
import AppKit
import SwiftUI

let clap = "\u{1F44F}", heart = "\u{2764}\u{FE0F}", thumb = "\u{1F44D}", joy = "\u{1F602}"

@MainActor func draw() {
    _ = NSApplication.shared
    UserDefaults.standard.register(defaults: [RoomsSurface.key: true])
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    func write(_ name: String, _ size: CGSize, _ view: some View) {
        RoomsRender.write(AnyView(view), size: size, dark: false, to: out.appendingPathComponent(name + ".png"))
    }

    let people = [RoomPeopleScreenPerson(id: "a", name: "Asha", hasCamera: true, tint: .sage, reaction: clap),
                  RoomPeopleScreenPerson(id: "b", name: "Ravi", hasCamera: true, tint: .oat, isMuted: true, handUp: true),
                  RoomPeopleScreenPerson(id: "c", name: "Meera", hasCamera: false, tint: .wheat, reaction: heart, handUp: true)]
    write("faces-small", CGSize(width: 264, height: 540), FacesWindowPage(people: people))
    write("faces-large", CGSize(width: 1200, height: 340), FacesWindowPage(people: people, across: 3))
    var m = SampleRoomStore(state: "people").current!
    write("gallery-large", CGSize(width: 900, height: 600), GalleryWindowPage(model: m, people: people))
    write("gallery-small", CGSize(width: 420, height: 320), GalleryWindowPage(model: m, people: people))
    // The room's own picture: the program's tiles are a flat stand-in here, the marks are the real ones.
    write("room-tiles", CGSize(width: 1020, height: 310), HStack(spacing: 8) {
        ForEach(Array([(CGFloat(288), people[0]), (CGFloat(170), people[2]), (CGFloat(72), people[0])].enumerated()), id: \.offset) { _, tile in
            ZStack(alignment: .bottomLeading) {
                tile.1.tint.color
                ScreenNameTag(name: tile.1.name, font: .rooms(.small, weight: 600)).padding(6)
                RoomTileMarks(emoji: tile.1.reaction, handUp: tile.1.handUp, height: tile.0,
                              nameZone: max(tile.0 * 0.16, 26))
            }
            .frame(width: tile.0 * 16 / 9, height: tile.0)
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }.padding(8))

    // The room: one kind, three kinds, and forty people tapping, over the picture.
    var crowd = RoomReactions()
    crowd.taps([clap: 1], at: 0)
    let one = crowd.crowd
    crowd.taps([heart: 3, thumb: 2], at: 0.1)
    crowd.taps([clap: 11], at: 0.2)
    let three = crowd.crowd
    var flood = RoomReactions()
    for i in 0..<600 { flood.taps([[clap, clap, heart, thumb, joy][i % 5]: 1], at: Double(i % 40) / 40) }
    func room(_ name: String, _ size: CGSize, _ model: RoomModel) {
        let actions = RoomActions()
        write(name, size, RoomView(model: model, actions: actions,
                                   picture: { SamplePicture(model: model) },
                                   card: { PeoplePanel(model: model, actions: actions) },
                                   bar: { RoomControls(model: model, actions: actions) }))
    }
    var base = SampleRoomStore(state: "room-remote-people").current!
    base.knocks = []
    base.waiting = []
    for (name, groups) in [("edge-one", one), ("edge-three", three), ("edge-forty", flood.crowd)] {
        var model = base
        model.crowd = groups
        room(name, RoomsLayout.window, model)
        room(name + "-small", RoomsLayout.smallestWindow, model)
    }
    var talking = base
    talking.crowd = three
    talking.toast = RoomToast(text: "Meera raised a hand", button: RoomHandWords.show)
    room("hand-line", RoomsLayout.window, talking)

    // Two hands up and an emoji on a row with no tile in sight.
    m.people = [m.people.first { $0.isYou }!,
                RoomPerson(id: "zoom:1", name: "Asha Rao", tint: .sage, place: "Participant", isRemote: true, menu: [.mute, .remove]),
                RoomPerson(id: "zoom:2", name: "Ravi Kumar", tint: .oat, place: "Participant", isRemote: true, menu: [.mute, .remove]),
                RoomPerson(id: "zoom:3", name: "Meera Shah", tint: .wheat, place: "Participant", isRemote: true, menu: [.mute, .remove])]
    var up = RoomReactions()
    up.raised(["zoom:3"])
    up.raised(["zoom:3", "zoom:2"])
    up.person("zoom:1", clap, at: 0)
    up.person("zoom:3", heart, at: 0)
    m.react(up, canLower: true)
    m.cardOpen = true
    m.tab = .people
    room("hands-two", RoomsLayout.window, m)
    m.personOpen = "zoom:3"
    room("hand-card", RoomsLayout.window, m)
}

MainActor.assumeIsolated { draw() }
