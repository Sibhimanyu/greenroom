// A picture in a layout: the audience chooser with no picture, with one and with an own layout of picture + chat,
// and the editor with "Add > Picture" open and with a picture part chosen. A made-up picture, never anyone's.
import SwiftUI

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    var shots: [(String, URL)] = []
    @MainActor func draw(_ name: String, _ view: some View, size: CGSize) {
        let url = out.appendingPathComponent(name + ".png")
        RoomsRender.write(AnyView(view.roomsMenuHost()), size: size, dark: false, to: url)
        shots.append((name, url))
    }

    // The made-up picture: a sky, a hill and a sun.
    let folder = out.appendingPathComponent("made", isDirectory: true)
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    func made(_ name: String, _ sky: (CGFloat, CGFloat, CGFloat)) -> URL {
        let context = CGContext(data: nil, width: 1200, height: 900, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: sky.0, green: sky.1, blue: sky.2, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 1200, height: 900))
        context.setFillColor(red: 0.98, green: 0.76, blue: 0.2, alpha: 1)
        context.fillEllipse(in: CGRect(x: 820, y: 560, width: 220, height: 220))
        context.setFillColor(red: 0.16, green: 0.42, blue: 0.25, alpha: 1)
        context.fillEllipse(in: CGRect(x: -300, y: -500, width: 1500, height: 940))
        let url = folder.appendingPathComponent(name)
        let to = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(to, context.makeImage()!, nil)
        _ = CGImageDestinationFinalize(to)
        return url
    }
    let room = UUID()
    let kept = RoomPictureStore(appData: folder)
    _ = kept.add(made("one.png", (0.55, 0.78, 0.95)), to: room)
    _ = kept.add(made("two.png", (0.96, 0.66, 0.52)), to: room)
    let pictures = kept.pictures(of: room)
    let first = pictures[0].id

    func copy(_ parts: Set<RoomAudiencePart>, _ title: String) -> RoomOwnLayout {
        RoomLayoutEditRequest.make(.audience(parts, title), room: room, own: [], screen: false, others: 0, place: .audience,
                                   pictures: pictures, picture: first).layout
    }
    let own = copy([.picture, .chat], "Picture + chat")
    var gone = copy([.picture, .chat], "From another Mac")
    gone.id = "gone"
    gone.change("picture") { $0.picture = RoomPictureRules.key("abc123") }

    let store = SampleRoomStore(state: "displays-you-share-your-screen")
    @MainActor func chooser(_ name: String, pictures: [RoomPictureItem], layouts: [RoomOwnLayout], chosen: RoomAudienceLayout) {
        var model = store.current!
        var audience = RoomAudience()
        audience.isOn = true
        audience.isCardOpen = true
        audience.displays = [RoomAudienceDisplay(id: "1", name: "LG TV")]
        audience.displayID = "1"
        audience.show.layout = chosen
        audience.pictures = pictures
        audience.picture = pictures.first?.id
        var facts = RoomAudienceFacts()
        facts.chat = true
        facts.sharing = true
        facts.picture = !pictures.isEmpty
        audience.facts = facts
        model.audience = audience
        model.room.setup = model.room.setup ?? RoomSetup()
        model.room.setup?.ownLayouts = layouts
        draw(name, AudiencePanel(model: model, actions: store.actions), size: CGSize(width: 380, height: 780))
    }
    chooser("chooser-no-picture", pictures: [], layouts: [], chosen: .parts([.chat]))
    chooser("chooser-one-picture", pictures: [pictures[0]], layouts: [], chosen: .parts([.picture]))
    chooser("chooser-own-picture-and-chat", pictures: pictures, layouts: [own, gone], chosen: .own(own.id))

    @MainActor func editor(pick: Bool, layout: RoomOwnLayout) -> RoomLayoutEditorModel {
        var request = RoomLayoutEditRequest.make(.edit(layout), room: room, own: [layout], screen: false, others: 0,
                                                 place: .audience, pictures: pictures)
        request.display = "LG TV"
        let model = RoomLayoutEditorModel(request)
        if pick { model.editing.pick("picture") }
        return model
    }
    var chatOnly = own
    chatOnly.parts.removeAll { $0.known == .picture }
    let size = CGSize(width: 900, height: 640)
    let adding = editor(pick: false, layout: chatOnly)
    let page = RoomLayoutEditorPage(editor: adding, actions: store.actions, close: {})
    RoomsMenus.shared.show(name: "Add", rows: page.addRows(), from: CGRect(x: 420, y: size.height - 120, width: 60, height: 36))
    RoomsMenus.shared.page = RoomLayoutRole.picture.rawValue
    draw("editor-add-picture", page, size: size)
    RoomsMenus.shared.close()
    draw("editor-picture-chosen", RoomLayoutEditorPage(editor: editor(pick: true, layout: own), actions: store.actions, close: {}),
         size: size)
    draw("editor-narrow", RoomLayoutEditorPage(editor: editor(pick: true, layout: own), actions: store.actions, close: {}),
         size: RoomsLayout.smallestWindow)
    draw("editor-picture-not-here", RoomLayoutEditorPage(editor: editor(pick: false, layout: gone), actions: store.actions, close: {}),
         size: size)

    // One sheet.
    let images = shots.map { ($0.0, NSImage(contentsOf: $0.1)!) }
    let wide: CGFloat = 2800, gap: CGFloat = 30, label: CGFloat = 26
    var places: [CGRect] = []
    var x = gap, y = gap, tallest: CGFloat = 0
    for (_, image) in images {
        if x + image.size.width + gap > wide { x = gap; y += tallest + label + gap; tallest = 0 }
        places.append(CGRect(x: x, y: y, width: image.size.width, height: image.size.height))
        x += image.size.width + gap
        tallest = max(tallest, image.size.height)
    }
    let high = y + tallest + label + gap
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(wide), pixelsHigh: Int(high), bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor(white: 0.35, alpha: 1).setFill()
    CGRect(x: 0, y: 0, width: wide, height: high).fill()
    for ((name, image), place) in zip(images, places) {
        (name as NSString).draw(at: CGPoint(x: place.minX, y: high - place.minY - 20),
                                withAttributes: [.font: NSFont.boldSystemFont(ofSize: 16), .foregroundColor: NSColor.white])
        image.draw(in: CGRect(x: place.minX, y: high - place.minY - label - place.height, width: place.width, height: place.height))
    }
    try! rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("sheet.png"))
    try? FileManager.default.removeItem(at: folder)
}
