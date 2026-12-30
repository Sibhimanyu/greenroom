// The pages both laptop-picture trials send (day 29): the pretend presenter's slide, a pretend speaker, and audience pages
// drawn by the real renderer.
import AppKit
import CoreImage
import SwiftUI

/// The slide the pretend presenter shares.
struct Slide: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            Text("Quarterly review").font(.system(size: 76, weight: .bold))
            ForEach(["Rooms opened this month: 214", "Questions asked per session: 9", "Average session: 48 minutes",
                     "Next: recordings people can search"], id: \.self) { Text($0).font(.system(size: 38)) }
            Spacer()
            HStack(alignment: .bottom, spacing: 30) {
                ForEach(Array([120, 170, 150, 230, 260].enumerated()), id: \.offset) { item in
                    RoundedRectangle(cornerRadius: 8).fill(Color(red: 0.37, green: 0.66, blue: 0.24))
                        .frame(width: 130, height: CGFloat(item.element))
                }
            }
            Text("Small print at twelve points, to see how sharp a laptop keeps its own screen.").font(.system(size: 14))
        }
        .padding(80)
        .frame(width: 1512, height: 982, alignment: .topLeading)
        .background(Color.white)
        .foregroundStyle(Color.black)
    }
}

@MainActor enum Trial {
    static let page = CGSize(width: 1920, height: 1080)
    struct Layout { var name: String; var content: RoomAudienceFeed.Content; var holed: CIImage; var mode: RoomLaptopMode; var chat: CGRect?; var onlyScreen = false }
    static var layouts: [Layout] = []

    /// A pretend speaker: a plain tile with a head and shoulders that sway, so there is a moving picture in it.
    nonisolated static func face(at time: Double) -> CIImage {
        let size = CGSize(width: 640, height: 480)
        let ground = CIImage(color: CIColor(red: 0.92, green: 0.76, blue: 0.51)).cropped(to: CGRect(origin: .zero, size: size))
        let x = 320 + CGFloat(sin(time * 2)) * 60
        func disc(_ centre: CGPoint, _ radius: CGFloat) -> CIImage {
            let box = CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2)
            return CIFilter(name: "CIRoundedRectangleGenerator", parameters: [
                "inputExtent": CIVector(cgRect: box), "inputRadius": radius,
                "inputColor": CIColor(red: 0.99, green: 0.97, blue: 0.93)])!.outputImage!
        }
        return disc(CGPoint(x: x, y: 290), 90).composited(over: disc(CGPoint(x: x, y: -30), 220).composited(over: ground))
            .cropped(to: ground.extent)
    }

    static func make(_ name: String, _ parts: Set<RoomAudiencePart>, aspect: CGFloat, slide: CIImage) {
        var c = AudienceScreenContent(parts: parts, roomName: "Office catch-up")
        c.page = page
        c.screenAspect = aspect
        c.link = "https://greenroom.example/ask/482913"; c.code = "482 913"; c.address = "greenroom.example/ask"
        c.questions = [RoomQuestionLine(id: "1", text: "Can I join from a phone?", asker: "Ravi", votes: 14),
                       RoomQuestionLine(id: "2", text: "Where do the clips go afterwards?", asker: "Sana", votes: 9)]
        let lines = [("Maya", "Can you show the last slide again?"), ("Omar", "Yes please, the one with the graph."),
                     ("Nila", "That helped, thank you. The sound is clear at the back too."),
                     ("Jonah", "Is the recording shared later? 1lI0O8B rn m"), ("Mei", "Small text check: the quick brown fox.")]
        c.chat = lines.enumerated().map { RoomChatLine(id: "\($0.offset)", name: $0.element.0, text: $0.element.1) }
        c.tints = ["Maya": .wheat, "Omar": .sage, "Nila": .wheat, "Jonah": .sage, "Mei": .wheat]
        if parts.contains(.people) { c.people = [RoomPeopleScreenPerson(id: "p", name: "Priya", hasCamera: true, tint: .wheat)] }
        if let rect = c.places.chat {
            c.chat = AudienceText.rooms.newest(c.chat, in: AudienceText.rooms.chat(AudienceText.rooms.panel(rect), full: false))
        }
        let places = c.places
        func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: page.height - r.maxY, width: r.width, height: r.height) }
        var slots: [RoomAudienceFeed.Slot] = []
        if let rect = places.screen { slots.append(.init(rect: flip(rect), source: .screen)) }
        for rect in places.people { slots.append(.init(rect: flip(rect), source: .picture(face(at: 0)))) }
        let under = RoomAudienceFeed.picture(of: AudienceScreenView(content: c, layer: .under), size: page)!
        let over = places.people.isEmpty ? nil
            : RoomAudienceFeed.picture(of: AudienceScreenView(content: c, layer: .over), size: page)!
        let content = RoomAudienceFeed.Content(key: "room", under: under, slots: slots, over: over, size: page)
        let mode = RoomLaptopPictureRules.mode(RoomLaptopPictureDraw.facts(content, onlyScreen: parts == [.sharedScreen], yours: true))
        let holed = RoomLaptopPictureDraw.withoutScreen(content)
        let index = layouts.count
        writePNG(holed, "layout-\(index).png")
        writePNG(RoomAudienceFeed.compose(content, screen: slide, me: nil), "mac-\(index).png")
        layouts.append(Layout(name: name, content: content, holed: holed, mode: mode, chat: places.chat,
                              onlyScreen: parts == [.sharedScreen]))
    }

    static func prepare() {
        let slideImage = RoomAudienceFeed.picture(of: Slide(), size: CGSize(width: 1512, height: 982))!
        writePNG(slideImage, "slide.png")
        let shape: CGFloat = 1512.0 / 982
        make("screen, speaker over chat (the example)", [.sharedScreen, .people, .chat], aspect: shape, slide: slideImage)
        make("screen and chat", [.sharedScreen, .chat], aspect: shape, slide: slideImage)
        make("screen and speaker", [.sharedScreen, .people], aspect: shape, slide: slideImage)
        make("screen and questions", [.sharedScreen, .questions], aspect: shape, slide: slideImage)
        make("screen, chat and questions", [.sharedScreen, .chat, .questions], aspect: shape, slide: slideImage)
        make("screen and code", [.sharedScreen, .code], aspect: shape, slide: slideImage)
        make("a wide screen and chat", [.sharedScreen, .chat], aspect: 16.0 / 9, slide: slideImage)
        make("everything", [.sharedScreen, .people, .chat, .questions], aspect: shape, slide: slideImage)
        make("their screen alone", [.sharedScreen], aspect: 16.0 / 9, slide: slideImage)
        say(["ready": layouts.map { layout -> [String: Any] in
            var out: [String: Any] = ["name": layout.name]
            if case .around(let p) = layout.mode {
                out["place"] = [p.rect.minX, p.rect.minY, p.rect.width, p.rect.height, p.radius]
            }
            if let chat = layout.chat { out["chat"] = [chat.minX, chat.minY, chat.width, chat.height] }
            return out
        }])
    }
}
