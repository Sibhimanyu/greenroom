import AppKit
import CoreImage
import CoreMedia
import CoreVideo
import XCTest

/// Day 29: one drawing of the question and the join card, the same on every finished picture of a room. The real feed,
/// Stage, program, share plate and overlay; no window is opened, no camera and no screen is captured. With
/// `.build/tmp/overlay-frames` there, each picture is written to `.context/d29-one-card/` to be looked at.
final class RoomOneCardTests: XCTestCase {
    private class Taken: StageFrameSink {
        private let lock = NSLock()
        private var last: CVPixelBuffer?
        private var drawn = 0
        var newest: CVPixelBuffer? { lock.withLock { last } }
        var count: Int { lock.withLock { drawn } }
        func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) { lock.withLock { last = frame; drawn += 1 } }
    }
    private final class Recorder: Taken, StageTakeSink { var takeBegan: Double? { nil } }
    private final class Guest: Taken, StageViewerSink {}
    private final class Sent: Taken, StagePictureSink {}

    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    private lazy var context = CIContext(options: [.cacheIntermediates: false, .workingColorSpace: sRGB, .outputColorSpace: sRGB])
    private var root: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent() }
    private let page = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    private let asked = StageCards.Question(text: "How does the grading work for the group project, and does everyone in a group get the same mark?",
                                            name: "Priya")

    private func join() throws -> StageCards.Join {
        .init(address: "greenroom.onslate.in/ask", code: "483920",
              qrPNG: try XCTUnwrap(QRCodeImage.pngData("https://greenroom.onslate.in/ask/#483920")))
    }

    private func now() -> TimeInterval { ProcessInfo.processInfo.systemUptime }

    private func wait(_ seconds: TimeInterval = 10, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
    }

    /// A shared slide: white, with a heading and lines.
    private func slide(_ size: CGSize = CGSize(width: 1920, height: 1080)) -> CIImage {
        func block(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ grey: CGFloat, over: CIImage) -> CIImage {
            CIImage(color: CIColor(red: grey, green: grey, blue: grey * 1.02))
                .cropped(to: CGRect(x: x * size.width, y: y * size.height, width: w * size.width, height: h * size.height))
                .composited(over: over)
        }
        var out = CIImage(color: CIColor(red: 0.93, green: 0.94, blue: 0.97)).cropped(to: CGRect(origin: .zero, size: size))
        out = block(0.07, 0.78, 0.5, 0.08, 0.12, over: out)
        for i in 0..<5 { out = block(0.07, 0.62 - 0.11 * CGFloat(i), 0.72, 0.035, 0.55, over: out) }
        return out
    }

    private func pixels(_ image: CIImage, _ rect: CGRect) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: Int(rect.width) * Int(rect.height) * 4)
        context.render(image, toBitmap: &data, rowBytes: Int(rect.width) * 4, bounds: rect, format: .RGBA8, colorSpace: sRGB)
        return data
    }

    private func picture(_ buffer: CVPixelBuffer?) throws -> CIImage { CIImage(cvPixelBuffer: try XCTUnwrap(buffer)) }

    private func codes(_ image: CIImage) throws -> Int {
        let cg = try XCTUnwrap(context.createCGImage(image, from: image.extent))
        let detector = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode, context: context,
                                                options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]))
        return detector.features(in: CIImage(cgImage: cg)).count
    }

    private var keeps: Bool { FileManager.default.fileExists(atPath: root.appendingPathComponent(".build/tmp/overlay-frames").path) }

    private func write(_ image: CIImage, _ name: String) throws {
        guard keeps else { return }
        let folder = root.appendingPathComponent(".context/d29-one-card")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try context.writePNGRepresentation(of: image, to: folder.appendingPathComponent("\(name).png"), format: .RGBA8, colorSpace: sRGB)
    }

    // MARK: The gate

    /// The feed with every kind of picture in its slot, with and without the everyday cards asked for.
    private func everyKind(_ check: (String) throws -> Void) rethrows {
        let feed = PresentationFeed.shared
        let frame = slide(CGSize(width: 1280, height: 720))
        for kind in CardOwnerRules.ShareKind.allCases {
            feed.reset()
            feed.presenterHello()
            feed.presenterShares(kind)
            feed.offerFrame(frame)
            try check("\(kind)")
        }
        feed.reset()
        feed.setOwnSlide(slide())
        try check("a slide of the host\u{2019}s")
        feed.setOwnSlide(nil)
        feed.reset()
        try check("nothing shared")
    }

    func testTheEverydayCardIsNeverDrawnOrSentToThePageInARoom() throws {
        let feed = PresentationFeed.shared
        let lock = NSLock()
        var heard: [String] = []
        PresenterChannel.shared.attach { message in lock.withLock { heard.append(message) } }
        addTeardownBlock {
            PresenterChannel.shared.attach(nil)
            feed.setCards(StageCards())
            feed.setOwnSlide(nil)
            feed.setRoomOwnsCards(false)
            feed.setProjectorOpen(false)
            feed.reset()
        }
        let cards = StageCards(question: asked, join: try join())
        func looks() -> [[UInt8]] {
            [feed.latestPicture().image, feed.projectorPicture(layoutShowsScreen: false)].map { image in
                image.map { pixels($0, $0.extent.integral) } ?? []
            }
        }
        /// The layer and the motion are made off this thread.
        func drawn() { wait(1.3) }
        for open in [false, true] {
            feed.setRoomOwnsCards(true)
            feed.setProjectorOpen(open)
            try everyKind { name in
                feed.setCards(StageCards())
                let bare = looks()[0]
                lock.withLock { heard = [] }
                feed.setCards(cards)
                drawn()
                XCTAssertTrue(looks()[0] == bare, "\(name), screen \(open): a card was drawn in a room")
                if let screen = feed.projectorPicture(layoutShowsScreen: false) {
                    XCTAssertTrue(pixels(screen, screen.extent.integral) == bare, "\(name): on the audience screen")
                }
                let told = lock.withLock { heard }.filter { $0.contains("\"question\"") || $0.contains("\"join\"") }
                XCTAssertEqual(told.filter { $0.contains("483920") || $0.contains("group project") }, [], "\(name): the page was told")
            }
        }
        // And the test sees it when the gate is open: the same feed outside a room does draw.
        feed.setRoomOwnsCards(false)
        feed.setProjectorOpen(true)
        feed.reset()
        feed.setOwnSlide(slide())
        feed.setCards(StageCards())
        drawn()   // whatever was on its way out has gone
        let bare = looks()[0]
        feed.setCards(cards)
        drawn()
        XCTAssertFalse(looks()[0] == bare, "outside a room the everyday card is drawn")
        feed.setRoomOwnsCards(true)
        XCTAssertTrue(looks()[0] == bare, "and the room takes it off at once")
    }

    func testOneWayToDrawACardInARoom() throws {
        let app = try (FileManager.default.enumerator(at: root.appendingPathComponent("App"), includingPropertiesForKeys: nil)?
            .allObjects as? [URL] ?? []).filter { $0.pathExtension == "swift" }
            .map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
        func holding(_ words: String) -> [String] { app.filter { $0.1.contains(words) }.map(\.0).sorted() }
        XCTAssertEqual(holding("StageCardDrawing.compose("), ["PresentationFeed.swift"], "the everyday card has one way onto a picture")
        XCTAssertEqual(holding("RoomCardState"), [])
        XCTAssertEqual(holding("RoomOverlayArt("), ["RoomOverlay.swift"])
        XCTAssertEqual(holding("overlay?.over("), ["ProjectorRenderer.swift"])
        XCTAssertEqual(holding("RoomOverlay.pictures.set("), ["LiveRoomAudience.swift"])
        XCTAssertEqual(holding("setRoomOwnsCards(true)"), ["CoordinatorController+RoomAsk.swift"])
    }

    // MARK: Every picture

    private struct World {
        let stage: StageCompositor
        let program: ProgramCompositor
        let plate: ChannelCompositor
        let cards = RoomOverlay()
        let recorder = Recorder(), call = Guest(), one = Sent(), own = Taken(), share = Taken()
        let inside = RoomRecordingTap(), ownInside = RoomViewTap()
    }

    private func world(window: Bool = true) throws -> World {
        let feed = PresentationFeed.shared
        feed.reset()
        feed.setRoomOwnsCards(true)
        let stage = try XCTUnwrap(StageCompositor())
        let program = try XCTUnwrap(ProgramCompositor(upstream: stage))
        var facts = RoomFacts()
        facts.mode = .meeting
        facts.ownerCameraOn = false
        facts.faces = RoomFaces(ownerName: "Asha", you: .init(red: 0.8, green: 0.85, blue: 0.7),
                                guest: .init(red: 0.95, green: 0.86, blue: 0.67), ink: .init(red: 0, green: 0.1, blue: 0))
        var configuration = ProgramConfiguration()
        configuration.room = RoomRules.make(RoomReading(members: []), facts)
        var layout = StageLayoutRules.State()
        layout.screenOn = true
        configuration.shot = Shot(StageLayoutRules.design(layout.layout(cameras: ["room.you"])))
        program.apply(configuration, shotFade: nil)
        program.setRoomView(RoomViewChoice()) { _ in }
        feed.presenterHello()
        feed.offerFrame(slide())
        var target = ShareTarget()
        target.kind = .presentation
        let plate = ChannelCompositor(kind: .sharePlate, upstream: stage)
        let w = World(stage: stage, program: program, plate: plate)
        program.cards = w.cards
        plate.cardDrawing = RoomPlateCards(sequence: { [cards = w.cards] in cards.sequence(at: ProcessInfo.processInfo.systemUptime) },
                                           over: { [cards = w.cards] in cards.over($0, at: ProcessInfo.processInfo.systemUptime) ?? $0 })
        program.addSink(w.recorder)
        program.addSink(w.call)
        program.addSink(w.one)
        program.addSink(w.inside)
        program.addMyViewSink(w.ownInside)
        if window { program.addRoomWindowSink(w.own) }
        plate.addSink(w.share)
        addTeardownBlock {
            plate.stop()
            program.stop()
            stage.stop()
            PresentationFeed.shared.setCards(StageCards())
            PresentationFeed.shared.setRoomOwnsCards(false)
            PresentationFeed.shared.reset()
        }
        stage.start(StageConfiguration(layout: StageLayout(showsContent: true, showsCamera: false), share: target))
        wait { [w.recorder, w.call, w.one, w.share].allSatisfy { $0.newest != nil } && w.inside.newest != nil }
        wait(1)
        return w
    }

    /// A card\u{2019}s white, just inside its left edge, at the middle of its height.
    private func mark(_ card: CGRect) -> CGRect { CGRect(x: card.minX + 14, y: card.midY, width: 1, height: 1) }
    private func white(_ image: CIImage, _ card: CGRect) -> Bool { pixels(image, mark(card)).prefix(3).allSatisfy { $0 > 250 } }

    func testEveryFinishedPictureHasTheSameCardInTheSamePlace() throws {
        let w = try world()
        program(w, onePicture: true)
        let cases: [(String, StageCards.Question?, StageCards.Join?)] =
            [("question", asked, nil), ("join", nil, try join()), ("both", asked, try join())]
        for (name, question, code) in cases {
            var show = RoomOverlayRules.Show()
            show.question = question
            show.join = code
            w.cards.set(show, reduced: true, at: now())
            wait(1.5)
            let placed = w.cards.placed
            let finished: [(String, Taken)] = [("recording", w.recorder), ("call", w.call), ("one-picture", w.one),
                                               ("own-view", w.own), ("share", w.share)]
            for (surface, sink) in finished {
                let image = try picture(sink.newest)
                if question != nil {
                    let card = try XCTUnwrap(placed.question)
                    XCTAssertTrue(white(image, card), "\(name): the question on the \(surface)")
                    XCTAssertLessThan(page.maxY - card.maxY, 60, "at the top")
                }
                if code != nil { XCTAssertEqual(try codes(image), 1, "\(name): one code on the \(surface)") }
                try write(image, "\(name)-\(surface)")
            }
            for (surface, sink) in [("inside the screen\u{2019}s page", w.inside.newest), ("your view inside it", w.ownInside.newest)] {
                let image = try picture(sink)
                if let card = placed.question, question != nil { XCTAssertFalse(white(image, card), "\(name): no card \(surface)") }
                XCTAssertEqual(try codes(image), 0, "\(name): no code \(surface)")
            }
            // The audience screen: the very thing the Projector draws.
            let screen = RoomOverlay()
            screen.set(show, reduced: true, at: 10)
            _ = screen.over(slide(), at: 13)
            let shown = try XCTUnwrap(screen.over(slide(), at: 14))
            XCTAssertEqual(screen.placed.question, question == nil ? nil : placed.question, "\(name): the same place on the screen")
            XCTAssertEqual(screen.placed.join, placed.join)
            try write(shown, "\(name)-screen")
            if keeps {
                let words = StageControlWords.cards(show)
                try words.write(to: root.appendingPathComponent(".context/d29-one-card/\(name)-cards.json"), atomically: true, encoding: .utf8)
                try write(slide(), "slide")
            }
        }
    }

    private func program(_ w: World, onePicture: Bool) {
        w.program.setOnePicture(onePicture ? RoomOnePictureChoice(layout: RoomPictureLayout.Preset.beside.layout) : nil)
        wait(1)
    }

    func testTheSettingTakesTheJoinCardOutOfTheRecordingAlone() throws {
        let w = try world()
        RoomOverlayRules.joinCardInRecording = false
        addTeardownBlock { RoomOverlayRules.joinCardInRecording = true }
        w.cards.set(RoomOverlayRules.Show(join: try join()), reduced: true, at: now())
        wait(1.5)
        XCTAssertEqual(try codes(try picture(w.recorder.newest)), 0, "not in the recording")
        XCTAssertEqual(try codes(try picture(w.call.newest)), 1, "the call has it")
        XCTAssertEqual(try codes(try picture(w.own.newest)), 1, "and your view")
    }

    func testAPictureWithAPlaceForTheQuestionKeepsItAndOnlyTheJoinCardIsLaidOn() throws {
        let overlay = RoomOverlay()
        overlay.set(RoomOverlayRules.Show(join: try join(), question: asked), reduced: true, at: 10)
        _ = overlay.over(slide(), at: 13)
        XCTAssertNil(overlay.over(slide(), at: 14, question: true, join: false).flatMap { _ in overlay.placed.join })
        let held = try XCTUnwrap(overlay.over(slide(), at: 15, question: false))
        XCTAssertNil(overlay.placed.question)
        let card = try XCTUnwrap(overlay.placed.join)
        XCTAssertGreaterThan(card.minX, 960, "to the side, off the picture\u{2019}s own question")
        XCTAssertEqual(pixels(held, CGRect(x: 4, y: 4, width: 1, height: 1)), pixels(slide(), CGRect(x: 4, y: 4, width: 1, height: 1)),
                       "nothing moves and nothing dims")
        overlay.set(RoomOverlayRules.Show(question: asked), reduced: true, at: 20)
        _ = overlay.over(slide(), at: 23)
        XCTAssertNil(overlay.over(slide(), at: 24, question: false), "nothing to add")
    }

    func testEveryShapeHoldsBothCards() throws {
        for (shape, size) in [("16x9", CGSize(width: 1920, height: 1080)), ("4x3", CGSize(width: 1440, height: 1080)),
                              ("21x9", CGSize(width: 2520, height: 1080)), ("9x16", CGSize(width: 1080, height: 1920))] {
            let overlay = RoomOverlay()
            overlay.set(RoomOverlayRules.Show(join: try join(), question: asked), reduced: true, at: 10)
            _ = overlay.over(slide(size), at: 13)
            let image = try XCTUnwrap(overlay.over(slide(size), at: 14))
            let join = try XCTUnwrap(overlay.placed.join), question = try XCTUnwrap(overlay.placed.question)
            let canvas = CGRect(origin: .zero, size: RoomOverlayArt.canvas(for: size))
            XCTAssertTrue(canvas.contains(join) && canvas.contains(question), shape)
            XCTAssertFalse(join.intersects(question), shape)
            XCTAssertEqual(image.extent.size, size)
            try write(image, "shape-\(shape)")
        }
    }

    /// One picture made with no card, a card at rest and a card moving, each rendered to a buffer.
    func testACardAtRestCostsOnePictureLaidOn() throws {
        let pool = try XCTUnwrap(StageBufferPool(size: page.size))
        let under = try XCTUnwrap(pool.make()), out = try XCTUnwrap(pool.make())
        context.render(slide(), to: under, bounds: page, colorSpace: sRGB)
        let base = CIImage(cvPixelBuffer: under)
        let overlay = RoomOverlay()
        func cost(_ at: (Int) -> TimeInterval) -> Double {
            for i in 0..<5 { context.render(overlay.over(base, at: at(i)) ?? base, to: out, bounds: page, colorSpace: sRGB) }
            let began = Date()
            for i in 0..<60 { context.render(overlay.over(base, at: at(i)) ?? base, to: out, bounds: page, colorSpace: sRGB) }
            return Date().timeIntervalSince(began) * 1000 / 60
        }
        let none = cost { _ in 10 }
        overlay.set(RoomOverlayRules.Show(join: try join(), question: asked), reduced: false, at: 20)
        let moving = cost { 20 + Double($0 % 60) / 60 }
        _ = overlay.over(base, at: 30)
        let paints = overlay.paints
        let rest = cost { _ in 31 }
        XCTAssertEqual(overlay.paints, paints, "nothing painted at rest")
        // What the card cost until today: one ready picture laid on.
        let plain = try XCTUnwrap(context.createCGImage(CIImage(color: .white), from: CGRect(x: 0, y: 0, width: 1200, height: 160)))
        let old = CIImage(cgImage: plain).transformed(by: CGAffineTransform(translationX: 40, y: 40)).composited(over: base)
        let began = Date()
        for _ in 0..<60 { context.render(old, to: out, bounds: page, colorSpace: sRGB) }
        let today = Date().timeIntervalSince(began) * 1000 / 60
        print(String(format: "ONE CARD COST ms a frame at 1920x1080: none %.2f, at rest (both) %.2f, moving %.2f, one ready picture laid on %.2f",
                     none, rest, moving, today))
    }
}
