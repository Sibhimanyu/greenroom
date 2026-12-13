// Off-screen render of your camera's shape in the recording (studio-recording R60), flat stand-ins only.
import AppKit
import CoreImage
import CoreVideo

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let drawing = ShotDrawing()
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
let context = CIContext(options: [.workingColorSpace: sRGB])

/// A sample person: a head and shoulders as ellipses. Returns the colour picture (BGRA) and the person mask (8 bit grey).
func sample(_ w: Int, _ h: Int, room: (CGFloat, CGFloat, CGFloat), skin: (CGFloat, CGFloat, CGFloat), top: (CGFloat, CGFloat, CGFloat)) -> (CVPixelBuffer, CVPixelBuffer) {
    let s = CGFloat(h)
    let head = CGRect(x: CGFloat(w) / 2 - s * 0.14, y: s * 0.40, width: s * 0.28, height: s * 0.34)
    let body = CGRect(x: CGFloat(w) / 2 - s * 0.36, y: -s * 0.22, width: s * 0.72, height: s * 0.62)
    func draw(_ cg: CGContext, colour: Bool) {
        if colour { cg.setFillColor(CGColor(red: room.0, green: room.1, blue: room.2, alpha: 1)); cg.fill(CGRect(x: 0, y: 0, width: w, height: h)) }
        else { cg.setFillColor(CGColor(gray: 0, alpha: 1)); cg.fill(CGRect(x: 0, y: 0, width: w, height: h)) }
        cg.setFillColor(colour ? CGColor(red: top.0, green: top.1, blue: top.2, alpha: 1) : CGColor(gray: 1, alpha: 1)); cg.fillEllipse(in: body)
        cg.setFillColor(colour ? CGColor(red: skin.0, green: skin.1, blue: skin.2, alpha: 1) : CGColor(gray: 1, alpha: 1)); cg.fillEllipse(in: head)
    }
    var color: CVPixelBuffer?, mask: CVPixelBuffer?
    CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &color)
    CVPixelBufferCreate(nil, w / 2, h / 2, kCVPixelFormatType_OneComponent8, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &mask)
    do {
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
    }
    return (color!, mask!)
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
    try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(outDir)/camera-shape-\(name).png"))
}

let first = sample(1280, 720, room: (0.66, 0.60, 0.50), skin: (0.80, 0.62, 0.50), top: (0.24, 0.38, 0.56))
let second = sample(1280, 720, room: (0.50, 0.60, 0.62), skin: (0.60, 0.44, 0.34), top: (0.58, 0.24, 0.30))

func inputs(shape: RecordingCameraShape, two: Bool = false, masks: Bool = true, sharing: Bool = true) -> ShotDrawing.Inputs {
    var sources = DirectorSources(people: [], ownerCameraOn: true, ownerScreenOn: sharing, sharer: sharing ? SpeakerDwell.owner : nil)
    var i = ShotDrawing.Inputs(sources: sources)
    i.layers = StageLayerFrame(camera: first.0, screen: sharing ? screen() : nil, personMask: masks ? first.1 : nil)
    i.ownerName = "Ms Rao"
    i.cameraShape = shape
    if two {
        i.camera2 = second.0
        i.camera2Mask = masks ? second.1 : nil
        i.arrangement = .sideBySide
        sources.camera2On = true
        i.sources = sources
    }
    return i
}

let shareCamera = Shot.design(ShotBuiltIns.design(ShotBuiltIns.shareCameraID)!)
for shape in RecordingCameraShape.allCases {
    save(drawing.picture(for: shareCamera, inputs(shape: shape)), "share-\(shape.rawValue)")
    save(drawing.picture(for: shareCamera, inputs(shape: shape, two: true)), "share-two-\(shape.rawValue)")
}
// Me: the camera picture, never the screen, even while sharing; and Me with Two cameras.
save(drawing.picture(for: .myStage, inputs(shape: .circle)), "me-while-sharing")
save(drawing.picture(for: .myStage, inputs(shape: .circle, two: true)), "me-two-cameras")
// A Cutout whose mask is not ready: Rounded for that frame.
save(drawing.picture(for: shareCamera, inputs(shape: .cutout, masks: false)), "share-cutout-no-mask")
// Nobody sharing: Share + camera is the Me picture.
save(drawing.picture(for: shareCamera, inputs(shape: .circle, sharing: false)), "share-nobody-sharing")
