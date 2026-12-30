import CoreGraphics
import XCTest

final class RoomPanelArtTests: XCTestCase {
    private let size = CGSize(width: 520, height: 600)

    private func line(_ id: Int, _ text: String, name: String = "Test Ada", tint: RoomTint = .honey) -> RoomPanelLine {
        RoomPanelLine(id: "\(id)", name: name, text: text, tint: tint)
    }

    /// The image's pixels as RGBA, top row first.
    private func pixels(_ image: CGImage) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: image.width * image.height * 4)
        out.withUnsafeMutableBytes { bytes in
            let cg = CGContext(data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                               bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            cg.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return out
    }

    /// The box round everything that is not white.
    private func inked(_ image: CGImage) -> CGRect {
        let p = pixels(image)
        var box = CGRect.null
        for y in 0..<image.height {
            for x in 0..<image.width {
                let i = (y * image.width + x) * 4
                if p[i] < 250 || p[i + 1] < 250 || p[i + 2] < 250 { box = box.union(CGRect(x: x, y: y, width: 1, height: 1)) }
            }
        }
        return box
    }

    func testNothingToShowDrawsNothing() {
        XCTAssertNil(RoomPanelArt.chat([], size: size))
        XCTAssertNil(RoomPanelArt.chat([line(1, "  \n ")], size: size))
        XCTAssertNil(RoomPanelArt.question(RoomPanelQuestion(name: "Test Ada", text: " "), size: size))
        XCTAssertNil(RoomPanelArt.chat([line(1, "Hello")], size: .zero))
        XCTAssertNil(RoomPanelArt.chat([line(1, "Hello")], size: CGSize(width: CGFloat.nan, height: 400)))
    }

    func testCardIsTheSizeAskedAndWhiteAtTheCorners() throws {
        let image = try XCTUnwrap(RoomPanelArt.chat([line(1, "Hello")], size: size))
        XCTAssertEqual(image.width, 520)
        XCTAssertEqual(image.height, 600)
        XCTAssertEqual(Array(pixels(image).prefix(4)), [255, 255, 255, 255])
    }

    func testNewestSitsAtTheFoot() throws {
        let box = inked(try XCTUnwrap(RoomPanelArt.chat([line(1, "Hello")], size: size)))
        XCTAssertGreaterThan(box.minY, 400)
        XCTAssertGreaterThan(box.maxY, 530)
    }

    func testOldOnesAreLeftOutWholeAndTheMarginsKept() throws {
        let many = (0..<40).map { line($0, "Message number \($0) with a few more words to wrap") }
        let all = try XCTUnwrap(RoomPanelArt.chat(many, size: size))
        let box = inked(all)
        XCTAssertGreaterThanOrEqual(box.minY, 16)
        XCTAssertLessThanOrEqual(box.maxY, 600 - 16)
        // The same picture as with the unseen old ones never sent.
        XCTAssertEqual(pixels(all), pixels(try XCTUnwrap(RoomPanelArt.chat(Array(many.suffix(12)), size: size))))
    }

    func testAnOlderMessageTooTallIsNotShownInPart() throws {
        let tall = line(1, String(repeating: "far too long ", count: 200))
        let new = line(2, "Short")
        XCTAssertEqual(pixels(try XCTUnwrap(RoomPanelArt.chat([tall, new], size: size))),
                       pixels(try XCTUnwrap(RoomPanelArt.chat([new], size: size))))
    }

    func testAHugeNewestMessageAndALongLinkStayInside() throws {
        for text in [String(repeating: "far too long ", count: 500),
                     "https://example.test/" + String(repeating: "abcdefgh", count: 80)] {
            let box = inked(try XCTUnwrap(RoomPanelArt.chat([line(1, text)], size: size)))
            XCTAssertGreaterThanOrEqual(box.minX, 16)
            XCTAssertLessThanOrEqual(box.maxX, 520 - 16)
            XCTAssertGreaterThanOrEqual(box.minY, 16)
            XCTAssertLessThanOrEqual(box.maxY, 600 - 16)
        }
    }

    func testRightToLeftSitsOnTheRight() throws {
        XCTAssertTrue(RoomPanelArt.isRightToLeft("\u{05E9}\u{05DC}\u{05D5}\u{05DD}"))
        XCTAssertTrue(RoomPanelArt.isRightToLeft("12 \u{0645}\u{0631}\u{062D}\u{0628}\u{0627}"))
        XCTAssertFalse(RoomPanelArt.isRightToLeft("Hello \u{05E9}"))
        let box = inked(try XCTUnwrap(RoomPanelArt.chat([line(1, "\u{05E9}\u{05DC}\u{05D5}\u{05DD}", name: "\u{05D3}\u{05E0}\u{05D4}")], size: size)))
        XCTAssertGreaterThan(box.minX, 300)
    }

    func testTheQuestionIsLargerWhenShortAndAlwaysInside() throws {
        let short = inked(try XCTUnwrap(RoomPanelArt.question(RoomPanelQuestion(name: "", text: "Why?"), size: size)))
        XCTAssertGreaterThan(short.height, 55)   // far above the smallest size
        for text in [String(repeating: "and then what happens ", count: 100), String(repeating: "w", count: 300)] {
            let box = inked(try XCTUnwrap(RoomPanelArt.question(RoomPanelQuestion(name: "Test Ada", text: text), size: size)))
            XCTAssertGreaterThanOrEqual(box.minX, 16)
            XCTAssertLessThanOrEqual(box.maxX, 520 - 16)
            XCTAssertGreaterThanOrEqual(box.minY, 16)
            XCTAssertLessThanOrEqual(box.maxY, 600 - 16)
        }
    }

    func testNamesReadOnWhite() {
        func linear(_ c: CGFloat) -> CGFloat { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        for tint in RoomTint.allCases {
            let c = RoomPanelArt.dark(tint).components!
            let luminance = 0.2126 * linear(c[0]) + 0.7152 * linear(c[1]) + 0.0722 * linear(c[2])
            XCTAssertGreaterThan(1.05 / (luminance + 0.05), 4.5, "\(tint)")
        }
    }

    func testDrawsFromManyThreads() {
        DispatchQueue.concurrentPerform(iterations: 16) { i in
            XCTAssertNotNil(RoomPanelArt.chat([line(i, "Hello \(i) \u{1F44D}")], size: size))
        }
    }
}
