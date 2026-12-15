import AppKit
import CoreImage

// Frames of the Stage cards' motion (S9.10) over a flat sample slide, written as PNGs. Sample text only.
let out = CommandLine.arguments.dropFirst().first ?? "."
let size = CGSize(width: 960, height: 540)
let ctx = CIContext()
let base = CIImage(color: CIColor(red: 0.16, green: 0.26, blue: 0.42)).cropped(to: CGRect(origin: .zero, size: size))
func write(_ image: CIImage, _ name: String) {
    guard let cg = ctx.createCGImage(image, from: CGRect(origin: .zero, size: size)) else { return }
    let rep = NSBitmapImageRep(cgImage: cg)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
}
let qA = StageCards.Question(text: "How do you keep the green room quiet while the show is on air?", name: "Sam")
let qB = StageCards.Question(text: "Can we get the slides afterwards?", name: "Priya")
let join = StageCards.Join(address: "greenroom.onslate.in/ask", code: "483 920", qrPNG: nil)
let items: [StageCardItem] = [.question(qA), .question(qB), .join(join)]
let layer = StageCardDrawing.makeLayer(items, size: size)
func frame(_ track: CardTrack<StageCardItem>, _ join: CardTrack<StageCardItem>, at t: TimeInterval) -> CIImage {
    StageCardDrawing.compose(base, layer: layer, sprites: join.sprites(at: t) + track.sprites(at: t))
}
var q = CardTrack<StageCardItem>(), j = CardTrack<StageCardItem>()
q.set(.question(qA), at: 0, reduceMotion: false)
for (n, t) in [0.0, 0.06, 0.12, 0.2, 0.3, 0.4].enumerated() { write(frame(q, j, at: t), "enter-\(n)") }
q.set(.question(qB), at: 1, reduceMotion: false)
for (n, t) in [1.0, 1.1, 1.2, 1.35].enumerated() { write(frame(q, j, at: t), "swap-\(n)") }
j.set(.join(join), at: 2, reduceMotion: false)
for (n, t) in [2.0, 2.1, 2.2, 2.4].enumerated() { write(frame(q, j, at: t), "join-in-\(n)") }
q.set(nil, at: 3, reduceMotion: false); j.set(nil, at: 3, reduceMotion: false)
for (n, t) in [3.0, 3.08, 3.16, 3.24].enumerated() { write(frame(q, j, at: t), "out-\(n)") }

// Stand-in for the one value QuestionsRules reads from the RTC rules (not drawn here).
enum StageKnockRules { static let codeLine = "" }
