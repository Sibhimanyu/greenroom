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
