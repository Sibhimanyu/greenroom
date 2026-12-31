import CoreImage
import XCTest

/// A new chat message glides in on the audience screen, and only there.
final class RoomChatArrivesTests: XCTestCase {
    private func item(_ id: String, _ height: CGFloat = 60) -> RoomChatFlow.Item { .init(id: id, height: height, gap: 20) }
    private func at(_ flow: RoomChatFlow, _ t: TimeInterval, _ id: String) -> RoomChatFlow.Placed? { flow.frame(at: t).first { $0.id == id } }

    func testOneArrivesAndTheOlderGlideUp() {
        var flow = RoomChatFlow()
        flow.set([item("a")], at: 0)
        XCTAssertFalse(flow.moving(at: 0), "what is there when the card appears does not animate")
        flow.set([item("a"), item("b", 200)], at: 10)
        XCTAssertEqual(at(flow, 10, "b")?.y, -220, "as far as the older one has to go, so never over it")
        XCTAssertGreaterThanOrEqual(at(flow, 10.1, "a")!.y - at(flow, 10.1, "b")!.y, 219)
        XCTAssertEqual(at(flow, 10, "b")?.opacity, 0)
        XCTAssertEqual(at(flow, 10, "a")?.y, 0)
        XCTAssertTrue(flow.moving(at: 10.2))
        XCTAssertFalse(flow.moving(at: 10.4))
        XCTAssertEqual(at(flow, 10.4, "a")?.y, 220)
        XCTAssertEqual(at(flow, 10.4, "b")?.opacity, 1)
    }

    func testABurstAndAnInterruptionCarryOn() {
        var flow = RoomChatFlow()
        flow.set([item("a")], at: 0)
        flow.set([item("a"), item("b"), item("c")], at: 1)
        let mid = at(flow, 1.1, "a")!.y
        XCTAssertTrue(mid > 0 && mid < 160)
        flow.set([item("a"), item("b"), item("c"), item("d")], at: 1.1)
        XCTAssertEqual(at(flow, 1.1, "a")!.y, mid, accuracy: 0.001)
        XCTAssertEqual(at(flow, 1.5, "a")?.y, 240)
    }

    func testTakenOffPutBackFirstAndFallingOff() {
        var flow = RoomChatFlow()
        flow.set([], at: 0)
        flow.set([item("a")], at: 1)
        XCTAssertEqual(at(flow, 1, "a")?.opacity, 0, "the first one comes in over No messages yet")
        flow.set([item("a"), item("b"), item("c")], at: 2)
        flow.set([item("a"), item("c")], at: 3)
        XCTAssertEqual(at(flow, 3.19, "b")?.y, 80, "fades where it is")
        XCTAssertNil(at(flow, 3.5, "b"))
        flow.set([item("a"), item("b"), item("c")], at: 4)
        XCTAssertEqual(at(flow, 4, "b")?.y, 80, "put back in its own place")
        flow.set([item("b"), item("c"), item("d")], at: 5)
        XCTAssertGreaterThan(at(flow, 5.2, "a")!.y, 160, "the oldest goes on up as it fades")
    }

    func testReduceMotionOnlyFades() {
        var flow = RoomChatFlow()
        flow.set([item("a")], at: 0)
        flow.set([item("a"), item("b")], at: 1, reduceMotion: true)
        XCTAssertEqual(at(flow, 1, "a")?.y, 80)
        XCTAssertEqual(at(flow, 1, "b")?.y, 0)
        XCTAssertEqual(at(flow, 1, "b")?.opacity, 0)
    }

    private func line(_ id: String, _ name: String, _ seconds: TimeInterval, _ text: String = "Yes, all good here") -> RoomPanelLine {
        RoomPanelLine(id: id, name: name, text: text, tint: .sage, at: Date(timeIntervalSince1970: seconds))
    }

    func testOnePersonsLinesCarryTheNameOnce() throws {
        let size = CGSize(width: 480, height: 900)
        let lines = [line("a", "Priya", 0), line("b", "Priya", 100), line("c", "Priya", 500), line("d", "Arun", 510)]
        let made = try XCTUnwrap(RoomPanelArt.chatPieces(lines, size: size))
        XCTAssertLessThan(made.items[1].height, made.items[0].height)
        XCTAssertEqual(made.items[2].height, made.items[0].height, "more than five minutes: the name again")
    }

    func testTheBubblesAndTheirGapsStayInTheArea() throws {
        let all = (0..<20).map { line("\($0)", $0 % 3 == 0 ? "Arun" : "Priya", Double($0)) }
        for size in [CGSize(width: 200, height: 260), CGSize(width: 432, height: 700), CGSize(width: 1700, height: 800)] {
            let made = try XCTUnwrap(RoomPanelArt.chatPieces(all, size: size))
            let used = made.items.reduce(0) { $0 + $1.height } + made.items.dropFirst().reduce(0) { $0 + $1.gap }
            XCTAssertLessThanOrEqual(used, made.area.height, "\(size)")
        }
    }

    private func pixels(_ image: CIImage) -> [UInt8] {
        let r = image.extent
        var out = [UInt8](repeating: 0, count: Int(r.width) * Int(r.height) * 4)
        CIContext().render(image, toBitmap: &out, rowBytes: Int(r.width) * 4, bounds: r, format: .RGBA8,
                           colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return out
    }

    private func feed(arrives: Bool, clock: @escaping () -> TimeInterval) -> RoomPanelFeed {
        let feed = RoomPanelFeed()
        feed.arrives = arrives
        feed.clock = clock
        feed.reduceMotion = { false }
        return feed
    }

    func testOnlyTheAudiencesCardMoves() throws {
        var now: TimeInterval = 0
        let size = CGSize(width: 480, height: 600)
        let recording = feed(arrives: false) { now }, audience = feed(arrives: true) { now }
        func chat(_ id: String, _ name: String) -> RoomChatLine {
            var line = RoomChatLine(id: id, name: name, text: "Hello from Chennai")
            line.toEveryone = true
            line.at = Date(timeIntervalSince1970: 0)
            return line
        }
        func draw(_ feed: RoomPanelFeed, _ lines: [RoomChatLine]) throws -> CIImage {
            feed.set(chat: lines, question: nil, colours: .init())
            _ = feed.image(.chat, size: size, host: ""); feed.settle()
            return try XCTUnwrap(feed.image(.chat, size: size, host: ""))
        }
        let one = [chat("a", "Priya")], two = one + [chat("b", "Arun")]
        _ = try draw(recording, one); _ = try draw(audience, one)
        XCTAssertTrue(audience.chatParts(size: size, host: ""), "bubbles: never the recording\u{2019}s picture")
        now = 10
        let plain = try draw(recording, two)
        let moving = try draw(audience, two)
        XCTAssertNotEqual(pixels(plain), pixels(moving))
        XCTAssertTrue(audience.chatParts(size: size, host: ""))
        XCTAssertEqual(pixels(plain), pixels(CIImage(cgImage: try XCTUnwrap(RoomPanelArt.chat(
            [RoomPanelLine(id: "a", name: "Priya", text: "Hello from Chennai", tint: .sage),
             RoomPanelLine(id: "b", name: "Arun", text: "Hello from Chennai", tint: .honey)].map { l in
                var l = l; var colours = RoomPersonColours()
                l.tint = RoomPanelFeed.open(two, host: "", colours: &colours).first { $0.id == l.id }!.tint
                return l
            }, size: size)))), "the recording\u{2019}s is today\u{2019}s plain swap")
        XCTAssertFalse(recording.chatParts(size: size, host: ""))
    }

    /// Frames from the real drawing, for a look; only where the folder is there.
    func testFilmstrip() throws {
        let out = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".context/d30-chat-arrives")
        guard FileManager.default.fileExists(atPath: out.path) else { throw XCTSkip("no folder for pictures") }
        let size = CGSize(width: 488, height: 620)
        let all = [line("a", "Priya", 0, "Hello from Chennai"), line("b", "Arun", 10, "Can everyone hear the sound?"),
                   line("c", "Meera", 20, "Yes, all good here"), line("d", "Meera", 30, "The slides are clear too"),
                   line("e", "Sam", 40, "Could you go back one slide, please? I missed the second number."),
                   line("f", "Sam", 41, "Thank you"), line("g", "Arun", 50, "Sharing the notes after this")]
        for (name, first, then) in [("one", 4, 5), ("burst", 4, 7)] {
            var flow = RoomChatFlow(), pieces: [String: CIImage] = [:], area = CGRect.zero
            for (count, when) in [(first, 0.0), (then, 10)] {
                let made = try XCTUnwrap(RoomPanelArt.chatPieces(Array(all.prefix(count)), size: size))
                flow.set(made.items, at: when)
                pieces.merge(made.images.mapValues { CIImage(cgImage: $0) }) { _, new in new }
                area = made.area
            }
            let card = CGRect(origin: .zero, size: size)
            var strip = CIImage(color: CIColor(red: 0.9, green: 0.89, blue: 0.85))
                .cropped(to: CGRect(x: 0, y: 0, width: size.width * 6 + 100, height: size.height + 40))
            for i in 0..<6 {
                let frame = RoomChatFlow.compose(flow.frame(at: 10 + RoomChatFlow.seconds * Double(i) / 5), pieces, area: area, card: card,
                                                 band: area.minY, over: CIImage(color: .white).cropped(to: card))
                strip = frame.transformed(by: CGAffineTransform(translationX: 20 + CGFloat(i) * (size.width + 12), y: 20))
                    .composited(over: strip)
            }
            try CIContext().writePNGRepresentation(of: strip, to: out.appendingPathComponent(name + ".png"), format: .RGBA8,
                                                   colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        }
    }
}
