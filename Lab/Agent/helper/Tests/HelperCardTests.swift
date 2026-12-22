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
        XCTAssertEqual(files.count, CardRender.shots.count)
        XCTAssertGreaterThanOrEqual(files.count, 8)
        for url in files {
            let data = try Data(contentsOf: url)
            XCTAssertGreaterThan(data.count, 50_000, url.lastPathComponent)
            let rep = try XCTUnwrap(NSBitmapImageRep(data: data))
            XCTAssertEqual(rep.pixelsWide, 2880)
            XCTAssertEqual(rep.pixelsHigh, 1800)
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
