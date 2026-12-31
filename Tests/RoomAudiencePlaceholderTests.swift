import CoreImage
import XCTest

/// A layout chosen for the audience screen keeps its places; what is empty has a placeholder.
final class RoomAudiencePlaceholderTests: XCTestCase {
    private func part(_ role: RoomLayoutRole, _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> RoomLayoutPart {
        RoomLayoutPart(id: role.rawValue, role: role, rect: UnitRect(x: x, y: y, w: w, h: h), shape: .rounded)
    }
    private let page = CGSize(width: 1920, height: 1080)
    private var layout: RoomOwnLayout {
        RoomOwnLayout(id: "l", name: "L", parts: [part(.screen, 0, 0, 0.7, 1), part(.talking, 0.7, 0, 0.3, 0.5),
                                                  part(.chat, 0.7, 0.5, 0.3, 0.5)])
    }

    private func step(_ view: inout RoomAudienceView, _ layout: RoomOwnLayout, screen: Bool, others: [UInt32] = [],
                      filled: Set<RoomLayoutRole> = [], now: TimeInterval) -> [ResolvedBox]? {
        var inputs = RoomAuto.Inputs()
        inputs.others = others
        inputs.screen = screen
        var sources = DirectorSources()
        sources.shareOn = screen
        return view.step(layout, inputs, sources, on: page, background: ShotStandard.background, now: now, filled: filled)?.shot.boxes
    }

    func testEveryPartKeepsItsPlaceWithNothingThere() throws {
        var view = RoomAudienceView(keepsPlaces: true)
        let only = RoomOwnLayout(id: "o", name: "O", parts: [part(.screen, 0, 0, 0.5, 1), part(.second, 0.5, 0, 0.5, 0.25),
                                                             part(.everyone, 0.5, 0.25, 0.5, 0.25), part(.question, 0.5, 0.5, 0.5, 0.25),
                                                             part(.code, 0.5, 0.75, 0.25, 0.25), part(.picture, 0.75, 0.75, 0.25, 0.25)])
        let boxes = try XCTUnwrap(step(&view, only, screen: false, now: 0))
        XCTAssertEqual(boxes.compactMap(\.picture), ["hold:screen", "hold:speaker", "hold:question",
                                                     "hold:blank", "hold:blank"])
        XCTAssertEqual(boxes[0].rect, CGRect(x: 0, y: 0, width: 960, height: 1080))
    }

    func testAShareStartsOverItsPlaceholderAndAShortDropDoesNotBlink() throws {
        var view = RoomAudienceView(keepsPlaces: true)
        func held(_ boxes: [ResolvedBox]) -> [String] { boxes.compactMap(\.picture) }
        XCTAssertEqual(held(try XCTUnwrap(step(&view, layout, screen: false, others: [7], now: 0))), ["hold:screen", "hold:chat"])
        let starting = try XCTUnwrap(step(&view, layout, screen: true, others: [7], now: 1))
        XCTAssertTrue(held(starting).contains("hold:screen"), "under it while it fades in")
        let up = try XCTUnwrap(step(&view, layout, screen: true, others: [7], now: 2))
        XCTAssertEqual(held(up), ["hold:chat"])
        XCTAssertEqual(up.first { $0.id == "own-screen" }?.rect, starting.first { $0.picture == "hold:screen" }?.rect)
        let dropped = try XCTUnwrap(step(&view, layout, screen: false, others: [7], now: 3))
        XCTAssertEqual(held(dropped), ["hold:chat"])
        XCTAssertEqual(dropped.first { $0.id == "own-screen" }?.sources, [.share])
        _ = step(&view, layout, screen: false, others: [7], now: 2 + RoomAudienceHold.seconds + 0.1)
        XCTAssertEqual(held(try XCTUnwrap(step(&view, layout, screen: false, others: [7], now: 8))), ["hold:screen", "hold:chat"])
        let said = try XCTUnwrap(step(&view, layout, screen: false, others: [7], filled: [.chat], now: 9))
        XCTAssertTrue(said.contains { $0.picture == "panel:chat" })
    }

    func testOnlyTheAudienceScreenKeepsPlaces() {
        var other = RoomAudienceView()
        XCTAssertNil(step(&other, layout, screen: false, others: [7], now: 0), "as before: it waits for a screen")
        let chat = RoomOwnLayout(id: "c", name: "C", parts: [part(.everyone, 0, 0, 1, 1)])
        let boxes = RoomStageLook.ownBoxes(chat, RoomShowing(kind: .own, layout: chat), DirectorSources())
        XCTAssertTrue(boxes.isEmpty, "a recording has no placeholder")
        XCTAssertFalse(RoomPlaceholder.nothingEmpty(layout, placed: ["screen": [], "talking": [7]], filled: []))
        XCTAssertTrue(RoomPlaceholder.nothingEmpty(layout, placed: ["screen": [], "talking": [7]], filled: [.chat]))
    }

    func testALaptopHasThePlaceholderWhereItsScreenGoes() throws {
        var view = RoomAudienceView(keepsPlaces: true)
        _ = step(&view, layout, screen: true, now: 0)
        var shot = ResolvedShot(background: ShotStandard.background, boxes: [], fellBackToStage: false)
        shot.boxes = try XCTUnwrap(step(&view, layout, screen: true, now: 1))
        let sent = RoomLaptopPictureDraw.withoutScreen(shot)
        XCTAssertEqual(sent.boxes.first?.picture, "hold:screen")
        XCTAssertEqual(sent.boxes.first?.rect, shot.boxes.first?.rect)
        XCTAssertTrue(sent.boxes.allSatisfy { $0.sources.first.map(RoomStageLook.isScreen) != true })
    }

    func testAReadyMadeSetKeepsWhatWasChosen() {
        XCTAssertEqual(RoomPlaceholder.kept([.sharedScreen, .chat], lit: []), [.sharedScreen, .chat])
        XCTAssertEqual(RoomPlaceholder.kept([.room, .chat], lit: [.room]), [.room, .chat])
        XCTAssertEqual(RoomPlaceholder.kept([.sharedScreen, .people], lit: [.people]), [.sharedScreen, .people])
        for kind in RoomPlaceholder.allCases {
            for size in [CGSize(width: 1360, height: 900), CGSize(width: 120, height: 70), CGSize(width: 8, height: 8)] {
                XCTAssertNotNil(RoomPlaceholderArt.image(kind, room: "Design weekly", size: size))
            }
        }
    }

    /// Pictures from the real drawing, for a look: PLACEHOLDER_PICTURES=1 writes them.
    @MainActor func testPictures() throws {
        let out = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".context/d30-placeholders/built")
        guard FileManager.default.fileExists(atPath: out.path) else { throw XCTSkip("no folder for pictures") }
        let context = CIContext()
        let faces = RoomFaces(ownerName: "Asha", you: .init(red: 0.8, green: 0.85, blue: 0.7),
                              guest: .init(red: 0.95, green: 0.86, blue: 0.67), ink: .init(red: 0, green: 0.1, blue: 0))
        func draw(_ name: String, _ layout: RoomOwnLayout, _ page: CGSize = CGSize(width: 1920, height: 1080),
                  screen: Bool = false, chat: Bool = false, speaker: Bool = false,
                  room: String = "Design weekly") throws {
            var view = RoomAudienceView(keepsPlaces: true)
            var inputs = RoomAuto.Inputs()
            inputs.screen = screen
            inputs.others = speaker ? [7] : []
            var sources = DirectorSources()
            sources.shareOn = screen
            sources.look = RoomLook(ground: faces.ground, deep: faces.deep, ink: faces.ink, owner: "Asha")
            if speaker { sources.faces[7] = FaceTile(initials: "PN", colour: faces.guest, ink: faces.ink) }
            var made: ResolvedShot?
            for now in [0.0, 5] {
                made = view.step(layout, inputs, sources, on: page, background: ShotStandard.background, now: now,
                                 filled: chat ? [.chat] : [])?.shot
            }
            let shot = try XCTUnwrap(made)
            var given = ShotDrawing.Inputs(sources: sources)
            given.canvas = page
            given.roomName = room
            given.names = [7: "Priya"]
            if screen {
                let slide = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: CGRect(x: 0, y: 0, width: 1600, height: 1000))
                given.pictures[.share] = CIImage(color: CIColor(red: 0, green: 0.25, blue: 0.11))
                    .cropped(to: CGRect(x: 100, y: 750, width: 900, height: 110)).composited(over: slide)
            }
            given.panels = { _, size, _ in
                RoomPanelArt.chat([RoomPanelLine(id: "1", name: "Priya", text: "Hello from Chennai", tint: .sage)], size: size)
                    .map { CIImage(cgImage: $0) }
            }
            let picture = ShotDrawing().picture(of: shot, given)
            try context.writePNGRepresentation(of: picture, to: out.appendingPathComponent(name + ".png"), format: .RGBA8,
                                               colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        }
        func p(_ role: RoomLayoutRole, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat,
               _ page: CGSize = CGSize(width: 1920, height: 1080)) -> RoomLayoutPart {
            part(role, x / page.width, y / page.height, w / page.width, h / page.height)
        }
        let two = RoomOwnLayout(name: "a", parts: [p(.screen, 24, 86, 1360, 903), p(.chat, 1408, 24, 488, 1032)])
        let three = RoomOwnLayout(name: "b", parts: [p(.screen, 24, 86, 1360, 903), p(.talking, 1408, 24, 488, 504),
                                                     p(.chat, 1408, 552, 488, 504)])
        try draw("nothing", two)
        try draw("chat", two, chat: true)
        try draw("started", two, screen: true)
        try draw("speaker", three)
        try draw("speaker-nobody", RoomOwnLayout(name: "n", parts: [p(.screen, 24, 86, 1360, 903), p(.me, 1408, 24, 488, 504),
                                                                    p(.talking, 1408, 552, 488, 504)]))
        try draw("someone-here", three, speaker: true)
        try draw("gallery-question", RoomOwnLayout(name: "g", parts: [p(.everyone, 24, 24, 1360, 1032),
                                                                      p(.question, 1408, 24, 488, 504),
                                                                      p(.code, 1408, 552, 488, 504)]))
        var cut = part(.me, 0.75, 0.6, 0.25, 0.4)
        cut.shape = LayerShape.circle.rawValue
        try draw("small-parts", RoomOwnLayout(name: "s", parts: [p(.screen, 24, 24, 360, 220), p(.talking, 408, 24, 240, 160),
                                                                 p(.chat, 672, 24, 240, 200), p(.everyone, 936, 24, 200, 120),
                                                                 p(.question, 1160, 24, 200, 100), p(.picture, 1384, 24, 120, 80),
                                                                 p(.next, 1528, 24, 110, 70), cut]))
        let tall = CGSize(width: 1080, height: 1920)
        try draw("tall", RoomOwnLayout(name: "t", parts: [p(.screen, 24, 24, 1032, 700, tall), p(.talking, 24, 748, 1032, 500, tall),
                                                          p(.chat, 24, 1272, 1032, 624, tall)]), tall)
        try draw("long-name", two, room: "Quarterly design review and planning for the whole southern region team")
    }
}
