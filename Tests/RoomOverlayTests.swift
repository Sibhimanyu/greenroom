import CoreImage
import CoreMedia
import CoreVideo
import XCTest

/// Day 29: the join card and the shown question over the audience screen. Real overlay, projector renderer and
/// program; no window, camera or capture. With `.build/tmp/overlay-frames` there, the frames are written to
/// `.context/d29-join/rooms-*.png` to be looked at.
final class RoomOverlayTests: XCTestCase {
    private final class Upstream: StageFrameSource, StageLayerSource, StageScreenFeed {
        let outputSize = CGSize(width: 1920, height: 1080)
        let frameRate = 30
        var arrival: (() -> Void)?
        func addSink(_ sink: StageFrameSink) {}
        func removeSink(_ sink: StageFrameSink) {}
        func addLayerSink(_ sink: StageLayerSink) {}
        func removeLayerSink(_ sink: StageLayerSink) {}
        func currentScreen() -> (image: CIImage, seq: UInt64)? { nil }
        func setScreenArrival(_ arrival: (() -> Void)?) { self.arrival = arrival }
        func setScreenFastCapture(_ on: Bool) {}
    }

    private final class Kept: StageOverlayFreeSink {
        private let lock = NSLock()
        private var last: CVPixelBuffer?
        private var drawn = 0
        var frame: CVPixelBuffer? { lock.withLock { last } }
        var count: Int { lock.withLock { drawn } }
        func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) { lock.withLock { last = frame; drawn += 1 } }
    }

    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    private lazy var context = CIContext(options: [.cacheIntermediates: false, .workingColorSpace: sRGB, .outputColorSpace: sRGB])
    private let link = "https://greenroom.onslate.in/ask/#483920"

    private var root: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent() }

    private func join() throws -> StageCards.Join {
        .init(address: "greenroom.onslate.in/ask", code: "483920", qrPNG: try XCTUnwrap(QRCodeImage.pngData(link)))
    }

    private let asked = StageCards.Question(text: "How does the grading work for the group project, and does everyone in a group get the same mark?",
                                            name: "Priya")

    private func facts() throws -> RoomOverlayRules.Facts {
        var f = RoomOverlayRules.Facts()
        f.askedJoin = true; f.questionsOn = true; f.screenUp = true; f.join = try join(); f.question = asked
        return f
    }

    // MARK: The rules

    func testTheSwitchIsOfferedOnlyWithQuestionsACodeAndAScreen() throws {
        var f = try facts()
        XCTAssertTrue(RoomOverlayRules.canShowJoin(f))
        for change: (inout RoomOverlayRules.Facts) -> Void in [{ $0.questionsOn = false }, { $0.screenUp = false }, { $0.join = nil }] {
            var g = f; change(&g)
            XCTAssertFalse(RoomOverlayRules.canShowJoin(g))
            XCTAssertNil(RoomOverlayRules.show(g).join)
        }
        f.join = nil
        XCTAssertFalse(RoomOverlayRules.switchTurnsOff(f), "a code on its way leaves the switch on")
        f.questionsOn = false
        XCTAssertTrue(RoomOverlayRules.switchTurnsOff(f))
        f.questionsOn = true; f.screenUp = false
        XCTAssertTrue(RoomOverlayRules.switchTurnsOff(f))
        XCTAssertEqual(RoomOverlayRules.show(f), RoomOverlayRules.Show(), "no screen, nothing over it")
    }

    func testALaptopThatDrawsItsOwnGetsTheSwitchAndBothCards() throws {
        var f = try facts()
        XCTAssertEqual(RoomOverlayRules.laptop(f), RoomOverlayRules.Show(), "this Mac has the screen: nothing for a laptop")
        f.screenUp = false; f.laptopDraws = true
        f.layoutShowsQuestion = true; f.ground = "green"
        XCTAssertTrue(RoomOverlayRules.canShowJoin(f))
        XCTAssertFalse(RoomOverlayRules.switchTurnsOff(f))
        XCTAssertEqual(RoomOverlayRules.show(f), RoomOverlayRules.Show(), "nothing on a closed screen here")
        let theirs = RoomOverlayRules.laptop(f)
        XCTAssertEqual(theirs.question, asked, "their page has no layout, so no place of its own for it")
        XCTAssertNotNil(theirs.join)
        XCTAssertFalse(theirs.aside)
        f.askedJoin = false
        XCTAssertNil(RoomOverlayRules.laptop(f).join)
    }

    func testTheWordsForALaptopsCards() throws {
        func read(_ show: RoomOverlayRules.Show) throws -> [String: Any] {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data(StageControlWords.cards(show).utf8)) as? [String: Any])
        }
        let empty = try read(.init())
        XCTAssertEqual(empty["type"] as? String, "cards")
        XCTAssertTrue(empty["question"] is NSNull)
        XCTAssertTrue(empty["join"] is NSNull)
        XCTAssertEqual(empty["ground"] as? String, "#F5F2EC")
        var f = try facts()
        f.screenUp = false; f.laptopDraws = true; f.ground = "green"
        let full = try read(RoomOverlayRules.laptop(f))
        XCTAssertEqual((full["question"] as? [String: String])?["name"], "Priya")
        XCTAssertEqual((full["join"] as? [String: String])?["code"], "483920")
        XCTAssertTrue((full["join"] as? [String: String])?["qr"]?.hasPrefix("data:image/png;base64,") == true)
        XCTAssertEqual(full["ground"] as? String, "#00401C")
    }

    func testAQuestionIsNeverOnTheScreenTwice() throws {
        var f = try facts()
        XCTAssertEqual(RoomOverlayRules.show(f).question, asked)
        XCTAssertFalse(RoomOverlayRules.show(f).aside)
        f.layoutShowsQuestion = true
        XCTAssertNil(RoomOverlayRules.show(f).question)
        XCTAssertTrue(RoomOverlayRules.show(f).aside, "the join card leaves the layout\u{2019}s question to be read")
        func shows(_ lit: Set<RoomAudiencePart>, takes: Bool = false, own: Bool = false,
                   holds: (recording: Bool, room: Bool) = (false, false)) -> Bool {
            RoomOverlayRules.layoutShowsQuestion(lit: lit, takesPage: takes, ownHolds: own, innerHolds: holds)
        }
        XCTAssertFalse(shows([.sharedScreen]))
        XCTAssertFalse(shows([.people]))
        XCTAssertFalse(shows([.chat, .code]))
        XCTAssertFalse(shows([], own: false), "an own layout without the question")
        XCTAssertTrue(shows([.questions, .sharedScreen]))
        XCTAssertTrue(shows([.code], takes: true))
        XCTAssertTrue(shows([], own: true))
        XCTAssertFalse(shows([.recording]), "the recording inside the page carries no card: the page\u{2019}s is the outermost")
        XCTAssertFalse(shows([.room]))
        XCTAssertTrue(shows([.recording], holds: (true, false)), "but its layout has a part for the question")
        XCTAssertTrue(shows([.room], holds: (false, true)))
        XCTAssertFalse(shows([.sharedScreen], holds: (true, true)))
    }

    func testEveryFinishedPictureGetsTheCardsWithOrWithoutTheScreen() throws {
        var f = try facts()
        XCTAssertEqual(RoomOverlayRules.picture(f).question, asked)
        XCTAssertNotNil(RoomOverlayRules.picture(f).join, "the join card is in the recording and the call too")
        f.layoutShowsQuestion = true
        XCTAssertEqual(RoomOverlayRules.picture(f).question, asked, "the screen\u{2019}s layout says nothing about the recording\u{2019}s")
        f.screenUp = false
        XCTAssertEqual(RoomOverlayRules.picture(f).question, asked, "no audience screen: still recorded and sent")
        XCTAssertNil(RoomOverlayRules.picture(f).join, "the switch is offered only with a screen")
        f.laptopDraws = true
        XCTAssertNotNil(RoomOverlayRules.picture(f).join)
        XCTAssertTrue(RoomOverlayRules.joinCardInRecording, "one setting takes it out of the recording alone")
    }

    // MARK: The picture

    private func pixels(_ image: CIImage, _ rect: CGRect) throws -> Data {
        var data = Data(count: Int(rect.width) * Int(rect.height) * 4)
        data.withUnsafeMutableBytes {
            context.render(image, toBitmap: $0.baseAddress!, rowBytes: Int(rect.width) * 4, bounds: rect, format: .BGRA8, colorSpace: sRGB)
        }
        return data
    }

    private func codes(in image: CIImage) throws -> [String] {
        let cg = try XCTUnwrap(context.createCGImage(image, from: image.extent))
        let detector = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode, context: context,
                                                options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]))
        return detector.features(in: CIImage(cgImage: cg)).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
    }

    private func block(_ r: CGRect, _ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, over: CIImage) -> CIImage {
        CIImage(color: CIColor(red: red, green: green, blue: blue)).cropped(to: r).composited(over: over)
    }

    /// Stand-ins for what a layout puts up: a shared slide, an own layout of slide and cameras, and people only.
    private func pages(_ size: CGSize) -> [(String, CIImage)] {
        let all = CGRect(origin: .zero, size: size)
        let ground = CIImage(color: CIColor(red: 0.06, green: 0.10, blue: 0.08)).cropped(to: all)
        func slide(_ r: CGRect, over: CIImage) -> CIImage {
            var out = block(r, 0.96, 0.96, 0.94, over: over)
            out = block(CGRect(x: r.minX + r.width * 0.06, y: r.maxY - r.height * 0.16, width: r.width * 0.5, height: r.height * 0.07), 0.1, 0.1, 0.12, over: out)
            for i in 0..<4 {
                out = block(CGRect(x: r.minX + r.width * 0.06, y: r.maxY - r.height * (0.32 + 0.11 * CGFloat(i)), width: r.width * 0.7, height: r.height * 0.035),
                            0.55, 0.57, 0.6, over: out)
            }
            return out
        }
        let shared = slide(CGRect(x: 0, y: (size.height - size.width * 9 / 16) / 2, width: size.width, height: size.width * 9 / 16)
            .intersection(all), over: ground)
        var own = slide(CGRect(x: 40, y: size.height * 0.2, width: size.width * 0.66, height: size.width * 0.66 * 9 / 16), over: ground)
        for i in 0..<3 {
            own = block(CGRect(x: size.width * 0.66 + 80, y: 40 + CGFloat(i) * (size.height - 80) / 3, width: size.width * 0.34 - 120,
                               height: (size.height - 160) / 3), 0.55, 0.38 + 0.1 * CGFloat(i), 0.30, over: own)
        }
        var people = ground
        for i in 0..<6 {
            people = block(CGRect(x: 40 + CGFloat(i % 3) * (size.width - 40) / 3, y: 40 + CGFloat(i / 3) * (size.height - 40) / 2,
                                  width: (size.width - 40) / 3 - 40, height: (size.height - 40) / 2 - 40),
                           0.3 + 0.1 * CGFloat(i % 3), 0.45, 0.35 + 0.08 * CGFloat(i / 3), over: people)
        }
        return [("shared", shared), ("own", own), ("people", people)]
    }

    private func write(_ image: CIImage, _ name: String) throws {
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent(".build/tmp/overlay-frames").path) else { return }
        let folder = root.appendingPathComponent(".context/d29-join")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try context.writePNGRepresentation(of: image, to: folder.appendingPathComponent("rooms-\(name).png"), format: .RGBA8, colorSpace: sRGB)
    }

    func testTheCardsRevealRestAndScan() throws {
        var report: [String] = []
        for (shape, size) in [("16x9", CGSize(width: 1920, height: 1080)), ("4x3", CGSize(width: 1440, height: 1080)),
                              ("21x9", CGSize(width: 2520, height: 1080))] {
            let base = pages(size)
            let overlay = RoomOverlay()
            var show = RoomOverlayRules.Show()
            show.join = try join()
            overlay.set(show, reduced: false, at: 100)
            XCTAssertTrue(overlay.moves(at: 100.1))
            var slowest = 0.0, total = 0.0, frames = 0
            for ms in [40, 200, 460, 700, 1000, 1150] {
                let began = Date()
                let covered = try XCTUnwrap(overlay.over(base[0].1, at: 100 + Double(ms) / 1000))
                _ = try pixels(covered, covered.extent)
                let took = Date().timeIntervalSince(began) * 1000
                slowest = max(slowest, took); total += took; frames += 1
                try write(covered, "\(shape)-join-\(ms)ms")
            }
            report.append("\(shape) in motion: \(Int(total / Double(frames))) ms a frame, slowest \(Int(slowest)) ms (paint and render)")
            _ = overlay.over(base[0].1, at: 103)
            for (name, page) in base {
                let rest = try XCTUnwrap(overlay.over(page, at: 104))
                XCTAssertEqual(try codes(in: rest), [link], "the code scans over \(name) at \(shape)")
                try write(rest, "\(shape)-join-\(name)")
            }
            XCTAssertFalse(overlay.moves(at: 105), "at rest nothing moves")
            let paints = overlay.paints
            for _ in 0..<10 { _ = overlay.over(base[0].1, at: 106) }
            XCTAssertEqual(overlay.paints, paints, "and nothing is painted again")

            show.question = asked
            overlay.set(show, reduced: false, at: 110)
            for ms in [160, 330, 600] {
                try write(try XCTUnwrap(overlay.over(base[0].1, at: 110 + Double(ms) / 1000)), "\(shape)-both-\(ms)ms")
            }
            _ = overlay.over(base[0].1, at: 113)
            for (name, page) in base {
                let rest = try XCTUnwrap(overlay.over(page, at: 114))
                XCTAssertEqual(try codes(in: rest), [link], "beside a question over \(name) at \(shape)")
                try write(rest, "\(shape)-both-\(name)")
            }
            var alone = RoomOverlayRules.Show()
            alone.question = asked
            overlay.set(alone, reduced: false, at: 120)
            _ = overlay.over(base[0].1, at: 123)
            for (name, page) in base {
                try write(try XCTUnwrap(overlay.over(page, at: 124)), "\(shape)-question-\(name)")
            }
            // Aside: the layout says the question itself.
            var aside = RoomOverlayRules.Show()
            aside.join = try join(); aside.aside = true
            overlay.set(aside, reduced: false, at: 130)
            _ = overlay.over(base[2].1, at: 133)
            let side = try XCTUnwrap(overlay.over(base[2].1, at: 134))
            XCTAssertEqual(try codes(in: side), [link])
            try write(side, "\(shape)-join-aside")

            overlay.set(RoomOverlayRules.Show(), reduced: false, at: 140)
            XCTAssertTrue(overlay.moves(at: 140.05))
            _ = overlay.over(base[0].1, at: 143)
            XCTAssertNil(overlay.over(base[0].1, at: 144), "gone: the page as it was")
            XCTAssertFalse(overlay.moves(at: 145))
        }
        print("OVERLAY COST " + report.joined(separator: "; "))
    }

    /// A question is read over the slide: only the join card alone dims it, and what the picture leaves is the ground.
    func testAQuestionNeverDimsAndTheGroundIsTheRooms() throws {
        let size = CGSize(width: 1920, height: 1080)
        let white = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: CGRect(origin: .zero, size: size))
        func pixel(_ image: CIImage, _ x: CGFloat, _ y: CGFloat) throws -> [Int] {
            [UInt8](try pixels(image, CGRect(x: x, y: y, width: 1, height: 1))).prefix(3).reversed().map(Int.init)
        }
        for (word, ground) in [(nil, [245, 242, 236]), ("black", [15, 17, 21])] as [(String?, [Int])] {
            for join in [nil, try join()] {
                let overlay = RoomOverlay()
                var show = RoomOverlayRules.Show(join: join, question: asked, ground: word)
                show.aside = false
                overlay.set(show, reduced: false, at: 10)
                _ = overlay.over(white, at: 13)
                let rest = try XCTUnwrap(overlay.over(white, at: 14))
                XCTAssertEqual(try pixel(rest, 960, 300), [255, 255, 255], "the slide, not dimmed")
                for (got, wanted) in zip(try pixel(rest, 4, 300), ground) { XCTAssertEqual(got, wanted, accuracy: 2) }
                // Gone: nothing darkens on the way out.
                overlay.set(RoomOverlayRules.Show(), reduced: false, at: 20)
                for ms in [30, 120, 240] {
                    if let going = overlay.over(white, at: 20 + Double(ms) / 1000) {
                        XCTAssertGreaterThan(try pixel(going, 960, 300)[0], 250)
                    }
                }
            }
        }
        let overlay = RoomOverlay()
        overlay.set(RoomOverlayRules.Show(join: try join()), reduced: false, at: 10)
        _ = overlay.over(white, at: 13)
        XCTAssertLessThan(try pixel(try XCTUnwrap(overlay.over(white, at: 14)), 100, 300)[0], 140, "the join card alone dims")
        overlay.set(RoomOverlayRules.Show(join: try join(), aside: true), reduced: false, at: 20)
        _ = overlay.over(white, at: 23)
        XCTAssertEqual(try pixel(try XCTUnwrap(overlay.over(white, at: 24)), 100, 300)[0], 255, "not beside a layout\u{2019}s question")
    }

    func testTheTwoCardsNeverLieOverEachOther() throws {
        for (shape, size) in [("16x9", CGSize(width: 1920, height: 1080)), ("4x3", CGSize(width: 1440, height: 1080))] {
            let page = pages(size)[0].1
            let overlay = RoomOverlay()
            var show = RoomOverlayRules.Show(join: try join())
            overlay.set(show, reduced: false, at: 10)
            _ = overlay.over(page, at: 13)
            for (start, question) in [(20.0, asked), (30.0, nil)] as [(Double, StageCards.Question?)] {
                show.question = question
                overlay.set(show, reduced: false, at: start)
                for ms in stride(from: 10, through: 1400, by: 10) {
                    let frame = overlay.over(page, at: start + Double(ms) / 1000)
                    if let join = overlay.placed.join, let card = overlay.placed.question {
                        XCTAssertFalse(join.intersects(card), "\(shape) \(question == nil ? "leaving" : "arriving") \(ms) ms")
                    }
                    if [80, 160, 240, 320, 480].contains(ms), let frame {
                        try write(frame, "\(shape)-\(question == nil ? "leaving" : "arriving")-\(ms)ms")
                    }
                }
            }
        }
    }

    func testReducedMotionIsAShortFadeWithThePlainCode() throws {
        let page = pages(CGSize(width: 1920, height: 1080))[0].1
        let overlay = RoomOverlay()
        var show = RoomOverlayRules.Show(); show.join = try join()
        overlay.set(show, reduced: true, at: 10)
        let half = try XCTUnwrap(overlay.over(page, at: 10.075))
        try write(half, "reduced-75ms")
        _ = overlay.over(page, at: 10.3)
        XCTAssertFalse(overlay.moves(at: 10.4))
        XCTAssertEqual(try codes(in: try XCTUnwrap(overlay.over(page, at: 10.4))), [link])
    }

    // MARK: Where it cannot be

    /// The projector has it; the recorder\u{2019}s sink, which the recording, the call and a share are made from, not.
    func testOnlyTheAudienceScreenHasIt() throws {
        let size = CGSize(width: 1920, height: 1080)
        let page = CGRect(origin: .zero, size: size)
        let program = try XCTUnwrap(ProgramCompositor(upstream: Upstream()))
        let recorder = Kept()
        program.addSink(recorder)
        let pool = try XCTUnwrap(StageBufferPool(size: size))
        let stage = try XCTUnwrap(pool.make())
        context.render(pages(size)[0].1, to: stage, bounds: page, colorSpace: sRGB)
        func recorded() throws -> Data {
            let before = recorder.count
            program.stageDidRender(stage, at: CMClockGetTime(CMClockGetHostTimeClock()))
            wait { recorder.count > before }
            return try pixels(CIImage(cvPixelBuffer: try XCTUnwrap(recorder.frame)), page)
        }
        let renderer = ProjectorRenderer(program: program)
        renderer.report = { _ in }
        let shown = Kept()
        renderer.onFrame = { buffer, time in shown.stageDidRender(buffer, at: time) }
        let overlay = RoomOverlay()
        overlay.wake = { RoomAudienceFeed.shared.pictureArrived() }
        addTeardownBlock {
            renderer.stop()
            RoomAudienceFeed.shared.overlay = nil
            RoomAudienceFeed.shared.content = nil
            program.stop()
        }
        var content = RoomAudienceFeed.Content(key: "room", under: pages(size)[0].1)
        content.size = size
        RoomAudienceFeed.shared.content = content
        RoomAudienceFeed.shared.overlay = overlay
        let before = try recorded()
        renderer.start()
        wait { shown.count > 0 }
        wait(0.3) { false }
        XCTAssertEqual(try codes(in: CIImage(cvPixelBuffer: try XCTUnwrap(shown.frame))), [])

        var show = RoomOverlayRules.Show(); show.join = try join()
        overlay.set(show, reduced: false, at: ProcessInfo.processInfo.systemUptime)
        wait(2.5) { false }
        XCTAssertEqual(try codes(in: CIImage(cvPixelBuffer: try XCTUnwrap(shown.frame))), [link], "it is on the screen")
        let drawn = shown.count
        wait(1) { false }
        XCTAssertLessThanOrEqual(shown.count - drawn, 4, "at rest the screen is drawn as seldom as before")
        XCTAssertTrue(try recorded() == before, "and the recorder\u{2019}s picture has not one byte of it")

        // Closing the screen takes it away: nothing is remembered.
        RoomAudienceFeed.shared.content = nil
        XCTAssertNil(overlay.over(content.under, at: ProcessInfo.processInfo.systemUptime))
    }

    private func wait(_ seconds: TimeInterval = 10, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
    }

    // MARK: The helpers\u{2019} page

    func testOnlyARoomsSnapshotSaysWhetherTheCardCanBeShown() throws {
        var input = CoHostRules.Input()
        input.joinCardCan = true
        input.joinCardBy = "Shown by Meera"
        XCTAssertNil(CoHostRules.snapshot(input, clock: nil, nowMs: 0, thumbs: [:]).joinCardCan)
        var room = CoHostRules.inRoom(input, shown: false, inTake: false)
        room.showJoinCard = true
        let said = CoHostRules.snapshot(room, clock: nil, nowMs: 0, thumbs: [:])
        XCTAssertEqual(said.joinCardCan, true)
        XCTAssertTrue(said.showJoinCard)
        XCTAssertEqual(said.joinCardBy, "Shown by Meera")
        room.joinCardCan = false
        XCTAssertNil(CoHostRules.snapshot(room, clock: nil, nowMs: 0, thumbs: [:]).joinCardBy)
    }
}
