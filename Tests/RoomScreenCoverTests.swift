import CoreImage
import CoreVideo
import XCTest

/// The room in full screen on the screen being shared: when the card goes in its place, and what is in the picture.
final class RoomScreenCoverTests: XCTestCase {
    private var full: RoomScreenFilled.Facts {
        RoomScreenFilled.Facts(shared: "lap", window: "lap", fullScreen: true, visible: true, inFront: true, fills: true)
    }

    private func hides(_ change: (inout RoomScreenFilled.Facts) -> Void) -> Bool {
        var f = full
        change(&f)
        return RoomScreenFilled.hides(f)
    }

    func testOnlyOurFullScreenWindowInFrontOfTheSharedDisplayHidesIt() {
        XCTAssertTrue(hides { _ in })
        XCTAssertFalse(hides { $0.shared = nil }, "a window, an app, the board or nothing is shared")
        XCTAssertFalse(hides { $0.window = "tv" }, "full screen on another display")
        XCTAssertFalse(hides { $0.fullScreen = false }, "an ordinary window, or another app's full screen")
        XCTAssertFalse(hides { $0.inFront = false }, "another space is in front")
        XCTAssertFalse(hides { $0.visible = false }, "folded")
        XCTAssertFalse(hides { $0.fills = false }, "split view: the other half is seen")
        XCTAssertFalse(hides { $0.leaving = true })
    }

    func testItComesAfterAMomentAndGoesAtOnce() {
        var clock = RoomScreenFilledClock()
        XCTAssertFalse(clock.follow(true, at: 10))
        XCTAssertFalse(clock.follow(true, at: 10.3))
        XCTAssertTrue(clock.follow(true, at: 10.4))
        XCTAssertFalse(clock.follow(false, at: 10.5))
        XCTAssertFalse(clock.follow(true, at: 10.6), "the wait starts again")
    }

    func testTheWords() {
        XCTAssertEqual(RoomScreenFilled.words, "Greenroom fills this screen, so there is nothing to share here.")
        XCTAssertEqual(RoomScreenFilled.button, "Fold")
    }

    // MARK: The picture

    private func black(_ width: Int, _ height: Int) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &made)
        let buffer = try XCTUnwrap(made)
        CVPixelBufferLockBaseAddress(buffer, [])
        memset(CVPixelBufferGetBaseAddress(buffer), 0, CVPixelBufferGetBytesPerRow(buffer) * height)
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    private func red(of image: CIImage, x: CGFloat, y: CGFloat) -> UInt8 {
        var pixel = [UInt8](repeating: 0, count: 4)
        CIContext().render(image, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1),
                           format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return pixel[0]
    }

    func testTheProgramGetsTheCardInTheScreensPlaceAndTheScreenBackAfter() throws {
        let board = StageInputBoard()
        let capture = UUID()
        board.expectScreen(capture)
        _ = board.offerScreen(try black(640, 360), wholeDisplay: true, window: nil, from: capture)
        let before = try XCTUnwrap(board.snapshot().screen)
        XCTAssertEqual(red(of: before.image, x: 10, y: 10), 0)

        let now = ProcessInfo.processInfo.systemUptime
        XCTAssertTrue(board.setCover(true, at: now - 5))
        XCTAssertFalse(board.setCover(true, at: now), "already up")
        let covered = try XCTUnwrap(board.snapshot().screen)
        XCTAssertEqual(covered.image.extent, before.image.extent, "the layout stays as it was")
        XCTAssertEqual(red(of: covered.image, x: 10, y: 10), 0xF5, accuracy: 2)
        XCTAssertNotEqual(covered.seq, before.seq)
        XCTAssertEqual(board.snapshot().screen?.seq, covered.seq, "a still card is one picture")

        XCTAssertTrue(board.setCover(false, at: now - 5))
        let after = try XCTUnwrap(board.snapshot().screen)
        XCTAssertEqual(red(of: after.image, x: 10, y: 10), 0)
    }

    func testItFadesAsAChangeOfShotDoes() {
        var cover = StageScreenCover()
        _ = cover.set(true, at: 0)
        XCTAssertEqual(cover.amount(at: 0), 0)
        XCTAssertEqual(cover.amount(at: DirectorRules.fadeSeconds / 2), 0.5, accuracy: 0.01)
        XCTAssertEqual(cover.amount(at: 1), 1)
        _ = cover.set(false, at: 2)
        XCTAssertEqual(cover.amount(at: 3), 0)
    }
}
