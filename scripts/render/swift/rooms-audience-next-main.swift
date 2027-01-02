// The audience screen with and without Next: the panel docked and in a wide window, and its card in Displays.
// Made-up names and drawn pictures only. Ends with one sheet of them all.
import SwiftUI

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    var shots: [(String, URL, CGSize)] = []
    @MainActor func draw(_ name: String, _ label: String, _ view: some View, size: CGSize) {
        let file = out.appendingPathComponent(name + ".png")
        RoomsRender.write(AnyView(view.roomsMenuHost()), size: size, dark: false, to: file)
        shots.append((label, file, size))
    }

    func page(_ title: String, _ colour: Color) -> AnyView {
        AnyView(ZStack {
            colour
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 6).fill(.white.opacity(0.9))
                    .overlay(Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.black))
                VStack(spacing: 6) {
                    ForEach(0..<2, id: \.self) { _ in RoundedRectangle(cornerRadius: 6).fill(.white.opacity(0.55)).frame(width: 54) }
                }
            }
            .padding(8)
        })
    }
    AudiencePanel.livePreview = { page("Week 12 plan", Brand.act) }
    AudiencePanel.nextPicture = { page("Questions", Brand.honey) }

    let store = SampleRoomStore(state: "room-recording")
    var own = RoomOwnLayout(name: "Screen + chat", parts: [])
    for role in [RoomLayoutRole.screen, .chat] { _ = own.add(role) }
    var other = RoomOwnLayout(name: "Friday review", parts: [])
    for role in [RoomLayoutRole.everyone, .question] { _ = other.add(role) }

    var model = store.current!
    model.room.setup = model.room.setup ?? RoomSetup()
    model.room.setup?.ownLayouts = [own, other]
    var audience = RoomAudience()
    audience.isOn = true
    audience.isCardOpen = true
    audience.displays = [RoomAudienceDisplay(id: "1", name: "Hall screen")]
    audience.displayID = "1"
    audience.show.layout = .own(own.id)
    var facts = RoomAudienceFacts()
    facts.chat = true
    facts.sharing = true
    facts.roomPicture = true
    audience.facts = facts
    audience.next.live = true
    model.audience = audience

    var ready = model
    ready.audience?.next.ready = RoomAudienceChoice(layout: .own(other.id))
    ready.audience?.next.title = "Friday review"
    ready.audience?.next.canGoBack = true
    var gone = model
    gone.audience?.next.gone = "That layout was deleted, so nothing is next"

    let docked = CGSize(width: RoomsLayout.panelMax, height: 820), wide = CGSize(width: 1100, height: 700)
    draw("docked", "Docked, nothing next", AudiencePanel(model: model, actions: store.actions).roomsPanel(), size: docked)
    draw("docked-next", "Docked, with Next", AudiencePanel(model: ready, actions: store.actions).roomsPanel(), size: docked)
    draw("docked-gone", "Docked, Next went", AudiencePanel(model: gone, actions: store.actions).roomsPanel(), size: docked)
    draw("card-next", "Displays card, with Next", DisplaysPanel(model: ready, actions: store.actions, opened: .audience).roomsPanel(),
         size: docked)
    draw("wide", "Own window, nothing next",
         AudiencePanel(model: model, actions: store.actions, inWindow: true).background(Brand.quiet), size: wide)
    draw("wide-next", "Own window, with Next",
         AudiencePanel(model: ready, actions: store.actions, inWindow: true).background(Brand.quiet), size: wide)

    // One sheet: four docked in a row, the two windows under them.
    let gap: CGFloat = 24, label: CGFloat = 24
    let rows = [Array(shots.prefix(4)), Array(shots.suffix(2))]
    let width = rows.map { $0.reduce(gap) { $0 + $1.2.width + gap } }.max()!
    let height = rows.reduce(gap) { $0 + $1.map(\.2.height).max()! + label + gap }
    let sheet = NSImage(size: CGSize(width: width, height: height))
    sheet.lockFocus()
    NSColor(white: 0.55, alpha: 1).setFill()
    NSRect(origin: .zero, size: sheet.size).fill()
    var top = height - gap
    for row in rows {
        var x = gap
        for (name, file, size) in row {
            NSAttributedString(string: name, attributes: [.font: NSFont.boldSystemFont(ofSize: 15), .foregroundColor: NSColor.black])
                .draw(at: CGPoint(x: x, y: top - label + 4))
            NSImage(contentsOf: file)?.draw(in: NSRect(x: x, y: top - label - size.height, width: size.width, height: size.height))
            x += size.width + gap
        }
        top -= row.map(\.2.height).max()! + label + gap
    }
    sheet.unlockFocus()
    if let tiff = sheet.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
        try? png.write(to: out.appendingPathComponent("sheet.png"))
    }
}
