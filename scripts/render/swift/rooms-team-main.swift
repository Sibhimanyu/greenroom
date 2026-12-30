// Day 28: participants and the team: the panel with everyone, only you and only the team, who to write to, and the
// popped-out window. Sample values only.
import SwiftUI

private func person(_ id: String, _ name: String, _ tint: RoomTint, _ place: String, pass: RoomPerson.Pass = .stage,
                    mine: Bool = false, second: Bool = false, remote: Bool = false, mic: Bool = true, camera: Bool = true,
                    sharing: Bool = false, sound: RoomPersonSound? = nil, menu: [RoomPersonMenu]? = nil) -> RoomPerson {
    var made = RoomPerson(id: id, name: name, tint: tint, pass: pass, place: place, isYou: id == "you", isRemote: remote,
                          isYourDevice: mine, isSecondCamera: second, micOn: mic, cameraOn: camera, isSharing: sharing,
                          menu: menu)
    made.sound = sound
    return made
}

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    UserDefaults.standard.register(defaults: [RoomsSurface.key: true])
    let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
    let store = SampleRoomStore(state: "room-on-your-own")
    guard var model = store.current else { exit(1) }

    let you = person("you", "You", .sage, "This Mac")
    let guests = [person("zoom:1", "Maya Rao", .wheat, "Participant", remote: true, menu: [.mute, .message, .remove]),
                  person("direct:n", "Noor", .oat, "Moderator", remote: true, mic: false, camera: false, menu: [.message, .remove])]
    var away = person("laptop:2", "Ravi", .honey, "Presenter \u{00B7} Away", mic: false, camera: false, menu: [.remove])
    away.away = RoomPersonAway()
    let team = [person("laptop:1", "Priya", .honey, "Presenter, sharing", mic: false, camera: false, sharing: true,
                       sound: RoomPersonSound(), menu: [.stopShowing, .remove]),
                person("direct:p", "iPhone", .oat, "Your second camera", mine: true, second: true, remote: true, mic: false,
                       menu: [.stopCamera, .turnMicOn, .remove]),
                person("crew:m", "Lee", .sage, "Moderator", pass: .crew, menu: [.message, .makeOperator, .remove]),
                person("crew:o", "Ana", .honey, "Operator", pass: .crew, menu: [.message, .makeModerator, .remove]),
                away]

    @MainActor func panel(_ name: String, _ people: [RoomPerson], size: CGSize = RoomsLayout.window) {
        var m = model
        m.people = people
        RoomsRender.write(AnyView(GeometryReader { geo in
            HStack {
                Spacer()
                PeoplePanel(model: m, actions: store.actions).frame(width: RoomsLayout.panelMax, height: geo.size.height - 48)
            }
            .padding(RoomsLayout.edge)
        }), size: size, dark: false, to: out.appendingPathComponent("mac-\(name).png"))
    }
    model.cardOpen = true
    model.tab = .people
    panel("everyone", [you] + guests + team)
    panel("everyone-small", [you] + guests + team, size: RoomsLayout.smallestWindow)
    panel("only-you", [you])
    panel("only-team", [you] + team)

    var popped = model
    popped.people = [you] + guests + team
    for dark in [false, true] {
        RoomsRender.write(AnyView(RoomPanelWindowPage(panel: .people, model: popped, actions: store.actions).roomsMenuHost()),
                          size: CGSize(width: 340, height: 720), dark: dark,
                          to: out.appendingPathComponent("mac-window\(dark ? "-dark" : "").png"))
    }

    // Who to write to, its menu open.
    let people = [RoomChatPerson(id: "crew:m", name: "Lee", role: "Moderator", team: true),
                  RoomChatPerson(id: "zoom:1", name: "Maya Rao", role: "Participant"),
                  RoomChatPerson(id: "direct:p", name: "iPhone", role: "Camera", team: true),
                  RoomChatPerson(id: "direct:n", name: "Noor", role: "Moderator")]
    var chat = popped
    chat.tab = .chat
    chat.chatPanel.people = people
    let rows = RoomChatRules.menu(people).map { person, heading in
        RoomsMenuRow(title: person.name, startsGroup: heading != nil, heading: heading,
                     accessory: AnyView(Text(person.role).font(.rooms(.small)).foregroundStyle(Brand.muted)),
                     accessoryWidth: 88) {}
    }
    let size = CGSize(width: 340, height: 520)
    RoomsMenus.shared.show(name: "Message someone", rows: rows, from: CGRect(x: 290, y: 90, width: 30, height: 30))
    RoomsRender.write(AnyView(RoomPanelWindowPage(panel: .chat, model: chat, actions: store.actions).roomsMenuHost()),
                      size: size, dark: false, to: out.appendingPathComponent("mac-chat-list.png"))
}
