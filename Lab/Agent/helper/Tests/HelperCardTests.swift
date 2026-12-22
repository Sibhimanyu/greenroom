import XCTest
import SwiftUI

/// The card's content drawn off-screen (no window): every state renders to a PNG with the card in the middle.
@MainActor
final class HelperCardTests: XCTestCase {
    func testEveryCardStateRendersToAPicture() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lab-card-render-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = NSApplication.shared
        let files = try CardRender.renderAll(to: dir)
        XCTAssertEqual(files.count, CardRender.shots.count * CardRender.screens.count)
        XCTAssertEqual(CardRender.screens.count, 4, "1440x900 and 3024x1964, light and dark")
        for url in files {
            let data = try Data(contentsOf: url)
            XCTAssertGreaterThan(data.count, 20_000, url.lastPathComponent)
            let rep = try XCTUnwrap(NSBitmapImageRep(data: data))
            let big = url.lastPathComponent.contains("3024x1964")
            XCTAssertEqual(rep.pixelsWide, big ? 3024 : 1440)
            XCTAssertEqual(rep.pixelsHigh, big ? 1964 : 900)
        }
    }

    func testACardAndTheBareDesktopDiffer() throws {
        let bare = try XCTUnwrap(CardRender.png(of: CardRender.Shot(name: "bare", card: nil)))
        let card = try XCTUnwrap(CardRender.png(of: CardRender.Shot(name: "card", card: CardRender.pairing())))
        XCTAssertNotEqual(bare, card, "the card is drawn")
    }

    func testTheCalibrationDotMovesWithItsPlaceAndNamesItsNumber() throws {
        func scene(_ x: Double, _ i: Int) -> CardRender.Shot {
            CardRender.Shot(name: "s", card: nil, scene: CalibrationScene(dot: GazeDisplay(x: x, y: 0.5, progress: 0, leadIn: false, index: i, total: 9), total: 9, canSkip: true))
        }
        XCTAssertNotEqual(CardRender.png(of: scene(0.2, 1)), CardRender.png(of: scene(0.8, 1)))
        XCTAssertNotEqual(CardRender.png(of: scene(0.5, 1)), CardRender.png(of: scene(0.5, 2)), "the counter line changes")
    }
}
