import CoreImage
import XCTest

// Spec: studio-recording R71. The one Core Image kit: Ink backdrop, flat card, fit over blur, framed boxes.
final class PictureKitTests: XCTestCase {
    private let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              .outputColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])

    /// sRGB 0...1 of the pixel at Core Image (bottom-left) coordinates.
    private func rgb(_ image: CIImage, _ x: Int, _ y: Int, in rect: CGRect) -> (r: Double, g: Double, b: Double, a: Double) {
        var px = [UInt8](repeating: 0, count: 4)
        context.render(image, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        return (Double(px[0]) / 255, Double(px[1]) / 255, Double(px[2]) / 255, Double(px[3]) / 255)
    }

    private func solid(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ size: CGSize) -> CIImage {
        CIImage(color: CIColor(red: r, green: g, blue: b, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!)
            .cropped(to: CGRect(origin: .zero, size: size))
    }

    func testTheBackdropAndTheCardAreFlatInk() {
        let size = CGSize(width: 320, height: 180), rect = CGRect(origin: .zero, size: size)
        let ink = PictureLook.backdrop
        for image in [PictureKit.backdrop(rect), PictureKit.card(name: "Priya", size: size)] {
            let p = rgb(image, 3, 3, in: rect)
            XCTAssertEqual(p.r, ink.red, accuracy: 0.02); XCTAssertEqual(p.g, ink.green, accuracy: 0.02)
            XCTAssertEqual(p.b, ink.blue, accuracy: 0.02); XCTAssertEqual(p.a, 1, accuracy: 0.01)
        }
        // No inset plate: the card's edge pixel and its pixel just inside are the same Ink.
        let card = PictureKit.card(name: "Priya", size: size)
        let edge = rgb(card, 1, 90, in: rect), inside = rgb(card, 14, 90, in: rect)
        XCTAssertEqual(edge.r, inside.r, accuracy: 0.01)
    }

    func testAnUprightPictureInAWideBoxIsWholeOverItsOwnBlurNotBars() {
        let box = CGRect(x: 0, y: 0, width: 320, height: 180)
        let tall = solid(1, 0, 0, CGSize(width: 90, height: 160))   // 9:16
        let placed = PictureKit.placeCamera(tall, in: box)
        XCTAssertEqual(placed.extent, box)
        XCTAssertEqual(rgb(placed, 160, 90, in: box).r, 1, accuracy: 0.05, "the picture itself, whole, in the middle")
        let bar = rgb(placed, 10, 90, in: box)
        let ink = PictureLook.backdrop
        XCTAssertGreaterThan(bar.r, ink.red + 0.15, "the side bar is the blurred picture, not flat Ink")
    }

    func testAPictureOfAboutTheSameShapeFills() {
        let box = CGRect(x: 0, y: 0, width: 320, height: 180)
        let placed = PictureKit.placeCamera(solid(0, 1, 0, CGSize(width: 640, height: 480)), in: box)   // 4:3 in 16:9
        XCTAssertEqual(rgb(placed, 2, 2, in: box).g, 1, accuracy: 0.05, "fills to the corners")
    }

    func testAFramedBoxIsRoundedAtTheStandardRadius() {
        let box = CGRect(x: 0, y: 0, width: 480, height: 270)
        let framed = PictureKit.framedStandard(solid(0, 0, 1, box.size), in: box, canvasHeight: 1080)
        XCTAssertEqual(rgb(framed, 0, 0, in: box).a, 0, accuracy: 0.01, "the corner is cut away")
        XCTAssertEqual(rgb(framed, 240, 135, in: box).b, 1, accuracy: 0.02)
        let border = rgb(framed, 240, 1, in: box)
        XCTAssertGreaterThan(border.r, 0.7, "the thin light border")
        let flat = PictureKit.framed(solid(0, 0, 1, box.size), in: box, canvasHeight: 1080, radius: 0, border: false)
        XCTAssertEqual(rgb(flat, 0, 0, in: box).a, 1, accuracy: 0.01, "a flush box stays square")
    }
}

// Night 3, speed: the frame's drawings are kept. Byte for byte what drawing them each time made.
extension PictureKitTests {

    /// `PictureKit.framed` as it was, drawing both layers on every call.
    private func framedBefore(_ image: CIImage, in rect: CGRect, canvasHeight: CGFloat, radius: CGFloat, border showsBorder: Bool) -> CIImage {
        let line = PictureLook.borderWidth(canvasHeight: canvasHeight)
        let width = max(Int(rect.width.rounded(.up)), 1), height = max(Int(rect.height.rounded(.up)), 1)
        func layer(draw: (CGContext, CGRect) -> Void) -> CIImage? {
            guard let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            draw(cg, CGRect(x: 0, y: 0, width: width, height: height))
            return cg.makeImage().map { CIImage(cgImage: $0).transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY)) }
        }
        let clipped: CIImage
        if radius > 0.5 {
            guard let mask = layer(draw: { cg, box in
                cg.setFillColor(CGColor(gray: 1, alpha: 1))
                cg.addPath(CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)); cg.fillPath()
            }) else { return image }
            clipped = image.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: mask])
        } else {
            clipped = image
        }
        guard showsBorder, let border = layer(draw: { cg, box in
            cg.setStrokeColor(CGColor(gray: 1, alpha: PictureLook.borderWhite)); cg.setLineWidth(line)
            cg.addPath(CGPath(roundedRect: box.insetBy(dx: line / 2, dy: line / 2), cornerWidth: radius, cornerHeight: radius,
                              transform: nil)); cg.strokePath()
        }) else { return clipped }
        return border.composited(over: clipped)
    }

    private func bytes(_ image: CIImage, _ rect: CGRect) -> [UInt8] {
        let w = Int(rect.width), h = Int(rect.height)
        var px = [UInt8](repeating: 0, count: w * h * 4)
        context.render(image, toBitmap: &px, rowBytes: w * 4, bounds: rect, format: .RGBA8,
                       colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        return px
    }

    func testKeptFrameDrawingsAreByteForByteTheOldOnes() {
        let boxes = [CGRect(x: 0, y: 0, width: 320, height: 180), CGRect(x: 13.5, y: 7.25, width: 200.4, height: 113.1),
                     CGRect(x: 40, y: 20, width: 96, height: 96)]
        // Twice over, so the second time comes from what was kept; then the same box with another radius and line.
        for _ in 0..<2 {
            for box in boxes {
                for (radius, border, canvas) in [(CGFloat(0), true, CGFloat(1080)), (12, true, 1080), (12, false, 1080),
                                                 (48, true, 720), (12, true, 2160)] {
                    let source = solid(0.2, 0.5, 0.8, CGSize(width: 640, height: 360))
                    let now = PictureKit.framed(source, in: box, canvasHeight: canvas, radius: radius, border: border)
                    let was = framedBefore(source, in: box, canvasHeight: canvas, radius: radius, border: border)
                    XCTAssertEqual(now.extent, was.extent)
                    let area = box.insetBy(dx: -2, dy: -2).integral
                    XCTAssertEqual(bytes(now, area), bytes(was, area), "\(box) radius \(radius) border \(border) canvas \(canvas)")
                }
            }
        }
    }

    func testKeptFrameDrawingsAreBounded() {
        let kept = PictureKit.FrameLayers(limitCount: 4, limitBytes: 200_000)
        for step in 0..<50 {
            XCTAssertNotNil(kept.layer(width: 60 + step, height: 40, radius: 8, line: nil))
            XCTAssertLessThanOrEqual(kept.count, 4)
            XCTAssertLessThanOrEqual(kept.bytes, 200_000)
        }
        let still = kept.layer(width: 50, height: 50, radius: 8, line: 3)
        for step in 0..<20 {
            _ = kept.layer(width: 70 + step, height: 40, radius: 8, line: nil)
            XCTAssertTrue(kept.layer(width: 50, height: 50, radius: 8, line: 3) === still, "a box in use is kept")
        }
        let count = kept.count
        XCTAssertNotNil(kept.layer(width: 1000, height: 1000, radius: 8, line: nil), "too big to keep, still drawn")
        XCTAssertEqual(kept.count, count)
    }
}
