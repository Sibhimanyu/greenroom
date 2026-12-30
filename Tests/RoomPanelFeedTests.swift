import CoreImage
import XCTest

/// The chat and a question as parts of an own layout: what reaches a card, and when one is made.
final class RoomPanelFeedTests: XCTestCase {
    private func line(_ id: String, _ text: String, everyone: Bool = true, with other: String? = nil,
                      mine: Bool = false) -> RoomChatLine {
        var line = RoomChatLine(id: id, name: mine ? "You" : "Maya", text: text)
        line.toEveryone = everyone
        line.privateWith = other
        line.mine = mine
        return line
    }

    func testAPrivateLineNeverReachesACard() {
        var colours = RoomPersonColours()
        var quoting = line("5", "Yes")
        quoting.quote = "Maya: only for you"
        var quiet = line("6", "Maya joined")
        quiet.quiet = true
        let out = RoomPanelFeed.open([line("1", "hello"), line("2", "only for you", everyone: true, with: "Li"),
                                      line("3", "panel only", everyone: false), line("4", "mine", mine: true),
                                      quoting, quiet], host: "Omar", colours: &colours)
        XCTAssertEqual(out.map(\.id), ["1", "4", "5"])
        XCTAssertEqual(out.map(\.name), ["Maya", "Omar", "Maya"])
        XCTAssertFalse(out.contains { $0.text.contains("only for you") || $0.text == "panel only" })
    }

    func testACardIsMadeOnlyWhenWordsOrSizeChange() {
        let feed = RoomPanelFeed()
        let size = CGSize(width: 480, height: 600)
        func ask(_ size: CGSize = CGSize(width: 480, height: 600)) {
            _ = feed.image(.chat, size: size, host: "Omar")
            feed.settle()
        }
        feed.set(chat: [], question: nil, colours: .init())
        ask()
        XCTAssertNil(feed.image(.chat, size: size, host: "Omar"))
        XCTAssertNil(feed.image(.question, size: size, host: "Omar"))
        XCTAssertEqual(feed.drawn, 0)

        feed.set(chat: [line("1", "hello")], question: nil, colours: .init())
        XCTAssertEqual(feed.drawn, 0, "nothing is made until a part asks")
        for _ in 0..<30 { ask() }
        XCTAssertEqual(feed.drawn, 1)
        // A private line changes nothing anyone sees.
        feed.set(chat: [line("1", "hello"), line("2", "secret", everyone: false)], question: nil, colours: .init())
        ask(); ask()
        XCTAssertEqual(feed.drawn, 1)
        feed.set(chat: [line("1", "hello"), line("3", "again")], question: nil, colours: .init())
        ask(); ask()
        XCTAssertEqual(feed.drawn, 2)
        ask(CGSize(width: 960, height: 400))
        XCTAssertEqual(feed.drawn, 3)
    }

    func testAQuestionTakenDownIsGoneAtOnce() {
        let feed = RoomPanelFeed()
        let size = CGSize(width: 900, height: 300)
        feed.set(chat: [], question: .init(name: "Li", text: "Why?"), colours: .init())
        _ = feed.image(.question, size: size, host: "")
        feed.settle()
        feed.set(chat: [], question: nil, colours: .init())
        XCTAssertNil(feed.image(.question, size: size, host: ""))
        XCTAssertFalse(feed.isShowing(.question))
    }

    func testAPartWithNothingToSayIsOnlyInTheEditor() {
        let layout = RoomOwnLayout(name: "Talk", parts: [
            RoomLayoutPart(role: .chat, rect: UnitRect(x: 0, y: 0, w: 0.4, h: 1), shape: .circle),
            RoomLayoutPart(role: .question, rect: UnitRect(x: 0.5, y: 0.5, w: 0.5, h: 0.4)),
        ])
        XCTAssertEqual(layout.parts[0].drawnShape, .rounded)
        XCTAssertEqual(RoomLayoutRole.chat.shapes, [.rectangle, .rounded])
        var picture = RoomShowing(kind: .own, layout: layout)
        var sources = DirectorSources()
        sources.people = []
        let recorded = RoomStageLook.ownBoxes(layout, picture, sources)
        XCTAssertEqual(recorded.map(\.picture), ["panel:chat", "panel:question"])
        XCTAssertEqual(recorded.map(\.label), [nil, nil])
        picture.editing = true
        XCTAssertEqual(RoomStageLook.ownBoxes(layout, picture, sources).map(\.label), ["Example chat", "Example question"])
    }

    func testALayoutOfChatAloneIsNotAuto() {
        let layout = RoomOwnLayout(id: "c", name: "Chat", parts: [
            RoomLayoutPart(role: .chat, rect: UnitRect(x: 0, y: 0, w: 1, h: 1))])
        var inputs = RoomAuto.Inputs()
        inputs.mode = .own("c")
        inputs.own = layout
        var auto = RoomAuto()
        XCTAssertEqual(auto.step(inputs, now: 0).picture.kind, .own)
    }

    func testTheCardReachesTheRecordedPicture() {
        var facts = RoomFacts()
        facts.mode = .meeting
        facts.ownerCameraOn = true
        facts.faces = RoomFaces(ownerName: "Asha", you: .init(red: 0.8, green: 0.85, blue: 0.7),
                                guest: .init(red: 0.95, green: 0.86, blue: 0.67), ink: .init(red: 0, green: 0.1, blue: 0))
        var room = RoomRules.make(RoomReading(), facts)
        room.showsCameraOff = true
        var seats = EveryoneSeats()
        let sources = ProgramFreshnessRules.sources(room: room, live: .init(), seats: &seats)
        let layout = RoomOwnLayout(name: "Chat", parts: [
            RoomLayoutPart(role: .chat, rect: UnitRect(x: 0.25, y: 0.1, w: 0.5, h: 0.8), shape: .rectangle)])
        let picture = RoomShowing(kind: .own, layout: layout, placed: [layout.parts[0].id: []])
        let shot = RoomStageLook.place(picture, sources,
                                       over: ResolvedShot(background: ShotStandard.background, boxes: [], fellBackToStage: false))
        let feed = RoomPanelFeed()
        let drawing = ShotDrawing()
        var inputs = ShotDrawing.Inputs(sources: sources)
        inputs.panels = { feed.image($0, size: $1, host: $2) }
        let context = CIContext(options: [.cacheIntermediates: false])
        // A point near the card's top, above its one short line.
        func colour() -> [UInt8] {
            var pixel = [UInt8](repeating: 0, count: 4)
            context.render(drawing.picture(of: shot, inputs), toBitmap: &pixel, rowBytes: 4,
                           bounds: CGRect(x: 960, y: 900, width: 1, height: 1), format: .RGBA8,
                           colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
            return pixel
        }
        let ground = colour()
        feed.set(chat: [line("1", "secret", everyone: false)], question: nil, colours: .init())
        _ = colour(); feed.settle()
        XCTAssertEqual(colour(), ground, "a private line alone leaves the part out")
        feed.set(chat: [line("1", "hello")], question: nil, colours: .init())
        let began = Date()
        _ = colour(); feed.settle()
        let first = Date().timeIntervalSince(began)
        XCTAssertNotEqual(colour(), ground)
        let many = (0..<200).map { line("\($0)", "A message of a usual length, number \($0).") }
        feed.set(chat: many, question: nil, colours: .init())
        let start = Date()
        _ = feed.image(.chat, size: CGSize(width: 960, height: 864), host: "Asha"); feed.settle()
        let full = Date().timeIntervalSince(start)
        let asking = Date()
        for _ in 0..<1000 { _ = feed.image(.chat, size: CGSize(width: 960, height: 864), host: "Asha") }
        print(String(format: "F3 cost: first %.1f ms, full card of 200 lines %.1f ms, 1000 frames' asking %.2f ms",
                     first * 1000, full * 1000, Date().timeIntervalSince(asking) * 1000))
    }

    // MARK: The editor's examples

    /// A screen, the participants, a second speaker and a chat, with nobody and nothing real; and a question.
    private var empty: RoomOwnLayout {
        RoomOwnLayout(name: "Lesson", parts: [
            RoomLayoutPart(role: .screen, rect: UnitRect(x: 0.02, y: 0.03, w: 0.66, h: 0.62)),
            RoomLayoutPart(role: .everyone, rect: UnitRect(x: 0.02, y: 0.68, w: 0.42, h: 0.29)),
            RoomLayoutPart(role: .next, rect: UnitRect(x: 0.46, y: 0.68, w: 0.22, h: 0.29)),
            RoomLayoutPart(role: .chat, rect: UnitRect(x: 0.7, y: 0.03, w: 0.28, h: 0.62)),
            RoomLayoutPart(role: .question, rect: UnitRect(x: 0.7, y: 0.68, w: 0.28, h: 0.29)),
        ])
    }

    func testNoExampleOutsideTheEditor() {
        for role in RoomLayoutRole.allCases {
            let layout = RoomOwnLayout(name: "One", parts: [RoomLayoutPart(role: role, rect: UnitRect(x: 0, y: 0, w: 0.5, h: 0.5))])
            let boxes = RoomStageLook.ownBoxes(layout, RoomShowing(kind: .own, layout: layout), DirectorSources())
            XCTAssertFalse(boxes.contains { $0.picture?.hasPrefix("example:") == true || $0.label != nil }, role.rawValue)
        }
    }

    func testEveryRoleHasAnExampleInTheEditor() {
        for role in [RoomLayoutRole.screen, .talking, .next, .everyone, .chat, .question] {
            let part = RoomLayoutPart(role: role, rect: UnitRect(x: 0.1, y: 0.1, w: 0.4, h: 0.4))
            XCTAssertNotNil(RoomExamples.picture(of: part), role.rawValue)
        }
        XCTAssertNil(RoomExamples.picture(of: RoomLayoutPart(role: .me, rect: UnitRect(x: 0, y: 0, w: 0.3, h: 0.3))))
        XCTAssertNil(RoomExamples.picture(of: RoomLayoutPart(role: .picture, rect: UnitRect(x: 0, y: 0, w: 0.3, h: 0.3))))
    }

    /// Writes .context/tmp/n3-F3/examples.png when that folder is there.
    func testTheEditorsPictureOfAnEmptyRoom() throws {
        var facts = RoomFacts()
        facts.mode = .meeting
        facts.faces = RoomFaces(ownerName: "Host", you: .init(red: 0.81, green: 0.85, blue: 0.68),
                                guest: .init(red: 0.95, green: 0.86, blue: 0.67), ink: .init(red: 0.05, green: 0.14, blue: 0.09))
        var room = RoomRules.make(RoomReading(), facts)
        room.showsCameraOff = true
        var seats = EveryoneSeats()
        let sources = ProgramFreshnessRules.sources(room: room, live: .init(), seats: &seats)
        let layout = empty
        let shot = RoomStageLook.place(RoomShowing(kind: .own, layout: layout, editing: true), sources,
                                       over: ResolvedShot(background: ShotStandard.background, boxes: [], fellBackToStage: false))
        let feed = RoomPanelFeed()
        RoomExamples.fill(feed)
        let drawing = ShotDrawing()
        var inputs = ShotDrawing.Inputs(sources: sources)
        inputs.examples = { feed.image($0, size: $1, host: "") }
        _ = drawing.picture(of: shot, inputs); feed.settle()
        _ = drawing.picture(of: shot, inputs); feed.settle()
        XCTAssertGreaterThanOrEqual(feed.drawn, 2)
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".context/tmp/n3-F3")
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        try CIContext().writePNGRepresentation(of: drawing.picture(of: shot, inputs),
                                              to: folder.appendingPathComponent("examples.png"), format: .RGBA8,
                                              colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    }
}
