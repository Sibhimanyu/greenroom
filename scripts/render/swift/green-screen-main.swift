// Off-screen render of the green screen key (studio-recording R67), generated figures only.
import AppKit
import CoreImage
import CoreVideo

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
let context = CIContext(options: [.workingColorSpace: sRGB])
let W = 1280, H = 720

func noise(_ x: Int, _ y: Int) -> CGFloat {
    var h = UInt32(truncatingIfNeeded: x &* 374761393 &+ y &* 668265263)
    h = (h ^ (h >> 13)) &* 1274126177
    return CGFloat((h ^ (h >> 16)) & 255) / 255 - 0.5
}

struct Scene {
    var name: String
    /// The background colour at a pixel (top-left origin), before the figure.
    var background: (Int, Int) -> (CGFloat, CGFloat, CGFloat)
    var shirt: (CGFloat, CGFloat, CGFloat)
    var skin: (CGFloat, CGFloat, CGFloat) = (0.82, 0.63, 0.50)
    var hair: (CGFloat, CGFloat, CGFloat) = (0.20, 0.13, 0.09)
    var figureX: CGFloat = 0.5          // centre, 0...1 of the width
}

func figure(_ cg: CGContext, x: CGFloat, mask: Bool, scene: Scene, grow: CGFloat = 0) {
    let s = CGFloat(H)
    func fill(_ c: (CGFloat, CGFloat, CGFloat)) { cg.setFillColor(mask ? CGColor(gray: 1, alpha: 1) : CGColor(red: c.0, green: c.1, blue: c.2, alpha: 1)) }
    let cx = x * CGFloat(W)
    // Torso with sloped shoulders, an arm, a neck, a head, hair.
    fill(scene.shirt)
    let torso = CGMutablePath()
    torso.move(to: CGPoint(x: cx - s * 0.42 - grow, y: -10))
    torso.addLine(to: CGPoint(x: cx - s * 0.40 - grow, y: s * 0.24))
    torso.addQuadCurve(to: CGPoint(x: cx - s * 0.10, y: s * 0.38 + grow), control: CGPoint(x: cx - s * 0.30, y: s * 0.36 + grow))
    torso.addLine(to: CGPoint(x: cx + s * 0.10, y: s * 0.38 + grow))
    torso.addQuadCurve(to: CGPoint(x: cx + s * 0.40 + grow, y: s * 0.24), control: CGPoint(x: cx + s * 0.30, y: s * 0.36 + grow))
    torso.addLine(to: CGPoint(x: cx + s * 0.42 + grow, y: -10))
    torso.closeSubpath()
    cg.addPath(torso); cg.fillPath()
    fill(scene.skin)
    cg.fill(CGRect(x: cx - s * 0.05 - grow, y: s * 0.34, width: s * 0.10 + 2 * grow, height: s * 0.10))      // neck
    cg.fillEllipse(in: CGRect(x: cx - s * 0.115 - grow, y: s * 0.40 - grow, width: s * 0.23 + 2 * grow, height: s * 0.30 + 2 * grow))   // head
    fill(scene.hair)
    cg.fillEllipse(in: CGRect(x: cx - s * 0.125 - grow, y: s * 0.55 - grow, width: s * 0.25 + 2 * grow, height: s * 0.17 + 2 * grow))   // hair
    // A raised hand beside the head (a thin edge the mask has to hold).
    fill(scene.skin)
    cg.fillEllipse(in: CGRect(x: cx + s * 0.20 - grow, y: s * 0.42 - grow, width: s * 0.06 + 2 * grow, height: s * 0.10 + 2 * grow))
}

/// The camera frame (BGRA) and the stand-in for Vision's mask (OneComponent8, quarter size, a little loose).
func make(_ scene: Scene) -> (frame: CVPixelBuffer, guardMask: CVPixelBuffer) {
    var color: CVPixelBuffer?, mask: CVPixelBuffer?
    CVPixelBufferCreate(nil, W, H, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &color)
    CVPixelBufferCreate(nil, W / 4, H / 4, kCVPixelFormatType_OneComponent8, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &mask)
    let cb = color!
    CVPixelBufferLockBaseAddress(cb, [])
    let cg = CGContext(data: CVPixelBufferGetBaseAddress(cb), width: W, height: H, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(cb), space: sRGB,
                       bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    // Background first (per pixel, top-left origin), then the figure with the context's own anti-aliasing.
    let base = CVPixelBufferGetBaseAddress(cb)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(cb)
    for y in 0..<H { for x in 0..<W {
        let c = scene.background(x, y), n = noise(x, y) * 0.05
        let i = y * row + x * 4
        base[i] = UInt8(max(0, min(255, (c.2 + n) * 255))); base[i + 1] = UInt8(max(0, min(255, (c.1 + n) * 255)))
        base[i + 2] = UInt8(max(0, min(255, (c.0 + n) * 255))); base[i + 3] = 255
    } }
    cg.translateBy(x: 0, y: 0)
    figure(cg, x: scene.figureX, mask: false, scene: scene)
    CVPixelBufferUnlockBaseAddress(cb, [])
    let mb = mask!
    CVPixelBufferLockBaseAddress(mb, [])
    let gray = CGContext(data: CVPixelBufferGetBaseAddress(mb), width: W / 4, height: H / 4, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(mb),
                         space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    gray.setFillColor(CGColor(gray: 0, alpha: 1)); gray.fill(CGRect(x: 0, y: 0, width: W / 4, height: H / 4))
    gray.scaleBy(x: 0.25, y: 0.25)
    figure(gray, x: scene.figureX, mask: true, scene: scene, grow: 6)     // loose: Vision's mask is coarse
    CVPixelBufferUnlockBaseAddress(mb, [])
    return (cb, mb)
}

let screenGreen: (CGFloat, CGFloat, CGFloat) = (0.10, 0.72, 0.22)
func lit(_ c: (CGFloat, CGFloat, CGFloat), _ x: Int, _ y: Int) -> (CGFloat, CGFloat, CGFloat) {
    // Uneven light: brighter at the top left, darker at the bottom right, and a soft shadow band near the floor.
    let k = 1.12 - 0.30 * (CGFloat(x) / CGFloat(W) * 0.5 + CGFloat(y) / CGFloat(H) * 0.5)
    return (c.0 * k, c.1 * k, c.2 * k)
}
let room: (CGFloat, CGFloat, CGFloat) = (0.78, 0.70, 0.60)

let scenes: [Scene] = [
    Scene(name: "screen", background: { x, y in lit(screenGreen, x, y) }, shirt: (0.22, 0.34, 0.58)),
    Scene(name: "green-clothes", background: { x, y in lit(screenGreen, x, y) }, shirt: (0.12, 0.55, 0.20)),
    // The screen covers the right 80% only; the room is a strip on the left, and the person stands across the edge.
    Scene(name: "partial", background: { x, y in x > Int(Double(W) * 0.20) ? lit(screenGreen, x, y) : lit(room, x, y) },
          shirt: (0.58, 0.24, 0.30), figureX: 0.20),
    Scene(name: "none", background: { x, y in lit(room, x, y) }, shirt: (0.22, 0.34, 0.58)),
    // A screen with the room showing at the bottom left: found, then the guard decides there.
    Scene(name: "corner", background: { x, y in (x > Int(Double(W) * 0.25) || y < Int(Double(H) * 0.20)) ? lit(screenGreen, x, y) : lit(room, x, y) },
          shirt: (0.22, 0.34, 0.58), figureX: 0.30),
]

func ci(_ buffer: CVPixelBuffer) -> CIImage { CIImage(cvPixelBuffer: buffer) }

func checker(_ rect: CGRect) -> CIImage {
    let f = CIFilter(name: "CICheckerboardGenerator")!
    f.setValue(CIVector(x: 0, y: 0), forKey: "inputCenter")
    f.setValue(CIColor(red: 0.28, green: 0.30, blue: 0.34), forKey: "inputColor0")
    f.setValue(CIColor(red: 0.20, green: 0.22, blue: 0.26), forKey: "inputColor1")
    f.setValue(40, forKey: "inputWidth")
    return f.outputImage!.cropped(to: rect)
}

func panel(_ image: CIImage, _ cg: CGContext, _ rect: CGRect, label: String) {
    let scaled = image.transformed(by: CGAffineTransform(scaleX: rect.width / image.extent.width, y: rect.height / image.extent.height))
    if let img = context.createCGImage(scaled, from: CGRect(x: 0, y: 0, width: rect.width, height: rect.height), format: .BGRA8, colorSpace: sRGB) {
        cg.draw(img, in: rect)
    }
    let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor.white]
    let text = NSAttributedString(string: " \(label) ", attributes: attrs)
    cg.setFillColor(CGColor(gray: 0, alpha: 0.6)); cg.fill(CGRect(x: rect.minX, y: rect.maxY - 24, width: text.size().width + 4, height: 24))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: false)
    text.draw(at: CGPoint(x: rect.minX + 2, y: rect.maxY - 21))
    NSGraphicsContext.restoreGraphicsState()
}

func maskImage(_ buffer: CVPixelBuffer, size: CGSize) -> CIImage {
    ci(buffer).transformed(by: CGAffineTransform(scaleX: size.width / CGFloat(CVPixelBufferGetWidth(buffer)), y: size.height / CGFloat(CVPixelBufferGetHeight(buffer))))
}

var lines: [String] = []
let full = CGRect(x: 0, y: 0, width: W, height: H)
for scene in scenes {
    let (frame, guardMask) = make(scene)
    var log: [String] = []
    let tracker = GreenScreenTracker(label: "Camera 1", log: { log.append($0) })
    // Three looks, a second apart: found after 2 s of green (the guard is the person mask, as Vision would give it).
    for t in 0...3 { tracker.observe(frame, personMask: guardMask, now: Double(t)) }
    let guardCut = CameraEffects.cutout(ci(frame), maskBuffer: guardMask)       // what person finding alone gives
    var keyedImage = ci(frame), maskForPanel = guardMask, cut = guardCut
    var cost = 0.0
    if tracker.isKeying {
        let began = CFAbsoluteTimeGetCurrent()
        var k: GreenScreenKeyed?
        for _ in 0..<20 { k = tracker.keyed(frame: frame, personGuard: guardMask, guardIsNew: true) }
        cost = (CFAbsoluteTimeGetCurrent() - began) / 20 * 1000
        if let k { keyedImage = ci(k.picture); maskForPanel = k.mask; cut = CameraEffects.cutout(ci(k.picture), maskBuffer: k.mask) }
    }
    let outSize = CGSize(width: 1280, height: 720)
    let cg = CGContext(data: nil, width: Int(outSize.width), height: Int(outSize.height), bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
                       bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    let pw: CGFloat = 640, ph: CGFloat = 360
    let state = tracker.isKeying ? "green screen found" : "no green screen: person finding"
    panel(ci(frame), cg, CGRect(x: 0, y: ph, width: pw, height: ph), label: "camera (\(scene.name))")
    panel(maskImage(maskForPanel, size: full.size), cg, CGRect(x: pw, y: ph, width: pw, height: ph), label: "mask: \(state)")
    panel(cut.composited(over: checker(full)), cg, CGRect(x: 0, y: 0, width: pw, height: ph), label: "Cutout from that mask")
    panel(guardCut.composited(over: checker(full)), cg, CGRect(x: pw, y: 0, width: pw, height: ph), label: "Cutout from person finding alone")
    if let image = cg.makeImage() {
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/green-screen-\(scene.name).png"))
    }
    _ = keyedImage
    lines.append("\(scene.name): \(state); key \(String(format: "%.1f", cost)) ms a frame; log: \(log)")
}

// R67.9: the full screen goes plain, and green clothes are then cut out with it; the partial one keeps its guard.
for (i, name) in [(0, "screen"), (1, "green-clothes"), (2, "partial")] {
    let (frame, guardMask) = make(scenes[i])
    let tracker = GreenScreenTracker(label: "Camera 1", log: { _ in })
    for t in 0...6 { tracker.observe(frame, personMask: tracker.isPlain ? nil : guardMask, now: Double(t)) }
    lines.append("plain \(name): \(tracker.isPlain), person finding due: \(tracker.personFindingDue(now: 10))")
    if let k = tracker.keyed(frame: frame, personGuard: tracker.isPlain ? nil : guardMask, guardIsNew: true),
       let image = context.createCGImage(CameraEffects.cutout(ci(k.picture), maskBuffer: k.mask).composited(over: checker(full)), from: full) {
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/green-screen-plain-\(name).png"))
    }
}

// The screen going away: found, then 3 s of a plain room: lost, with the line each way; and flicker never toggles it.
do {
    let green = make(scenes[0]), plain = make(scenes[3])
    var log: [String] = []
    let tracker = GreenScreenTracker(label: "Camera 1", log: { log.append($0) })
    for t in 0...2 { tracker.observe(green.frame, personMask: green.guardMask, now: Double(t)) }
    let foundAfter = tracker.isKeying
    for t in 3...5 { tracker.observe(plain.frame, personMask: plain.guardMask, now: Double(t)) }
    lines.append("screen then plain room: found \(foundAfter), then keying \(tracker.isKeying); log: \(log)")
}
// Somebody moving fast (R67.7): the guard is from where they were, the picture is where they are. Counts the frame's screen-green
// pixels left inside the cutout; and the same movement through the plain person mask (MaskRefiner), one frame later.
do {
    var a = scenes[0], b = scenes[0]
    a.figureX = 0.36; b.figureX = 0.46
    let was = make(a), now = make(b)
    let tracker = GreenScreenTracker(label: "Camera 1", log: { _ in })
    for t in 0...3 { tracker.observe(was.frame, personMask: was.guardMask, now: Double(t)) }
    for _ in 0..<5 { _ = tracker.keyed(frame: was.frame, personGuard: was.guardMask, guardIsNew: true) }
    if let k = tracker.keyed(frame: now.frame, personGuard: was.guardMask, guardIsNew: false) {
        func green(_ mask: CVPixelBuffer, _ picture: CVPixelBuffer) -> Int {
            let cut = CameraEffects.cutout(ci(picture), maskBuffer: mask).composited(over: CIImage(color: .black).cropped(to: full))
            var px = [UInt8](repeating: 0, count: W * H * 4)
            context.render(cut, toBitmap: &px, rowBytes: W * 4, bounds: full, format: .BGRA8, colorSpace: sRGB)
            return stride(from: 0, to: px.count, by: 4).filter { GreenScreenRules.isScreenGreen(r: px[$0 + 2], g: px[$0 + 1], b: px[$0]) }.count
        }
        let refiner = MaskRefiner()
        for _ in 0..<8 { _ = refiner.refine(make(a).guardMask) }
        let person = refiner.refine(now.guardMask)!
        lines.append("moving: green left in the cutout, of \(W * H) pixels: keyed \(green(k.mask, k.picture)), person finding \(green(person, now.frame)) (exact mask: \(green(make(b).guardMask, now.frame)))")
        let cut = CameraEffects.cutout(ci(k.picture), maskBuffer: k.mask).composited(over: checker(full))
        if let image = context.createCGImage(cut, from: full) {
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/green-screen-moving.png"))
        }
    }
}
let summary = lines.joined(separator: "\n")
print(summary)
try? summary.write(toFile: "\(outDir)/green-screen-summary.txt", atomically: true, encoding: .utf8)
