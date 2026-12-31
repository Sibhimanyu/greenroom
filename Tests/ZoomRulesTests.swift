import CoreImage
import XCTest

/// PV1: the auto zoom is one function, shared by the export's compositor and the editor's viewer.
final class ZoomRulesTests: XCTestCase {
    private func frames(center: CGPoint, scale: Double) -> [EditedEffects.ZoomKeyframe] {
        [.init(t: 0, center: center, scale: scale), .init(t: 10, center: center, scale: scale)]
    }

    func testAPointGoesThroughTheZoomAndBack() {
        let zoom = ZoomWindow.at(5, sorted: frames(center: CGPoint(x: 0.3, y: 0.6), scale: 1.8))
        XCTAssertEqual(zoom.scale, 1.8, accuracy: 1e-9)
        for p in [CGPoint(x: 0, y: 0), CGPoint(x: 0.3, y: 0.6), CGPoint(x: 0.9, y: 0.1)] {
            let back = zoom.unzoomed(zoom.zoomed(p))
            XCTAssertEqual(back.x, p.x, accuracy: 1e-9)
            XCTAssertEqual(back.y, p.y, accuracy: 1e-9)
        }
        // The point looked at is in the middle.
        XCTAssertEqual(zoom.zoomed(CGPoint(x: 0.3, y: 0.6)).x, 0.5, accuracy: 1e-9)
        XCTAssertEqual(zoom.zoomed(CGPoint(x: 0.3, y: 0.6)).y, 0.5, accuracy: 1e-9)
        // A box keeps its direction (an up-left arrow) and grows by the scale.
        let arrow = CGRect(origin: CGPoint(x: 0.5, y: 0.5), size: CGSize(width: -0.2, height: -0.1))
        XCTAssertEqual(zoom.zoomed(arrow).size.width, -0.36, accuracy: 1e-9)
        XCTAssertEqual(zoom.unzoomed(zoom.zoomed(arrow)).size.height, -0.1, accuracy: 1e-9)
    }

    func testTheWindowStopsAtTheEdges() {
        let topLeft = ZoomWindow.at(5, sorted: frames(center: CGPoint(x: 0, y: 0), scale: 2))
        XCTAssertEqual(topLeft.window, CGRect(x: 0, y: 0, width: 0.5, height: 0.5))
        let bottomRight = ZoomWindow.at(5, sorted: frames(center: CGPoint(x: 1, y: 1), scale: 2))
        XCTAssertEqual(bottomRight.window, CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5))
    }

    func testNoZoomChangesNothing() {
        let p = CGPoint(x: 0.2, y: 0.7)
        for zoom in [ZoomWindow.at(5, sorted: []), ZoomWindow.at(nil, sorted: frames(center: p, scale: 2)),
                     ZoomWindow.at(5, sorted: frames(center: p, scale: 1))] {
            XCTAssertTrue(zoom.isIdentity)
            XCTAssertEqual(zoom.scale, 1)
            XCTAssertEqual(zoom.zoomed(p), p)
            XCTAssertEqual(zoom.unzoomed(p), p)
        }
    }

    func testTheViewerSpaceReadsAClickThroughCropAndZoom() {
        let zoom = ZoomWindow(window: CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5))
        let crop = NormRect(x: 0.2, y: 0, width: 0.8, height: 1)
        let space = ViewerSpace(container: CGSize(width: 800, height: 450), shown: CGSize(width: 1600, height: 900),
                                crop: crop, zoom: zoom)
        let corner = space.canvasPoint(CGPoint(x: 0, y: 0))
        XCTAssertEqual(corner.x, 0.6, accuracy: 1e-9)
        XCTAssertEqual(corner.y, 0.5, accuracy: 1e-9)
        let there = space.viewerPoint(corner)
        XCTAssertEqual(there.x, 0, accuracy: 1e-9)
        XCTAssertEqual(there.y, 0, accuracy: 1e-9)
    }

    /// The export's picture is what it was before the window moved to `ZoomWindow`: the old lines, written out, against
    /// the compositor, pixel by pixel.
    func testTheExportDrawsTheSameZoomAsBefore() {
        let size = CGSize(width: 320, height: 180)
        let full = CGRect(origin: .zero, size: size)
        let source = CIFilter(name: "CICheckerboardGenerator", parameters: [
            "inputWidth": 17, "inputColor0": CIColor.red, "inputColor1": CIColor.blue,
        ])!.outputImage!.cropped(to: full)
        let context = CIContext(options: [.useSoftwareRenderer: true])
        func bytes(_ image: CIImage) -> [UInt8] {
            var out = [UInt8](repeating: 0, count: Int(size.width * size.height) * 4)
            context.render(image, toBitmap: &out, rowBytes: Int(size.width) * 4, bounds: full,
                           format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            return out
        }
        for (center, scale) in [(CGPoint(x: 0.3, y: 0.2), 1.8), (CGPoint(x: 0.99, y: 0.99), 1.8),
                                (CGPoint(x: 0, y: 0.5), 1.3), (CGPoint(x: 0.5, y: 0.5), 1.0)] {
            var effects = EditedEffects()
            effects.zoomKeyframes = frames(center: center, scale: scale)
            let drawn = EffectsRenderer.postStep(effects: effects, size: size)(source, 5)

            var expected = source
            if scale > 1.001 {
                let visibleW = size.width / scale
                let visibleH = size.height / scale
                var cx = center.x * size.width
                var cy = (1 - center.y) * size.height
                cx = min(max(cx, visibleW / 2), size.width - visibleW / 2)
                cy = min(max(cy, visibleH / 2), size.height - visibleH / 2)
                expected = source
                    .transformed(by: CGAffineTransform(translationX: -(cx - visibleW / 2), y: -(cy - visibleH / 2)))
                    .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                    .cropped(to: full)
            }
            XCTAssertEqual(bytes(drawn), bytes(expected), "center \(center) scale \(scale)")
        }
    }
}
