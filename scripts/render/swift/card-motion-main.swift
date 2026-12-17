import AppKit
import CoreImage

// Frames of the room-screen cards in motion (S9.10), the way the Mac draws them for the Projector and the recording, over a flat
// sample picture, written as PNGs. Real QR (a sample code), sample words only. Nothing is launched.
// Usage: card-motion-render <outdir> [width]
let out = CommandLine.arguments.dropFirst().first ?? "."
let width = Double(CommandLine.arguments.dropFirst(2).first ?? "1920") ?? 1920
let size = CGSize(width: width, height: (width * 9 / 16).rounded())
let ctx = CIContext()

// A stand-in room picture: dark, with a pale board and two shapes, like the web preview's.
func backdrop() -> CIImage {
    let c = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [CGColor(red: 0.17, green: 0.19, blue: 0.22, alpha: 1), CGColor(red: 0.11, green: 0.125, blue: 0.145, alpha: 1)] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(g, start: CGPoint(x: 0, y: size.height), end: .zero, options: [])
    let W = size.width, H = size.height
    c.setFillColor(CGColor(red: 0.91, green: 0.925, blue: 0.918, alpha: 1)); c.fill(CGRect(x: 0.08 * W, y: 0.3 * H, width: 0.46 * W, height: 0.45 * H))
    c.setFillColor(CGColor(red: 0.08, green: 0.095, blue: 0.12, alpha: 0.55))
    c.fillEllipse(in: CGRect(x: 0.62 * W, y: 0.12 * H, width: 0.1 * W, height: 0.5 * H)); c.fillEllipse(in: CGRect(x: 0.76 * W, y: 0.12 * H, width: 0.09 * W, height: 0.42 * H))
    // A slide title at the very top, where most slides have one: the card must never cover it.
    let gc = NSGraphicsContext(cgContext: c, flipped: false)
    let prev = NSGraphicsContext.current; NSGraphicsContext.current = gc
    let title = NSAttributedString(string: "Group project: how it is graded", attributes: [.font: NSFont.systemFont(ofSize: 0.045 * W, weight: .bold), .foregroundColor: NSColor.white])
    title.draw(at: CGPoint(x: 0.05 * W, y: H - 0.1 * W * 0.9))
    NSAttributedString(string: "Slide title sits at the top", attributes: [.font: NSFont.systemFont(ofSize: 0.016 * W), .foregroundColor: NSColor(white: 1, alpha: 0.6)]).draw(at: CGPoint(x: 0.05 * W, y: H - 0.1 * W * 0.9 - 0.025 * W))
    NSGraphicsContext.current = prev
    return CIImage(cgImage: c.makeImage()!)
}
let base = backdrop()
func write(_ image: CIImage, _ name: String) {
    guard let cg = ctx.createCGImage(image, from: CGRect(origin: .zero, size: size)) else { return }
    try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
}

let qA = StageCards.Question(text: "How does the grading work for the group project?", name: "Priya")
let qB = StageCards.Question(text: "Could you walk us through how the final grade is worked out, and whether the group project counts for more than the individual assignments or the same?", name: "Daniel Okonkwo")
let join = StageCards.Join(address: "greenroom.onslate.in/ask", code: "483920", qrPNG: QRCodeImage.pngData("https://greenroom.onslate.in/ask/483920"))
let lines: (StageCards.Question) -> Int = { StageCardDrawing.lineCount($0, width: size.width) }

var tl = CardsTimeline()
var layer: StageCardDrawing.Layer?
let painter = StageCardPainter(size: size)
let started = Date()

/// What the feed does: the layer holds what the motion needs now and ends on.
func prepare(at now: TimeInterval) {
    var wants: [StageCardDrawing.Want] = []
    func add(_ item: StageCardItem, _ w: Double, rest: Bool) {
        if let i = wants.firstIndex(where: { $0.item == item && abs($0.w - w) < 1e-6 }) { wants[i].rest = wants[i].rest || rest } else { wants.append(.init(item: item, w: w, rest: rest)) }
    }
    let cur = tl.frame(at: now), end = tl.frame(at: now + 3600)
    for (f, rest) in [(cur, !cur.moving), (end, true)] {
        for j in f.joins { add(.join(j.card), j.w, rest: rest) }
        for q in f.questions { add(.question(q.card), q.w, rest: rest); if let h = q.heightFrom { add(.question(h), q.w, rest: false) }; for t in q.texts { add(.question(t.card), q.w, rest: false) } }
    }
    layer = StageCardDrawing.makeLayer(wants, size: size, reusing: layer)
}
func frame(_ name: String, at now: TimeInterval) {
    let f = tl.frame(at: now)
    let overlay = f.moving ? painter.overlay(for: f, layer: layer!) : StageCardDrawing.restOverlay(f, layer: layer!)
    write(StageCardDrawing.compose(base, layerSize: size, overlay: overlay), name)
}
func at(_ t0: TimeInterval, _ names: [(String, Double)]) { for (n, dt) in names { frame(n, at: t0 + dt) } }

write(base, "slide-alone")
// 1. A question comes in: the hop, the bar, the lines.
tl.setQuestion(qA, at: 100, reduced: false, lineCount: lines); prepare(at: 100)
at(100, [("q-in-100ms", 0.1), ("q-in-200ms", 0.2), ("q-in-336ms-hop-top", 0.336), ("q-in-450ms-bar", 0.45), ("q-in-520ms-lines", 0.52), ("q-in-700ms", 0.7), ("q-in-rest", 1.2)])
// 2. Another question: the old words go up and out, the height follows, the lines reveal again.
tl.setQuestion(qB, at: 101, reduced: false, lineCount: lines); prepare(at: 101)
at(101, [("q-switch-110ms-out", 0.11), ("q-switch-300ms", 0.3), ("q-switch-500ms-lines", 0.5), ("q-switch-rest", 1.6)])
// 3. Out.
tl.setQuestion(nil, at: 103, reduced: false, lineCount: lines); prepare(at: 103)
at(103, [("q-out-130ms", 0.13), ("q-out-rest", 0.5)])
// 4. The join card alone: rise, scrim, the flip board, the flipping digits, the address.
tl.setJoin(join, at: 110, reduced: false); prepare(at: 110)
at(110, [("j-in-200ms", 0.2), ("j-in-flap-460ms", 0.46), ("j-in-flap-700ms", 0.7), ("j-in-digits-1000ms", 1.0), ("j-in-digits-1150ms", 1.15), ("j-in-1400ms", 1.4), ("j-in-rest", 2.2)])
// 5. A question joins it: side by side, the card glides right and plays small and quick.
tl.setQuestion(qA, at: 120, reduced: false, lineCount: lines); prepare(at: 120)
at(120, [("both-glide-160ms", 0.16), ("both-250ms", 0.25), ("both-rest", 2.0)])
// 6. The join card goes: the question glides back to the middle.
tl.setJoin(nil, at: 130, reduced: false); prepare(at: 130)
at(130, [("unglide-160ms", 0.16), ("unglide-rest", 1.0)])
tl.setQuestion(nil, at: 132, reduced: false, lineCount: lines)
// 7. The join card second: join first, then a question beside it (the QR in the side panel).
tl.setJoin(join, at: 140, reduced: false); prepare(at: 140)
at(140, [("j2-rest", 2.2)])
tl.setQuestion(qA, at: 142, reduced: false, lineCount: lines); prepare(at: 142)
at(142, [("j2-glide-160ms", 0.16), ("j2-glide-300ms", 0.3), ("j2-rest", 2.0)])
// 8. Reduced motion: crossfades only.
tl.snap(question: nil, join: nil)
tl.setQuestion(qA, at: 150, reduced: true, lineCount: lines); tl.setJoin(join, at: 150, reduced: true); prepare(at: 150)
at(150, [("reduced-75ms", 0.075), ("reduced-rest", 0.5)])
// Cost of one painted frame (the clock paints at most 60 a second): each card on its own, then both.
func cost(_ label: String, _ set: () -> Void, from t0: TimeInterval, span: Double) {
    tl.snap(question: nil, join: nil); set(); prepare(at: t0)
    var worst = 0.0, total = 0.0, n = 0
    for i in 0..<Int(span / 0.0125) {
        let f = tl.frame(at: t0 + Double(i) * 0.0125)
        guard f.moving else { continue }
        let t = Date(); _ = painter.overlay(for: f, layer: layer!); let d = Date().timeIntervalSince(t) * 1000
        worst = max(worst, d); total += d; n += 1
    }
    print(String(format: "paint per frame, %@: %d frames, mean %.2f ms, worst %.2f ms", label, n, total / Double(max(n, 1)), worst))
}
cost("question hop and reveal", { tl.setQuestion(qB, at: 200, reduced: false, lineCount: lines) }, from: 200, span: 1.2)
cost("join flip board and digits", { tl.setJoin(join, at: 300, reduced: false) }, from: 300, span: 1.7)
cost("both together", { tl.setJoin(join, at: 400, reduced: false); tl.setQuestion(qB, at: 400, reduced: false, lineCount: lines) }, from: 400, span: 1.7)
