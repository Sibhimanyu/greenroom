// Off-screen render of Home's Recording preview from the real ProgramCompositor (studio-recording R62), flat stand-ins only.
import AppKit
import CoreImage
import CoreMedia
import CoreVideo
import SwiftUI

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

/// A sample person: a head and shoulders as ellipses; the colour picture (BGRA) and the person mask (8 bit grey).
func sample(_ w: Int, _ h: Int, room: (CGFloat, CGFloat, CGFloat), skin: (CGFloat, CGFloat, CGFloat), top: (CGFloat, CGFloat, CGFloat)) -> (CVPixelBuffer, CVPixelBuffer) {
    let s = CGFloat(h)
    let head = CGRect(x: CGFloat(w) / 2 - s * 0.14, y: s * 0.40, width: s * 0.28, height: s * 0.34)
    let body = CGRect(x: CGFloat(w) / 2 - s * 0.36, y: -s * 0.22, width: s * 0.72, height: s * 0.62)
    func draw(_ cg: CGContext, colour: Bool) {
        cg.setFillColor(colour ? CGColor(red: room.0, green: room.1, blue: room.2, alpha: 1) : CGColor(gray: 0, alpha: 1)); cg.fill(CGRect(x: 0, y: 0, width: w, height: h))
        cg.setFillColor(colour ? CGColor(red: top.0, green: top.1, blue: top.2, alpha: 1) : CGColor(gray: 1, alpha: 1)); cg.fillEllipse(in: body)
        cg.setFillColor(colour ? CGColor(red: skin.0, green: skin.1, blue: skin.2, alpha: 1) : CGColor(gray: 1, alpha: 1)); cg.fillEllipse(in: head)
    }
    var color: CVPixelBuffer?, mask: CVPixelBuffer?
    CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &color)
    CVPixelBufferCreate(nil, w / 2, h / 2, kCVPixelFormatType_OneComponent8, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &mask)
    let cb = color!
    CVPixelBufferLockBaseAddress(cb, [])
    let cg = CGContext(data: CVPixelBufferGetBaseAddress(cb), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(cb), space: sRGB,
                       bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    draw(cg, colour: true)
    CVPixelBufferUnlockBaseAddress(cb, [])
    let mb = mask!
    CVPixelBufferLockBaseAddress(mb, [])
    let gray = CGContext(data: CVPixelBufferGetBaseAddress(mb), width: w / 2, height: h / 2, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(mb),
                         space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    gray.scaleBy(x: 0.5, y: 0.5)
    draw(gray, colour: false)
    CVPixelBufferUnlockBaseAddress(mb, [])
    return (color!, mask!)
}

/// A flat stand-in for a shared screen.
func screen() -> CIImage {
    var out = CIImage(color: CIColor(red: 0.93, green: 0.94, blue: 0.96)).cropped(to: CGRect(x: 0, y: 0, width: 1920, height: 1080))
    out = CIImage(color: CIColor(red: 0.30, green: 0.42, blue: 0.62)).cropped(to: CGRect(x: 0, y: 1000, width: 1920, height: 80)).composited(over: out)
    for i in 0..<9 {
        let w = CGFloat(900 + (i * 137) % 700)
        out = CIImage(color: CIColor(red: 0.70, green: 0.73, blue: 0.78)).cropped(to: CGRect(x: 160, y: 880 - CGFloat(i) * 80, width: w, height: 28)).composited(over: out)
    }
    return out
}

let first = sample(1280, 720, room: (0.66, 0.60, 0.50), skin: (0.80, 0.62, 0.50), top: (0.24, 0.38, 0.56))
let second = sample(1280, 720, room: (0.50, 0.60, 0.62), skin: (0.60, 0.44, 0.34), top: (0.58, 0.24, 0.30))

/// Stands in for the Stage: hands the program one layer frame and one tick, as the Stage does each frame.
final class StubStage: StageFrameSource, StageLayerSource {
    let outputSize = CGSize(width: 1920, height: 1080)
    let frameRate = 30
    private let sinks = StageSinkList()
    private let layerSinks = StageLayerSinkList()
    func addSink(_ sink: StageFrameSink) { sinks.add(sink) }
    func removeSink(_ sink: StageFrameSink) { sinks.remove(sink) }
    func addLayerSink(_ sink: StageLayerSink) { layerSinks.add(sink) }
    func removeLayerSink(_ sink: StageLayerSink) { layerSinks.remove(sink) }
    func tick(layers: StageLayerFrame, _ buffer: CVPixelBuffer, at time: CMTime) {
        layerSinks.deliver(layers)
        sinks.deliver(buffer, at: time)
    }
}

struct Case {
    let name: String
    var config: ProgramConfiguration
    var sharing = true
    var two = false
    var masks = true
    var wait = 0.0
}

let shareCamera = Shot.design(ShotBuiltIns.design(ShotBuiltIns.shareCameraID)!)
func config(_ shape: RecordingCameraShape, shot: Shot = shareCamera, two: Bool = false, demo: Bool = false, chat: Bool = false) -> ProgramConfiguration {
    var c = ProgramConfiguration()
    c.shot = shot
    c.cameraShape = shape
    c.arrangement = two ? .sideBySide : nil
    c.ownerName = "Ms Rao"
    c.demoOverlays = demo
    c.sharer = shot == .myStage ? nil : SpeakerDwell.owner   // I am sharing
    if chat { c.overlays.reactionsChosen = true }
    return c
}
let cases: [Case] = [
    Case(name: "program-share-rounded", config: config(.rounded)),
    Case(name: "program-share-circle", config: config(.circle)),
    Case(name: "program-share-cutout", config: config(.cutout)),
    Case(name: "program-share-two-cutout", config: config(.cutout, two: true), two: true),
    Case(name: "program-share-two-circle", config: config(.circle, two: true), two: true),
    Case(name: "program-me-two-cameras", config: config(.rounded, shot: .myStage, two: true), sharing: false, two: true),
    Case(name: "program-cutout-no-mask", config: config(.cutout), masks: false),
    Case(name: "program-before-meeting-sample-chat", config: config(.rounded, shot: .myStage, demo: true, chat: true), sharing: false, wait: 11.5),
]

@MainActor func render(_ c: Case) -> NSImage? {
    let stage = StubStage()
    guard let program = ProgramCompositor(upstream: stage) else { print("no program"); return nil }
    let preview = StagePreviewSink(framesPerSecond: 15, width: 640)
    var picture: NSImage?
    preview.onPicture = { image, _ in picture = image }
    program.addPreviewSink(preview)
    program.apply(c.config, shotFade: nil)     // the ONE entry
    if c.two { program.offerCamera2(second.0, mask: c.masks ? second.1 : nil) }
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, 1920, 1080, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
    var layers = StageLayerFrame(time: .zero, screen: c.sharing ? screen() : nil, screenSeq: 1, marks: nil, camera: first.0.map(CameraRaw.init), cameraPTS: nil, mask: nil, scene: LayerScene(),
                                picture: first.0.map { CameraPicture.finished($0, mask: nil, mode: .normal, background: nil) })
    layers.personMask = c.masks ? first.1 : nil
    if c.config.shot != .myStage || c.sharing { }
    // The demo chat is a function of the time since it started: the program's clock is real, so wait that long, then draw.
    if c.wait > 0 { Thread.sleep(forTimeInterval: c.wait) }
    for i in 0..<4 {
        stage.tick(layers: layers, buffer!, at: CMTime(value: CMTimeValue(i), timescale: 30))
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
    }
    program.removePreviewSink(preview)
    return picture
}

@MainActor func write(_ c: Case, _ image: NSImage?) {
    let width: CGFloat = 480
    let view = VStack(alignment: .leading, spacing: 6) {
        ProgramPicture(image: image)
            .frame(width: width, height: width * 9 / 16 * 0.94)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        Text(c.name).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
    }
    let host = NSHostingView(rootView: view.padding(16).background(Color(nsColor: .windowBackgroundColor)))
    host.frame = NSRect(x: 0, y: 0, width: width + 32, height: width * 9 / 16 * 0.94 + 32 + 24)
    let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: .darkAqua)
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { exit(1) }
    host.cacheDisplay(in: host.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/\(c.name).png"))
}

MainActor.assumeIsolated {
    for c in cases { write(c, render(c)) }
}
