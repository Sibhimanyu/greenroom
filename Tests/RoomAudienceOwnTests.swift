import CoreImage
import CoreMedia
import XCTest

/// An own layout on the audience screen: drawn at the page's shape, only while the screen shows one.
final class RoomAudienceOwnTests: XCTestCase {
    private func part(_ role: RoomLayoutRole, _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> RoomLayoutPart {
        RoomLayoutPart(id: role.rawValue, role: role, rect: UnitRect(x: x, y: y, w: w, h: h), shape: .rectangle)
    }

    func testTheCodeIsForTheAudienceScreenAndItsShares() {
        let layout = RoomOwnLayout(name: "Ask", parts: [part(.code, 0.5, 0.5, 0.5, 0.5)])
        let picture = RoomShowing(kind: .own, layout: layout)
        XCTAssertTrue(layout.audienceOnly)
        XCTAssertTrue(RoomStageLook.ownBoxes(layout, picture, DirectorSources()).isEmpty, "a recording leaves it out")
        let page = CGSize(width: 1728, height: 1080)
        let boxes = RoomStageLook.ownBoxes(layout, picture, DirectorSources(), on: page, audience: true)
        XCTAssertEqual(boxes.map(\.picture), ["panel:code"])
        XCTAssertEqual(boxes[0].rect, CGRect(x: 864, y: 540, width: 864, height: 540))
        XCTAssertFalse(RoomOwnLayout(name: "x").addable(secondCamera: true).contains(.code))
        XCTAssertTrue(RoomOwnLayout(name: "x").addable(secondCamera: true, audience: true).contains(.code))
    }

    func testTheDraftIsDrawnAtTheScreensShape() throws {
        let stage = try XCTUnwrap(StageCompositor())
        let program = try XCTUnwrap(ProgramCompositor(upstream: stage))
        var facts = RoomFacts()
        facts.mode = .meeting
        facts.faces = RoomFaces(ownerName: "Asha", you: .init(red: 0.8, green: 0.85, blue: 0.7),
                                guest: .init(red: 0.95, green: 0.86, blue: 0.67), ink: .init(red: 0, green: 0.1, blue: 0))
        var room = RoomRules.make(RoomReading(), facts)
        room.showsCameraOff = true
        var configuration = ProgramConfiguration()
        configuration.room = room
        program.apply(configuration, shotFade: nil)
        var view = RoomViewChoice()
        view.draft = RoomOwnLayout(name: "Us", parts: [part(.me, 0, 0, 1, 1)])
        view.draft?.canvasShape = 1.6
        program.setRoomView(view) { _ in }
        let editor = Sizes()
        program.addRoomDraftSink(editor)
        addTeardownBlock {
            program.stop()
            stage.stop()
        }
        stage.start(StageConfiguration(layout: StageLayout(showsContent: false, showsCamera: false), share: ShareTarget()))
        func wait(until done: () -> Bool) {
            let end = Date().addingTimeInterval(10)
            while Date() < end, !done() { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        }
        wait { editor.width == 1728 }
        XCTAssertEqual(editor.width, 1728)
        view.draft?.canvasShape = nil
        program.setRoomView(view) { _ in }
        wait { editor.width == 1920 }
        XCTAssertEqual(editor.width, 1920)
    }

    func testChatBesideTheSlidesOnALaptop() {
        let with = RoomOwnLayout(id: "a", name: "A", parts: [part(.chat, 0, 0, 0.5, 1)])
        let without = RoomOwnLayout(id: "b", name: "B", parts: [part(.screen, 0, 0, 1, 1)])
        var show = RoomAudienceShow()
        func beside(_ layout: RoomAudienceLayout) -> Bool { show.layout = layout; return show.laptopChat(own: [with, without]) }
        XCTAssertTrue(beside(.auto))
        XCTAssertTrue(beside(.own("a")))
        XCTAssertFalse(beside(.own("b")))
        XCTAssertFalse(beside(.own("gone")))
        XCTAssertTrue(beside(.parts([.sharedScreen, .chat])))
        XCTAssertFalse(beside(.parts([.sharedScreen])))
        XCTAssertFalse(beside(.room))
    }

    private final class Sizes: StageFrameSink {
        private let lock = NSLock()
        private var last = 0
        var width: Int { lock.lock(); defer { lock.unlock() }; return last }
        func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) {
            lock.lock(); last = CVPixelBufferGetWidth(frame); lock.unlock()
        }
    }

    func testNoCodeCardWhileQuestionsAreOff() {
        let feed = RoomPanelFeed()
        let size = CGSize(width: 480, height: 600)
        feed.set(chat: [], question: nil, colours: .init())
        XCTAssertNil(feed.image(.code, size: size, host: ""))
        feed.set(chat: [], question: nil, colours: .init(), join: RoomExamples.join)
        _ = feed.image(.code, size: size, host: ""); feed.settle()
        XCTAssertNotNil(feed.image(.code, size: size, host: ""))
        feed.set(chat: [], question: nil, colours: .init())
        XCTAssertNil(feed.image(.code, size: size, host: ""))
    }

    func testOnlyAPageWithAnOwnPlaceTakesItsPicture() throws {
        let feed = RoomAudienceFeed()
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 16, 16, kCVPixelFormatType_32BGRA, nil, &made)
        let buffer = try XCTUnwrap(made)
        let under = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 16, height: 16))
        var content = RoomAudienceFeed.Content(under: under)
        feed.content = content
        XCTAssertNil(feed.ownPage)
        feed.offerOwn(buffer)
        XCTAssertNil(feed.newestOwn)
        content.slots = [.init(rect: under.extent, source: .own)]
        content.size = CGSize(width: 16, height: 16)
        feed.content = content
        XCTAssertEqual(feed.ownPage, content.size)
        feed.offerOwn(buffer)
        XCTAssertNotNil(feed.newestOwn)
        content.slots = []
        feed.content = content
        XCTAssertNil(feed.newestOwn, "an old picture does not flash up later")
    }

    /// No camera is opened and no screen is captured: a plain Stage with nothing in it.
    func testTheProgramComposesItOnlyWhileTheScreenShowsOne() throws {
        let stage = try XCTUnwrap(StageCompositor())
        let program = try XCTUnwrap(ProgramCompositor(upstream: stage))
        var facts = RoomFacts()
        facts.mode = .meeting
        facts.ownerCameraOn = true
        facts.faces = RoomFaces(ownerName: "Asha", you: .init(red: 0.8, green: 0.85, blue: 0.7),
                                guest: .init(red: 0.95, green: 0.86, blue: 0.67), ink: .init(red: 0, green: 0.1, blue: 0))
        var room = RoomRules.make(RoomReading(), facts)
        room.showsCameraOff = true
        var configuration = ProgramConfiguration()
        configuration.room = room
        program.apply(configuration, shotFade: nil)
        program.setRoomView(RoomViewChoice()) { _ in }
        let recording = Recording()
        program.addSink(recording)
        addTeardownBlock {
            RoomAudienceFeed.shared.content = nil
            program.stop()
            stage.stop()
        }
        stage.start(StageConfiguration(layout: StageLayout(showsContent: false, showsCamera: false), share: ShareTarget()))
        func wait(until done: () -> Bool) {
            let end = Date().addingTimeInterval(10)
            while Date() < end, !done() { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        }
        wait { recording.frames > 2 }
        XCTAssertEqual(program.audienceDrawn, 0)

        let layout = RoomOwnLayout(name: "Us", parts: [part(.me, 0, 0, 0.5, 1), part(.chat, 0.5, 0, 0.5, 0.5),
                                                        part(.code, 0.5, 0.5, 0.5, 0.5)])
        program.setRoomPanels(chat: [], question: nil, colours: .init())
        program.setRoomAudience(layout, chat: [], join: RoomExamples.join)
        let had = recording.frames
        wait { recording.frames > had + 2 }
        XCTAssertEqual(program.audienceDrawn, 0, "the page has no place for it yet")

        let page = CGSize(width: 1728, height: 1080)
        var content = RoomAudienceFeed.Content(under: CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: page)))
        content.size = page
        content.slots = [.init(rect: CGRect(origin: .zero, size: page), source: .own, square: true)]
        RoomAudienceFeed.shared.content = content
        wait { program.audienceDrawn > 30 }
        let own = try XCTUnwrap(RoomAudienceFeed.shared.newestOwn)
        XCTAssertEqual(CVPixelBufferGetWidth(own), 1728)
        XCTAssertEqual(CVPixelBufferGetHeight(own), 1080)
        XCTAssertNotNil(content.wholeRecording(), "the page only copies it")
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".build/tmp/h2")
        if FileManager.default.fileExists(atPath: folder.path) {
            try CIContext().writePNGRepresentation(of: CIImage(cvPixelBuffer: own), to: folder.appendingPathComponent("own.png"),
                                                  format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        }

        // The same parts recorded at the program's own shape: the recorder's buffer serves both.
        let same = RoomOwnLayout(id: "rec", name: "Rec", parts: [part(.me, 0, 0, 1, 1)])
        var view = RoomViewChoice()
        view.separate = true
        view.layouts = [same]
        view.mode = same.mode
        program.setRoomView(view) { _ in }
        program.setRoomAudience(same, chat: nil, join: nil)
        let wide = DirectorRules.programSize
        content.size = wide
        content.slots = [.init(rect: CGRect(origin: .zero, size: wide), source: .own, square: true)]
        RoomAudienceFeed.shared.content = content
        wait { RoomAudienceFeed.shared.newestOwn.map { CVPixelBufferGetWidth($0) == 1920 } == true }
        let before = program.audienceDrawn, frames = recording.frames
        wait { recording.frames > frames + 5 }
        XCTAssertEqual(program.audienceDrawn, before, "nothing extra is composed")

        program.setRoomAudience(nil, chat: nil, join: nil)
        XCTAssertNil(RoomAudienceFeed.shared.newestOwn)
        let after = program.audienceDrawn, then = recording.frames
        wait { recording.frames > then + 3 }
        XCTAssertEqual(program.audienceDrawn, after)
    }

    /// One composition at a page's shape, printed for the report.
    func testFrameCost() throws {
        let layout = RoomOwnLayout(name: "Us", parts: [part(.screen, 0, 0, 0.7, 0.75), part(.me, 0.72, 0, 0.28, 0.35),
                                                        part(.chat, 0.72, 0.37, 0.28, 0.63), part(.code, 0, 0.77, 0.2, 0.23)])
        let page = CGSize(width: 1728, height: 1080)
        let feed = RoomPanelFeed()
        RoomExamples.fill(feed)
        var picture = RoomShowing(kind: .own, layout: layout)
        picture.placed = [RoomLayoutRole.me.rawValue: [SpeakerDwell.owner]]
        var seats = EveryoneSeats()
        var sources = ProgramFreshnessRules.sources(room: Room(), live: .init(), seats: &seats)
        sources.look = RoomLook(ground: .init(red: 0.96, green: 0.95, blue: 0.93), deep: .init(red: 0.9, green: 0.88, blue: 0.84),
                                ink: .init(red: 0, green: 0.1, blue: 0), owner: "Asha")
        let shot = ResolvedShot(background: ShotStandard.background,
                                boxes: RoomStageLook.ownBoxes(layout, picture, sources, on: page, audience: true),
                                fellBackToStage: false)
        var inputs = ShotDrawing.Inputs(sources: sources)
        inputs.canvas = page
        inputs.panels = { feed.image($0, size: $1, host: $2) }
        let drawing = ShotDrawing(), context = CIContext(options: [.cacheIntermediates: false])
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1728, 1080, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &made)
        let buffer = try XCTUnwrap(made)
        func once() { context.render(drawing.picture(of: shot, inputs), to: buffer, bounds: CGRect(origin: .zero, size: page),
                                     colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) }
        once(); feed.settle(); once()
        let began = Date()
        for _ in 0..<60 { once() }
        print(String(format: "H2 cost: %.2f ms a frame at 1728x1080", Date().timeIntervalSince(began) * 1000 / 60))
    }

    private final class Recording: StageOverlayFreeSink {
        private let lock = NSLock()
        private var count = 0
        var frames: Int { lock.lock(); defer { lock.unlock() }; return count }
        func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) { lock.lock(); count += 1; lock.unlock() }
    }
}
