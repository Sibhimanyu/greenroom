// Off-screen render of every Stage layout preset, drawn by the real ShotDrawing, synthetic stand-ins only.
import AppKit
import CoreImage
import CoreVideo

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let drawing = ShotDrawing()
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
let context = CIContext(options: [.workingColorSpace: sRGB])

/// A generated camera: a gradient room with a head and shoulders as ellipses (a silhouette, no real person).
func person(_ w: Int, _ h: Int, top: (CGFloat, CGFloat, CGFloat), bottom: (CGFloat, CGFloat, CGFloat), shirt: (CGFloat, CGFloat, CGFloat), label: String) -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
    let b = buffer!
    CVPixelBufferLockBaseAddress(b, [])
    let cg = CGContext(data: CVPixelBufferGetBaseAddress(b), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: sRGB,
                       bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    let gradient = CGGradient(colorsSpace: sRGB, colors: [CGColor(red: bottom.0, green: bottom.1, blue: bottom.2, alpha: 1), CGColor(red: top.0, green: top.1, blue: top.2, alpha: 1)] as CFArray, locations: [0, 1])!
    cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: CGFloat(h)), options: [])
    let s = CGFloat(h)
    cg.setFillColor(CGColor(red: shirt.0, green: shirt.1, blue: shirt.2, alpha: 1))
    cg.fillEllipse(in: CGRect(x: CGFloat(w) / 2 - s * 0.36, y: -s * 0.22, width: s * 0.72, height: s * 0.62))
    cg.setFillColor(CGColor(red: 0.80, green: 0.64, blue: 0.52, alpha: 1))
    cg.fillEllipse(in: CGRect(x: CGFloat(w) / 2 - s * 0.14, y: s * 0.40, width: s * 0.28, height: s * 0.34))
    // A centred label so the two cameras can be told apart.
    let ns = NSGraphicsContext(cgContext: cg, flipped: false)
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = ns
    (label as NSString).draw(at: CGPoint(x: 24, y: 20), withAttributes: [.font: NSFont.boldSystemFont(ofSize: s * 0.06), .foregroundColor: NSColor.white.withAlphaComponent(0.85)])
    NSGraphicsContext.restoreGraphicsState()
    CVPixelBufferUnlockBaseAddress(b, [])
    return b
}

/// A made-up slide: a title, bullet bars and a chart block, 16:9.
func slide() -> CIImage {
    let w = 1920, h = 1080
    let cg = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    cg.setFillColor(CGColor(red: 0.97, green: 0.97, blue: 0.95, alpha: 1)); cg.fill(CGRect(x: 0, y: 0, width: w, height: h))
    cg.setFillColor(CGColor(red: 0.20, green: 0.36, blue: 0.62, alpha: 1)); cg.fill(CGRect(x: 0, y: 900, width: w, height: 180))
    let ns = NSGraphicsContext(cgContext: cg, flipped: false)
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = ns
    ("Sample slide" as NSString).draw(at: CGPoint(x: 100, y: 940), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 80), .foregroundColor: NSColor.white])
    NSGraphicsContext.restoreGraphicsState()
    for i in 0..<5 {
        cg.setFillColor(CGColor(red: 0.45, green: 0.50, blue: 0.58, alpha: 1)); cg.fillEllipse(in: CGRect(x: 100, y: 760 - CGFloat(i) * 120, width: 36, height: 36))
        cg.setFillColor(CGColor(red: 0.70, green: 0.73, blue: 0.78, alpha: 1)); cg.fill(CGRect(x: 170, y: 764 - CGFloat(i) * 120, width: CGFloat(700 + (i * 97) % 300), height: 30))
    }
    for (i, v) in [260, 420, 330, 520, 640].enumerated() {
        cg.setFillColor(CGColor(red: 0.37, green: 0.66, blue: 0.24, alpha: 1)); cg.fill(CGRect(x: 1150 + CGFloat(i) * 130, y: 160, width: 90, height: CGFloat(v)))
    }
    return CIImage(cgImage: cg.makeImage()!)
}

let first = person(1280, 720, top: (0.55, 0.62, 0.72), bottom: (0.74, 0.66, 0.55), shirt: (0.24, 0.38, 0.56), label: "Camera 1")
let second = person(1280, 720, top: (0.50, 0.66, 0.60), bottom: (0.62, 0.52, 0.66), shirt: (0.58, 0.24, 0.30), label: "Camera 2")

func inputs(_ s: StageLayoutRules.Sources) -> ShotDrawing.Inputs {
    let sources = DirectorSources(people: [], ownerCameraOn: !s.cameras.isEmpty, ownerScreenOn: s.screen, sharer: nil, camera2On: s.cameras.count > 1)
    var i = ShotDrawing.Inputs(sources: sources)
    i.layers = StageLayerFrame(camera: first, screen: s.screen ? slide() : nil)
    if s.cameras.count > 1 { i.camera2 = second }
    i.ownerName = "Sample"
    return i
}

func save(_ image: CIImage, _ name: String) {
    guard let cg = context.createCGImage(image, from: CGRect(x: 0, y: 0, width: 1920, height: 1080), format: .BGRA8, colorSpace: sRGB) else { return }
    try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
}

let sets: [(String, String, StageLayoutRules.Sources)] = [
    ("screen-1cam", "Screen + one camera", .init(screen: true, cameras: ["a"])),
    ("screen-2cam", "Screen + two cameras", .init(screen: true, cameras: ["a", "b"])),
    ("2cam", "Two cameras, no screen", .init(screen: false, cameras: ["a", "b"])),
    ("screen", "Screen only", .init(screen: true, cameras: [])),
    ("1cam", "One camera only", .init(screen: false, cameras: ["a"])),
]
var html = "<!doctype html><meta charset=utf-8><title>Stage layouts</title><style>body{font:14px -apple-system,sans-serif;background:#111;color:#eee;margin:24px}h2{margin:28px 0 8px}.row{display:flex;gap:14px;overflow-x:auto;padding-bottom:8px}figure{margin:0;flex:0 0 auto}img{width:420px;display:block;border:1px solid #333;border-radius:4px}figcaption{margin-top:4px}small{color:#999}</style><h1>Stage layouts</h1><p><small>Drawn by the real ShotDrawing from StageLayoutRules; generated stand-in pictures only. The first of each row is today's default.</small></p>"
for (key, title, s) in sets {
    html += "<h2>\(title)</h2><div class=row>"
    for (n, layout) in StageLayoutRules.presets(s).enumerated() {
        let name = "\(key)__\(layout.id)"
        save(drawing.picture(for: Shot.design(StageLayoutRules.design(layout)), inputs(s)), name)
        html += "<figure><img src=\"\(name).png\"><figcaption>\(layout.name) <small>\(layout.id)\(n == 0 ? " (default)" : "")</small></figcaption></figure>"
    }
    html += "</div>"
}
try? html.write(toFile: "\(outDir)/index.html", atomically: true, encoding: .utf8)
