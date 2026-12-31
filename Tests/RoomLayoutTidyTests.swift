import CoreGraphics
import XCTest

/// "Tidy up": the rough arrangement read (each pattern, wobbled), kept in order, never overlapping or off the canvas,
/// readable, no two alike, round again, a new start after a change, Undo, 1 to 10 parts on wide and tall pages.
final class RoomLayoutTidyTests: XCTestCase {
    private let wide: CGFloat = 16.0 / 9
    private let tall: CGFloat = 9.0 / 16

    private func part(_ id: String, _ role: RoomLayoutRole, _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> RoomLayoutPart {
        RoomLayoutPart(id: id, role: role, rect: UnitRect(x: x, y: y, w: w, h: h))
    }

    private var patterns: [String: [RoomLayoutPart]] {
        [
            "screenAndMe": [part("s", .screen, 0.04, 0.08, 0.66, 0.8), part("m", .me, 0.74, 0.34, 0.22, 0.26)],
            "meLeft": [part("m", .me, 0.03, 0.34, 0.22, 0.26), part("s", .screen, 0.3, 0.08, 0.66, 0.8)],
            "stacked": [part("m", .me, 0.28, 0.04, 0.44, 0.44), part("t", .talking, 0.3, 0.53, 0.42, 0.42)],
            "sideBySide": [part("m", .me, 0.04, 0.28, 0.44, 0.44), part("t", .talking, 0.53, 0.3, 0.42, 0.42)],
            "four": [part("a", .me, 0.06, 0.06, 0.4, 0.4), part("b", .talking, 0.54, 0.08, 0.4, 0.4),
                     part("c", .next, 0.05, 0.55, 0.4, 0.4), part("d", .second, 0.53, 0.54, 0.4, 0.4)],
            "inset": [part("s", .screen, 0.03, 0.03, 0.94, 0.94), part("m", .me, 0.7, 0.66, 0.24, 0.26)],
            "insetTopLeft": [part("s", .screen, 0.03, 0.03, 0.94, 0.94), part("m", .me, 0.06, 0.07, 0.24, 0.26)],
            "four2": [part("s", .screen, 0.03, 0.05, 0.62, 0.7), part("m", .me, 0.72, 0.08, 0.22, 0.24),
                      part("t", .talking, 0.72, 0.4, 0.22, 0.24), part("c", .chat, 0.72, 0.68, 0.24, 0.3)],
            "chatRight": [part("s", .screen, 0.04, 0.1, 0.64, 0.75), part("c", .chat, 0.72, 0.04, 0.25, 0.9)],
            "stripBottom": [part("s", .screen, 0.15, 0.02, 0.7, 0.68), part("a", .me, 0.12, 0.74, 0.22, 0.22),
                            part("b", .talking, 0.39, 0.75, 0.22, 0.22), part("c", .next, 0.66, 0.73, 0.22, 0.22)],
        ]
    }

    private func answers(_ parts: [RoomLayoutPart], _ shape: CGFloat? = nil) -> [[RoomLayoutPart]] {
        RoomLayoutTidy.answers(parts, shapes: RoomSourceShapes(), canvasShape: shape ?? wide)
    }

    private func rect(_ parts: [RoomLayoutPart], _ id: String) -> UnitRect { parts.first { $0.id == id }!.rect }

    private func wobbled(_ parts: [RoomLayoutPart], seed: inout UInt64) -> [RoomLayoutPart] {
        func next() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 40) / Double(1 << 24) - 0.5
        }
        return parts.map {
            var p = $0
            p.rect.x = min(max(p.rect.x + next() * 0.04, 0), 1 - p.rect.w)
            p.rect.y = min(max(p.rect.y + next() * 0.04, 0), 1 - p.rect.h)
            p.rect.w = min(p.rect.w * (1 + next() * 0.04), 1 - p.rect.x)
            p.rect.h = min(p.rect.h * (1 + next() * 0.04), 1 - p.rect.y)
            return p
        }
    }

    /// A wobble of 2% each way. The rule reads a part\u{2019}s middle in thirds of the page, so there is a line it cannot
    /// be steady across: these patterns are 3% from it at the nearest, and this wobble moves a middle by 2.7% at most.
    func testAWobbleDoesNotChangeTheFirstAnswer() {
        // In the names\u{2019} order: a dictionary\u{2019}s own changes from run to run.
        for (name, parts) in patterns.sorted(by: { $0.key < $1.key }) {
            var seed: UInt64 = 7
            let clean = answers(parts)[0]
            for round in 0..<20 {
                let shaken = answers(wobbled(parts, seed: &seed))[0]
                XCTAssertTrue(RoomLayoutTidy.same(clean, shaken), "\(name) round \(round)")
            }
        }
    }

    /// The case found: the screen\u{2019}s middle at 40.2% of the page, read as \u{201c}in the middle\u{201d} and not \u{201c}left\u{201d}, so
    /// the narrower column beside a larger screen is the nearer one. The order and sides are still those meant.
    func testAScreenPastTheThirdLineGetsTheNarrowerColumn() {
        let past = [part("s", .screen, 0.0639, 0.1011, 0.6762, 0.7825), part("m", .me, 0.7170, 0.3295, 0.2216, 0.2645)]
        let made = answers(past)[0]
        XCTAssertEqual(rect(made, "s").w, 0.7583, accuracy: 0.001)
        XCTAssertEqual(rect(made, "m").w, 0.1875, accuracy: 0.001)
        XCTAssertLessThan(rect(made, "s").maxX, rect(made, "m").x)
    }

    func testTheFirstAnswerKeepsWhatWasMeant() {
        var a = answers(patterns["screenAndMe"]!)[0]
        XCTAssertLessThan(rect(a, "s").maxX, rect(a, "m").x)
        XCTAssertGreaterThan(rect(a, "s").w, rect(a, "m").w * 2)
        a = answers(patterns["meLeft"]!)[0]
        XCTAssertLessThan(rect(a, "m").maxX, rect(a, "s").x)
        a = answers(patterns["stacked"]!)[0]
        XCTAssertLessThan(rect(a, "m").maxY, rect(a, "t").y)
        XCTAssertEqual(rect(a, "m").w, rect(a, "t").w, accuracy: 0.001)
        a = answers(patterns["sideBySide"]!)[0]
        XCTAssertLessThan(rect(a, "m").maxX, rect(a, "t").x)
        XCTAssertEqual(rect(a, "m").w, rect(a, "t").w, accuracy: 0.001)
        XCTAssertEqual(rect(a, "m").y, rect(a, "t").y, accuracy: 0.001)
        a = answers(patterns["four"]!)[0]
        XCTAssertEqual(rect(a, "a").y, rect(a, "b").y, accuracy: 0.001)
        XCTAssertEqual(rect(a, "a").x, rect(a, "c").x, accuracy: 0.001)
        XCTAssertLessThan(rect(a, "a").x, rect(a, "b").x)
        XCTAssertLessThan(rect(a, "a").y, rect(a, "c").y)
        a = answers(patterns["inset"]!)[0]
        XCTAssertGreaterThan(rect(a, "s").w, 0.9)
        XCTAssertGreaterThan(rect(a, "m").x, 0.5)
        XCTAssertGreaterThan(rect(a, "m").y, 0.5)
        XCTAssertEqual(a.last?.id, "m")
        a = answers(patterns["insetTopLeft"]!)[0]
        XCTAssertLessThan(rect(a, "m").maxX, 0.5)
        XCTAssertLessThan(rect(a, "m").maxY, 0.5)
        a = answers(patterns["chatRight"]!)[0]
        XCTAssertLessThan(rect(a, "s").maxX, rect(a, "c").x)
        XCTAssertGreaterThan(rect(a, "c").h, 0.7)
        a = answers(patterns["stripBottom"]!)[0]
        for id in ["a", "b", "c"] { XCTAssertGreaterThan(rect(a, id).y, rect(a, "s").maxY) }
        XCTAssertLessThan(rect(a, "a").x, rect(a, "b").x)
        XCTAssertLessThan(rect(a, "b").x, rect(a, "c").x)
    }

    private func check(_ made: [RoomLayoutPart], _ shape: CGFloat, _ note: String) {
        let page = RoomStageLook.page(shape: Double(shape))
        let boxes = made.map { RoomStageLook.pixels($0.rect, on: page) }
        for (i, a) in boxes.enumerated() {
            XCTAssertTrue(CGRect(origin: .zero, size: page).insetBy(dx: -1, dy: -1).contains(a), "off the canvas \(note)")
            XCTAssertGreaterThanOrEqual(min(a.width, a.height), 100, "too small \(note) \(made[i].role)")
            if made[i].known == .chat { XCTAssertGreaterThanOrEqual(a.width, 419, note) }
            for (j, b) in boxes.enumerated() where j > i {
                let shared = a.intersection(b)
                if shared.isNull || shared.width < 1 || shared.height < 1 { continue }
                // Only a real inset, and it lies on top.
                XCTAssertTrue(a.insetBy(dx: -1, dy: -1).contains(b), "overlap \(note) \(made[i].role) \(made[j].role)")
            }
        }
    }

    func testOneToTenPartsOnWideAndTallPages() {
        let roles: [RoomLayoutRole] = [.screen, .me, .talking, .chat, .next, .second, .question, .everyone, .picture, .code]
        for shape in [wide, tall, CGFloat(4.0 / 3), CGFloat(21.0 / 9)] {
            for count in 1...10 {
                let parts = (0..<count).map {
                    part("p\($0)", roles[$0], Double($0 % 4) * 0.22, Double($0 / 4) * 0.3, 0.3, 0.3)
                }
                let found = answers(parts, shape)
                XCTAssertFalse(found.isEmpty, "\(count) at \(shape)")
                XCTAssertLessThanOrEqual(found.count, RoomLayoutTidy.most)
                for (at, made) in found.enumerated() {
                    XCTAssertEqual(Set(made.map(\.id)), Set(parts.map(\.id)))
                    check(made, shape, "\(count) parts, shape \(shape), answer \(at)")
                    for other in found[..<at] { XCTAssertFalse(RoomLayoutTidy.same(made, other), "double") }
                }
            }
        }
    }

    func testPicturesKeepTheirOwnShapeAndNothingElseChanges() {
        var shapes = RoomSourceShapes()
        shapes.camera = 9.0 / 16
        var parts = patterns["screenAndMe"]!
        parts[1].shape = LayerShape.circle.rawValue
        parts.append(part("t", .me, 0.1, 0.1, 0.2, 0.4))
        parts[2].id = "t"
        parts[2].shape = LayerShape.rounded.rawValue
        for made in RoomLayoutTidy.answers(parts, shapes: shapes, canvasShape: wide) {
            for one in made {
                let was = parts.first { $0.id == one.id }!
                XCTAssertEqual(one.role, was.role)
                XCTAssertEqual(one.shape, was.shape)
                XCTAssertEqual(one.whole, was.whole)
            }
            XCTAssertEqual(RoomLayoutShape.ofBox(rect(made, "m"), canvasShape: wide), 1, accuracy: 0.01)
            XCTAssertEqual(RoomLayoutShape.ofBox(rect(made, "t"), canvasShape: wide), 9.0 / 16, accuracy: 0.01)
        }
    }

    func testAPartOfANewerBuildStaysWhereItIs() {
        var odd = part("x", .me, 0.1, 0.1, 0.2, 0.2)
        odd.role = "hologram"
        for made in answers(patterns["screenAndMe"]! + [odd]) {
            XCTAssertTrue(made.contains(odd))
        }
    }

    func testPressesGoRoundAndAChangeStartsAgain() {
        let rough = patterns["four2"]!
        func press(_ parts: [RoomLayoutPart], _ round: RoomTidyRound?) -> (parts: [RoomLayoutPart], round: RoomTidyRound) {
            RoomLayoutTidy.press(parts, round: round, shapes: RoomSourceShapes(), canvasShape: wide)!
        }
        var now = press(rough, nil)
        let first = now.parts, count = now.round.answers.count
        XCTAssertGreaterThan(count, 3)
        for _ in 1..<count {
            let next = press(now.parts, now.round)
            XCTAssertFalse(RoomLayoutTidy.same(next.parts, now.parts))
            now = next
        }
        XCTAssertTrue(RoomLayoutTidy.same(press(now.parts, now.round).parts, first))
        // Back to the rough one (Undo): the same round, from the start.
        XCTAssertTrue(RoomLayoutTidy.same(press(rough, now.round).parts, first))
        var moved = first
        moved[0].rect.x += 0.05
        XCTAssertEqual(press(moved, now.round).round.rough, moved)
        // Tidy already: straight to another.
        XCTAssertFalse(RoomLayoutTidy.same(press(first, nil).parts, first))
    }

    func testUndoGoesBackOnePress() {
        var e = RoomLayoutEditing(RoomOwnLayout(name: "My talk", parts: patterns["screenAndMe"]!))
        let rough = e.draft.parts
        e.tidy(RoomSourceShapes(), canvasShape: wide)
        let first = e.draft.parts
        e.tidy(RoomSourceShapes(), canvasShape: wide)
        XCTAssertFalse(RoomLayoutTidy.same(e.draft.parts, first))
        e.undo()
        XCTAssertEqual(e.draft.parts, first)
        e.undo()
        XCTAssertEqual(e.draft.parts, rough)
        e.tidy(RoomSourceShapes(), canvasShape: wide)
        XCTAssertEqual(e.draft.parts, first)
    }

    func testTheButtonIsThereOnlyWithSomethingToDo() {
        func offers(_ parts: [RoomLayoutPart]) -> Bool {
            RoomLayoutTidy.offers(parts, shapes: RoomSourceShapes(), canvasShape: wide)
        }
        XCTAssertFalse(offers([]))
        XCTAssertFalse(offers([part("m", .me, 0, 0, 1, 1)]))
        XCTAssertTrue(offers([part("m", .me, 0.1, 0.1, 0.3, 0.3)]))
        XCTAssertTrue(offers(patterns["screenAndMe"]!))
    }

    func testTKeyTidies() {
        XCTAssertEqual(RoomLayoutKey.of(code: 17, command: false, shift: false), .tidy)
        XCTAssertNil(RoomLayoutKey.of(code: 17, command: true, shift: false))
    }

    func testASmallOneLyingOverACornerIsAnInsetAndTheScreenStaysLargest() {
        let parts = [part("s", .screen, 0.1, 0.05, 0.8, 0.8), part("m", .me, 0.05, 0.6, 0.19, 0.34)]
        let found = answers(parts)
        XCTAssertLessThan(rect(found[0], "m").maxX, 0.5)
        XCTAssertGreaterThan(rect(found[0], "m").y, 0.5)
        XCTAssertGreaterThan(rect(found[0], "s").w, 0.9)
        for made in found {
            XCTAssertGreaterThanOrEqual(rect(made, "s").w * rect(made, "s").h, rect(made, "m").w * rect(made, "m").h * 0.89)
        }
    }

    func testEightPartsAreQuick() {
        let roles: [RoomLayoutRole] = [.screen, .me, .talking, .chat, .next, .second, .question, .everyone]
        let parts = roles.enumerated().map { part("p\($0.offset)", $0.element, Double($0.offset % 3) * 0.3, Double($0.offset / 3) * 0.3, 0.28, 0.28) }
        let start = Date()
        for _ in 0..<10 { _ = answers(parts) }
        let each = Date().timeIntervalSince(start) / 10
        print("tidy of 8 parts: \(each * 1000) ms")
        // An unoptimised test build; the app's is several times quicker.
        XCTAssertLessThan(each, 0.05)
    }
}
