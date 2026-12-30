// A screen of yours as a window (day 30): at its least size, wide and tall, and its card in Displays open and
// closed. Sample values only; the title strip's three dots stand in for macOS's.
import SwiftUI

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
    let store = SampleRoomStore(state: "room-on-your-own")
    guard var model = store.current else { exit(1) }
    var audience = model.audience ?? RoomAudience()
    audience.ticked = [.everyone, .chat, .list]
    model.audience = audience
    let people = RoomPeopleWindowContent(people: RoomPeopleWindowRules.people(model, talking: []))

    for (name, size) in [("least-480x320", CGSize(width: 480, height: 320)), ("wide-1600x520", CGSize(width: 1600, height: 520)),
                         ("tall-520x1000", CGSize(width: 520, height: 1000))] {
        let window = VStack(spacing: 0) {
            Text("My screen").font(.rooms(.small, .semibold)).foregroundStyle(Brand.muted)
                .frame(maxWidth: .infinity).frame(height: 44)
                .overlay(alignment: .leading) {
                    HStack(spacing: 8) {
                        ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0).frame(width: 12, height: 12) }
                    }.padding(.leading, 22)
                }
            SecondDisplayView(model: model, actions: store.actions, people: people)
        }
        .background(Brand.ground)
        RoomsRender.write(AnyView(window), size: size, dark: false, to: out.appendingPathComponent("\(name).png"))
    }

    var page = model.settingsPage
    let id = page.setup.myScreens.first?.id ?? "mine"
    let known = [DisplayKnown(id: "d1", name: "Studio Display", show: .mine([.everyone, .chat], own: nil), isHere: true, role: id)]
    page.displays = known
    for (name, open) in [("card-open", true), ("card-closed", false)] {
        RoomsRender.write(AnyView(RoomSettingsDisplayList(page: page, actions: store.actions, known: known, screensOnly: true,
                                                          windows: [id: open])
            .frame(width: RoomsLayout.panelMax).padding(RoomsLayout.edge)),
            size: CGSize(width: RoomsLayout.panelMax + 2 * RoomsLayout.edge, height: 760), dark: false,
            to: out.appendingPathComponent("\(name).png"))
    }
}
