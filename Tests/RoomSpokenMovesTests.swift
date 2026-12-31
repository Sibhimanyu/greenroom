import XCTest

/// Moving, sizing and swapping by voice (plans/rooms/briefs/day-27-live-describe.md): what each phrase is read as.
/// The first list was read while the words were written; the second was written afterwards and nothing was changed
/// for it. Both were written by the same author, so neither says how other people talk. A wrong reading counts twice;
/// asking which is meant counts once.
final class RoomSpokenMovesTests: XCTestCase {
    private static func part(_ role: RoomLayoutRole, _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> RoomLayoutPart {
        RoomLayoutPart(id: "test.\(role.rawValue)", role: role, rect: UnitRect(x: x, y: y, w: w, h: h))
    }

    private static let screens: [RoomLiveScreen: [RoomLayoutPart]] = [
        .recording: [part(.screen, 0.01, 0.03, 0.48, 0.95), part(.chat, 0.51, 0.03, 0.48, 0.95), part(.me, 0.77, 0.75, 0.22, 0.22)],
        .audience: [part(.screen, 0.01, 0.03, 0.68, 0.95), part(.chat, 0.71, 0.03, 0.27, 0.95)],
    ]

    /// What the phrase is said after.
    private enum After { case me, chat, nudged, pointing, both }

    private func context(_ after: After) -> RoomNudgeContext {
        var c = RoomNudgeContext(screens: Self.screens, lastScreens: [.recording])
        switch after {
        case .me: c.lastRole = .me
        case .chat: c.lastRole = .chat
        case .nudged:
            c.lastRole = .me
            c.lastNudge = [.move(.recording, .me, .left, 0.1)]
        case .pointing:
            c.lastRole = .chat
            c.pointed = RoomLiveSpot(screen: .audience, role: .screen)
        case .both:
            c.lastRole = .chat
            c.lastScreens = [.recording, .audience]
        }
        return c
    }

    private func read(_ phrase: String, _ after: After) -> String {
        switch RoomNudgeWords.read(phrase, context: context(after)) {
        case nil: return "-"
        case .nothing: return "nothing"
        case .ask: return "ask"
        case .commands(let commands): return commands.map(\.line).joined(separator: "; ")
        }
    }

    private typealias Case = (String, After, String)

    private let seen: [Case] = [
        ("Move me to the left", .me, "move recording me left"),
        ("Move me a bit to the left", .me, "move recording me left little"),
        ("Move me a lot to the right", .me, "move recording me right lot"),
        ("Move me up a little", .me, "move recording me up little"),
        ("Move the chat down", .me, "move recording chat down"),
        ("Make the chat bigger", .me, "size recording chat bigger"),
        ("Make the chat a bit smaller", .me, "size recording chat smaller little"),
        ("Make my face much bigger", .chat, "size recording me bigger lot"),
        ("The chat is too big", .me, "size recording chat smaller"),
        ("The chat is too small", .me, "size recording chat bigger"),
        ("Make it bigger", .me, "size recording me bigger"),
        ("Make it smaller", .chat, "size recording chat smaller"),
        ("Make this bigger", .pointing, "size audience screen bigger"),
        ("Make that smaller", .pointing, "size audience screen smaller"),
        ("Swap the screen and the chat", .me, "swap recording screen chat"),
        ("Switch the sides", .me, "mirror recording"),
        ("Switch the sides on the audience screen", .me, "mirror audience"),
        ("Put me in the top left", .me, "place recording me topLeft"),
        ("Put the chat on the left", .me, "place recording chat left"),
        ("Make my camera a circle", .chat, "shape recording me circle"),
        ("Bring the chat to the front", .me, "front recording chat"),
        ("Make the screen full screen", .me, "place recording screen full"),
        ("Make the chat bigger on both", .me, "size recording chat bigger; size audience chat bigger"),
        ("Make the chat bigger", .both, "ask"),
        ("Switch the sides", .both, "ask"),
        ("More", .nudged, "move recording me left"),
        ("A bit more", .nudged, "move recording me left"),
        ("Too much", .nudged, "move recording me right little"),
        ("Perfect", .nudged, "nothing"),
        ("Undo that", .me, "undo"),
        ("No, take that away", .me, "undo"),
    ]

    private let held: [Case] = [
        ("Shift me over to the right a touch", .me, "move recording me right little"),
        ("Can you nudge my camera up", .chat, "move recording me up"),
        ("Slide the chat to the left a little", .me, "move recording chat left little"),
        ("I want my face lower", .chat, "move recording me down"),
        ("Higher", .me, "move recording me up"),
        ("Bring me down a fraction", .me, "move recording me down little"),
        ("The messages could be wider", .me, "size recording chat bigger"),
        ("Shrink the messages slightly", .me, "size recording chat smaller little"),
        ("Give the slides more room", .me, "size recording screen bigger"),
        ("I'd like the cutout way smaller", .chat, "size recording me smaller lot"),
        ("That needs to be larger", .pointing, "size audience screen bigger"),
        ("Bigger", .me, "size recording me bigger"),
        ("A tiny bit smaller", .chat, "size recording chat smaller little"),
        ("Grow the shared screen", .me, "size recording screen bigger"),
        ("Exchange the chat and the slides", .me, "swap recording chat screen"),
        ("Flip it", .me, "mirror recording"),
        ("Chat on the other side please, switch them round", .me, "mirror recording"),
        ("Stick my face in the bottom left corner", .chat, "place recording me bottomLeft"),
        ("Centre me in the middle", .chat, "place recording me middle"),
        ("The slides should fill the picture", .me, "place recording screen full"),
        ("Make me round", .chat, "shape recording me circle"),
        ("Square off my video", .chat, "shape recording me square"),
        ("Make the audience chat bigger", .me, "size audience chat bigger"),
        ("The left one bigger", .me, "size recording screen bigger"),
        ("Again", .nudged, "move recording me left"),
        ("Keep going", .nudged, "move recording me left"),
        ("Back a bit", .nudged, "move recording me right little"),
        ("That's good", .nudged, "nothing"),
        ("Put it back", .me, "undo"),
        ("Actually, go back", .me, "undo"),
        ("Questions can stay off", .me, "-"),
        ("I teach on Thursdays", .me, "-"),
    ]

    private func score(_ cases: [Case]) -> (right: Int, wrong: [String], asked: [String]) {
        var right = 0, wrong: [String] = [], asked: [String] = []
        for (phrase, after, wanted) in cases {
            let got = read(phrase, after)
            if got == wanted { right += 1 }
            else if got == "ask" { asked.append(phrase) }
            else { wrong.append("\(phrase) -> \(got)") }
        }
        return (right, wrong, asked)
    }

    private func report(_ name: String, _ cases: [Case]) -> (right: Int, wrong: [String], asked: [String]) {
        let s = score(cases)
        let points = s.right - 2 * s.wrong.count - s.asked.count
        print("SPOKEN \(name): \(cases.count) phrases, right \(s.right), wrong \(s.wrong.count), asked \(s.asked.count), points \(points)")
        for line in s.wrong { print("SPOKEN   wrong: \(line)") }
        for line in s.asked { print("SPOKEN   asked: \(line)") }
        return s
    }

    func testThePhrasesTheWordsWereWrittenWith() {
        XCTAssertEqual(report("seen", seen).wrong + report("seen", seen).asked, [])
    }

    /// Measured, not tuned: the floor is what it did the day it was written.
    func testThePhrasesHeldBack() {
        let s = report("held", held)
        XCTAssertGreaterThanOrEqual(s.right * 10, held.count * 5, s.wrong.joined(separator: "; "))
    }

    func testEveryCommandReadsBackFromItsLine() {
        for command in (seen + held).flatMap({ $0.2.components(separatedBy: "; ") }) where !["ask", "-", "nothing"].contains(command) {
            XCTAssertEqual(RoomSpokenCommand.parse(command)?.line, command)
        }
        for line in ["", "move recording me", "size recording me huge", "delete recording", "countdown 900"] {
            XCTAssertNil(RoomSpokenCommand.parse(line), line)
        }
    }

    // MARK: The layout

    private func moved(_ command: String, _ screen: RoomLiveScreen) -> [RoomLayoutPart] {
        RoomLiveMoves.apply(RoomSpokenCommand.parse(command)!, to: Self.screens[screen]!)!
    }

    func testEveryMoveStaysInsideThePicture() {
        for command in ["move recording me right lot", "move recording me down lot", "size recording me bigger lot",
                        "size recording chat bigger lot", "place recording me topLeft", "mirror recording",
                        "size recording screen smaller lot"] {
            var parts = Self.screens[.recording]!
            for _ in 0..<12 { parts = RoomLiveMoves.apply(RoomSpokenCommand.parse(command)!, to: parts)! }
            for part in parts {
                XCTAssertGreaterThanOrEqual(part.rect.x, -0.001, "\(command) \(part.role)")
                XCTAssertGreaterThanOrEqual(part.rect.y, -0.001, "\(command) \(part.role)")
                XCTAssertLessThanOrEqual(part.rect.x + part.rect.w, 1.001, "\(command) \(part.role)")
                XCTAssertLessThanOrEqual(part.rect.y + part.rect.h, 1.001, "\(command) \(part.role)")
                XCTAssertGreaterThan(part.rect.w, 0.05, "\(command) \(part.role)")
            }
        }
    }

    func testAWiderColumnTakesFromItsNeighbourAndKeepsTheGap() {
        let now = Self.screens[.audience]!, made = moved("size audience chat bigger", .audience)
        let gap = { (p: [RoomLayoutPart]) in p[1].rect.x - (p[0].rect.x + p[0].rect.w) }
        XCTAssertGreaterThan(made[1].rect.w, now[1].rect.w)
        XCTAssertLessThan(made[0].rect.w, now[0].rect.w)
        XCTAssertEqual(gap(made), gap(now), accuracy: 0.002)
    }

    func testMirroringTwiceIsWhereItWas() {
        let twice = RoomLiveMoves.apply(.mirror(.recording), to: moved("mirror recording", .recording))!
        for (a, b) in zip(twice, Self.screens[.recording]!) {
            XCTAssertEqual(a.rect.x, b.rect.x, accuracy: 0.001)
            XCTAssertEqual(a.rect.w, b.rect.w, accuracy: 0.001)
        }
    }
}
