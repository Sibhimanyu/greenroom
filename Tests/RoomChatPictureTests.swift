import CoreImage
import XCTest

/// Day 31: whole messages and pictures in the audience screen's chat.
final class RoomChatPictureTests: XCTestCase {
    private func still(_ width: Int, _ height: Int) -> CGImage {
        let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                           space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        cg.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        cg.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return cg.makeImage()!
    }

    private func line(_ id: String, _ text: String, _ picture: RoomChatPicture? = nil) -> RoomPanelLine {
        RoomPanelLine(id: id, name: "Test Ada", text: text, tint: .sage, picture: picture)
    }

    private func made(_ lines: [RoomPanelLine], _ width: CGFloat, _ height: CGFloat,
                      text: CGFloat = 26) throws -> RoomPanelArt.ChatPieces {
        try XCTUnwrap(RoomPanelArt.bubbles(lines, area: CGSize(width: width, height: height), text: text, name: 22, quote: 22))
    }

    /// Red pixels' size in a piece.
    private func red(_ image: CGImage) -> CGSize {
        var p = [UInt8](repeating: 0, count: image.width * image.height * 4)
        p.withUnsafeMutableBytes { bytes in
            let cg = CGContext(data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                               bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            cg.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        var box = CGRect.null
        for y in 0..<image.height {
            for x in 0..<image.width {
                let i = (y * image.width + x) * 4
                if p[i] > 240 && p[i + 1] < 20 && p[i + 2] < 20 && p[i + 3] > 240 {
                    box = box.union(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
        }
        return box.isNull ? .zero : box.size
    }

    private let long = String(repeating: "Could you go back one slide, please? I missed the second number. ", count: 6)

    func testALongMessageIsWholeWhereTheCardHasRoom() throws {
        let one = try made([line("a", long)], 480, 900)
        XCTAssertGreaterThan(one.items[0].height, 8 * 26 * 1.3, "far more than four lines")
        XCTAssertEqual(try made([line("a", long + long)], 480, 1400).items.count, 1)
        XCTAssertGreaterThan(try made([line("a", long + long)], 480, 1400).items[0].height, one.items[0].height * 1.6)
    }

    func testOlderOnesLeaveWholeAndATooLongNewestHasSmallerWords() throws {
        XCTAssertEqual(try made([line("a", long), line("b", long)], 480, 500).items.map(\.id), ["b"])
        // Fits at the floor's size and not at 26: all of it, in smaller words.
        let tall = try made([line("a", long)], 480, 2000).items[0].height
        let small = try made([line("a", long)], 480, 2000, text: RoomPanelArt.chatFloor).items[0].height
        let squeezed = try made([line("a", long)], 480, small + 2)
        XCTAssertLessThan(squeezed.items[0].height, tall)
        XCTAssertEqual(squeezed.items[0].height, small)
    }

    func testACutEndsAfterAWholeWord() {
        let words = "alpha bravo charlie delta echo"
        let whole = CTLineCreateWithAttributedString(NSAttributedString(string: words))
        for width in stride(from: CGFloat(60), through: 300, by: 7) {
            let cut = RoomPanelArt.shortened(whole, words: words, size: 26, weight: 450, colour: RoomPanelArt.ink, width: width,
                                             rightward: false, wholeWords: true)
            let kept = CTLineGetStringRange(cut).length - 1
            guard kept >= 5 else { continue }
            XCTAssertTrue(words.hasPrefix(String(words.prefix(kept)) + " ") || kept == words.count, "\(width): \(kept)")
        }
    }

    func testAPictureKeepsItsShapeInsideItsBounds() throws {
        let wide = try made([line("a", "Sent a picture", RoomChatPicture(image: still(800, 400)))], 480, 900)
        let size = red(try XCTUnwrap(wide.images["a"]))
        XCTAssertLessThanOrEqual(size.width, 480)
        XCTAssertEqual(size.width / size.height, 2, accuracy: 0.05)
        let tall = try made([line("a", "Sent a picture", RoomChatPicture(image: still(400, 2000)))], 480, 900)
        XCTAssertLessThanOrEqual(red(try XCTUnwrap(tall.images["a"])).height, 900 * RoomPanelArt.pictureShare)
        let tiny = try made([line("a", "Sent a picture", RoomChatPicture(image: still(60, 40)))], 480, 900)
        XCTAssertEqual(red(try XCTUnwrap(tiny.images["a"])).width, 120, accuracy: 2, "twice its own size at most")
    }

    func testWordsSentWithItGoUnderIt() throws {
        let picture = still(800, 400)
        let bare = try made([line("a", "Sent a picture", RoomChatPicture(image: picture))], 480, 900)
        let said = try made([line("a", "Sent a picture: here", RoomChatPicture(image: picture, words: "here"))], 480, 900)
        XCTAssertGreaterThan(said.items[0].height, bare.items[0].height + 26)
        // A newest picture and a long caption in a low card: still both, inside it.
        let low = try made([line("a", "x", RoomChatPicture(image: picture, words: long))], 480, 320)
        XCTAssertLessThanOrEqual(low.items[0].height, 320)
        XCTAssertGreaterThan(red(try XCTUnwrap(low.images["a"])).height, 40)
    }

    func testAnOlderPictureLeavesWholeNeverSmaller() throws {
        let picture = line("a", "Sent a picture", RoomChatPicture(image: still(800, 600)))
        let alone = try made([picture], 480, 900).items[0].height
        for newer in [2, 4, 6, 8] {
            let many = [picture] + (1...newer).map { line("n\($0)", "Yes") }
            let pieces = try made(many, 480, 900)
            if let kept = pieces.items.first(where: { $0.id == "a" }) { XCTAssertEqual(kept.height, alone, "\(newer)") }
        }
    }

    func testAnotherStillIsAnotherLine() {
        let a = still(10, 10), b = still(10, 10)
        XCTAssertEqual(line("a", "x", RoomChatPicture(image: a)), line("a", "x", RoomChatPicture(image: a)))
        XCTAssertNotEqual(line("a", "x", RoomChatPicture(image: a)), line("a", "x", RoomChatPicture(image: b)))
    }

    func testAPrivateLinesPictureNeverReachesTheScreen() {
        func sent(_ id: String, partner: String? = nil, privately: String? = nil, team: Bool = false,
                  everyone: Bool = true) -> RoomChatLine {
            var line = RoomChatLine(id: id, name: "Test Ada", text: "")
            line.toEveryone = everyone; line.partner = partner; line.privateWith = privately; line.team = team
            var file = RoomChatFile(name: "p.png", size: "1 KB", state: .sent)
            file.media = RoomChatMedia(id: id, name: "p.png", kind: .picture, type: "image/png", bytes: 1)
            file.poster = still(10, 10)
            line.file = file
            return line
        }
        let lines = [sent("direct", partner: "direct:1", everyone: false), sent("named", privately: "Sam"),
                     sent("team", partner: "present:2", team: true, everyone: false), sent("unknown", everyone: false),
                     sent("partnered", partner: "zoom:3")]
        let screen = RoomAudienceRules.screenLines(lines + [sent("open")], before: [], removed: [])
        XCTAssertEqual(screen.map(\.id), ["open"])
        XCTAssertNotNil(screen.first?.picture)
        XCTAssertNil(screen.first?.file, "no file, only its still")
        // Given to the card unfiltered, with pictures on them: still nothing private.
        var colours = RoomPersonColours()
        let carded = RoomPanelFeed.open(lines.map(RoomChatRules.onScreen), host: "Host", colours: &colours, faces: true, quotes: true)
        XCTAssertTrue(carded.compactMap(\.picture).isEmpty)
        // The recording's card never has one.
        XCTAssertTrue(RoomPanelFeed.open(screen, host: "Host", colours: &colours).compactMap(\.picture).isEmpty)
        XCTAssertNil(RoomAudienceRules.screenLines([sent("open")], before: [], removed: ["open"]).first)
    }

    func testAGrownPieceOpensUpAndNeverCoversTheOlder() {
        var flow = RoomChatFlow()
        func item(_ id: String, _ height: CGFloat) -> RoomChatFlow.Item { .init(id: id, height: height, gap: 10) }
        flow.set([item("a", 60), item("b", 60)], at: 0)
        flow.set([item("a", 60), item("b", 300)], at: 1)
        for step in 0...10 {
            let frame = flow.frame(at: 1 + RoomChatFlow.seconds * Double(step) / 10)
            let a = frame.first { $0.id == "a" }!, b = frame.first { $0.id == "b" }!
            XCTAssertLessThanOrEqual(b.y + b.height, a.y + 0.5, "step \(step)")
        }
        XCTAssertEqual(flow.frame(at: 1).first { $0.id == "b" }?.height, 60)
        XCTAssertEqual(flow.frame(at: 3).first { $0.id == "b" }?.height, 300)
    }
}
