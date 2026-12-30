//
//  RoomSpokenLayoutTests.swift
//  GreenroomTests
//
//  No layout made by talking has a hole in it or one part half over another, and changing sides is a mirror.
//

import XCTest

@MainActor final class RoomSpokenLayoutTests: XCTestCase {
    /// What is wrong with a picture: more than a strip of it left bare, or two parts over each other where neither is
    /// a small one standing in the other.
    private func faults(_ parts: [RoomLayoutPart]) -> [String] {
        guard !parts.isEmpty else { return [] }
        var found: [String] = []
        let cells = 50
        var covered = [[Bool]](repeating: [Bool](repeating: false, count: cells), count: cells)
        for part in parts {
            let r = part.rect
            for y in 0..<cells {
                for x in 0..<cells {
                    let px = (Double(x) + 0.5) / Double(cells), py = (Double(y) + 0.5) / Double(cells)
                    if px >= r.x - 0.02 && px <= r.x + r.w + 0.02 && py >= r.y - 0.03 && py <= r.y + r.h + 0.03 { covered[y][x] = true }
                }
            }
        }
        let bare = covered.joined().filter { !$0 }.count
        if Double(bare) / Double(cells * cells) > 0.08 { found.append("hole \(bare * 100 / (cells * cells)) %") }
        for (n, a) in parts.enumerated() {
            for b in parts.dropFirst(n + 1) {
                let w = min(a.rect.x + a.rect.w, b.rect.x + b.rect.w) - max(a.rect.x, b.rect.x)
                let h = min(a.rect.y + a.rect.h, b.rect.y + b.rect.h) - max(a.rect.y, b.rect.y)
                guard w > 0.01, h > 0.01 else { continue }
                let small = a.rect.w * a.rect.h < b.rect.w * b.rect.h ? a : b
                if w * h < 0.9 * small.rect.w * small.rect.h || small.rect.w * small.rect.h > 0.3 { found.append("\(a.role) over \(b.role)") }
            }
        }
        return found
    }

    private func check(_ draft: RoomSpokenDraft, _ said: String, file: StaticString = #filePath, line: UInt = #line) {
        for (screen, parts) in draft.state().screens {
            XCTAssertEqual(faults(parts), [], "\(said) \(screen.rawValue): \(parts.map { "\($0.role) \($0.rect)" })",
                           file: file, line: line)
        }
    }

    private static let pictures = [
        "The audience screen shows my screen and the chat.",
        "The audience screen shows my screen, the chat on the right and the questions.",
        "The audience screen shows my screen, the chat on the left and a cutout of me in the corner.",
        "The recording is for my screen, the chat on the right and me in the corner.",
        "The recording is for my screen, the chat on the left, the questions on the right and a cutout of my face bottom right.",
        "The audience screen has the chat on the right.",
        "The audience screen has my screen on the right and the chat on the left.",
        "The audience screen has the chat on the right and the questions on the left.",
        "The recording has my screen at the top and the chat at the bottom.",
    ]

    private static let after = [
        "Switch the sides.", "Make the chat a little bigger.", "Make the chat smaller.", "Switch the sides again.",
        "Move me to the left.", "No questions.", "No chat.", "Make my screen bigger.", "Put me in the top right corner.",
    ]

    func testNoLayoutSaidHasAHoleOrAnOverlap() {
        for picture in Self.pictures {
            var draft = RoomSpokenDraft()
            draft.say(picture)
            check(draft, picture)
            for next in Self.after {
                draft.say(next)
                check(draft, picture + " " + next)
            }
        }
    }

    /// The spoken descriptions the other tests count over, where they are on this Mac.
    func testNoSpokenDescriptionLeavesAHoleOrAnOverlap() throws {
        struct Said: Decodable { var say: String }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        var seen = 0
        for file in ["spoken/dev", "spoken/held", "n4/new", "n4/round3"] {
            guard let data = try? Data(contentsOf: root.appendingPathComponent(".context/live-describe/\(file).json")) else { continue }
            for one in try JSONDecoder().decode([Said].self, from: data) {
                var draft = RoomSpokenDraft()
                for sentence in one.say.split(whereSeparator: { ".!?".contains($0) }) {
                    draft.say(String(sentence))
                    check(draft, one.say)
                }
                seen += 1
            }
        }
        if seen == 0 { throw XCTSkip("no descriptions here") }
    }

    /// Every part keeps its size and lands where its reflection was.
    private func assertMirrored(_ before: [RoomLayoutPart], _ after: [RoomLayoutPart], _ said: String,
                                file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(before.map(\.role).sorted(), after.map(\.role).sorted(), said, file: file, line: line)
        for a in before {
            guard let b = after.first(where: { $0.role == a.role }) else { continue }
            XCTAssertEqual(b.rect.x, 1 - a.rect.x - a.rect.w, accuracy: 0.03, "\(said): \(a.role) x", file: file, line: line)
            XCTAssertEqual(b.rect.w, a.rect.w, accuracy: 0.03, "\(said): \(a.role) wide", file: file, line: line)
            XCTAssertEqual(b.rect.y, a.rect.y, accuracy: 0.03, "\(said): \(a.role) y", file: file, line: line)
            XCTAssertEqual(b.rect.h, a.rect.h, accuracy: 0.03, "\(said): \(a.role) high", file: file, line: line)
        }
    }

    private static let switched = [
        "The audience screen shows my screen and the chat on the right.",
        "The audience screen shows my screen, the chat on the right and a cutout of me in the corner.",
        "The audience screen shows my screen, the chat on the left and the questions on the right.",
        "The audience screen shows my screen, the chat on the left, the questions on the right and me in the bottom left corner.",
    ]

    func testSwitchingSidesIsAMirrorSpokenAlone() {
        for picture in Self.switched {
            var draft = RoomSpokenDraft()
            draft.say(picture)
            let before = draft.state().screens[.audience] ?? []
            draft.say("Switch the sides of the audience screen.")
            assertMirrored(before, draft.state().screens[.audience] ?? [], picture)
            check(draft, picture)
        }
    }

    /// With an assistant the move is the page\u{2019}s own; and an assistant that says the sides again, or only some of them,
    /// leaves no hole.
    func testSwitchingSidesIsAMirrorThroughAnAssistantsSteps() {
        let answers = [["hall chat left small", "hall slides right"], ["hall chat left"], ["hall slides right"]]
        for picture in Self.switched {
            var start = RoomSpokenDraft()
            start.say(picture)
            let before = start.state().screens[.audience] ?? []
            let code = start.settledByCode("switch the sides of the audience screen", over: start.state())
            XCTAssertTrue(code.all, picture)
            XCTAssertEqual(code.spots.count, before.count, picture)
            for lines in answers {
                var draft = start
                draft.holding = draft.upcoming
                let id = draft.say("Switch the sides of the audience screen.")
                for line in lines {
                    draft.take(RoomBuildStep(line: line)!, from: id, to: id, words: "switch the sides of the audience screen")
                    check(draft, picture + " " + line)
                }
                draft.finished(from: id)
                check(draft, "\(picture) \(lines)")
            }
            var alone = start
            alone.say("Switch the sides of the audience screen.")
            assertMirrored(before, alone.state().screens[.audience] ?? [], picture)
        }
    }

    func testStepsThatGiveEveryPartASideLeaveNoHole() {
        for lines in [["hall slides right", "hall chat left"], ["hall chat right"], ["video slides left", "video chat right small", "video me left bottom"],
                      ["hall chat left", "hall questions right"], ["hall slides top", "hall chat bottom"]] {
            var draft = RoomSpokenDraft()
            draft.holding = 1
            let id = draft.say("Something.")
            for line in lines { draft.take(RoomBuildStep(line: line)!, from: id, to: id, words: "something") }
            check(draft, "\(lines)")
        }
    }

    // MARK: The screens on the page

    func testEveryScreenHasRoomForItsRingAndItsNameAtAnyWindow() {
        let all = RoomLiveScreen.allCases
        for stage in [CGSize(width: 900, height: 294), CGSize(width: 900, height: 240), CGSize(width: 1180, height: 492),
                      CGSize(width: 1180, height: 420), CGSize(width: 2560, height: 1180)] {
            for n in 1...all.count {
                let cards = RoomLiveLayout.cards(Array(all.prefix(n)), in: stage)
                XCTAssertEqual(cards.count, n)
                let whole = cards.values.map { CGRect(x: $0.minX, y: $0.minY - 10, width: $0.width, height: $0.height + 10 + RoomLiveLayout.caption) }
                for (i, a) in whole.enumerated() {
                    XCTAssertGreaterThanOrEqual(a.minY, 0, "\(n) in \(stage)")
                    XCTAssertLessThanOrEqual(a.maxY, stage.height + 0.5, "\(n) in \(stage)")
                    XCTAssertTrue(a.minX >= 0 && a.maxX <= stage.width, "\(n) in \(stage)")
                    for b in whole.dropFirst(i + 1) { XCTAssertFalse(a.intersects(b), "\(n) in \(stage)") }
                }
            }
        }
    }

    func testACountDownIsNotAMoveDown() {
        var draft = RoomSpokenDraft()
        draft.say("Record my screen and chat.")
        draft.say("Count down five seconds.")
        XCTAssertNil(draft.state().question)
    }

    func testAPartWaitsForItsSideWhileItsClauseIsSpoken() {
        for waiting in ["the chat", "on the recording show me, and the chat", "Put the chat on the", "Switch the sides"] {
            XCTAssertTrue(RoomLiveModel.awaitsSide(waiting), waiting)
        }
        for ready in ["the chat on the left", "the chat,", "me in the corner", "my room has a projector", "Switch the sides of the recording"] {
            XCTAssertFalse(RoomLiveModel.awaitsSide(ready), ready)
        }
        var gather = RoomLiveGather()
        let chat: [RoomLiveScreen: [RoomLayoutPart]] = [.recording: [RoomLayoutPart(id: "chat", role: .chat, rect: UnitRect(x: 0, y: 0, w: 1, h: 1))]]
        gather.hear(chat, .naming)
        XCTAssertFalse(gather.step(RoomLiveGather.spoken + 0.1), "still waiting for the side")
        gather.hear(chat, .speaking)
        XCTAssertTrue(gather.step(RoomLiveGather.spoken + 0.01), "the clause ended")
    }
}
