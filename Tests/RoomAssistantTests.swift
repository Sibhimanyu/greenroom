import XCTest

/// "Describe it" asking the assistant on this Mac, with a pretend tool in place of it: what is found, what is sent,
/// what is made of an answer, and that nothing is left running. `testRealTool` alone calls a real one, and only when
/// a flag file asks for it.
@MainActor
final class RoomAssistantTests: XCTestCase {
    private static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    private var folder = URL(fileURLWithPath: "/")
    private var defaults = UserDefaults.standard
    private var suite = ""

    override func setUp() async throws {
        folder = Self.repo.appendingPathComponent(".build/tmp/d27-own-assistant/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        suite = "RoomAssistantTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
        defaults.removePersistentDomain(forName: suite)
    }

    // MARK: The pretend tool

    private static let answer = "hall slides fill\nhall chat right\nhall me bottom right cutout\nshare on"

    private func json(_ value: [String: Any]) -> String {
        String(data: try! JSONSerialization.data(withJSONObject: value), encoding: .utf8)!
    }

    /// As the tool writes it: the answer in pieces, then whole.
    private func line(_ result: String, error: Bool = false) -> String {
        let pieces: [String] = error ? [] : stride(from: 0, to: result.count, by: 7).map { (at: Int) -> String in
            let piece = String(result.dropFirst(at).prefix(7))
            return json(["type": "stream_event", "event": ["type": "content_block_delta",
                                                           "delta": ["type": "text_delta", "text": piece]]])
        }
        return (pieces + [json(["type": "result", "is_error": error, "result": result])]).joined(separator: "\n")
    }

    /// Each line in is answered as `mode` says. A line with "wait" in it is slow to be answered.
    private func tool(_ mode: String, result: String = answer, error: Bool = false) throws -> RoomAssistantFound {
        try (line(result, error: error) + "\n").write(to: folder.appendingPathComponent("reply"), atomically: true, encoding: .utf8)
        let script = """
        #!/bin/bash
        dir='\(folder.path)'
        env > "$dir/env"
        printf '%s\\n' "$@" > "$dir/args"
        while IFS= read -r line; do
          printf '%s\\n' "$line" >> "$dir/in"
          case '\(mode)' in
            crash) exit 3 ;;
            never) sleep 30 ;;
          esac
          case "$line" in *wait*) sleep 2 ;; esac
          cat "$dir/reply"
        done
        """
        return RoomAssistantFound(model: RoomAssistantModel.all[0], path: try write(script, "claude"))
    }

    private func write(_ script: String, _ name: String) throws -> String {
        let url = folder.appendingPathComponent(name)
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    private func made(_ found: RoomAssistantFound, patience: Duration = .seconds(8),
                        center: NotificationCenter = NotificationCenter()) -> RoomAssistantRunner {
        RoomAssistantRunner(found: [found], defaults: defaults, patience: (patience, patience), center: center)
    }

    private func read(_ name: String) -> String {
        (try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)) ?? ""
    }

    /// Every process it started, and whatever those started, is gone.
    private func assertNothingLeft(_ runner: RoomAssistantRunner, file: StaticString = #filePath, line: UInt = #line) async {
        XCTAssertFalse(runner.started.isEmpty, "nothing was started", file: file, line: line)
        for _ in 0..<100 where runner.started.contains(where: { kill(-$0, 0) == 0 || kill($0, 0) == 0 }) {
            try? await Task.sleep(for: .milliseconds(50))
        }
        for pid in runner.started {
            XCTAssertNotEqual(kill(pid, 0), 0, "process \(pid) is still running", file: file, line: line)
            XCTAssertNotEqual(kill(-pid, 0), 0, "something in group \(pid) is still running", file: file, line: line)
        }
    }

    private func roles(_ parts: [RoomLayoutPart]) -> [String] { parts.map(\.role) }

    // MARK: Finding

    func testFindsClaudeThenCodexInTheUsualFoldersOnly() throws {
        XCTAssertEqual(RoomAssistantRules.folders(home: "/h").first, "/h/.local/bin")
        let there: Set<String> = ["/h/.bun/bin/codex", "/opt/homebrew/bin/claude", "/h/elsewhere/claude"]
        let found = RoomAssistantRules.find(home: "/h", isProgram: there.contains)
        XCTAssertEqual(found.map(\.path), ["/opt/homebrew/bin/claude", "/h/.bun/bin/codex"])
        XCTAssertEqual(found.map(\.model.name), ["Claude Haiku 5.5", "GPT-6 Luna"])
        XCTAssertEqual(RoomAssistantRules.line(found[0].model), "Claude Haiku 5.5, on your account")

        let real = try write("#!/bin/sh\n", "real")
        let link = folder.appendingPathComponent("link").path
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: real)
        XCTAssertTrue(RoomAssistantRules.isProgram(link))
        XCTAssertFalse(RoomAssistantRules.isProgram(folder.path), "a folder")
        try "text".write(toFile: folder.appendingPathComponent("plain").path, atomically: true, encoding: .utf8)
        XCTAssertFalse(RoomAssistantRules.isProgram(folder.appendingPathComponent("plain").path))
    }

    func testTheChoiceIsKept() throws {
        let found = try tool("good")
        XCTAssertEqual(made(found).line, "Claude Haiku 5.5, on your account")
        made(found).choose(.onThisMac)
        XCTAssertEqual(made(found).choice, .onThisMac)
        XCTAssertEqual(made(found).line, "On this Mac")
        XCTAssertEqual(RoomAssistantRunner(found: [], defaults: defaults).choice, .onThisMac)
        XCTAssertEqual(RoomAssistantChoice.from("codex", found: [found]), .assistant(.claude), "codex has gone")
    }

    // MARK: Shut in

    func testItIsRunShutIn() {
        let claude = RoomAssistantRules.claudeArguments(RoomAssistantModel.all[0])
        for (flag, value) in [("--model", "claude-haiku-5-5"), ("--effort", "low"), ("--tools", ""), ("--setting-sources", "")] {
            XCTAssertEqual(claude.firstIndex(of: flag).map { claude[$0 + 1] }, value, flag)
        }
        for flag in ["--strict-mcp-config", "--disable-slash-commands", "--no-session-persistence"] { XCTAssertTrue(claude.contains(flag)) }
        let codex = RoomAssistantRules.codexArguments
        for flag in ["app-server", "mcp_servers={}", "web_search=\"disabled\"", "shell_tool", "notify=[]"] {
            XCTAssertTrue(codex.contains(flag), flag)
        }
        let thread = RoomAssistantRules.codexThread(RoomAssistantModel.all[1], folder: "/e")[1]
        for part in ["\"sandbox\":\"read-only\"", "\"approvalPolicy\":\"never\"", "\"ephemeral\":true"] {
            XCTAssertTrue(thread.contains(part), "\(part) in \(thread)")
        }
        let env = RoomAssistantRules.environment(["ANTHROPIC_API_KEY": "x", "OPENAI_API_KEY": "y", "USER": "u",
                                                  "SSH_AUTH_SOCK": "z", "TMPDIR": "/t"], home: "/h")
        XCTAssertEqual(Set(env.keys), ["HOME", "PATH", "USER", "TMPDIR", "LANG", "MAX_THINKING_TOKENS"])
    }

    // MARK: What is sent

    func testOnlyTheWordsAndThePartsAreSent() {
        var base = SavedRoom(name: "Meera Iyer chemistry")
        base.setup = RoomSetup()
        var draft = RoomSpokenDraft(base: base, editing: true)
        draft.say("The recording is my screen and me in the corner.")
        var room = draft.state()
        for screen in room.screens.keys {
            room.screens[screen] = room.screens[screen]?.map { part in
                var part = part
                part.id = "SECRET-id"
                part.picture = "SECRET-picture"
                return part
            }
        }
        let sent = RoomAssistantRules.message(words: "write to meera@school.org or see https://x.example/abc, code 482 913 007",
                                              room: RoomAssistantRoom(room))
        for secret in ["Meera Iyer", "SECRET", "meera@", "school.org", "x.example", "482 913"] {
            XCTAssertFalse(sent.contains(secret), "\(secret) in \(sent)")
        }
        XCTAssertTrue(sent.hasPrefix("Room now:\nvideo "), sent)
        XCTAssertTrue(sent.contains("\nWords: write to "))
    }

    // MARK: Steps

    private func steps(_ text: String) -> [RoomBuildStep] {
        text.split(separator: "\n").compactMap { RoomBuildStep(line: String($0)) }
    }

    func testOnlyStepsAreRead() {
        XCTAssertEqual(steps("hall chat right small\nvideo big me left\nhall off\nshare on\nask off"), [
            .put(.audience, .init(role: .chat, across: .right, size: .small)),
            .put(.recording, .init(role: .me, across: .left, size: .big)),
            .screen(.audience, on: false), .share(true), .questions(false)])
        XCTAssertEqual(steps("video chat off\nhall = video\nvideo view\nhall room"), [
            .remove(.recording, .chat), .copy(.audience, from: .recording), .view, .room])
        XCTAssertEqual(steps("-\nSure! Here you go\nrm -rf /\nvideo code\nhall\n{\"a\":1}\nshare maybe"), [])
    }

    /// The prompt\u{2019}s own examples are steps that pass, as they are.
    func testTheWorkedExamplesAreAllSteps() {
        let examples = RoomAssistantRules.prompt.components(separatedBy: "Examples.\n").last!.split(separator: "\n")
            .filter { !$0.hasPrefix("Room now") && !$0.hasPrefix("Words:") }
        XCTAssertGreaterThan(examples.count, 10)
        for line in examples { XCTAssertNotNil(RoomBuildStep(line: String(line)), String(line)) }
    }

    func testWhatWasNotSpokenOfIsDropped() {
        func kept(_ line: String, _ said: String, _ room: RoomAssistantRoom = .init()) -> Bool {
            RoomBuildStep(line: line)!.grounded(in: said, room: room)
        }
        XCTAssertFalse(kept("hall people", "the audience screen gets the questions"))
        XCTAssertTrue(kept("hall slides fill", "put my screen on the big screen"))
        XCTAssertTrue(kept("hall slides fill", "the questions", .init(items: [.audience: [.init(role: .screen)]])))
        XCTAssertFalse(kept("hall off", "the chat on the left"))
        XCTAssertTrue(kept("hall off", "no projector today"))
        XCTAssertTrue(kept("hall chat off", "lose the chat"))
        XCTAssertFalse(kept("hall me off", "lose the chat on the recording"))
        XCTAssertFalse(kept("share on", "the chat on the left"))
        XCTAssertFalse(kept("ask on", "the chat on the left"))
        XCTAssertFalse(kept("? <script>alert(1)</script>", "do a little dance"))
        XCTAssertTrue(kept("? do a little dance", "show my screen and do a little dance"))
    }

    private func draft(_ lines: String, over words: String, done: Bool = true) -> RoomSpokenDraft {
        var draft = RoomSpokenDraft()
        draft.holding = 1
        let id = draft.say(words)
        for step in steps(lines) { draft.take(step, from: id, to: id, words: words) }
        if done { draft.finished(from: id) }
        draft.holding = nil
        return draft
    }

    func testStepsBuildTheRoomAndUndoAsOne() {
        var made = draft(Self.answer, over: "My slides and the chat on the audience screen.")
        let state = made.state()
        XCTAssertEqual(state.screens[.audience].map(roles), ["chat", "screen", "me"])
        XCTAssertEqual(state.screens[.audience]?.last?.drawnShape, .cutout)
        XCTAssertTrue(made.changes.contains(.shareOnOpen(true)))
        made.say("undo")
        XCTAssertNil(made.state().screens[.audience])
    }

    func testAStepTwiceMovesNothingAndTheNextMovesOnlyItsPart() {
        let words = "The audience screen has my slides and the chat."
        let once = draft("hall slides fill\nhall chat right", over: words, done: false).state().screens
        XCTAssertEqual(draft("hall slides fill\nhall chat right\nhall chat right\nhall slides", over: words, done: false).state().screens, once)
        let narrow = draft("hall slides fill\nhall chat right\nhall chat small", over: words, done: false).state().screens[.audience]!
        XCTAssertLessThan(narrow.first { $0.known == .chat }!.rect.w, once[.audience]!.first { $0.known == .chat }!.rect.w)
    }

    func testWhileItIsAskedTheWordListsPlaceNothing() {
        var held = RoomSpokenDraft()
        held.holding = 1
        held.say("The audience screen has my slides and the chat on the right.")
        XCTAssertEqual(held.state().screens[.audience]?.count, 0, "the screen is there, its parts are the assistant\u{2019}s")
        XCTAssertNil(held.state().notice.map { $0.hasPrefix("I didn") ? nil : $0 } ?? nil)
        held.holding = nil
        XCTAssertEqual(held.state().screens[.audience]?.count, 2)
    }

    func testAWholeAnswerDropsWhatItLeftOut() {
        var made = draft("hall slides fill\nhall chat right", over: "My slides and chat for the audience.")
        made.holding = 2
        let id = made.say("Actually for the audience screen only the faces and the chat.")
        for step in steps("hall people\nhall chat right") { made.take(step, from: id, to: id, words: "only the faces and the chat") }
        made.finished(from: id)
        XCTAssertEqual(made.state().screens[.audience].map { Set(roles($0)) }, ["everyone", "chat"])
    }

    func testAShortAnswerToALaterSentenceLosesNothing() {
        var made = draft("hall slides fill\nhall chat right\nhall me bottom right", over: "Slides, chat and me for the audience.")
        let id = made.say("Make the chat small and put me on the left.")
        for step in steps("hall chat right small\nhall me left") { made.take(step, from: id, to: id, words: "chat small me left") }
        made.finished(from: id)
        XCTAssertEqual(made.state().screens[.audience].map { Set(roles($0)) }, ["screen", "chat", "me"])
    }

    // MARK: On the page

    /// An assistant that answers what a test hands it, when the test does.
    private final class Scripted: RoomAssistant {
        var status = RoomAssistantStatus(models: [RoomAssistantModel.all[0]], choice: .assistant(.claude), working: true)
        var onStatus: (() -> Void)?
        var asked: [(words: String, room: RoomAssistantRoom)] = []
        var waiting: CheckedContinuation<RoomAssistantOutcome, Never>?
        var step: ((RoomBuildStep) -> Void)?
        var cancelled = 0, opened = false, closed = false

        func open() { opened = true }
        func close() { closed = true }
        func choose(_ choice: RoomAssistantChoice) { status.choice = choice }
        var checks: [(words: String, room: RoomAssistantRoom)] = []
        var verdict: [String] = []
        func check(_ words: String, room: RoomAssistantRoom, step: @escaping (RoomBuildStep) -> Void) async -> RoomAssistantOutcome {
            checks.append((words, room))
            for line in verdict { step(RoomBuildStep(line: line)!) }
            return .done(line: nil)
        }
        func cancel() { cancelled += 1; answer(.superseded) }
        func ask(_ words: String, room: RoomAssistantRoom, step: @escaping (RoomBuildStep) -> Void) async -> RoomAssistantOutcome {
            answer(.superseded)
            asked.append((words, room))
            self.step = step
            return await withCheckedContinuation { waiting = $0 }
        }
        func answer(_ outcome: RoomAssistantOutcome) {
            let old = waiting
            waiting = nil
            old?.resume(returning: outcome)
        }
        func write(_ line: String) { step?(RoomBuildStep(line: line)!) }
        func reply(_ text: String) {
            for line in text.split(separator: "\n") { write(String(line)) }
            answer(.done(line: nil))
        }
    }

    private func soon(_ done: () -> Bool) async {
        for _ in 0..<200 where !done() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    private func page(_ scripted: Scripted, pause: Duration = .milliseconds(1), patience: Duration = .seconds(30),
                      stopped: Duration = .seconds(30)) -> RoomLiveModel {
        let model = RoomLiveModel(draft: RoomSpokenDraft(), assistant: scripted, pause: pause, patience: patience,
                                  stopped: stopped)
        model.arrive()
        return model
    }

    private func say(_ words: String, to model: RoomLiveModel, _ scripted: Scripted) async {
        let before = scripted.asked.count
        model.hear(.final(words))
        await soon { scripted.asked.count > before }
    }

    private func audience(_ model: RoomLiveModel) -> [String] { (model.state.screens[.audience] ?? []).map(\.role).sorted() }

    func testEachStepLandsAsItComesAndUndoTakesTheWordsToo() async {
        let scripted = Scripted()
        let model = page(scripted)
        XCTAssertTrue(scripted.opened)
        await say("The audience screen has my slides and the chat.", to: model, scripted)
        XCTAssertEqual(audience(model), [], "the screen at once, its parts from the assistant")
        XCTAssertEqual(scripted.asked[0].room, RoomAssistantRoom(), "told the room as it was before the words")
        scripted.write("hall slides fill")
        XCTAssertEqual(audience(model), ["screen"])
        scripted.write("hall chat right")
        XCTAssertEqual(audience(model), ["chat", "screen"])
        scripted.answer(.done(line: nil))
        await soon { scripted.waiting == nil }
        model.undo()
        XCTAssertNil(model.state.screens[.audience], "one undo takes the words and their answer")
        model.leave()
        XCTAssertTrue(scripted.closed)
    }

    func testAskedAtAPauseWhileStillSpeakingAndNotAgainForTheSameWords() async {
        let scripted = Scripted()
        let model = page(scripted)
        model.hear(.partial("the audience screen has my slides"))
        await soon { scripted.asked.count == 1 }
        scripted.reply("hall slides fill")
        await soon { scripted.waiting == nil }
        XCTAssertEqual(audience(model), ["screen"])
        model.hear(.final("The audience screen has my slides."))
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(scripted.asked.count, 1)
        XCTAssertEqual(audience(model), ["screen"])
        model.leave()
    }

    func testNewerWordsAskAgainAndNothingBlinks() async {
        let scripted = Scripted()
        let model = page(scripted, pause: .milliseconds(50))
        await say("The audience screen has my slides.", to: model, scripted)
        scripted.write("hall slides fill")
        await say("And the chat too.", to: model, scripted)
        XCTAssertEqual(scripted.asked.count, 2)
        XCTAssertTrue(scripted.asked[1].words.contains("slides") && scripted.asked[1].words.contains("chat too"), scripted.asked[1].words)
        XCTAssertEqual(scripted.asked[1].room, RoomAssistantRoom())
        XCTAssertEqual(audience(model), ["screen"], "what was drawn stays until the newer answer is in")
        scripted.reply("hall slides fill\nhall chat right")
        await soon { scripted.waiting == nil }
        XCTAssertEqual(audience(model), ["chat", "screen"])
        model.leave()
    }

    func testWithNoStepInAWhileTheWordListsPlaceThem() async {
        let scripted = Scripted()
        let model = page(scripted, patience: .milliseconds(100))
        await say("The audience screen has my slides and the chat on the right.", to: model, scripted)
        await soon { audience(model).count == 2 }
        XCTAssertEqual(audience(model), ["chat", "screen"])
        scripted.answer(.trouble(.slow, line: "slow"))
        await soon { model.notice == "slow" }
        XCTAssertEqual(audience(model), ["chat", "screen"])
        model.leave()
    }

    func testOnceTheyStopASecondVoiceSettlesItAndAMoveByWordsStands() async {
        let scripted = Scripted()
        scripted.status.second = RoomAssistantModel.all[1]
        scripted.verdict = ["hall slides fill", "hall chat right small", "hall me bottom right"]
        let model = page(scripted, stopped: .milliseconds(300))
        await say("The audience screen has my slides, the chat and me.", to: model, scripted)
        scripted.reply("hall slides fill\nhall people top")
        await soon { scripted.waiting == nil }
        XCTAssertEqual(audience(model), ["everyone", "screen"])
        await soon { audience(model).contains("chat") }
        XCTAssertEqual(audience(model), ["chat", "me", "screen"], "what only the first voice had is gone")
        let asked = scripted.asked.count
        model.hear(.final("Put me on the other side."))
        XCTAssertEqual(scripted.checks[0].room, RoomAssistantRoom())
        XCTAssertFalse(scripted.checks[0].words.contains("other side"), "the words\u{2019} own move is not asked about")
        XCTAssertEqual(scripted.asked.count, asked)
        let me = model.state.screens[.audience]!.first { $0.known == .me }!.rect
        XCTAssertLessThan(me.x + me.w / 2, 0.5, "moved by the words, and left there")
        model.leave()
    }

    func testTheWordsSettleAMoveAResizeAndALoss() {
        var made = draft("hall slides fill\nhall chat right\nhall me bottom right", over: "Slides, chat and me for the audience.")
        let was = made.state()
        let mixed = made.settledByCode("Make the chat a bit wider and put me on the other side.", over: was)
        XCTAssertTrue(mixed.all)
        XCTAssertEqual(mixed.spots.map(\.role).map(\.rawValue).sorted(), ["chat", "me"])
        made.say("Make the chat a bit wider and put me on the other side.")
        let now = made.state().screens[.audience]!
        XCTAssertGreaterThan(now.first { $0.known == .chat }!.rect.w, was.screens[.audience]!.first { $0.known == .chat }!.rect.w)
        XCTAssertLessThan(now.first { $0.known == .me }!.rect.x, 0.5)
        made.say("Actually lose the chat.")
        XCTAssertEqual(made.state().screens[.audience]?.contains { $0.known == .chat }, false)
        XCTAssertFalse(made.settledByCode("I want the slides big with the chat.", over: was).all)
    }

    func testItsOwnUnclearIsShownAndAHandWins() async {
        let scripted = Scripted()
        let model = page(scripted)
        await say("The audience screen should sparkle with the chat.", to: model, scripted)
        scripted.answer(.done(line: "I didn\u{2019}t get: sparkle."))
        await soon { model.notice != nil }
        XCTAssertEqual(model.notice, "I didn\u{2019}t get: sparkle.")

        await say("Put my slides on the audience screen.", to: model, scripted)
        XCTAssertNil(model.notice)
        scripted.write("hall chat right")
        let hands = scripted.cancelled
        model.press([.take(.audience, .chat)])
        XCTAssertEqual(scripted.cancelled, hands + 1)
        await soon { scripted.waiting == nil }
        XCTAssertFalse(model.state.screens[.audience]?.contains { $0.known == .chat } ?? false)
    }

    // MARK: Running it

    func testAGoodAnswerFromOneKeptProcess() async throws {
        setenv("ANTHROPIC_API_KEY", "not-to-go", 1)
        defer { unsetenv("ANTHROPIC_API_KEY") }
        let runner = made(try tool("good"))
        runner.open()
        for words in ["the screen, the chat and me, sharing it", "me at the side of it"] {
            var got: [RoomBuildStep] = []
            guard case .done = await runner.ask(words, room: .init(), step: { got.append($0) }) else { return XCTFail("no answer") }
            XCTAssertEqual(got.count, words.hasPrefix("the") ? 4 : 3, "\(got)")
        }
        XCTAssertFalse(runner.thinking)
        XCTAssertEqual(runner.started.count, 1, "one process, kept open")
        XCTAssertFalse(read("env").contains("not-to-go"))
        XCTAssertFalse(read("args").contains("me at the side of it"), "what is said is not an argument")
        XCTAssertTrue(read("in").contains("me at the side of it"))
        runner.close()
        await assertNothingLeft(runner)
    }

    func testNothingStartsUntilThePageOpensOrWithOnlyThisMac() async throws {
        let found = try tool("good")
        let idle = made(found)
        let outcome = await idle.ask("hello", room: .init(), step: { _ in })
        XCTAssertEqual(outcome, .superseded)
        XCTAssertTrue(idle.started.isEmpty)
        idle.choose(.onThisMac)
        idle.open()
        XCTAssertTrue(idle.started.isEmpty)
        idle.close()
    }

    func testBrokenCrashedSignedOutAndOutOfUsage() async throws {
        func ask(_ found: RoomAssistantFound) async -> (RoomAssistantOutcome, RoomAssistantRunner) {
            let runner = made(found)
            runner.open()
            return (await runner.ask("the screen", room: .init(), step: { _ in }), runner)
        }
        func trouble(_ outcome: RoomAssistantOutcome) -> RoomAssistantTrouble? {
            if case .trouble(let trouble, _) = outcome { return trouble }
            return nil
        }
        var (outcome, runner) = await ask(try tool("good", result: "Sure! I would love to."))
        XCTAssertEqual(outcome, .done(line: nil), "no line of it is a step, so nothing comes of it")
        runner.close()
        await assertNothingLeft(runner)

        (outcome, runner) = await ask(try tool("crash"))
        XCTAssertEqual(trouble(outcome), .failed)
        runner.close()
        await assertNothingLeft(runner)

        (outcome, runner) = await ask(try tool("good", result: "Not logged in \u{00B7} Please run /login", error: true))
        XCTAssertEqual(outcome, .trouble(.signedOut, line: "Claude Haiku 5.5 isn\u{2019}t signed in, so this stays on this Mac."))
        let count = runner.started.count
        let second = await runner.ask("again", room: .init(), step: { _ in })
        XCTAssertEqual(trouble(second), .signedOut)
        XCTAssertEqual(runner.started.count, count, "not asked again")
        await assertNothingLeft(runner)
        runner.close()

        (outcome, runner) = await ask(try tool("good", result: "You've hit your limit, resets 3pm", error: true))
        XCTAssertEqual(trouble(outcome), .outOfUsage)
        runner.close()
        await assertNothingLeft(runner)
    }

    func testTooSlowStandsAsideAndLeavesNothing() async throws {
        let runner = made(try tool("never"), patience: .milliseconds(400))
        runner.open()
        guard case .trouble(.slow, _) = await runner.ask("the screen", room: .init(), step: { _ in }) else { return XCTFail("not slow") }
        XCTAssertFalse(runner.thinking)
        runner.close()
        await assertNothingLeft(runner)
    }

    func testANewerSentenceCancelsTheOlderAndTakesItsWords() async throws {
        let runner = made(try tool("good"))
        runner.open()
        async let first = runner.ask("wait for the chat", room: .init(), step: { _ in XCTFail("an overtaken answer is not used") })
        try await Task.sleep(for: .milliseconds(300))
        let second = await runner.ask("wait for the chat and the screen", room: .init(), step: { _ in })
        let older = await first
        XCTAssertEqual(older, .superseded)
        XCTAssertEqual(second, .done(line: nil))
        XCTAssertEqual(runner.started.count, 1, "the same process, told once the older answer ends")
        XCTAssertTrue(read("in").split(separator: "\n").last!.contains("wait for the chat and the screen"))
        runner.close()
        await assertNothingLeft(runner)
    }

    func testCancelledByHandDropsTheAnswerAndTheWords() async throws {
        let runner = made(try tool("good"))
        runner.open()
        async let first = runner.ask("wait for the chat", room: .init(), step: { _ in XCTFail("an overtaken answer is not used") })
        try await Task.sleep(for: .milliseconds(300))
        runner.cancel()
        let older = await first
        XCTAssertEqual(older, .superseded)
        XCTAssertFalse(runner.thinking)
        _ = await runner.ask("the screen", room: .init(), step: { _ in })
        XCTAssertFalse(read("in").split(separator: "\n").last!.contains("the chat"))
        runner.close()
        await assertNothingLeft(runner)
    }

    func testClosingAndQuittingInTheMiddleLeaveNothing() async throws {
        for quits in [false, true] {
            let center = NotificationCenter()
            let runner = made(try tool("never"), center: center)
            runner.open()
            async let asked = runner.ask("the screen", room: .init(), step: { _ in })
            try await Task.sleep(for: .milliseconds(300))
            if quits { center.post(name: NSNotification.Name("NSApplicationWillTerminateNotification"), object: nil) }
            else { runner.close() }
            let outcome = await asked
            XCTAssertEqual(outcome, .superseded)
            await assertNothingLeft(runner)
        }
    }

    // MARK: Codex\u{2019}s app server

    /// A pretend app server: `mode` is good, unfit (answers in another way), gone, usage or tool.
    private func codex(_ mode: String) throws -> RoomAssistantFound {
        let piece: [String: Any] = ["method": "item/agentMessage/delta", "params": ["delta": Self.answer]]
        let done: [String: Any] = ["method": "item/completed", "params": ["item": ["type": "agentMessage", "text": Self.answer]]]
        try (json(piece) + "\n" + json(done)).write(to: folder.appendingPathComponent("item"), atomically: true, encoding: .utf8)
        let script = """
        #!/bin/bash
        dir='\(folder.path)'
        [ '\(mode)' = gone ] && exit 2
        while IFS= read -r line; do
          printf '%s\\n' "$line" >> "$dir/in"
          case "$line" in
            *initialized*) ;;
            *initialize*) if [ '\(mode)' = unfit ]; then echo '{"id":1,"error":{"code":-32601,"message":"no such method"}}'
                          else echo '{"id":1,"result":{}}'; fi ;;
            *thread/start*) echo '{"id":2,"result":{"thread":{"id":"T"}}}' ;;
            *turn/start*) case '\(mode)' in
                usage) echo '{"method":"turn/completed","params":{"turn":{"status":"failed","error":{"message":"x","codexErrorInfo":"usageLimitExceeded"}}}}' ;;
                tool) echo '{"method":"item/started","params":{"item":{"type":"commandExecution"}}}' ;;
                *) cat "$dir/item"; echo; echo '{"method":"turn/completed","params":{"turn":{"status":"completed"}}}' ;;
              esac ;;
          esac
        done
        """
        return RoomAssistantFound(model: RoomAssistantModel.all[1], path: try write(script, "codex"))
    }

    func testCodexKeepsOneAppServer() async throws {
        let runner = made(try codex("good"))
        runner.open()
        for words in ["the screen, the chat and me, sharing it", "and me"] {
            var got: [RoomBuildStep] = []
            guard case .done = await runner.ask(words, room: .init(), step: { got.append($0) }) else { return XCTFail("no answer") }
            XCTAssertEqual(got.count, words == "and me" ? 3 : 4, "\(got)")
        }
        XCTAssertEqual(runner.started.count, 1)
        XCTAssertTrue(read("in").contains("Words: and me"))
        XCTAssertTrue(read("in").contains(#""threadId":"T""#))
        runner.close()
        await assertNothingLeft(runner)
    }

    func testAnAppServerThatIsNotAsKnownIsNotOffered() async throws {
        for mode in ["unfit", "gone"] {
            let runner = made(try codex(mode))
            runner.open()
            _ = await runner.ask("the screen", room: .init(), step: { _ in })
            XCTAssertEqual(runner.found, [], mode)
            XCTAssertEqual(runner.line, "On this Mac", mode)
            runner.close()
            await assertNothingLeft(runner)
        }
    }

    func testCodexOutOfUsageOrReachingForATool() async throws {
        for (mode, wanted) in [("usage", RoomAssistantTrouble.outOfUsage), ("tool", .failed)] {
            let runner = made(try codex(mode))
            runner.open()
            let outcome = await runner.ask("the screen", room: .init(), step: { _ in })
            XCTAssertEqual(outcome, .trouble(wanted, line: wanted.line(RoomAssistantModel.all[1])), mode)
            runner.close()
            await assertNothingLeft(runner)
        }
    }

    // MARK: Who the words go to

    func testWithClaudeOnlyNoCodexProcessEverStarts() async throws {
        let claude = try tool("good")
        let script = "#!/bin/bash\ntouch '\(folder.path)/codex-started'\ncat >> '\(folder.path)/codex-in'\n"
        let codex = RoomAssistantFound(model: RoomAssistantModel.all[1], path: try write(script, "codex"))
        let started = folder.appendingPathComponent("codex-started").path
        defaults.set(RoomAssistantChoice.claudeOnly.kept, forKey: RoomAssistantRules.choiceKey)
        let runner = RoomAssistantRunner(found: [claude, codex], defaults: defaults, center: NotificationCenter())
        XCTAssertEqual(runner.status.choice, .claudeOnly)
        runner.open()
        _ = await runner.ask("the screen", room: .init(), step: { _ in })
        let check = await runner.check("the screen", room: .init(), step: { _ in XCTFail("nothing to check with") })
        XCTAssertEqual(check, .superseded)
        XCTAssertNil(runner.status.second)
        XCTAssertFalse(runner.line.contains("GPT"), runner.line)
        XCTAssertFalse(FileManager.default.fileExists(atPath: started))

        // Turned on, the line names it at once, and only then is it run.
        runner.choose(.assistant(.claude))
        XCTAssertEqual(runner.status.second, codex.model)
        XCTAssertEqual(runner.line, "Claude Haiku 5.5 and GPT-6 Luna, on your accounts")
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: started) { try? await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: started))

        // And off again: it is gone, and hears nothing.
        runner.choose(.claudeOnly)
        XCTAssertNil(runner.status.second)
        try? FileManager.default.removeItem(atPath: started)
        _ = await runner.ask("the chat", room: .init(), step: { _ in })
        _ = await runner.check("the chat", room: .init(), step: { _ in XCTFail("nothing to check with") })
        XCTAssertFalse(FileManager.default.fileExists(atPath: started))
        XCTAssertFalse(read("codex-in").contains("the chat"))
        runner.close()
        await assertNothingLeft(runner)
    }

    func testAPartMovedByWordsCanBeChangedByTheNextOnes() async {
        let scripted = Scripted()
        let model = page(scripted)
        func reply(_ lines: [String]) {
            lines.forEach { scripted.step?(RoomBuildStep(line: $0)!) }
            scripted.answer(.done(line: nil))
        }
        await say("Show the slides and the chat to the audience.", to: model, scripted)
        reply(["hall slides fill", "hall chat right small"])
        await soon { self.audience(model).count == 2 }
        model.hear(.final("Lose the chat."))
        await soon { self.audience(model).count == 1 }
        await say("Bring the chat back, on the left this time.", to: model, scripted)
        reply(["hall chat left"])
        await soon { self.audience(model).count == 2 }
        XCTAssertEqual(audience(model).count, 2, "\(RoomAssistantRoom(model.draft.state()).lines)")
    }

    func testGiveMeIsNoAskForAGallery() {
        XCTAssertTrue(RoomBuildStep(line: "video me right bottom circle")!
            .grounded(in: "On the recording, give me a circle at the bottom right.", room: .init()))
        XCTAssertFalse(RoomBuildStep(line: "hall people")!.grounded(in: "Give me the slides for the audience.", room: .init()))
    }

    func testLikeBeforeTakesTheLastChangeBack() {
        for words in ["Like before.", "No, like before.", "Actually back to the right, like it was.",
                      "Go back to how it was before that.", "The way it was."] {
            XCTAssertTrue(RoomNudgeWords.isUndo(words), words)
        }
        for words in ["Like before, but with the chat.", "Put the chat on the left like my other room.", "Show it before the slides."] {
            XCTAssertFalse(RoomNudgeWords.isUndo(words), words)
        }
        var draft = RoomSpokenDraft()
        draft.say("Slides on the left and chat on the right for the audience screen.")
        let first = draft.state().screens
        draft.say("Other way round.")
        XCTAssertNotEqual(draft.state().screens, first)
        draft.say("Actually back to the right, like it was.")
        XCTAssertEqual(draft.state().screens, first)
    }

    // MARK: On this Mac

    /// Ollama, pretended: what it lists and says is set by a test, and every call to it is kept.
    private final class Pretend: URLProtocol {
        nonisolated(unsafe) static var listing = ""
        nonisolated(unsafe) static var calls: [(url: String, body: String)] = []
        static let lock = NSLock()
        /// How long Ollama takes to load the model.
        nonisolated(unsafe) static var slow: TimeInterval = 0
        static func reset(_ listing: String) { lock.withLock { self.listing = listing; calls = []; slow = 0 } }
        static var made: [(url: String, body: String)] { lock.withLock { calls } }

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            var body = request.httpBody ?? Data()
            if body.isEmpty, let stream = request.httpBodyStream {
                stream.open()
                var buffer = [UInt8](repeating: 0, count: 65_536)
                while stream.hasBytesAvailable {
                    let n = stream.read(&buffer, maxLength: buffer.count)
                    if n <= 0 { break }
                    body.append(buffer, count: n)
                }
            }
            let url = request.url!.absoluteString
            Self.lock.withLock { Self.calls.append((url, String(decoding: body, as: UTF8.self))) }
            let answer = url.hasSuffix("/api/tags") ? Self.lock.withLock { Self.listing }
                : url.hasSuffix("/api/chat") ? #"{"message":{"content":"hall slides fill\nhall chat "},"done":false}"# + "\n"
                    + #"{"message":{"content":"right"},"done":false}"# + "\n" + #"{"message":{"content":""},"done":true}"# + "\n"
                : "{}"
            let wait = url.hasSuffix("/api/chat") ? Self.lock.withLock { Self.slow } : 0
            guard wait > 0 else { return respond(answer) }
            nonisolated(unsafe) let me = self
            DispatchQueue.global().asyncAfter(deadline: .now() + wait) {
                Self.lock.withLock { Self.calls.append(("loaded", "")) }
                me.respond(answer)
            }
        }

        private func respond(_ answer: String) {
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                                                  headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(answer.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    private static let listed = #"{"models":[{"name":"gemma4:latest","size":9608350718}]}"#

    private func onThisMac(_ found: [RoomAssistantFound]) -> RoomAssistantRunner {
        RoomAssistantRunner(found: found, defaults: defaults, center: NotificationCenter(),
                            local: RoomAssistantLocal(protocols: [Pretend.self]))
    }

    func testTheModelOnThisMacIsOfferedOnlyWhenItIsReallyThere() {
        func there(_ json: String) -> Bool { RoomAssistantLocal.there(Data(json.utf8)) }
        XCTAssertTrue(there(Self.listed))
        XCTAssertFalse(there(#"{"models":[{"name":"gemma4:31b","size":19868981791}]}"#))
        XCTAssertFalse(there(#"{"models":[{"name":"gemma4:latest","size":300,"remote_host":"https://ollama.com:443"}]}"#))
        XCTAssertFalse(there("not a list"))
        XCTAssertTrue(RoomAssistantLocal.origin.hasPrefix("http://127.0.0.1:"))
    }

    func testChosenItAsksThisMacOnlyAndIsLetGoWithThePage() async throws {
        Pretend.reset(Self.listed)
        let claude = try tool("good")
        defaults.set(RoomAssistantKind.local.rawValue, forKey: RoomAssistantRules.choiceKey)
        let runner = onThisMac([claude])
        XCTAssertEqual(runner.status.choice, .onThisMac, "until it is seen, nothing goes to anybody else")
        runner.open()
        await soon { runner.status.choice == .assistant(.local) }
        XCTAssertEqual(runner.line, "Gemma 4, on this Mac")
        var got: [RoomBuildStep] = []
        let outcome = await runner.ask("my slides and the chat", room: .init(), step: { got.append($0) })
        XCTAssertEqual(outcome, .done(line: nil))
        XCTAssertEqual(got.count, 2, "\(got)")
        let check = await runner.check("my slides", room: .init(), step: { _ in })
        XCTAssertEqual(check, .superseded, "no second voice")
        XCTAssertTrue(runner.started.isEmpty, "no tool is run")
        runner.close()
        await runner.letting?.value
        XCTAssertTrue(Pretend.made.allSatisfy { $0.url.hasPrefix("http://127.0.0.1:11434/api/") })
        XCTAssertTrue(Pretend.made.last!.url.hasSuffix("/api/generate") && Pretend.made.last!.body.contains(#""keep_alive":0"#))
        XCTAssertFalse(Pretend.made.contains { $0.url.contains("pull") || $0.url.contains("create") })
    }

    /// Left while it is still loading: let go after the load, or Ollama would take the model up again behind us.
    func testLeftWhileItLoadsItIsStillLetGo() async throws {
        Pretend.reset(Self.listed)
        Pretend.slow = 0.4
        defaults.set(RoomAssistantKind.local.rawValue, forKey: RoomAssistantRules.choiceKey)
        let runner = onThisMac([])
        runner.open()
        await soon { Pretend.made.contains { $0.url.hasSuffix("/api/chat") } }
        runner.close()
        await runner.letting?.value
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(Pretend.made.suffix(2).map { String($0.url.split(separator: "/").last ?? "") }, ["loaded", "generate"])
    }

    func testNotThereItIsNotOfferedAndAChoiceOfItSendsNothing() async throws {
        Pretend.reset(#"{"models":[]}"#)
        defaults.set(RoomAssistantKind.local.rawValue, forKey: RoomAssistantRules.choiceKey)
        let runner = onThisMac([try tool("good")])
        runner.open()
        await soon { !Pretend.made.isEmpty }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(runner.found.map(\.model.kind), [.claude])
        XCTAssertEqual(runner.status.choice, .onThisMac)
        XCTAssertTrue(runner.started.isEmpty)
        runner.close()
        XCTAssertEqual(Pretend.made.count, 1, "nothing loaded, so nothing to let go")
    }

    func testItIsNeverPickedByItselfNorClaudeOnlyTurnedIntoAnother() {
        let local = RoomAssistantFound(model: .local, path: "")
        let codex = RoomAssistantFound(model: RoomAssistantModel.all[1], path: "/x")
        XCTAssertEqual(RoomAssistantChoice.from(nil, found: [local]), .onThisMac)
        XCTAssertEqual(RoomAssistantChoice.from("claude-only", found: [codex, local]), .onThisMac)
        XCTAssertEqual(RoomAssistantChoice.from("local", found: [codex]), .onThisMac)
    }

    // MARK: The real one, when asked for

    /// `.build/tmp/n4/real` holds "claude", "codex" or "both": one sentence, to see the steps come in as they are
    /// written, and with "both" the second voice\u{2019}s check beside the first.
    func testRealTool() async throws {
        let base = Self.repo.appendingPathComponent(".build/tmp/n4")
        let kind = (try? String(contentsOf: base.appendingPathComponent("real"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        try XCTSkipIf(kind.isEmpty, "only when asked for")
        let all = RoomAssistantRules.find(home: NSHomeDirectory())
        let found = kind == "both" ? all : all.filter { $0.model.kind.rawValue == kind }
        XCTAssertFalse(found.isEmpty)
        let runner = RoomAssistantRunner(found: found, defaults: defaults, patience: (.seconds(30), .seconds(30)))
        runner.open()
        try await Task.sleep(for: .seconds(3))
        let words = "The audience screen has my slides, the chat narrow on the right, and me cut out bottom right."
        var got: [RoomBuildStep] = [], second: [RoomBuildStep] = []
        let outcome = await runner.ask(words, room: .init(), step: { got.append($0) })
        var out = String(format: "first %.1f all %.1f\n", runner.lastFirst ?? -1, runner.lastSeconds) + "\(outcome)\n\(got)\n"
        if kind == "both" {
            let began = Date()
            let checked = await runner.check(words, room: .init(), step: { second.append($0) })
            out += String(format: "check %.1f ", Date().timeIntervalSince(began)) + "\(runner.status.second?.name ?? "none") \(checked)\n\(second)\n"
        }
        try out.write(to: base.appendingPathComponent("real-\(kind).txt"), atomically: true, encoding: .utf8)
        runner.close()
        await assertNothingLeft(runner)
        XCTAssertEqual(got.count, 3, out)
        if kind == "both" { XCTAssertFalse(second.isEmpty, out) }
    }
}
