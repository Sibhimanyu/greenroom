//
//  RoomAssistantTalksTests.swift
//  Greenroom Rooms
//
//  Conversations of two and three turns through the page, against the real assistants, only when asked for.
//  `.build/tmp/n4/talks` holds "local" or "claude" (Claude first, the Codex check after); the conversations are read
//  from `.build/tmp/n4/talks.json`, and where each part is drawn after every turn is written to `talks-<kind>.json`,
//  for `talks.py` to judge.
//

import XCTest

@MainActor final class RoomAssistantTalksTests: XCTestCase {
    private struct Talk: Codable { var id: Int; var turns: [String] }

    func testConversations() async throws {
        let base = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".build/tmp/n4")
        let kind = (try? String(contentsOf: base.appendingPathComponent("talks"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        try XCTSkipIf(kind.isEmpty, "only when asked for")
        let talks = try JSONDecoder().decode([Talk].self, from: Data(contentsOf: base.appendingPathComponent("talks.json")))
        let name = "RoomAssistantTalksTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(kind, forKey: RoomAssistantRules.choiceKey)
        let found = kind == "local" ? [] : RoomAssistantRules.find(home: NSHomeDirectory())
        var out: [String: [[String: [String: [Double]]]]] = [:]
        let runner = RoomAssistantRunner(found: found, defaults: defaults, patience: (.seconds(30), .seconds(30)),
                                         local: kind == "local" ? RoomAssistantLocal() : nil)
        for talk in talks {
            let model = RoomLiveModel(draft: RoomSpokenDraft(), assistant: runner, pause: .milliseconds(250),
                                      patience: .seconds(8), stopped: .milliseconds(500))
            model.arrive()
            for _ in 0..<50 where runner.status.choice.kind == nil { try await Task.sleep(for: .milliseconds(100)) }
            try await Task.sleep(for: .seconds(kind == "local" ? 1 : 3))
            var turns: [[String: [String: [Double]]]] = []
            for words in talk.turns {
                model.hear(.final(words))
                // Settled: nothing is being asked, and the pictures have stood still for longer than a check takes.
                var last = "", still = 0
                for _ in 0..<300 where still < (kind == "local" ? 15 : 45) {
                    try await Task.sleep(for: .milliseconds(100))
                    let now = "\(model.state.screens)"
                    still = now == last && !runner.status.thinking ? still + 1 : 0
                    last = now
                }
                var seen: [String: [String: [Double]]] = [:]
                for (screen, parts) in model.state.screens {
                    var drawn: [String: [Double]] = [:]
                    for part in parts {
                        let r = part.rect
                        drawn[part.known?.rawValue ?? part.role] = [r.x, r.y, r.w, r.h].map { ($0 * 1000).rounded() / 1000 }
                    }
                    seen[screen.rawValue] = drawn
                }
                turns.append(seen)
            }
            out["\(talk.id)"] = turns
            model.leave()
            try JSONEncoder().encode(out).write(to: base.appendingPathComponent("talks-\(kind).json"))
        }
    }
}
