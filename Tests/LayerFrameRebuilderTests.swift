import CoreImage
import CoreText
import CoreVideo
import XCTest

/// The rebuild at the picture level, with no codec in between: compose the composite from the real inputs,
/// compose the plate, rebuild from the plate, the camera and its alpha, and compare (docs/specs/editor-layers.md R8.4).
final class LayerFrameRebuilderTests: XCTestCase {
    private let canvas = CGSize(width: 1920, height: 1080)
    private var renderer: StageRenderer!

    override func setUp() { renderer = StageRenderer(canvas: canvas) }

    // MARK: Helpers

    private func buffer(_ w: Int, _ h: Int, _ format: OSType = kCVPixelFormatType_32BGRA) -> CVPixelBuffer {
        var b: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, format, [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &b)
        return b!
    }

    private func draw(_ b: CVPixelBuffer, _ body: (CGContext, Int, Int) -> Void) {
        CVPixelBufferLockBaseAddress(b, [])
        defer { CVPixelBufferUnlockBaseAddress(b, []) }
        let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b)
        let ctx = CGContext(data: CVPixelBufferGetBaseAddress(b), width: w, height: h, bitsPerComponent: 8,
                            bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        body(ctx, w, h)
    }

    /// A screen: a gradient, a title bar and lines of text.
    private func screen(_ w: Int, _ h: Int) -> CVPixelBuffer {
        let b = buffer(w, h)
        draw(b) { ctx, w, h in
            let colors = [CGColor(red: 0.95, green: 0.96, blue: 0.9, alpha: 1), CGColor(red: 0.8, green: 0.88, blue: 0.95, alpha: 1)] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: nil)!
            ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: w, y: h), options: [])
            ctx.setFillColor(CGColor(red: 0.1, green: 0.2, blue: 0.5, alpha: 1))
            ctx.fill(CGRect(x: 0, y: h - 70, width: w, height: 70))
            let font = CTFontCreateWithName("Menlo" as CFString, 22, nil)
            for line in 0..<20 {
                let text = NSAttributedString(string: "line \(line): the quick brown fox jumps over \(line * 37)",
                                              attributes: [.font: font, .foregroundColor: CGColor(gray: 0.15, alpha: 1)])
                ctx.textPosition = CGPoint(x: 40, y: CGFloat(h - 120 - line * 40))
                CTLineDraw(CTLineCreateWithAttributedString(text), ctx)
            }
        }
        return b
    }

    /// A camera: a room and a person, 1280x720, plus the person's mask at a quarter of the size.
    private func camera() -> (raw: CVPixelBuffer, mask: CVPixelBuffer) {
        let raw = buffer(1280, 720)
        draw(raw) { ctx, w, h in
            ctx.setFillColor(CGColor(red: 0.25, green: 0.45, blue: 0.35, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            for i in 0..<40 {
                ctx.setFillColor(CGColor(gray: CGFloat(i % 7) / 7, alpha: 0.4))
                ctx.fill(CGRect(x: i * 31 % w, y: i * 53 % h, width: 80, height: 30))
            }
            ctx.setFillColor(CGColor(red: 0.2, green: 0.2, blue: 0.5, alpha: 1)); ctx.fillEllipse(in: CGRect(x: 380, y: -200, width: 520, height: 520))
            ctx.setFillColor(CGColor(red: 0.85, green: 0.65, blue: 0.55, alpha: 1)); ctx.fillEllipse(in: CGRect(x: 540, y: 250, width: 200, height: 250))
        }
        let mask = buffer(320, 180, kCVPixelFormatType_OneComponent8)
        CVPixelBufferLockBaseAddress(mask, [])
        let m = CGContext(data: CVPixelBufferGetBaseAddress(mask), width: 320, height: 180, bitsPerComponent: 8,
                          bytesPerRow: CVPixelBufferGetBytesPerRow(mask), space: CGColorSpaceCreateDeviceGray(),
                          bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        m.setFillColor(gray: 0, alpha: 1); m.fill(CGRect(x: 0, y: 0, width: 320, height: 180))
        m.setFillColor(gray: 1, alpha: 1)
        m.fillEllipse(in: CGRect(x: 95, y: -50, width: 130, height: 130)); m.fillEllipse(in: CGRect(x: 135, y: 62, width: 50, height: 62))
        CVPixelBufferUnlockBaseAddress(mask, [])
        return (raw, mask)
    }

    private func render(_ image: CIImage, size: CGSize, format: OSType = kCVPixelFormatType_32BGRA) -> CVPixelBuffer {
        let b = buffer(Int(size.width), Int(size.height), format)
        renderer.context.render(image, to: b, bounds: CGRect(origin: .zero, size: size),
                                colorSpace: format == kCVPixelFormatType_32BGRA ? CGColorSpace(name: CGColorSpace.sRGB)! : CGColorSpaceCreateDeviceGray())
        return b
    }

    /// PSNR over the colour channels of two BGRA pictures of one size.
    private func psnr(_ a: CVPixelBuffer, _ b: CVPixelBuffer) -> Double {
        CVPixelBufferLockBaseAddress(a, .readOnly); CVPixelBufferLockBaseAddress(b, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(a, .readOnly); CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        let w = CVPixelBufferGetWidth(a), h = CVPixelBufferGetHeight(a)
        let pa = CVPixelBufferGetBaseAddress(a)!, pb = CVPixelBufferGetBaseAddress(b)!
        let ra = CVPixelBufferGetBytesPerRow(a), rb = CVPixelBufferGetBytesPerRow(b)
        var sum = 0.0
        for y in 0..<h {
            let la = (pa + y * ra).assumingMemoryBound(to: UInt8.self), lb = (pb + y * rb).assumingMemoryBound(to: UInt8.self)
            for x in 0..<w { for c in 0..<3 { let d = Double(la[x * 4 + c]) - Double(lb[x * 4 + c]); sum += d * d } }
        }
        let mse = sum / Double(w * h * 3)
        return mse == 0 ? 99 : 10 * log10(255 * 255 / mse)
    }

    /// Composes the real composite and the rebuilt one for a scene, returns the PSNR between them.
    private func measure(screenSize: CGSize = CGSize(width: 1920, height: 1080), edit: (inout StageScene) -> Void) -> Double {
        let scr = screen(Int(screenSize.width), Int(screenSize.height))
        let cam = camera()
        var scene = StageScene()
        edit(&scene)
        let shape = scene.layout.shape
        let screenImage = CIImage(cvPixelBuffer: scr)
        let rawImage = CIImage(cvPixelBuffer: cam.raw)

        // What the compositor hands the renderer at recording.
        var input = StageCameraInput(raw: rawImage, cutout: nil)
        let maskImage = CIImage(cvPixelBuffer: cam.mask).transformed(by: CGAffineTransform(scaleX: 1280.0 / 320, y: 720.0 / 180))
        if shape.usesChromaKey {
            input.cutout = rawImage.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: rawImage.extent), kCIInputMaskImageKey: maskImage])
        } else if scene.background != .normal {
            input.background = CameraEffects.apply(rawImage, maskBuffer: cam.mask, mode: scene.background, background: nil)
        }
        let composite = render(renderer.compose(scene: scene, screen: screenImage, cameras: [0: input]), size: canvas)
        let contentRect = renderer.lastContentRect, cameraRect = renderer.lastCameraRect

        // The layers: the plate (the screen alone, margin 0), the camera, its alpha at the camera's size.
        var plateScene = StageScene()
        plateScene.layout.showsContent = true; plateScene.layout.showsCamera = false; plateScene.contentIsWholeDisplay = true
        let plate = render(renderer.compose(scene: plateScene, screen: screenImage, cameras: [:]), size: canvas)
        let alphaPlane = render(maskImage, size: CGSize(width: 1280, height: 720), format: kCVPixelFormatType_OneComponent8)

        let recorded = LayerScene(scene: scene, contentRect: contentRect, cameraRect: cameraRect, screenSize: screenSize,
                                  cameraSize: CGSize(width: 1280, height: 720), whiteboardMode: false, marksPresent: false, canvas: canvas)
        let rebuilt = render(LayerFrameRebuilder.rebuild(scene: recorded, plate: CIImage(cvPixelBuffer: plate),
                                                          camera: CIImage(cvPixelBuffer: cam.raw),
                                                          alpha: CIImage(cvPixelBuffer: alphaPlane), renderer: renderer), size: canvas)
        return psnr(composite, rebuilt)
    }

    // MARK: The rebuild matches the composite (R8.4)

    func testBubbleMatches() {
        // Spec: editor-layers R8.4, R6.1 to R6.3
        XCTAssertGreaterThanOrEqual(measure { $0.layout.shape = .circle }, 35)
        XCTAssertGreaterThanOrEqual(measure { $0.layout.shape = .roundedRectangle; $0.layout.rightInset = 0.2 }, 35)
    }

    func testAScreenOfAnotherShapeMatches() {
        // Spec: editor-layers R6.2: a 4:3 screen sits centred on the plate; the crop gives it back.
        XCTAssertGreaterThanOrEqual(measure(screenSize: CGSize(width: 1440, height: 1080)) { $0.layout.shape = .square }, 35)
    }

    func testCutoutMatches() {
        // Spec: editor-layers R8.4, R6.3 (cutout)
        XCTAssertGreaterThanOrEqual(measure { $0.layout.shape = .cutout }, 35)
    }

    func testPresenterMatches() {
        // Spec: editor-layers R8.4, R6.3 (cutout), the panel shape comes from the scene, not the plate
        XCTAssertGreaterThanOrEqual(measure { $0.layout.shape = .presenterLarge }, 35)
    }

    func testBlurMatches() {
        // Spec: editor-layers R8.4, R6.3 (background effect)
        XCTAssertGreaterThanOrEqual(measure { $0.layout.shape = .circle; $0.background = .blur }, 35)
    }

    func testWindowShareMatches() {
        // Spec: editor-layers R6.2: a window is drawn with a margin, the plate has none; the renderer refits it.
        XCTAssertGreaterThanOrEqual(measure(screenSize: CGSize(width: 1440, height: 900)) { $0.contentIsWholeDisplay = false }, 30)
    }

    func testTalkingHeadAndScreenOnlyMatch() {
        // Spec: editor-layers R8.4
        XCTAssertGreaterThanOrEqual(measure { $0.layout.showsContent = false }, 35)
        XCTAssertGreaterThanOrEqual(measure { $0.layout.showsCamera = false }, 35)
    }

    func testAnUnrebuiltFrameIsBelowTheBarSoTheBarMeansSomething() {
        // Spec: editor-layers R8.4: draw the rebuild with the wrong shape and the number drops.
        let scr = CIImage(cvPixelBuffer: screen(1920, 1080)), cam = CIImage(cvPixelBuffer: camera().raw)
        var s = StageScene(); s.layout.shape = .circle
        let a = render(renderer.compose(scene: s, screen: scr, cameras: [0: StageCameraInput(raw: cam, cutout: nil)]), size: canvas)
        s.layout.shape = .roundedRectangle; s.layout.rightInset = 0.3
        let b = render(renderer.compose(scene: s, screen: scr, cameras: [0: StageCameraInput(raw: cam, cutout: nil)]), size: canvas)
        XCTAssertLessThan(psnr(a, b), 35)
    }
}
