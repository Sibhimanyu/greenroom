//
//  RoomVoiceTests.swift
//  Greenroom Rooms
//
//  From sound to room: what the live page's own ears made of speech files (`.build/tmp/voice/hear`, the real
//  recogniser, no microphone) played back into the page at the times it came, and the room judged against the typed
//  sentence's. Only when asked for: `.build/tmp/voice/replay` holds "<mode> <folder of event logs> [id part]", mode
//  "words" (no assistant), "count" (a pretend one that only counts askings) or "claude" (the real ones).
//

import XCTest

@MainActor final class RoomVoiceTests: XCTestCase {
    private struct Item: Decodable { var id: String; var set: String; var `case`: Int; var kind: String; var voice: String; var end: Double }
    private struct Event: Decodable { var t: Double; var k: String; var w: String }
    private struct Log: Decodable { var events: [Event] }
    private struct Result: Encodable {
        var id: String; var set: String; var kind: String
        var bad: [String]; var first: [String]?
        var asks = 0, checks = 0
        /// Seconds from the end of the speech to the last change of the pictures.
        var settled: Double
        var said: String
    }

    /// The recogniser's events again, each when it first came.
    private final class Ears: RoomHearingSource {
        var events: [Event] = []
        var timed = true
        private(set) var began = ContinuousClock.now
        private var feeding: Task<Void, Never>?
        private(set) var over = false

        func availability() async -> RoomHearingAvailability { .ready }
        func download(progress: @escaping (RoomHearingAvailability) -> Void) async {}
        func start() async -> AsyncStream<RoomHearingEvent>? {
            let (stream, out) = AsyncStream<RoomHearingEvent>.makeStream()
            began = .now
            over = false
            let events = events, timed = timed, began = began
            feeding = Task {
                for event in events {
                    if timed { try? await Task.sleep(until: began + .seconds(event.t), clock: .continuous) }
                    if Task.isCancelled { return }
                    out.yield(event.k == "final" ? .final(event.w) : event.k == "partial" ? .partial(event.w) : .failed(event.w))
                }
                self.over = true
            }
            return stream
        }
        func stop() { feeding?.cancel() }
    }

    /// The assistant given, or none, with the askings counted and the room seen before the second voice lays its own.
    private final class Counted: RoomAssistant {
        let real: RoomAssistant?
        var asks = 0, checks = 0, busy = 0
        var beforeCheck: (() -> Void)?
        init(_ real: RoomAssistant?) { self.real = real }

        var status: RoomAssistantStatus {
            real?.status ?? RoomAssistantStatus(models: [RoomAssistantModel.all[0]], choice: .assistant(.claude), working: true)
        }
        var onStatus: (() -> Void)? { get { real?.onStatus } set { real?.onStatus = newValue } }
        func open() { real?.open() }
        func close() { real?.close() }
        func cancel() { real?.cancel() }
        func choose(_ choice: RoomAssistantChoice) { real?.choose(choice) }
        func ask(_ words: String, room: RoomAssistantRoom, step: @escaping (RoomBuildStep) -> Void) async -> RoomAssistantOutcome {
            asks += 1
            busy += 1
            defer { busy -= 1 }
            if let real { return await real.ask(words, room: room, step: step) }
            try? await Task.sleep(for: .milliseconds(700))
            return .done(line: nil)
        }
        func check(_ words: String, room: RoomAssistantRoom, step: @escaping (RoomBuildStep) -> Void) async -> RoomAssistantOutcome {
            guard let real else { return .superseded }
            checks += 1
            busy += 1
            defer { busy -= 1 }
            var seen = false
            return await real.check(words, room: room) { [weak self] one in
                if !seen { seen = true; self?.beforeCheck?() }
                step(one)
            }
        }
    }

    func testWhatIsMisheardIsPutRightAndNothingElse() {
        let fixed = RoomHeardWords.fixed
        XCTAssertEqual(fixed("Audience screen shadow only"), "Audience screen chat only")
        XCTAssertEqual(fixed("Sorry, other weigh, and ad the chat"), "Sorry, other way, and add the chat")
        XCTAssertEqual(fixed("Project Truna, the faces"), "audience screen, the faces")
        XCTAssertEqual(fixed("on top in a street, save it in the safe video"), "on top in a strip, save it in the saved video")
        for plain in ["My slides and the chat on the wall.", "Show a slide show.", "It is safe to start.", "Weigh the two."] {
            XCTAssertEqual(fixed(plain), plain)
        }
        XCTAssertTrue(RoomHeardWords.isHalfSaid("First, the big screen participants are."))
        XCTAssertFalse(RoomHeardWords.isHalfSaid("Put the chat on the left."))
        // A switch said on is a whole sentence; a place still coming is not.
        for whole in ["Questions on.", "Leave sharing on.", "And questions are on", "Turn it on."] {
            XCTAssertFalse(RoomHeardWords.isHalfSaid(whole), whole)
        }
        for half in ["The chat is on.", "Put questions on", "Put it on"] { XCTAssertTrue(RoomHeardWords.isHalfSaid(half), half) }
        XCTAssertEqual(RoomHeardWords.joined("Recordings should be like.", "Chat on the left."), "Recordings should be like chat on the left.")
    }

    func testAStopInTheMiddleOfASentenceIsKeptForWhatComesNext() {
        let model = RoomLiveModel(draft: RoomSpokenDraft())
        model.hear(.final("First, the big screen participants are."))
        XCTAssertEqual(model.draft.text, "", "nothing settled on half a sentence")
        model.hear(.final("Top in a strip, slides below."))
        XCTAssertEqual(model.draft.text, "First, the big screen participants are top in a strip, slides below.")
        model.leave()
    }

    func testFromSoundToRoom() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let base = root.appendingPathComponent(".build/tmp/voice")
        let asked = (try? String(contentsOf: base.appendingPathComponent("replay"), encoding: .utf8))?
            .split(whereSeparator: \.isWhitespace).map(String.init) ?? []
        try XCTSkipIf(asked.count < 2, "only when asked for")
        let mode = asked[0], logs = base.appendingPathComponent(asked[1])
        let part = asked.count > 2 ? asked[2] : ""
        let talk = RoomSpokenTalkTests()
        var wanted: [String: [RoomSpokenTalkTests.Wanted]] = [:]
        for (set, file) in [("one", "new"), ("two", "round3")] {
            wanted[set] = try JSONDecoder().decode([RoomSpokenTalkTests.Wanted].self, from: Data(contentsOf:
                root.appendingPathComponent(".context/live-describe/n4/\(file).json")))
        }
        let items = try JSONDecoder().decode([Item].self, from: Data(contentsOf: base.appendingPathComponent("index.json")))
        let name = "RoomVoiceTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let runner = mode == "claude" ? RoomAssistantRunner(found: RoomAssistantRules.find(home: NSHomeDirectory()),
                                                            defaults: defaults, patience: (.seconds(30), .seconds(30))) : nil
        runner?.open()
        if runner != nil { try await Task.sleep(for: .seconds(3)) }
        var out: [Result] = []
        for item in items where part.isEmpty || part.split(separator: ",").contains(where: { item.id.contains($0) }) {
            guard let data = try? Data(contentsOf: logs.appendingPathComponent("\(item.id).json")),
                  let log = try? JSONDecoder().decode(Log.self, from: data), let want = wanted[item.set]?[item.case] else { continue }
            let ears = Ears()
            ears.events = log.events
            ears.timed = mode != "words"
            let assistant = mode == "words" ? nil : Counted(runner)
            let model = RoomLiveModel(draft: RoomSpokenDraft(), hearing: ears, assistant: assistant)
            func bad() -> [String] {
                var bad = talk.wrong(want.audience, model.state.screens[.audience]).map { "audience " + $0 }
                    + talk.wrong(want.recording, model.state.screens[.recording]).map { "recording " + $0 }
                if want.share == true && !model.draft.changes.contains(.shareOnOpen(true)) { bad.append("share not on") }
                return bad
            }
            var first: [String]? = nil
            assistant?.beforeCheck = { first = bad() }
            model.arrive()
            await model.look()
            model.pressMicrophone()
            var last = "", changed = 0.0, still = 0
            // Until the sound is over and nothing has moved or been out for a while.
            let enough = mode == "words" ? 3 : mode == "count" ? 15 : 45
            for _ in 0..<600 where still < enough {
                try await Task.sleep(for: .milliseconds(mode == "words" ? 20 : 100))
                let now = "\(model.state.screens)"
                if now != last {
                    let since = (ContinuousClock.now - ears.began).components
                    changed = Double(since.seconds) + Double(since.attoseconds) * 1e-18 - item.end
                    last = now
                    still = 0
                } else if ears.over && (assistant?.busy ?? 0) == 0 { still += 1 }
            }
            model.stopListening()
            var result = Result(id: item.id, set: item.set, kind: item.kind, bad: bad(), first: first, settled: changed,
                                said: model.draft.text)
            result.asks = assistant?.asks ?? 0
            result.checks = assistant?.checks ?? 0
            out.append(result)
            model.leave()
            try JSONEncoder().encode(out).write(to: base.appendingPathComponent("result-\(mode)-\(asked[1].replacingOccurrences(of: ".", with: "base")).json"))
        }
        runner?.close()
    }
}
