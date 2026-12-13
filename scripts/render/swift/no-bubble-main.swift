// Off-screen render of the "Me" scene and the Projector's picture (studio-recording R54), flat colour stand-ins only.
import AppKit
import CoreImage
import CoreVideo

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let drawing = ShotDrawing()
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
let context = CIContext(options: [.workingColorSpace: sRGB])

/// A flat-colour BGRA buffer with a simple head-and-shoulders shape drawn in a lighter tone (a stand-in, not a person).
func buffer(_ w: Int, _ h: Int, _ r: CGFloat, _ g: CGFloat, _ b: CGFloat, figure: Bool) -> CVPixelBuffer {
    var pb: CVPixelBuffer?
    CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pb)
    let buf = pb!
    var image = CIImage(color: CIColor(red: r, green: g, blue: b)).cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
    if figure {
        let s = CGFloat(h)
        let head = CIImage(color: CIColor(red: r + 0.25, green: g + 0.25, blue: b + 0.2)).cropped(to: CGRect(x: CGFloat(w) / 2 - s * 0.13, y: s * 0.42, width: s * 0.26, height: s * 0.26))
        let body = CIImage(color: CIColor(red: r + 0.2, green: g + 0.2, blue: b + 0.15)).cropped(to: CGRect(x: CGFloat(w) / 2 - s * 0.3, y: 0, width: s * 0.6, height: s * 0.36))
        image = head.composited(over: body.composited(over: image))
    }
    context.render(image, to: buf, bounds: CGRect(x: 0, y: 0, width: w, height: h), colorSpace: sRGB)
    return buf
}

/// A flat stand-in for a shared screen: a pale page with a title bar and lines of "text".
func screen() -> CIImage {
    var out = CIImage(color: CIColor(red: 0.93, green: 0.94, blue: 0.96)).cropped(to: CGRect(x: 0, y: 0, width: 1920, height: 1080))
    out = CIImage(color: CIColor(red: 0.30, green: 0.42, blue: 0.62)).cropped(to: CGRect(x: 0, y: 1000, width: 1920, height: 80)).composited(over: out)
    for i in 0..<9 {
        let w = CGFloat(900 + (i * 137) % 700)
        out = CIImage(color: CIColor(red: 0.70, green: 0.73, blue: 0.78)).cropped(to: CGRect(x: 160, y: 880 - CGFloat(i) * 80, width: w, height: 28)).composited(over: out)
    }
    return out
}

func save(_ image: CIImage, _ name: String) {
    let rect = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    guard let cg = context.createCGImage(image, from: rect, format: .BGRA8, colorSpace: sRGB) else { return }
    try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/no-bubble-\(name).png"))
}

func inputs(sharing: Bool, camera: Bool, two: Bool = false, projector: Bool = false) -> ShotDrawing.Inputs {
    var sources = DirectorSources(people: [], ownerCameraOn: camera, ownerScreenOn: sharing)
    var i = ShotDrawing.Inputs(sources: sources)
    i.layers = StageLayerFrame(camera: camera ? buffer(1280, 720, 0.38, 0.30, 0.26, figure: true) : nil, screen: sharing ? screen() : nil)
    i.ownerName = "Ms Rao"
    if two {
        i.camera2 = buffer(1280, 720, 0.26, 0.34, 0.40, figure: true)
        i.arrangement = .sideBySide
        sources.camera2On = true
        i.sources = sources
    }
    if projector { i.sources = i.sources.withoutOwnCamera; i.camera2 = nil; i.hidesOwnCamera = true }
    return i
}

func me(_ i: ShotDrawing.Inputs) -> CIImage { drawing.picture(for: .myStage, i) }

save(me(inputs(sharing: false, camera: true)), "me-not-sharing")
save(me(inputs(sharing: true, camera: true)), "me-sharing")
save(me(inputs(sharing: false, camera: true, two: true)), "me-two-cameras")
save(me(inputs(sharing: true, camera: true, two: true)), "me-sharing-two-cameras")
save(me(inputs(sharing: false, camera: false)), "me-no-camera")
// The Projector: the same scene on air, every camera of the owner's left out.
save(me(inputs(sharing: true, camera: true, projector: true)), "projector-sharing")
save(me(inputs(sharing: false, camera: true, projector: true)), "projector-not-sharing")
// A scene with a My camera box: the box is left out of the Projector's picture, the screen stays.
let scene = Shot.design(ShotDesign(id: "demo", name: "Share + my camera", boxes: [
    ShotBox(role: .share, rect: UnitRect(x: 0, y: 0, w: 1, h: 1)),
    ShotBox(role: .myCamera, rect: UnitRect(x: 0.7, y: 0.64, w: 0.27, h: 0.3), radius: ShotStandard.radius, border: true),
]))
save(drawing.picture(for: scene, inputs(sharing: true, camera: true)), "scene-on-air")
var p = inputs(sharing: true, camera: true, projector: true); p.sources.shareOn = false
save(drawing.picture(for: scene, p), "scene-projector")
