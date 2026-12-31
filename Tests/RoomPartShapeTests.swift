import CoreGraphics
import XCTest

/// Day 28: what shape each part wants on a screen of yours, and that Tidy up, dragging and "Describe it" hold it on
/// 16:9, 16:10, 21:9 and upright screens. Made-up rooms and displays; nothing is sent anywhere.
final class RoomPartShapeTests: XCTestCase {
    private let shapes: [CGFloat] = [16.0 / 9, 16.0 / 10, 21.0 / 9, 9.0 / 16]

    private func part(_ role: RoomLayoutRole, _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> RoomLayoutPart {
        RoomLayoutPart(id: "\(role)", role: role, rect: UnitRect(x: x, y: y, w: w, h: h))
    }

    private func wide(_ part: RoomLayoutPart, _ shape: CGFloat) -> Bool {
        part.rect.w * Double(shape) > part.rect.h * 1.005
    }

    private func apart(_ parts: [RoomLayoutPart], _ what: String) {
        for (i, a) in parts.enumerated() {
            XCTAssertTrue(a.rect.x >= -0.001 && a.rect.maxX <= 1.001 && a.rect.y >= -0.001 && a.rect.maxY <= 1.001,
                          "\(what) \(a.role) \(a.rect)")
            for b in parts.dropFirst(i + 1) {
                let across = max(a.rect.x, b.rect.x) - min(a.rect.maxX, b.rect.maxX)
                let down = max(a.rect.y, b.rect.y) - min(a.rect.maxY, b.rect.maxY)
                XCTAssertTrue(across > -0.001 || down > -0.001, "\(what) \(a.role) over \(b.role)")
            }
        }
    }

    // MARK: 1. One place says the shapes

    func testTheShapeOfEachPart() {
        for role: RoomLayoutRole in [.screen, .list, .chat, .question] {
            XCTAssertEqual(RoomPartShape.of(role, mine: true), .tall, "\(role)")
        }
        XCTAssertEqual(RoomPartShape.of(.everyone, mine: true), .grid)
        for role: RoomLayoutRole in [.me, .second, .talking] {
            XCTAssertEqual(RoomPartShape.of(role, mine: true), .picture(16.0 / 9))
        }
        // On the audience screen and the recording it stays the recorded picture.
        XCTAssertEqual(RoomPartShape.of(.screen, mine: false), .picture(16.0 / 9))
        XCTAssertGreaterThanOrEqual(RoomPartShape.share(.screen, upright: false).least * 1440, Double(RoomPartShape.leastPoints))
    }

    // MARK: 3. Tidy up and Try another

    private var roughs: [String: [RoomLayoutPart]] {
        [
            "picture": [part(.screen, 0.03, 0.18, 0.7, 0.62), part(.everyone, 0.76, 0.02, 0.22, 0.95)],
            "swapped": [part(.everyone, 0.03, 0.05, 0.5, 0.9), part(.screen, 0.56, 0.1, 0.42, 0.5)],
            "three": [part(.screen, 0.02, 0.1, 0.4, 0.4), part(.everyone, 0.44, 0.2, 0.3, 0.6), part(.chat, 0.76, 0.1, 0.22, 0.8)],
            "panels": [part(.screen, 0.02, 0.1, 0.45, 0.4), part(.chat, 0.6, 0.1, 0.3, 0.3)],
            "four": [part(.screen, 0.02, 0.1, 0.3, 0.8), part(.everyone, 0.34, 0.1, 0.3, 0.8),
                     part(.question, 0.68, 0.05, 0.3, 0.4), part(.chat, 0.68, 0.5, 0.3, 0.4)],
            "five": [part(.screen, 0.02, 0.1, 0.25, 0.8), part(.list, 0.28, 0.1, 0.2, 0.4), part(.question, 0.29, 0.55, 0.2, 0.4),
                     part(.everyone, 0.5, 0.1, 0.25, 0.8), part(.chat, 0.78, 0.1, 0.2, 0.8)],
        ]
    }

    func testEveryAnswerHoldsTheTallParts() {
        for shape in shapes {
            for (name, rough) in roughs {
                let answers = RoomLayoutTidy.answers(rough, shapes: RoomSourceShapes(), canvasShape: shape, mine: true)
                XCTAssertGreaterThanOrEqual(answers.count, name == "five" ? 1 : name == "panels" ? 2 : 3, "\(name) \(shape)")
                for (n, answer) in answers.enumerated() {
                    let what = "\(name) \(shape) \(n)"
                    apart(answer, what)
                    for part in answer where RoomPartShape.isTall(part.known, mine: true) {
                        XCTAssertFalse(wide(part, shape), "\(what) \(part.role) \(part.rect)")
                    }
                    if shape > 1 {
                        // The order from left to right is the person's, parts of one column apart.
                        let order = rough.sorted { $0.rect.x + $0.rect.w / 2 < $1.rect.x + $1.rect.w / 2 }.map(\.role)
                        for (a, left) in order.enumerated() {
                            for right in order.dropFirst(a + 1) {
                                let l = answer.first { $0.role == left }!.rect, r = answer.first { $0.role == right }!.rect
                                XCTAssertLessThanOrEqual(l.x + l.w / 2, r.x + r.w / 2 + 0.2, "\(what) \(left) \(right)")
                            }
                        }
                    }
                }
            }
        }
    }

    func testTheUsersPictureBecomesTwoColumns() {
        let answers = RoomLayoutTidy.answers(roughs["picture"]!, shapes: RoomSourceShapes(), canvasShape: 16.0 / 9, mine: true)
        let recording = answers[0].first { $0.known == .screen }!.rect, gallery = answers[0].first { $0.known == .everyone }!.rect
        XCTAssertGreaterThan(recording.h, 0.9)
        XCTAssertGreaterThan(gallery.h, 0.9)
        XCTAssertLessThan(recording.maxX, gallery.x)
        XCTAssertGreaterThan(gallery.w, recording.w)
        // The recording's own layouts are not touched by this.
        let elsewhere = RoomLayoutTidy.answers(roughs["picture"]!, shapes: RoomSourceShapes(), canvasShape: 16.0 / 9)
        XCTAssertTrue(wide(elsewhere[0].first { $0.known == .screen }!, 16.0 / 9))
    }

    func testAloneAPanelMayBeWide() {
        let one = [part(.screen, 0.3, 0.3, 0.2, 0.2)]
        let answers = RoomLayoutTidy.answers(one, shapes: RoomSourceShapes(), canvasShape: 16.0 / 9, mine: true)
        XCTAssertGreaterThan(answers[0][0].rect.w, 0.95)
    }

    // MARK: 4. Dragging, and adding

    func testAPanelArrivesAsAColumnAndHasNoShapeToGoBackTo() {
        var editing = RoomLayoutEditing(RoomOwnLayout(id: "a", name: "A"), mine: true)
        editing.add(.screen)
        XCTAssertFalse(wide(editing.draft.parts[0], 16.0 / 9))
        // Its side sticks to the screen's edge, with nothing to hold it to a shape.
        let canvas = CGSize(width: 960, height: 540)
        let frame = RoomLayoutEditing.frame(editing.draft.parts[0].rect, in: canvas)
        editing.press(CGPoint(x: frame.midX, y: frame.midY), in: canvas)
        editing.drag(by: CGSize(width: canvas.width - frame.maxX - 3, height: 0), in: canvas, snap: true)
        XCTAssertEqual(editing.draft.parts[0].rect.maxX, 1, accuracy: 0.001)
    }

    // MARK: 5. Describe it

    private static let display = RoomSpokenDisplay(identity: ScreenIdentity(uuid: "d", name: "Acme 27", vendor: 1, model: 1, serial: 1),
                                                   x: 0, width: 1920, height: 1080)

    private func say(_ sentences: [String]) -> RoomSpokenDraft.State {
        var facts = RoomChangeFacts.forBuilder()
        facts.displays = [Self.display]
        var draft = RoomSpokenDraft(base: SavedRoom(name: "Physics"), facts: facts)
        for sentence in sentences { draft.say(sentence) }
        return draft.state()
    }

    private func mine(_ state: RoomSpokenDraft.State, _ role: RoomLayoutRole) -> UnitRect? {
        state.screens[.display]?.first { $0.known == role }?.rect
    }

    func testWhatIsSaidOfMyScreen() {
        let both = say(["on my screen, the gallery", "recording and gallery"])
        XCTAssertEqual(Set((both.screens[.display] ?? []).compactMap(\.known)), [.screen, .everyone])
        XCTAssertNil(both.screens[.recording], "the panel, not the saved video")
        XCTAssertFalse(wide(both.screens[.display]!.first { $0.known == .screen }!, 16.0 / 9))

        let right = say(["recording and gallery on my screen", "put the recording on the right"])
        XCTAssertLessThan(mine(right, .everyone)!.maxX, mine(right, .screen)!.x)
        XCTAssertFalse(wide(right.screens[.display]!.first { $0.known == .screen }!, 16.0 / 9))

        let small = say(["recording and gallery on my screen", "recording small"])
        XCTAssertLessThan(mine(small, .screen)!.w, mine(both, .screen)!.w - 0.03)
        XCTAssertGreaterThanOrEqual(mine(small, .screen)!.w * 1440, 320)

        let beside = say(["on my screen, the gallery with the recording controls beside it"])
        XCTAssertEqual(Set((beside.screens[.display] ?? []).compactMap(\.known)), [.screen, .everyone])
        apart(beside.screens[.display]!, "beside")
        XCTAssertGreaterThan(mine(beside, .everyone)!.w, mine(beside, .screen)!.w)
        XCTAssertGreaterThan(mine(beside, .screen)!.h, 0.9)
    }

    func testASideSaidOfTheRecordingIsNotSaidOfWhatItIsWith() {
        let state = say(["on my screen put the recording on the right with the gallery"])
        XCTAssertGreaterThan(mine(state, .screen)!.x, mine(state, .everyone)!.x)
    }

    func testForTheAudienceItIsStillThePicture() {
        let state = say(["show the recording to the audience"])
        XCTAssertNil(state.screens[.display])
        for part in state.screens[.audience] ?? [] where part.known == .screen {
            XCTAssertGreaterThan(part.rect.w * 16 / 9, part.rect.h)
        }
    }

    func testPlacedOnEveryShapeOfScreen() {
        let asked: [[RoomSpokenPicture.Item]] = [
            [.init(role: .screen, across: .right), .init(role: .everyone)],
            [.init(role: .screen, size: .big), .init(role: .everyone), .init(role: .chat)],
            [.init(role: .screen), .init(role: .chat, across: .left)],
            [.init(role: .screen), .init(role: .everyone), .init(role: .question), .init(role: .chat)],
        ]
        for shape in shapes {
            for items in asked {
                let parts = RoomPartShape.myScreen(items, shape: shape)
                XCTAssertEqual(parts.count, items.count)
                apart(parts, "\(shape) \(items.map(\.role))")
                if shape > 1 {
                    for part in parts where RoomPartShape.isTall(part.known, mine: true) {
                        XCTAssertFalse(wide(part, shape), "\(shape) \(part.role) \(part.rect)")
                    }
                } else {
                    let top = parts.min { $0.rect.y < $1.rect.y }!
                    XCTAssertEqual(top.known, .screen)
                    XCTAssertGreaterThanOrEqual(top.rect.h, 0.5)
                }
            }
        }
    }

    func testWhatTheAssistantIsToldAndWhatIsTakenFromIt() {
        XCTAssertTrue(RoomAssistantRules.prompt.contains("On a mine screen slides is the Recording panel"))
        let room = RoomAssistantRoom(items: [.display: [.init(role: .screen, across: .right), .init(role: .everyone)]])
        XCTAssertEqual(RoomAssistantRules.message(words: "recording and gallery", room: room),
                       "Room now:\nmine slides right\nmine people\nWords: recording and gallery")
        let step = RoomBuildStep(line: "mine recording right")
        XCTAssertEqual(step, .put(.display, .init(role: .screen, across: .right)))
        XCTAssertNil(RoomBuildStep(line: "hall recording right"))
        XCTAssertTrue(step!.grounded(in: "put the recording on the right", room: room))
        XCTAssertTrue(step!.grounded(in: "recording and gallery", room: room))
    }
}
