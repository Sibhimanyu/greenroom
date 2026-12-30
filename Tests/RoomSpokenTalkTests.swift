import XCTest

/// "Describe it" as people talk: with fillers, fragments and "all that was for the audience screen". One saying word
/// for word as it was heard by a real microphone, whole and word by word. Then, where the files are there, the counts
/// over descriptions somebody else wrote (.context/live-describe/spoken/): a measure, not a pass.
final class RoomSpokenTalkTests: XCTestCase {
    private let heard = "Okay, so I want to make um, a room where the audience screen has the chat, um, and... Um, the chat should only "
        + "be to the right side. Uh, little small. The rest of the screen should be taken up by the screen chair that I am "
        + "sharing. Um, and my cutout should be placed on the right bottom. All of what I just said is for the audience group. "
        + "Audience screen."

    private static func sentences(_ text: String) -> [String] {
        text.replacingOccurrences(of: "(?<=[.?!])(?<!\\.\\.\\.) +", with: "\n", options: .regularExpression)
            .components(separatedBy: "\n")
    }

    private func whole(_ text: String) -> RoomSpokenDraft {
        var draft = RoomSpokenDraft()
        for sentence in Self.sentences(text) { draft.say(sentence) }
        return draft
    }

    /// Each word arrives as the hearing would give it: the sentence so far, then the sentence settled.
    private func byWord(_ text: String) -> RoomSpokenDraft {
        var draft = RoomSpokenDraft()
        for sentence in Self.sentences(text) {
            var so: [Substring] = []
            for word in sentence.split(separator: " ") {
                so.append(word)
                draft.partial = so.joined(separator: " ")
                _ = draft.state()
            }
            draft.say(sentence)
        }
        return draft
    }

    private func check(_ draft: RoomSpokenDraft, file: StaticString = #filePath, line: UInt = #line) throws {
        let state = draft.state()
        XCTAssertNil(state.screens[.recording], "no recording layout from any of it", file: file, line: line)
        let parts = try XCTUnwrap(state.screens[.audience], file: file, line: line)
        XCTAssertEqual(Set(parts.compactMap(\.known)), [.chat, .screen, .me], file: file, line: line)
        let by = { (role: RoomLayoutRole) in try XCTUnwrap(parts.first { $0.known == role }, file: file, line: line) }
        let chat = try by(.chat), screen = try by(.screen), me = try by(.me)
        XCTAssertLessThan(chat.rect.w, 0.25, "a narrow column", file: file, line: line)
        XCTAssertGreaterThan(chat.rect.x, 0.7, "on the right", file: file, line: line)
        XCTAssertGreaterThan(screen.rect.w, 0.7, "the screen has the rest", file: file, line: line)
        XCTAssertLessThan(screen.rect.maxX, chat.rect.x, file: file, line: line)
        XCTAssertEqual(me.drawnShape, .cutout, file: file, line: line)
        XCTAssertGreaterThan(me.rect.x, 0.4, file: file, line: line)
        XCTAssertGreaterThan(me.rect.maxY, 0.9, "at the bottom", file: file, line: line)
        XCTAssertLessThanOrEqual(me.rect.maxX, screen.rect.maxX + 0.001, "clear of the chat", file: file, line: line)
        XCTAssertTrue(draft.changes.contains(.shareOnOpen(true)), file: file, line: line)
        XCTAssertNil(state.notice, file: file, line: line)
    }

    func testWhatWasSaidWholeSentenceBySentence() throws { try check(whole(heard)) }

    func testWhatWasSaidWordByWordEndsInTheSameRoom() throws {
        let spoken = byWord(heard)
        try check(spoken)
        XCTAssertEqual(spoken.state().screens, whole(heard).state().screens)
        XCTAssertEqual(spoken.changes, whole(heard).changes)
    }

    func testAsOneRunOfWords() throws {
        var draft = RoomSpokenDraft()
        draft.say(heard)
        try check(draft)
    }

    func testAMoveAfterADescriptionIsKeptWhenMoreIsSaid() throws {
        var draft = whole(heard)
        draft.say("Move me to the left.")
        let moved = try XCTUnwrap(draft.state().screens[.audience]?.first { $0.known == .me }).rect
        draft.say("Put the questions on the left.")
        let after = try XCTUnwrap(draft.state().screens[.audience])
        XCTAssertTrue(after.contains { $0.known == .question })
        XCTAssertLessThan(try XCTUnwrap(after.first { $0.known == .me }).rect.x, 0.75)
        XCTAssertGreaterThan(moved.x, 0)
        draft.say("Undo that.")
        XCTAssertFalse(try XCTUnwrap(draft.state().screens[.audience]).contains { $0.known == .question })
    }

    func testALaterSentenceCorrectsAnEarlierOne() throws {
        var draft = whole("The audience screen has my slides. The chat on the right.")
        draft.say("No wait, the chat on the left.")
        XCTAssertLessThan(try XCTUnwrap(draft.state().screens[.audience]?.first { $0.known == .chat }).rect.x, 0.2)
        draft.say("No chat.")
        XCTAssertEqual(draft.state().screens[.audience]?.compactMap(\.known), [.screen])
    }

    func testAPartNamedWithNothingComingOfItIsSaid() {
        let state = whole("The chat should sparkle.").state()
        XCTAssertEqual(state.notice?.hasPrefix("I didn\u{2019}t get: "), state.screens.isEmpty)
    }

    func testTheWordsMisheard() {
        XCTAssertEqual(RoomSpokenPicture.repaired("Um, the screen chair, uh, on the audience group"),
                       "the screen share, on the audience screen")
        XCTAssertEqual(RoomSpokenPicture.repaired("My cut out right bottom."), "my cutout bottom right")
    }

    // MARK: Counts

    struct Wanted: Decodable {
        struct Place: Decodable { var `where`: String?; var size: String? }
        var say: String
        var audience: [String: Place]?
        var recording: [String: Place]?
        var share: Bool?
        var ask: Bool?
    }

    static let roles: [String: RoomLayoutRole] = ["screen": .screen, "chat": .chat, "questions": .question,
                                                          "me": .me, "everyone": .everyone,
                                                          "code": .code, "talking": .talking, "picture": .picture]

    /// What is wrong with a picture, else nothing.
    func wrong(_ wanted: [String: Wanted.Place]?, _ parts: [RoomLayoutPart]?) -> [String] {
        guard let wanted else { return parts.map { ["shown unasked: \($0.compactMap(\.known).map(\.rawValue))"] } ?? [] }
        guard let parts else { return ["missing"] }
        var out: [String] = []
        let got = Set(parts.compactMap(\.known)), asked = Set(wanted.keys.compactMap { Self.roles[$0] })
        if got != asked { out.append("parts \(got.map(\.rawValue).sorted()) for \(asked.map(\.rawValue).sorted())") }
        for (name, place) in wanted {
            guard let part = parts.first(where: { $0.known == Self.roles[name] }) else { continue }
            let r = part.rect, x = r.x + r.w / 2, y = r.y + r.h / 2, at = place.where ?? ""
            if at.hasSuffix("left") && x >= 0.45 || at.hasSuffix("right") && x <= 0.55 || at.hasPrefix("top") && y >= 0.45
                || at.hasPrefix("bottom") && y <= 0.55 || at == "middle" && abs(x - 0.5) > 0.15
                || at == "rest" && parts.contains(where: { $0.known != part.known && $0.rect.w * $0.rect.h > r.w * r.h }) {
                out.append("\(name) not \(at)")
            }
            if place.size == "small" && min(r.w, r.h) > 0.3 || place.size == "big" && r.w < 0.35 { out.append("\(name) not \(place.size ?? "")") }
        }
        return out
    }

    private func count(_ name: String) throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".context/live-describe/spoken/\(name).json")
        guard let data = try? Data(contentsOf: file) else { throw XCTSkip("no \(name).json here") }
        let cases = try JSONDecoder().decode([Wanted].self, from: data)
        var right = 0
        for (n, one) in cases.enumerated() {
            var draft = RoomSpokenDraft()
            for sentence in Self.sentences(one.say) { draft.say(sentence) }
            let state = draft.state()
            var bad = wrong(one.audience, state.screens[.audience]).map { "audience " + $0 }
                + wrong(one.recording, state.screens[.recording]).map { "recording " + $0 }
            if one.share == true && !draft.changes.contains(.shareOnOpen(true)) { bad.append("share not on") }
            if bad.isEmpty { right += 1 }
            else if name == "dev" { print("TALK dev \(n + 1): \(bad.joined(separator: "; "))\nTALK     \(one.say)") }
        }
        print("TALK \(name): \(right) of \(cases.count) wholly right")
    }

    /// The same counts with an assistant\u{2019}s recorded answers (`.build/tmp/n4/bench.py`) taken as steps over the
    /// words, as the page takes them. Nothing is called. Only counts are printed for the sets kept apart.
    func testCountsOfRecordedAnswers() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let base = root.appendingPathComponent(".build/tmp/n4/out")
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: base.path)) ?? []).filter { $0.hasSuffix(".jsonl") }
        try XCTSkipIf(files.isEmpty, "no recorded answers")
        struct Answer: Decodable { var id: String; var lines: [String] }
        func answers(_ file: String) throws -> [Answer] {
            try String(contentsOf: base.appendingPathComponent(file), encoding: .utf8).split(separator: "\n")
                .map { try JSONDecoder().decode(Answer.self, from: Data($0.utf8)) }
        }
        func steps(_ lines: [String], _ say: String) -> [RoomBuildStep] {
            lines.compactMap(RoomBuildStep.init(line:)).filter { $0.grounded(in: say, room: .init()) }
        }
        /// The first voice\u{2019}s draft, and then the second\u{2019}s check over it, as the page does both.
        func made(_ say: String, _ lines: [String], _ check: [String]?) -> (first: RoomSpokenDraft, settled: RoomSpokenDraft) {
            var draft = RoomSpokenDraft()
            draft.holding = 1
            var last = 1
            for sentence in Self.sentences(say) { last = draft.say(sentence) }
            for step in steps(lines, say) { draft.take(step, from: 1, to: last, words: say) }
            draft.finished(from: 1)
            var after = draft
            let second = steps(check ?? [], say)
            if !second.isEmpty { after.checked(second, from: 1, to: last, words: say) }
            draft.holding = nil
            after.holding = nil
            return (draft, after)
        }
        /// Parts that came, went or moved between the two.
        func moved(_ a: RoomSpokenDraft, _ b: RoomSpokenDraft) -> Int {
            func places(_ draft: RoomSpokenDraft) -> Set<String> {
                Set(draft.state().screens.flatMap { screen, parts in
                    parts.map { "\(screen) \($0.role) \($0.rect.x) \($0.rect.y) \($0.rect.w) \($0.rect.h) \($0.shape)" }
                })
            }
            func names(_ set: Set<String>) -> Set<String> { Set(set.map { $0.split(separator: " ").prefix(2).joined(separator: " ") }) }
            return names(places(a).symmetricDifference(places(b))).count
        }
        /// Run name "haiku-held" or "haiku+luna-held": the first voice\u{2019}s file, checked by the second\u{2019}s.
        var runs = files.sorted().map { (name: String($0.dropLast(6)), first: $0, second: nil as String?) }
        for (first, others) in [("haiku", ["luna", "think", "json"]), ("ollama_gemma4_latest", ["ollama_gemma4_latest_self"])] {
            for file in files where file.hasPrefix(first + "-") {
                for other in others {
                    let second = file.replacingOccurrences(of: first + "-", with: "\(other)-")
                    guard files.contains(second) else { continue }
                    runs.append((file.dropLast(6).replacingOccurrences(of: first + "-", with: "\(first)+\(other)-"), file, second))
                }
            }
        }
        for run in runs {
            guard let set = run.name.split(separator: "-").last.map(String.init) else { continue }
            let firsts = try answers(run.first)
            let seconds = try run.second.map(answers) ?? []
            func check(_ id: String) -> [String]? { seconds.first { $0.id == id }?.lines }
            if ["dev", "held", "new", "round3"].contains(set) {
                let path = ["new", "round3"].contains(set) ? ".context/live-describe/n4/\(set).json" : ".context/live-describe/spoken/\(set).json"
                let cases = try JSONDecoder().decode([Wanted].self, from: Data(contentsOf: root.appendingPathComponent(path)))
                var right = 0, extra = 0, most = 0, out = "", changed = 0, spoilt = 0
                for answer in firsts {
                    let one = cases[Int(answer.id)! - 1]
                    let both = made(one.say, answer.lines, check(answer.id))
                    let draft = run.second == nil ? both.first : both.settled, state = draft.state()
                    var bad = wrong(one.audience, state.screens[.audience]).map { "audience " + $0 }
                        + wrong(one.recording, state.screens[.recording]).map { "recording " + $0 }
                    if one.share == true && !draft.changes.contains(.shareOnOpen(true)) { bad.append("share not on") }
                    if let ask = one.ask, !draft.changes.contains(.questions(ask)) { bad.append("ask not \(ask)") }
                    let count = moved(both.first, both.settled)
                    extra += count
                    most = max(most, count)
                    if count > 0 {
                        changed += 1
                        let before = both.first.state()
                        if !bad.isEmpty, wrong(one.audience, before.screens[.audience]).isEmpty,
                           wrong(one.recording, before.screens[.recording]).isEmpty { spoilt += 1 }
                    }
                    if bad.isEmpty { right += 1 }
                    else { out += "\(answer.id): \(bad.joined(separator: "; "))\n  SAID \(one.say)\n  GOT \(answer.lines.joined(separator: " ; "))\n" }
                }
                print("TALK \(run.name): \(right) of \(firsts.count) wholly right; parts moved by the check \(extra), most \(most); changed \(changed), of them spoilt \(spoilt)")
                try out.write(to: base.appendingPathComponent(run.name + ".miss"), atomically: true, encoding: .utf8)
            } else {
                let path = set == "third" ? ".context/live-describe/n4/third.tsv" : ".context/d27-describe/\(set).tsv"
                let rows = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8).split(separator: "\n")
                    .map { $0.components(separatedBy: "\t") }
                var out = "", extra = 0, most = 0
                for answer in firsts {
                    guard let row = rows.first(where: { $0[0] == answer.id }) else { continue }
                    let both = made(row[1], answer.lines, check(answer.id))
                    let count = moved(both.first, both.settled)
                    extra += count
                    most = max(most, count)
                    out += "OUT\t\(answer.id)\t\(Self.score((run.second == nil ? both.first : both.settled).state()))\n"
                }
                print("TALK \(run.name): parts moved by the check \(extra), most \(most)")
                try out.write(to: base.appendingPathComponent(run.name + ".out"), atomically: true, encoding: .utf8)
            }
        }
    }

    /// The four answers `.context/d27-describe/score.py` compares, from the room as it ends.
    private static func score(_ state: RoomSpokenDraft.State) -> String {
        let setup = state.now.room.setup ?? RoomSetup()
        func words(_ parts: [RoomLayoutPart]) -> String {
            parts.compactMap(\.known).map { $0 == .talking ? "speaker" : $0 == .question ? "questions" : $0 == .everyone ? "people" : $0.rawValue }
                .sorted().joined(separator: ",")
        }
        var rec = "-", aud = "-", share = "-", questions = "-"
        if let parts = state.screens[.recording], !parts.isEmpty { rec = words(parts) }
        else if state.now.said.contains(.separateRecording), !setup.separateRecording { rec = "view" }
        if let parts = state.screens[.audience] { aud = state.now.wantsRoom ? "room" : words(parts) }
        else if state.now.said.contains(.screenUse), setup.uses?.audience != true { aud = "off" }
        if state.now.said.contains(.shareOnOpen) { share = setup.share?.on == true ? "on" : "off" }
        if state.now.said.contains(.questions) { questions = state.now.room.questionsOn ? "on" : "off" }
        return [rec, aud, share, questions, "-"].joined(separator: "\t")
    }

    func testCountsOnTheDescriptionsWrittenToBeFixedAgainst() throws { try count("dev") }
    func testCountsOnTheDescriptionsKeptApart() throws { try count("held") }
}
