// Off-screen render of the chat and reactions overlays (studio-recording R21) on a flat colour picture:
// the program at 1920x1080 with (a) the chat window, (b) live comments at three ages, (c) reactions,
// (d) the window top right with reactions moving aside, and (e) the same picture as a 320x180 preview
// tile. Fake names and messages only; the picture under the overlay is flat colour blocks, never a
// camera or a person. The drawing is the real `ShotDrawing.applyOverlays`.
import AppKit
import CoreImage

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let drawing = ShotDrawing()
let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

/// Flat colour stand-ins for two people and a screen, at `scale` of the program.
func base(scale: CGFloat) -> CIImage {
    let size = CGSize(width: 1920 * scale, height: 1080 * scale)
    func block(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ rect: CGRect) -> CIImage {
        CIImage(color: CIColor(red: r, green: g, blue: b)).cropped(to: CGRect(x: rect.minX * scale, y: rect.minY * scale,
                                                                              width: rect.width * scale, height: rect.height * scale))
    }
    var out = CIImage(color: CIColor(red: 0.50, green: 0.40, blue: 0.31)).cropped(to: CGRect(origin: .zero, size: size))
    out = block(0.62, 0.52, 0.42, CGRect(x: 120, y: 160, width: 1000, height: 760)).composited(over: out)
    out = block(0.78, 0.70, 0.58, CGRect(x: 1180, y: 380, width: 620, height: 540)).composited(over: out)
    return out
}

func save(_ image: CIImage, scale: CGFloat, _ name: String) {
    let rect = CGRect(x: 0, y: 0, width: 1920 * scale, height: 1080 * scale)
    guard let cg = context.createCGImage(image, from: rect, format: .BGRA8, colorSpace: sRGB) else { return }
    let rep = NSBitmapImageRep(cgImage: cg)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
}

let now: TimeInterval = 1000
func message(_ id: String, _ who: String, _ text: String, age: TimeInterval) -> OverlayMessage {
    OverlayMessage(id: id, sender: who, text: OverlayRules.admit(content: text, isPrivate: false)!, arrival: now - age)
}
func reaction(_ id: String, _ who: String, _ glyph: String, age: TimeInterval) -> OverlayReaction {
    OverlayReaction(id: id, sender: who, glyph: glyph, arrival: now - age)
}

let long = "I think the second answer is right because the sum of the angles has to be 180 and we already used 90 for the corner, so the other two share what is left, which is why they are 45 each, right?"
let chat = [
    message("1", "Ana Ruiz", "Good morning everyone", age: 50),
    message("2", "Ben Okafor", "Can you share the worksheet?", age: 40),
    message("3", "Cy Tran", "Page 4 please", age: 30),
    message("4", "Dara Quinn", long, age: 22),
    message("5", "Ana Ruiz", "Got it, thanks", age: 12),
    message("6", "Ben Okafor", "Could you say that last part again?", age: 6),
    message("7", "Cy Tran", "Yes! \u{1F44D}", age: 2),
]
let reactions = [
    reaction("r1", "Ana Ruiz", "\u{1F44F}", age: 0.3),
    reaction("r2", "Ben Okafor", "\u{2764}\u{FE0F}", age: 0.9),
    reaction("r3", "Cy Tran", "\u{1F389}", age: 1.4),
    reaction("r4", "Dara Quinn", "\u{1F44D}", age: 2.0),
    reaction("r5", "Ana Ruiz", "\u{1F602}", age: 2.6),
]

func frame(chat: Bool, reactionsOn on: Bool = true, messages m: [OverlayMessage], reactions r: [OverlayReaction] = []) -> OverlayFrame {
    OverlayFrame(settings: OverlaySettings(reactionsChosen: on, comments: chat, reactionsRise: false), messages: m, reactions: r, now: now)
}

// (a) to (g): takes from before R149 (R149.10), drawn as they were. (h) onwards: R149.

// (a) the chat alone (R44.6: reactions switched off): the comment column holds only the comments.
save(drawing.applyOverlays(to: base(scale: 1), frame(chat: true, reactionsOn: false, messages: chat), scale: 1), scale: 1, "a-chat-only")

// (b) the comment column (R44) mid-animation: chats as rows, the newest sliding in at
// the bottom, the older ones fainter the higher they sit (reactions float on the right, R52). The chat above is five seconds old at most.
let live = [
    message("L0", "Dara Quinn", "That makes sense now", age: 6.8),
    message("L1", "Cy Tran", "Could you go back one slide?", age: 5.2),
    message("L2", "Ben Okafor", "I think the second answer is right because the angles have to add up to 180", age: 3.4),
]
let liveReactions = [
    reaction("R1", "Ana Ruiz", "\u{2764}\u{FE0F}", age: 2.4), reaction("R2", "Cy Tran", "\u{2764}\u{FE0F}", age: 2.1),
    reaction("R3", "Dara Quinn", "\u{2764}\u{FE0F}", age: 1.8),
    reaction("R4", "Priya Nair", "\u{1F62E}", age: 1.0),
]
let incoming = [message("L3", "Ana Ruiz", "Thank you!", age: 0.18)]
save(drawing.applyOverlays(to: base(scale: 1), frame(chat: true, messages: live + incoming, reactions: liveReactions), scale: 1), scale: 1, "b-live-comments")
// the same column a moment later, at rest.
let restNow = now + 0.6
save(drawing.applyOverlays(to: base(scale: 1), OverlayFrame(settings: OverlaySettings(reactionsChosen: true, comments: true, reactionsRise: false),
                                                              messages: live + incoming, reactions: liveReactions, now: restNow), scale: 1), scale: 1, "b2-live-comments-at-rest")

// (c) reactions only (the chat is off): they float up the right side (R52).
save(drawing.applyOverlays(to: base(scale: 1), frame(chat: false, messages: [], reactions: reactions), scale: 1), scale: 1, "c-reactions-only")

// (e) the same as a preview tile, 320x180 (R21.5), blown up 3x nearest-neighbour is not done: the real size.
let tile: CGFloat = 320.0 / 1920
save(drawing.applyOverlays(to: base(scale: tile), frame(chat: true, messages: live, reactions: reactions), scale: tile), scale: tile, "e-preview-tile-320")

// (f) R52: comments on the left, reactions rising on the right, mid-animation (ages from 0.2 to 3.4 s).
let burst: [(String, String)] = [("\u{1F44F}", "Ana Ruiz"), ("\u{2764}\u{FE0F}", "Ben Okafor"), ("\u{2764}\u{FE0F}", "Cy Tran"), ("\u{1F389}", "Dara Quinn"),
                                 ("\u{1F44D}", "Ana Ruiz"), ("\u{1F602}", "Ben Okafor"), ("\u{2764}\u{FE0F}", "Priya Nair"), ("\u{1F44F}", "Cy Tran"),
                                 ("\u{1F62E}", "Dara Quinn"), ("\u{1F389}", "Priya Nair")]
let floatingSet = burst.enumerated().map { reaction("f\($0.offset)", $0.element.1, $0.element.0, age: 0.2 + Double($0.offset) * 0.35) }
save(drawing.applyOverlays(to: base(scale: 1), frame(chat: true, messages: live + incoming, reactions: floatingSet), scale: 1), scale: 1, "f-reactions-float")

// (g) R143: the chat panel a Chat box holds, on Ink beside flat colour boxes: a tall box, full; a wide short one with two
// messages; an empty one; and the tall one as a preview tile. No live comments.
let ink = CIImage(color: CIColor(red: 16.0 / 255, green: 24.0 / 255, blue: 40.0 / 255))
func panel(_ box: CGRect, _ m: [OverlayMessage], comments: Bool = false, scale: CGFloat = 1, _ name: String) {
    var f = OverlayFrame(settings: OverlaySettings(), messages: m, now: now)
    f.settings.chatLook = .solid
    f.settings.comments = comments
    f.settings.reactionsRise = false
    let canvas = ink.cropped(to: CGRect(x: 0, y: 0, width: 1920 * scale, height: 1080 * scale))
    let photo = CIImage(color: CIColor(red: 0.62, green: 0.52, blue: 0.42)).cropped(to: CGRect(x: 90 * scale, y: 240 * scale, width: 1060 * scale, height: 596 * scale))
    save(OverlayDrawing().apply(to: photo.composited(over: canvas), f, scale: scale, regions: OverlayRegions(chat: box, reactions: nil)), scale: scale, name)
}
let tall = CGRect(x: 1240, y: 90, width: 590, height: 900)
let talk = chat + [message("8", "Cy Tran", "Now I get it", age: 1.5), message("9", "Priya Nair", "Is this in the test next week? I want to make a note of the page.", age: 1)]
panel(tall, talk, "g-chat-panel-full")
panel(CGRect(x: 90, y: 760, width: 1060, height: 270), Array(chat.prefix(2)), "g2-chat-panel-short")
panel(tall, [], "g3-chat-panel-empty")
panel(tall, talk, scale: tile, "g4-chat-panel-tile")
panel(tall, Array(chat.prefix(3)) + live, comments: true, "g5-chat-panel-and-live-comments")

// MARK: R149. Everything below is generated sample content: flat shapes and made-up words, no camera, no person.

/// A sample photo written as a PNG and read back the way a received one is (`ChatPictures.make`).
func samplePhoto(_ id: String, width: Int, height: Int) -> OverlayPicture {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let w = CGFloat(width), h = CGFloat(height)
    context.setFillColor(CGColor(red: 0.55, green: 0.75, blue: 0.92, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: w, height: h))
    context.setFillColor(CGColor(red: 0.98, green: 0.82, blue: 0.35, alpha: 1)); context.fillEllipse(in: CGRect(x: w * 0.7, y: h * 0.62, width: h * 0.25, height: h * 0.25))
    context.setFillColor(CGColor(red: 0.36, green: 0.55, blue: 0.38, alpha: 1))
    context.move(to: .zero); context.addLine(to: CGPoint(x: w * 0.35, y: h * 0.65)); context.addLine(to: CGPoint(x: w * 0.7, y: 0)); context.fillPath()
    context.setFillColor(CGColor(red: 0.27, green: 0.42, blue: 0.33, alpha: 1))
    context.move(to: CGPoint(x: w * 0.4, y: 0)); context.addLine(to: CGPoint(x: w * 0.75, y: h * 0.45)); context.addLine(to: CGPoint(x: w, y: 0)); context.fillPath()
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("overlays-sample-\(id).png")
    try! NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!.write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    return ChatPictures.make(from: url, id: id)!
}

func said(_ id: String, _ who: String, _ text: String, age: TimeInterval) -> OverlayMessage {
    let a = OverlayRules.admitted(content: text, isPrivate: false)!
    return OverlayMessage(id: id, sender: who, text: a.text, arrival: now - age, links: a.links)
}
func sent(_ id: String, _ who: String, _ file: String, _ picture: OverlayPicture? = nil, age: TimeInterval) -> OverlayMessage {
    OverlayMessage(id: id, sender: who, text: "", arrival: now - age, file: OverlayRules.fileName(file), picture: picture)
}

let photo = samplePhoto("p1", width: 1600, height: 1000)
let rich = [
    said("n1", "Ana Ruiz", "Good morning everyone", age: 60),
    said("n2", "Ben Okafor", "Here is the worksheet for today", age: 50),
    sent("n3", "Ben Okafor", "Geometry worksheet with the worked examples, week 4 (final).pdf", age: 48),
    said("n4", "Cy Tran", "My drawing of the triangle", age: 30),
    sent("n5", "Cy Tran", "drawing.png", photo, age: 28),
    said("n6", "Dara Quinn", "This explains it well https://www.example.com/lessons/geometry/angles-in-a-triangle?session=12", age: 9),
    said("n7", "Ana Ruiz", "Got it, thanks", age: 3),
]

/// A shared-screen stand-in: a light page with bars.
func screen() -> CIImage {
    func block(_ white: CGFloat, _ r: CGRect) -> CIImage { CIImage(color: CIColor(red: white, green: white, blue: white)).cropped(to: r) }
    var out = block(0.93, CGRect(x: 0, y: 0, width: 1920, height: 1080))
    out = block(0.25, CGRect(x: 160, y: 880, width: 820, height: 60)).composited(over: out)
    for i in 0..<8 { out = block(0.66, CGRect(x: 160, y: CGFloat(780 - i * 82), width: CGFloat(1500 - (i % 3) * 230), height: 28)).composited(over: out) }
    return out
}

func look(_ name: String, box: CGRect, seeThrough: Bool, _ m: [OverlayMessage], reactions r: [OverlayReaction] = [], on base: CIImage) {
    let regions = OverlayRegions(chat: box, chatSeeThrough: seeThrough)
    let f = OverlayFrame(settings: OverlaySettings(reactionsChosen: !r.isEmpty), messages: m, reactions: r, now: now).effective(regions: regions)
    save(OverlayDrawing().apply(to: base, f, scale: 1, regions: regions), scale: 1, name)
}

let beside = CIImage(color: CIColor(red: 0.62, green: 0.52, blue: 0.42)).cropped(to: CGRect(x: 90, y: 240, width: 1060, height: 596))
    .composited(over: ink.cropped(to: CGRect(x: 0, y: 0, width: 1920, height: 1080)))
look("h-solid-panel-photo-file-link", box: CGRect(x: 1240, y: 60, width: 590, height: 960), seeThrough: false, rich, on: beside)
look("h2-solid-panel-small", box: CGRect(x: 1240, y: 60, width: 590, height: 420), seeThrough: false, Array(rich.prefix(5)), on: beside)
look("i-see-through-tall", box: CGRect(x: 0, y: 0, width: 760, height: 1080), seeThrough: true, rich, on: screen())
look("j-see-through-medium", box: CGRect(x: 1220, y: 500, width: 640, height: 500), seeThrough: true, rich, on: screen())
look("j2-see-through-narrow", box: CGRect(x: 1600, y: 300, width: 300, height: 700), seeThrough: true, rich, on: screen())
look("k-ticker", box: CGRect(x: 60, y: 760, width: 900, height: 280), seeThrough: true,
     [said("t1", "Ana Ruiz", "An older message, already fading", age: 7.4), said("t2", "Ben Okafor", "See https://example.com/a", age: 1)], on: screen())
let spread = ["\u{1F44F}", "\u{2764}\u{FE0F}", "\u{1F389}", "\u{1F44D}", "\u{1F602}", "\u{1F62E}"]
look("l-reactions-everywhere", box: .zero, seeThrough: false, [],
     reactions: (0..<12).map { reaction("s\($0)", "Ana Ruiz", spread[$0 % spread.count], age: 0.3 + Double($0) * 0.24) }, on: screen())
