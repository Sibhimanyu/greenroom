//
//  RoomExamples.swift
//  Greenroom Rooms
//
//  What the layout editor shows in a part with nothing real in it yet: invented chat lines, a question and a code, made into
//  cards as real ones are. Editor only: no picture that is recorded or shown to anyone is given these.
//

import CoreImage
import Foundation

enum RoomExamples {
    static let lines: [RoomChatLine] = [
        ("Priya", "Can everyone hear the sound?"),
        ("Arun", "Yes, all good here"),
        ("Meera", "Could you show that last step once more?"),
        ("Sam", "Sure, going back now"),
        ("Priya", "Will the slides be shared after?"),
        ("Arun", "That helps, thank you!"),
    ].enumerated().map { index, said in
        var line = RoomChatLine(id: "example:\(index)", name: said.0, text: said.1)
        line.toEveryone = true
        return line
    }

    static let question = RoomPanelQuestion(name: "Meera", text: "How do we try this on our own project?")

    static let people: [RoomPanelPerson] = [
        RoomPanelPerson(id: "example:1", name: "Priya Nair", talking: true),
        RoomPanelPerson(id: "example:2", name: "Arun Das", muted: true, role: "Moderator"),
        RoomPanelPerson(id: "example:3", name: "Meera Iyer"),
        RoomPanelPerson(id: "example:4", name: "Sam Lee", muted: true, role: "Presenter"),
    ]

    /// A made-up code: it opens nothing.
    static let join: StageCards.Join = {
        let qr = CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": Data("Example".utf8)])?.outputImage
        let png = qr.flatMap { CIContext().pngRepresentation(of: $0.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
                                                             format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) }
        return StageCards.Join(address: "example address", code: "ABC 123", qrPNG: png)
    }()

    /// Cheap to call each frame: a feed that already has them does nothing.
    static func fill(_ feed: RoomPanelFeed) {
        feed.set(chat: lines, question: question, colours: RoomPersonColours(), join: join)
        feed.set(people: people)
    }

    // MARK: With no room open (the editor over the builder)

    private static let drawing = ShotDrawing()
    private static let context = CIContext(options: [.cacheIntermediates: false])
    private static var made: [String: CGImage] = [:]

    private static let look: RoomLook = {
        func colour(_ hex: Int) -> FaceTile.Colour {
            .init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
        }
        return RoomLook(ground: colour(0xF5F2EC), deep: colour(0xE8E1D5), ink: colour(0x0E2416), owner: "You")
    }()

    private static func card(_ kind: RoomPanelKind, _ size: CGSize) -> CIImage? {
        var colours = RoomPersonColours()
        let art: CGImage?
        switch kind {
        case .list: art = RoomPanelArt.list(people, size: size)
        case .chat: art = RoomPanelArt.chat(RoomPanelFeed.open(lines, host: "", colours: &colours), size: size)
        case .question: art = RoomPanelArt.question(question, size: size)
        case .code: art = RoomCodeCard.image(join, in: size)
        }
        return art.map { CIImage(cgImage: $0) }
    }

    /// One part\u{2019}s example at its size in the picture, or nil for a part with none (your cameras, a picture). Main
    /// thread; kept by what it was drawn from, so only a new size is drawn.
    static func picture(of part: RoomLayoutPart) -> CGImage? {
        let key = "\(part.role)|\(part.shape)|\(part.whole)|\(Int(part.rect.w * 1920))x\(Int(part.rect.h * 1080))"
        if let had = made[key] { return had }
        let layout = RoomOwnLayout(id: "example", name: "Example", parts: [part])
        let boxes = RoomStageLook.ownBoxes(layout, RoomShowing(kind: .own, layout: layout, editing: true), DirectorSources())
        guard let box = boxes.first, box.label != nil,
              box.picture?.hasPrefix("example:") == true || box.picture?.hasPrefix("panel:") == true else { return nil }
        let rect = CGRect(origin: .zero, size: CGSize(width: box.rect.width.rounded(), height: box.rect.height.rounded()))
        guard rect.width >= 1, rect.height >= 1 else { return nil }
        var inputs = ShotDrawing.Inputs(sources: DirectorSources())
        inputs.examples = { card($0, $1) }
        let tile = drawing.ownTile(box, in: rect, inputs, look, scale: 1)
        guard let image = context.createCGImage(tile, from: rect) else { return nil }
        if made.count > 40 { made.removeAll() }
        made[key] = image
        return image
    }
}
