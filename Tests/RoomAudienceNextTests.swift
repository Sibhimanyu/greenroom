import CoreImage
import CoreMedia
import CoreVideo
import XCTest

/// Next for the audience screen (plans/rooms/briefs/jan-2-audience-next.md).
final class RoomAudienceNextTests: XCTestCase {
    private typealias Choice = RoomAudienceChoice
    private let mine = RoomOwnLayout(id: "o", name: "Talk", parts: [
        RoomLayoutPart(id: "me", role: .me, rect: UnitRect(x: 0, y: 0, w: 0.5, h: 0.5), shape: .rectangle),
    ])

    private func room() -> RoomAudienceStaging { RoomAudienceStaging() }

    private func update(_ s: inout RoomAudienceStaging, live: Bool = true, layout: RoomAudienceLayout = .room,
                        picture: String? = nil, own: [RoomOwnLayout] = [], pictures: [String] = [], separate: Bool = false,
                        now: TimeInterval = 0) {
        s.update(live: live, layout: layout, picture: picture, own: own, pictures: pictures, separate: separate, now: now)
    }

    private func press(_ s: inout RoomAudienceStaging, _ choice: Choice, on layout: RoomAudienceLayout = .room,
                       picture: String? = nil, live: Bool = true) -> Choice? {
        s.press(choice, title: "x", on: s.on(layout, picture: picture), live: live)
    }

    func testOffAPressChoosesAtOnce() {
        var s = room()
        XCTAssertEqual(press(&s, Choice(layout: .auto), live: false), Choice(layout: .auto))
        XCTAssertNil(s.next.ready)
        XCTAssertFalse(s.shown(live: false).live)
    }

    func testAPressGetsItReadyAndASecondPutsItUpWithGoBackOnce() {
        var s = room()
        update(&s)
        XCTAssertNil(press(&s, Choice(layout: .auto)), "the screen is not touched")
        XCTAssertEqual(s.shown(live: true).ready, Choice(layout: .auto))
        XCTAssertEqual(press(&s, Choice(layout: .auto)), Choice(layout: .auto))
        XCTAssertNil(s.next.ready)
        update(&s, layout: .auto)
        XCTAssertTrue(s.shown(live: true).canGoBack)
        XCTAssertEqual(s.goBack(), Choice(layout: .room))
        XCTAssertNil(s.goBack())
    }

    func testSwitchToThisAndEscape() {
        var s = room()
        update(&s)
        _ = press(&s, Choice(layout: .auto))
        s.clear()
        XCTAssertNil(s.take(on: s.on(.room, picture: nil)), "Escape cleared it")
        _ = press(&s, Choice(layout: .auto))
        XCTAssertEqual(s.take(on: s.on(.room, picture: nil)), Choice(layout: .auto))
    }

    func testPressingWhatIsOnClearsNext() {
        var s = room()
        update(&s)
        _ = press(&s, Choice(layout: .auto))
        XCTAssertNil(press(&s, Choice(layout: .room)))
        XCTAssertNil(s.next.ready)
    }

    /// Blank, the web, the island, the join card: the screen changes, and Next stays.
    func testWhatChangesTheScreenAtOnceLeavesNext() {
        var s = room()
        update(&s)
        _ = press(&s, Choice(layout: .auto))
        update(&s, layout: .recording, separate: true, now: 1)
        XCTAssertEqual(s.next.ready, Choice(layout: .auto))
        update(&s, layout: .parts([]), now: 2)
        XCTAssertEqual(s.next.ready, Choice(layout: .auto), "blanked")
        update(&s, live: false, now: 3)
        XCTAssertEqual(s.next.ready, Choice(layout: .auto), "turned off: it waits for the screen")
        XCTAssertNil(s.shown(live: false).ready)
    }

    func testAPictureIsGotReadyAndTakenWithIt() {
        var show = RoomAudienceShow()
        let choice = Choice.picked("b", over: show)
        XCTAssertEqual(choice.picture, "b")
        var s = room()
        update(&s, picture: "a", pictures: ["a", "b"])
        XCTAssertNil(press(&s, choice, on: show.layout, picture: "a"))
        XCTAssertEqual(press(&s, choice, on: show.layout, picture: "a"), choice)
        RoomPictureRules.putUp(&show)
        XCTAssertEqual(Choice.picked("a", over: show).layout, show.layout, "up already: the layout stays")
    }

    func testWhatCannotBeShownGoesAfterTheWaitAndSaysWhy() {
        for (choice, line) in [(Choice(layout: .own("o")), "That layout was deleted, so nothing is next"),
                               (Choice(layout: .room, picture: "p"), "That picture was removed, so nothing is next"),
                               (Choice(layout: .recording), "There is no separate recording now, so nothing is next")] {
            var s = room()
            update(&s, own: [mine], pictures: ["p"], separate: true)
            _ = press(&s, choice)
            XCTAssertEqual(s.next.ready, choice)
            update(&s, now: 10)
            XCTAssertNotNil(s.next.blocked, line)
            XCTAssertNotNil(s.next.ready, line)
            update(&s, now: 10 + RoomNext<Choice>.wait)
            XCTAssertNil(s.next.ready, line)
            XCTAssertEqual(s.shown(live: true).gone, line)
        }
        // A share or a person that is missing is no reason: their places are kept on the screen.
        XCTAssertTrue(Choice.can(Choice(layout: .parts([.sharedScreen, .people])), own: [], pictures: [], separate: false))
    }

    func testTheEditorsSaveGetsItReadyAndNeverTakesIt() {
        var s = room()
        update(&s, own: [mine])
        XCTAssertNil(s.stage(Choice(layout: .own("o")), title: "Talk", on: s.on(.room, picture: nil), live: true))
        XCTAssertNil(s.stage(Choice(layout: .own("o")), title: "Talk", on: s.on(.room, picture: nil), live: true))
        XCTAssertEqual(s.next.ready, Choice(layout: .own("o")))
        var off = room()
        XCTAssertEqual(off.stage(Choice(layout: .own("o")), title: "Talk", on: off.on(.room, picture: nil), live: false),
                       Choice(layout: .own("o")))
    }

    func testTheLayoutOnTheScreenStaysAsItWasUntilTaken() {
        var s = room()
        update(&s, layout: .own("o"), own: [mine])
        XCTAssertTrue(s.keep(mine, title: "Talk", layout: .own("o"), picture: nil, live: true))
        XCTAssertEqual(s.held, mine)
        XCTAssertEqual(s.next.ready, Choice(layout: .own("o")))
        var changed = mine
        changed.parts = []
        XCTAssertTrue(s.keep(changed, title: "Talk", layout: .own("o"), picture: nil, live: true))
        XCTAssertEqual(s.held, mine, "the first is what the screen has")
        update(&s, layout: .own("o"), own: [changed], now: 1)
        XCTAssertEqual(s.next.ready, Choice(layout: .own("o")))
        XCTAssertEqual(s.take(on: s.on(.own("o"), picture: nil)), Choice(layout: .own("o")))
        XCTAssertNil(s.held, "the saved one is up")
        // Not the one on the screen, or no screen: nothing is kept.
        XCTAssertFalse(s.keep(mine, title: "Talk", layout: .room, picture: nil, live: true))
        XCTAssertFalse(s.keep(mine, title: "Talk", layout: .own("o"), picture: nil, live: false))
    }

    func testSomethingElseOnTheScreenLetsGoOfTheKeptOne() {
        var s = room()
        update(&s, layout: .own("o"), own: [mine])
        _ = s.keep(mine, title: "Talk", layout: .own("o"), picture: nil, live: true)
        update(&s, layout: .room, own: [mine], now: 1)
        XCTAssertNil(s.held)
        XCTAssertEqual(s.next.ready, Choice(layout: .own("o")))
    }

    /// The editor says what it is about to save over before it saves, for both screens; not from Room settings.
    func testTheEditorHoldsTheScreensBeforeItSaves() {
        var held: [String] = []
        var actions = RoomActions()
        actions.audience.keepLayout = { held.append("audience \($0.id)") }
        actions.keepRecordingLayout = { held.append("recording \($0.id)") }
        var request = RoomLayoutEditRequest(room: UUID(), layout: mine, isNew: false, fromSettings: false,
                                            place: .audience, shape: 16.0 / 9)
        request.holdScreens(actions, settings: false)
        XCTAssertEqual(held, ["audience o", "recording o"])
        held = []
        request.holdScreens(actions, settings: true)
        request = RoomLayoutEditRequest(room: UUID(), layout: mine, isNew: true, fromSettings: false,
                                        place: .audience, shape: 16.0 / 9)
        request.holdScreens(actions, settings: false)
        XCTAssertEqual(held, [])
    }

    func testTheRecordingIsGivenTheKeptOneAndNextTheSavedOne() {
        var saved = mine
        saved.parts = []
        var view = RoomViewChoice(mode: .own("o"), separate: true)
        view.layouts = [saved]
        view.held = mine
        view.next = .own("o")
        let engine = view.forProgram
        XCTAssertEqual(engine.own?.parts, mine.parts, "recorded as it was")
        XCTAssertEqual(engine.next, .own(RoomViewChoice.saved("o")))
        XCTAssertEqual(engine.layouts.first { $0.id == RoomViewChoice.saved("o") }?.parts, [])
        view.held = nil
        XCTAssertEqual(view.forProgram.own?.parts, [])
    }

    // MARK: The program

    private final class Frames: StageFrameSink, StageOverlayFreeSink {
        private let lock = NSLock()
        private var bytes = Data()
        private var times = 0
        private var size = CGSize.zero
        var picture: Data { lock.withLock { bytes } }
        var count: Int { lock.withLock { times } }
        var shape: CGSize { lock.withLock { size } }
        func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) {
            CVPixelBufferLockBaseAddress(frame, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
            var data = Data()
            if let base = CVPixelBufferGetBaseAddress(frame) {
                data = Data(bytes: base, count: CVPixelBufferGetBytesPerRow(frame) * CVPixelBufferGetHeight(frame))
            }
            let shape = CGSize(width: CVPixelBufferGetWidth(frame), height: CVPixelBufferGetHeight(frame))
            lock.withLock { bytes = data; times += 1; size = shape }
        }
    }

    private func wait(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    /// The audience screen\u{2019}s Next and the recording\u{2019}s, both at once: each its own picture, and neither the recording,
    /// the audience screen\u{2019}s picture nor what the call is sent changes by a byte.
    func testNextIsItsOwnPictureAndNeverOnAir() throws {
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
        var view = RoomViewChoice(mode: .justMe, separate: true)
        view.next = .own("two")
        view.layouts = [RoomOwnLayout(id: "two", name: "Two", parts: mine.parts)]
        program.setRoomView(view) { _ in }
        program.setRoomAudience(mine, chat: nil, join: nil)
        let recorder = Frames(), screen = Frames(), recordingNext = Frames(), audienceNext = Frames()
        program.addSink(recorder)
        program.addRoomNextSink(recordingNext)
        // The page the screen shows has the layout\u{2019}s picture, so the program makes it.
        let page = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        var content = RoomAudienceFeed.Content(key: "own:o", under: CIImage(color: .black).cropped(to: page))
        content.slots = [RoomAudienceFeed.Slot(rect: page, source: .own, square: true)]
        RoomAudienceFeed.shared.content = content
        func onScreen() -> Data {
            if let buffer = RoomAudienceFeed.shared.newestOwn { screen.stageDidRender(buffer, at: .zero) }
            return screen.picture
        }
        addTeardownBlock {
            RoomAudienceFeed.shared.content = nil
            program.stop()
            stage.stop()
        }
        stage.start(StageConfiguration(layout: StageLayout(showsContent: false, showsCamera: false), share: ShareTarget()))
        let end = Date().addingTimeInterval(10)
        while Date() < end, recorder.count == 0 || onScreen().isEmpty || recordingNext.count == 0 { wait(0.05) }
        wait(1)
        let recorded = recorder.picture, up = onScreen(), other = recordingNext.picture
        XCTAssertFalse(recorded.isEmpty)
        XCTAssertFalse(up.isEmpty)
        XCTAssertEqual(program.audienceNext.drawn, 0, "nothing in Next costs nothing")

        let listed = RoomOwnLayout(id: "n", name: "Next", parts: [
            RoomLayoutPart(id: "chat", role: .chat, rect: UnitRect(x: 0, y: 0, w: 0.4, h: 1), shape: .rectangle),
            RoomLayoutPart(id: "me", role: .me, rect: UnitRect(x: 0.4, y: 0, w: 0.6, h: 1), shape: .rectangle),
        ])
        program.audienceNext.set(.init(layout: listed, chat: nil, join: nil, roomName: "Room",
                                       page: CGSize(width: 1920, height: 1200)))
        wait(0.3)
        XCTAssertEqual(program.audienceNext.drawn, 0, "nobody looks")
        program.addAudienceNextSink(audienceNext)
        wait(0.5)
        let from = program.audienceNext.drawn, start = Date()
        wait(1)
        let pace = Double(program.audienceNext.drawn - from) / Date().timeIntervalSince(start)
        XCTAssertGreaterThan(pace, 3)
        XCTAssertLessThan(pace, 12)
        XCTAssertEqual(audienceNext.shape, CGSize(width: 576, height: 360), "the page\u{2019}s shape, no larger than Next")
        XCTAssertEqual(recorder.picture, recorded, "the recording, byte for byte")
        XCTAssertEqual(onScreen(), up, "the audience screen, byte for byte")
        XCTAssertEqual(recordingNext.picture, other, "the recording\u{2019}s Next is still its own")

        program.audienceNext.set(nil)
        wait(0.3)
        let stopped = program.audienceNext.drawn
        wait(0.5)
        XCTAssertEqual(program.audienceNext.drawn, stopped)
    }
}
