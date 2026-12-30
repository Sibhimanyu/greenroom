import AVFoundation
import XCTest

/// The live editor driven without a window over made-up recordings (night 3): hiding fails safe, what is saved, seen
/// and exported agree, a failed save changes nothing and closing ends all work.
@MainActor final class RoomEditLiveTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("RoomEditLiveTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
        RoomsEditorDoor.shared.linkShared = { _ in false }
    }

    // MARK: Hiding fails safe

    private let corner = RoomEditRect(x: 0.1, y: 0.1, width: 0.3, height: 0.3)

    private func picture(_ from: Double, _ to: Double, _ who: String = "screen") -> RoomEditChange {
        RoomEditChange(kind: .picture, spans: [RoomEditSpan(start: from, end: to)], picture: who,
                       boxes: [RoomEditBox(who: who, x: 0, y: 0, width: 1, height: 1)])
    }

    private func hide(_ from: Double, _ to: Double) -> RoomEditChange {
        RoomEditChange(kind: .hide, spans: [RoomEditSpan(start: from, end: to)], rect: corner)
    }

    func testAChangedPictureCoversAllUntilTheAreaIsPlacedAgain() {
        let area = hide(1, 8)
        let change = picture(3, 5)
        let hidden = RoomEditHiding.own([area], files: RoomEditFiles(takeDuration: 10, changes: []))[0]
        func stretches(_ changes: [RoomEditChange], _ placed: [RoomEditPlaced] = []) -> [RoomEditStretch] {
            RoomEditHiding.stretches(hidden, placed: placed, changes: changes, old: false)
        }
        XCTAssertEqual(stretches([area]), [RoomEditStretch(range: 1...8, rect: corner)])
        XCTAssertEqual(stretches([area, change]), [RoomEditStretch(range: 1...3, rect: corner),
                                                   RoomEditStretch(range: 3...5, rect: nil),
                                                   RoomEditStretch(range: 5...8, rect: corner)])
        let now = RoomEditHiding.picture(at: 4, changes: [change], old: false)
        let there = RoomEditRect(x: 0.5, y: 0.5, width: 0.2, height: 0.2)
        XCTAssertEqual(stretches([area, change], [RoomEditPlaced(mark: area.id, seen: now, rect: there)])[1].rect, there)
        XCTAssertEqual(stretches([area, change], [RoomEditPlaced(mark: area.id, seen: now, rect: nil)]).map(\.range), [1...3, 5...8])
        // Another picture than the one it was placed again over: covered again.
        XCTAssertNil(stretches([area, picture(3, 5, "you")], [RoomEditPlaced(mark: area.id, seen: now, rect: there)])[1].rect)
        // Whoever talks: covered for every turn that shows someone else than it was placed over.
        var talking = picture(0, 10, "you")
        talking.talk = [RoomTalk(start: 0, who: "you"), RoomTalk(start: 4, who: "person.7")]
        var placedOverMe = area
        placedOverMe.seen = RoomEditHiding.picture(at: 1, changes: [talking], old: false)
        let mine = RoomEditHiding.own([placedOverMe], files: RoomEditFiles(takeDuration: 10, changes: []))[0]
        XCTAssertEqual(RoomEditHiding.stretches(mine, placed: [], changes: [talking], old: false).map(\.rect), [corner, nil])
        // The old editor's crop taken back moves the picture too.
        XCTAssertNil(RoomEditHiding.stretches(hidden, placed: [], changes: [area], old: true)[0].rect)
    }

    /// Every frame of the saved file, of the preview and of a part.
    func testNoFrameOfTheOverlapShowsWhatWasHidden() async throws {
        let take = try await makeClip("Take.mp4", seconds: 6)
        var doc = RoomEditDocument()
        doc.apply { $0.changes = [self.hide(1, 5)] }
        XCTAssertTrue(RoomEditStore.save(doc, for: take))

        // Before the picture is changed: the area is hidden and the rest is as recorded.
        let plain = folder.appendingPathComponent("plain.mp4")
        try await RoomEditRender.export(take: take, to: plain)
        for frame in try await frames(plain) where frame.time > 1.2 && frame.time < 4.8 {
            XCTAssertTrue(frame.flat(corner), "hidden at \(frame.time)")
            XCTAssertFalse(frame.flat(RoomEditRect(x: 0.6, y: 0.6, width: 0.3, height: 0.3)), "shown at \(frame.time)")
        }

        doc.apply { $0.changes.append(self.picture(2, 4)) }
        XCTAssertTrue(RoomEditStore.save(doc, for: take))
        let everything = RoomEditRect(x: 0, y: 0, width: 1, height: 1)
        func check(_ found: [Frame], from: Double, to: Double, _ what: String) {
            let inside = found.filter { $0.time >= from && $0.time < to }
            XCTAssertGreaterThan(inside.count, 20, what)
            for frame in inside { XCTAssertTrue(frame.flat(everything), "\(what): the source shows at \(frame.time)") }
        }
        let saved = folder.appendingPathComponent("saved.mp4")
        try await RoomEditRender.export(take: take, to: saved)
        let all = try await frames(saved)
        check(all, from: 2, to: 4, "saved file")
        XCTAssertFalse(all.first { $0.time > 0.3 }!.flat(everything), "only the overlap is covered")
        check(try await frames(item: try await RoomEditRender.playerItem(take: take), times: stride(from: 2.0, to: 3.99, by: 1.0 / 15)),
              from: 2, to: 4, "preview")
        let part = folder.appendingPathComponent("part.mp4")
        try await RoomEditRender.export(recipe: try await RoomEditRender.partRecipe(take: take, range: 1...5, words: [], tall: true),
                                        take: take, to: part)
        check(try await frames(part), from: 1, to: 3, "tall part")

        // The change taken back: the old area is back.
        doc.takeBack(doc.changes[1].id)
        XCTAssertTrue(RoomEditStore.save(doc, for: take))
        let back = folder.appendingPathComponent("back.mp4")
        try await RoomEditRender.export(take: take, to: back)
        for frame in try await frames(back) where frame.time > 2.1 && frame.time < 3.9 {
            XCTAssertTrue(frame.flat(corner))
            XCTAssertFalse(frame.flat(everything))
        }
    }

    /// A label placed low hangs below the frame. It once let the sharp source show through a hidden area beside it.
    func testALabelHangingOffTheFrameUncoversNothing() async throws {
        let take = try await makeTake()
        let model = try await open(take)
        model.actions.seek(1)
        model.actions.hideSomething()
        let mark = try XCTUnwrap(model.state.marks.first)
        let corner = RoomEditRect(x: 0, y: 0.7, width: 0.15, height: 0.3)
        model.actions.moveMark(mark.id, corner)
        model.actions.seek(1)
        model.actions.openText()
        model.actions.typeText("Note")
        model.actions.addText()
        try await settle(model)
        let out = folder.appendingPathComponent("label.mp4")
        try await RoomEditRender.export(take: take, to: out)
        let shown = try await frames(out).first(where: { $0.time >= 1.5 })
        let frame = try XCTUnwrap(shown)
        XCTAssertTrue(frame.flat(corner), "\(frame.range)")
        try await end(model)
    }

    func testTheEditorSaysSoAtOnceAndOffersTwoWaysOut() async throws {
        let take = try await makeTake()
        let model = try await open(take)
        model.actions.seek(1)
        model.actions.pick(1...4)
        model.actions.hideSomething()
        XCTAssertNil(model.state.covered)
        model.actions.pick(2...3)
        model.actions.openPicture()
        model.actions.choosePicture(.screen)
        XCTAssertNotNil(model.state.covered, "at once")
        XCTAssertEqual(model.state.covered?.at ?? 0, 2, accuracy: 0.01)
        model.actions.goToCovered()
        XCTAssertEqual(model.state.playhead, 2.05, accuracy: 0.02)
        let mark = try XCTUnwrap(model.state.covered?.mark)
        XCTAssertEqual(model.state.chosenBox, .mark(mark))
        model.actions.nudge(.right, false)
        XCTAssertNil(model.state.covered, "placed again")
        XCTAssertEqual(model.document.changes.first?.rect?.x ?? 0, 0.35, accuracy: 0.0001, "the old area is as it was")
        model.actions.undo()
        XCTAssertNotNil(model.state.covered)
        model.actions.uncover()
        XCTAssertNil(model.state.covered)
        model.actions.undo()
        model.actions.takeBack(try XCTUnwrap(model.document.changes.last?.id))
        XCTAssertNil(model.state.covered, "the picture is back, and so is the area")
        try await end(model)
    }

    func testASharedRecordingSaysTheEarlierVersionIsStillSeen() async throws {
        let take = try await makeTake()
        RoomsEditorDoor.shared.linkShared = { _ in true }
        let model = try await open(take)
        XCTAssertFalse(model.state.earlierShown)
        model.actions.pick(1...2)
        model.actions.remove()
        XCTAssertTrue(model.state.earlierShown)
        try await end(model)
    }

    // MARK: Every action, at random

    func testSavedSeenAndExportedAgreeOverRandomSequences() async throws {
        let clip = try await makeClip("Source.mp4", seconds: 4)
        let other = try await makeClip("Other.mp4", seconds: 1)
        RoomEditWordsFile(words: [], verbatim: true).save(for: other)
        let tone = try makeTone("Tone.wav", seconds: 4)
        // 40 here; scripts/rooms-edit-random.sh runs as many as wanted, from any seed.
        let asked = ProcessInfo.processInfo.environment
        let seed = asked["ROOM_SEED"].flatMap(UInt64.init) ?? 20261225
        let count = asked["ROOM_SEQUENCES"].flatMap(Int.init) ?? 40
        let first = asked["ROOM_FIRST"].flatMap(Int.init) ?? 0
        for sequence in first..<(first + count) {
            // A seed of its own for each, so any one can be run again alone.
            var random = Seeded(state: seed &+ UInt64(sequence) &* 0x2545_F491_4F6C_DD1D)
            let take = try makeTake(from: clip, voices: sequence % 3 == 0 ? tone : nil, old: sequence % 4 == 1,
                                    name: "s\(sequence)")
            let before = try Data(contentsOf: take)
            let model = try await open(take)
            model.chooseFile = { types, _ in types == [.audio] ? tone : other }
            var done: [String] = []
            for _ in 0..<Int.random(in: 2...9, using: &random) {
                done.append(act(model, &random))
                if done.last == "addMusic" || done.last == "addRecording" { try await settle(model) }
            }
            try await settle(model)
            if sequence % 100 == 0 { print("ROOMSEQUENCE \(sequence)") }
            let told = "seed \(seed) sequence \(sequence): \(done.joined(separator: " "))"
            do {
                try await agree(model, take: take, voices: sequence % 3 == 0, export: true, told)
            } catch {
                XCTFail("\(told): \(error)")
            }
            XCTAssertEqual(try Data(contentsOf: take), before, "the recording, seed \(seed) sequence \(sequence): \(done)")
            try await end(model)
            try? FileManager.default.removeItem(at: take.deletingLastPathComponent())
            if testRun?.failureCount ?? 0 > 0 { break }
        }
    }

    func testAFailedSavePutsEverythingBack() async throws {
        let take = try await makeTake()
        let model = try await open(take)
        model.actions.pick(1...2)
        model.actions.remove()
        model.actions.hideSomething()
        model.actions.pick(0.2...0.6)
        model.actions.faster()
        model.actions.undo()
        try await settle(model)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: take.deletingLastPathComponent().path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: take.deletingLastPathComponent().path) }
        let document = model.document
        let rows = model.state.changes
        let removed = model.state.removed
        let changing: [(String, () -> Void)] = [
            ("undo", { model.actions.undo() }), ("redo", { model.actions.redo() }),
            ("remove", { model.actions.pick(3...3.5); model.actions.remove() }),
            ("faster", { model.actions.pick(3...3.5); model.actions.faster() }),
            ("hide", { model.actions.hideSomething() }),
            ("text", { model.actions.openText(); model.actions.typeText("Hello"); model.actions.addText() }),
            ("trim", { model.actions.trim(0.5, nil) }),
            ("picture", { model.actions.openPicture(); model.actions.choosePicture(.screen) }),
            ("take back", { model.actions.takeBack(rows[0].id) }),
            ("everything", { model.actions.takeBackEverything() }),
        ]
        for (name, action) in changing {
            action()
            XCTAssertEqual(model.document, document, name)
            XCTAssertEqual(model.state.changes, rows, name)
            XCTAssertEqual(model.state.removed, removed, name)
            XCTAssertNotNil(model.state.problem, name)
        }
        XCTAssertEqual(RoomEditStore.read(for: take), .readable(document))
        try await end(model)
    }

    // MARK: An edit that can't be read (night 2)

    private func spoil(_ take: URL) throws {
        try Data(#"{"version":99}"#.utf8).write(to: RoomEditStore.url(for: take))
    }

    func testAnUnreadableEditGivesNoCopyOfTheRecording() async throws {
        let take = try await makeTake()
        try spoil(take)
        let out = folder.appendingPathComponent("out.mp4")
        XCTAssertNotNil(RoomEditStore.refusal(for: take))
        await XCTAssertThrows(try await RoomEditRender.writeCopy(of: take, to: out), "a copy")
        await XCTAssertThrows(try await RoomEditRender.export(take: take, to: out), "an export")
        await XCTAssertThrows(try await RoomEditRender.playerItem(take: take), "a player")
        await XCTAssertThrows(try await RoomEditRender.partRecipe(take: take, range: 1...2, words: [], tall: false), "a part")
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path))
    }

    func testARecordingWithNoEditIsStillCopied() async throws {
        let take = try await makeTake()
        XCTAssertNil(RoomEditStore.refusal(for: take))
        let out = folder.appendingPathComponent("out.mp4")
        try await RoomEditRender.writeCopy(of: take, to: out)
        XCTAssertEqual(try Data(contentsOf: out), try Data(contentsOf: take))
    }

    func testAnUnreadableEditOffersNoPartToSendAndSaysWhy() async throws {
        let clip = try await makeClip("Source.mp4", seconds: 4)
        // With an old editor's edit beside it too: its picture must not take the place of the words.
        for old in [false, true] {
            let take = try makeTake(from: clip, voices: nil, old: old, name: "u\(old)")
            try spoil(take)
            let model = try await open(take)
            try await settle(model)
            XCTAssertFalse(model.state.canSendPart, "old \(old)")
            XCTAssertTrue(model.state.problem?.contains("newer Greenroom or is damaged") == true, model.state.problem ?? "nil")
            model.actions.pick(1...2)
            model.actions.openSendPart()
            XCTAssertNil(model.state.sendPart, "old \(old)")
            try await end(model)
        }
    }

    // MARK: One run of words at a time (night 2)

    /// Stands for the transcriber: a process of its own, which cancelling the task does not end.
    @MainActor private final class Listener {
        var started: [String] = []
        var processes: [Process] = []
        var running: Int { processes.filter(\.isRunning).count }
        var most = 0
        var release = false
        func listen(_ file: URL, _ onStart: (Process) -> Void) async throws -> [ScreenroomSpokenWord] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sleep")
            process.arguments = ["20"]
            try process.run()
            processes.append(process)
            started.append(file.lastPathComponent)
            onStart(process)
            most = max(most, running)
            while process.isRunning && !release { try? await Task.sleep(nanoseconds: 10_000_000) }
            if process.isRunning { process.terminate(); process.waitUntilExit() }
            return [ScreenroomSpokenWord(text: "word", atMs: 100, durationMs: 100)]
        }
    }

    private func waitFor(_ what: String, _ done: () -> Bool) async throws {
        let until = Date().addingTimeInterval(8)
        while !done() {
            if Date() > until { return XCTFail("never: \(what)") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    private func unwritten(_ listener: Listener) async throws -> (RoomEditModel, URL) {
        let take = try await makeTake()
        try FileManager.default.removeItem(at: TakeFiles.url(.roomsWords, for: take))
        let other = try await makeClip("Other.mp4", seconds: 1)
        let model = RoomEditModel(take: take, name: "Made up", done: {}, sendPart: { _, _, _ in })
        model.listenWith = ScreenroomTranscriberSettings()
        model.listen = { file, _, _, onStart in try await listener.listen(file, onStart) }
        model.chooseFile = { _, _ in other }
        return (model, other)
    }

    func testAddingARecordingWhileWordsAreWrittenStartsNoSecondRun() async throws {
        let listener = Listener()
        defer { listener.release = true }
        let (model, other) = try await unwritten(listener)
        try await waitFor("the first run") { listener.started.count == 1 }
        model.actions.addRecording()
        try await waitFor("the recording added") { model.document.changes.contains { $0.kind == .join } }
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(listener.most, 1)
        XCTAssertEqual(listener.started.count, 1, "the run going is left to finish")
        listener.release = true
        try await waitFor("the added recording\u{2019}s words") { listener.started.last == other.lastPathComponent }
        try await waitFor("all written") { model.state.wordsState == .ready }
        XCTAssertEqual(listener.started.count, 2)
        XCTAssertEqual(listener.most, 1)
        model.close()
        try await end(model)
    }

    /// The words go on after the page is left; only the recording going stops them.
    func testLeavingKeepsTheWordRunAndDeletingStopsIt() async throws {
        let listener = Listener()
        defer { listener.release = true }
        let (model, _) = try await unwritten(listener)
        try await waitFor("the first run") { listener.started.count == 1 }
        model.close()
        try await end(model)
        XCTAssertEqual(listener.running, 1)
        try FileManager.default.removeItem(at: model.take)
        try await waitFor("every process stopped") { listener.running == 0 }
    }

    func testClosingAtAnyPointEndsAllWork() async throws {
        let clip = try await makeClip("Source.mp4", seconds: 4)
        let other = try await makeClip("Other.mp4", seconds: 1)
        RoomEditWordsFile(words: [], verbatim: true).save(for: other)
        let tone = try makeTone("Tone.wav", seconds: 4)
        var random = Seeded(state: 7)
        for round in 0..<40 {
            let take = try makeTake(from: clip, voices: tone, old: false, name: "c\(round)")
            var model: RoomEditModel? = RoomEditModel(take: take, name: "Made up", done: {}, sendPart: { url, _, _ in
                try? FileManager.default.removeItem(at: url)
            })
            model?.chooseFile = { types, _ in types == [.audio] ? tone : other }
            model?.chooseSave = { [folder] _ in folder!.appendingPathComponent("saved-\(round).mp4") }
            // Sometimes before anything has loaded.
            if round % 5 != 0, let model {
                try await settle(model)
                for _ in 0..<Int.random(in: 1...5, using: &random) { _ = act(model, &random) }
                if round % 3 == 0 {
                    model.actions.pick(1...3)
                    model.actions.openSendPart()
                    if round % 2 == 0 { model.actions.sendLink() } else { model.actions.sendFile() }
                }
                if round % 7 == 0 { model.actions.play() }
                if round % 11 == 0 { model.actions.openTidy(); model.actions.hearTidy(.quiet) }
                try await Task.sleep(nanoseconds: UInt64.random(in: 0...60_000_000, using: &random))
            }
            let player = try XCTUnwrap(model?.player)
            model?.close()
            let started = Date()
            while (model?.working ?? 0) > 0 && Date().timeIntervalSince(started) < 2 { try await Task.sleep(nanoseconds: 10_000_000) }
            XCTAssertEqual(model?.working, 0, "round \(round)")
            XCTAssertNil(player.currentItem, "round \(round)")
            XCTAssertEqual(player.rate, 0, "round \(round)")
            weak var gone = model
            model = nil
            while gone != nil && Date().timeIntervalSince(started) < 2 { try await Task.sleep(nanoseconds: 10_000_000) }
            XCTAssertNil(gone, "the page is let go, round \(round)")
        }
    }

    // MARK: Stalls

    private final class Weak: @unchecked Sendable {
        weak var reader: AVAssetReader?
        weak var asset: AVURLAsset?
    }

    /// A read that hangs until its reader is cancelled stands in for the hang inside AVFoundation.
    func testFiveStalledSavesHoldNoRecording() async throws {
        let clip = try await makeClip("Stall.mp4", seconds: 1)
        var held: [Weak] = []
        for round in 0..<5 {
            let box = Weak()
            held.append(box)
            do {
                try await stall(clip, box: box, to: folder.appendingPathComponent("stall-\(round).mp4"))
                XCTFail("a hung read ends the save")
            } catch let error as FastExportEngine.ExportError {
                XCTAssertEqual(error.errorDescription, FastExportEngine.ExportError.stalled.errorDescription)
            }
        }
        let started = Date()
        while held.contains(where: { $0.reader != nil || $0.asset != nil }) && Date().timeIntervalSince(started) < 8 {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(held.filter { $0.reader != nil }.count, 0, "readers still held")
        XCTAssertEqual(held.filter { $0.asset != nil }.count, 0, "recordings still held")
    }

    private func stall(_ clip: URL, box: Weak, to out: URL) async throws {
        let asset = AVURLAsset(url: clip)
        box.asset = asset
        try await FastExportEngine.render(asset: asset, videoComposition: nil, audioMix: nil, to: out, fileType: .mp4,
                                          hevc: false, stallLimit: 0.4,
                                          read: { _ in
                                              while box.reader?.status == .reading { usleep(10_000) }
                                              return nil
                                          },
                                          opened: { box.reader = $0 }, onProgress: { _ in })
    }

    // MARK: Driving

    private func open(_ take: URL) async throws -> RoomEditModel {
        let model = RoomEditModel(take: take, name: "Made up", done: {}, sendPart: { url, _, _ in
            try? FileManager.default.removeItem(at: url)
        })
        try await settle(model)
        // A made-up clip has no layers, so who could be shown is said here.
        model.assume(RoomEditCast(hasYou: true, hasScreen: true, people: [.init(id: 7, name: "Maya")]))
        return model
    }

    private func settle(_ model: RoomEditModel) async throws {
        let started = Date()
        while model.working > 0 {
            if Date().timeIntervalSince(started) > 20 { return XCTFail("still working") }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    private func end(_ model: RoomEditModel) async throws {
        model.close()
        try await settle(model)
    }

    /// One press, chosen at random among all the page has.
    private func act(_ model: RoomEditModel, _ random: inout Seeded) -> String {
        let a = model.actions
        let length = max(0.5, model.state.duration)
        func time() -> Double { Double.random(in: 0...length, using: &random) }
        func pick() { let t = time(); a.pick(t...min(length, t + Double.random(in: 0.2...1.5, using: &random))) }
        let names = ["undo", "redo", "remove", "faster", "hide", "text", "music", "join", "trim", "bring", "word", "words",
                     "tidy", "picture", "move", "nudge", "covered", "uncover", "takeBack", "everything", "keys", "seek",
                     "cancelPick", "changes"]
        let name = names.randomElement(using: &random)!
        switch name {
        case "undo": a.undo()
        case "redo": a.redo()
        case "remove": pick(); a.remove()
        case "faster": pick(); a.faster()
        case "hide": pick(); a.hideSomething()
        case "text": a.seek(time()); a.openText(); a.typeText("Note"); a.addText()
        case "music": a.addMusic(); return "addMusic"
        case "join": a.addRecording(); return "addRecording"
        case "trim": if Bool.random(using: &random) { a.trim(time() / 3, nil) } else { a.trim(nil, length - time() / 3) }
        case "bring": a.bringBack(model.state.removed.randomElement(using: &random)?.lowerBound ?? time()); a.bringBackHere()
        case "word": if !model.state.words.isEmpty { a.clickWord(Int.random(in: 0..<model.state.words.count, using: &random)) }
        case "words": if model.state.words.count > 2 { a.pickWords(0, 1); a.remove() }
        case "tidy":
            a.openTidy()
            a.tickTidy(.ums)
            a.applyTidy()
            a.closeCard()
        case "picture":
            if Bool.random(using: &random) { pick() }
            a.openPicture()
            a.choosePicture([RoomPictureChoice.screen, .justYou, .screenAndPeople].randomElement(using: &random)!)
            a.closeCard()
        case "move":
            a.seek(time())
            if let mark = model.state.marks.first {
                a.moveMark(mark.id, RoomEditRect(x: Double.random(in: 0...0.6, using: &random), y: 0.2, width: 0.3, height: 0.2))
            }
        case "nudge": a.chooseBox(model.state.boxes.first); a.nudge(.down, Bool.random(using: &random))
        case "covered": a.goToCovered(); a.nudge(.left, false)
        case "uncover": a.uncover()
        case "takeBack": if let row = model.state.changes.randomElement(using: &random) { a.takeBack(row.id) }
        case "everything": if Int.random(in: 0..<4, using: &random) == 0 { a.takeBackEverything() }
        case "keys": a.seek(time()); a.mark(true, false); a.seek(time()); a.mark(false, false)
            if Bool.random(using: &random) { a.mark(Bool.random(using: &random), true) }
        case "seek": a.seek(time())
        case "cancelPick": a.pick(nil)
        default: a.showChanges(); a.closeCard()
        }
        return name
    }

    /// The saved document, the preview's recipe and an exported file say the same.
    private func agree(_ model: RoomEditModel, take: URL, voices: Bool, export: Bool, _ note: String) async throws {
        let memory = model.document
        switch RoomEditStore.read(for: take) {
        case .readable(let saved):
            XCTAssertEqual(saved.changes, memory.changes, note)
            XCTAssertEqual(saved.ignoresOld, memory.ignoresOld, note)
            XCTAssertEqual(saved.placed, memory.placed, note)
        case .missing: XCTAssertTrue(memory.isEmpty, note)
        case .unreadable: XCTFail("unreadable, \(note)")
        }
        let old = RoomEditRender.old(for: take, rooms: memory)
        let length = try await AVURLAsset(url: take).load(.duration).seconds
        let edit = RoomEditRender.compile(takeDuration: length, old: old, changes: memory.changes, placed: memory.placed ?? [])
        let timeline = RoomEditRender.timeline(of: edit, take: take, takeDuration: length)
        guard !timeline.isEmpty else {
            await XCTAssertThrows(try await RoomEditRender.recipe(take: take), note)
            return
        }
        let recipe = try await RoomEditRender.recipe(take: take)
        // Length and cuts: the page, and the recipe.
        XCTAssertEqual(model.state.kept, timeline.finalDuration, accuracy: 0.01, note)
        XCTAssertEqual(recipe.pieces.map(\.timelineStart), timeline.pieces.map(\.timelineStart), note)
        XCTAssertEqual(recipe.pieces.map(\.timelineEnd), timeline.pieces.map(\.timelineEnd), note)
        for range in model.state.removed {
            let middle = (range.lowerBound + range.upperBound) / 2
            XCTAssertFalse(recipe.pieces.contains { middle > $0.timelineStart && middle < $0.timelineEnd }, "cut, \(note)")
        }
        XCTAssertEqual(recipe.speedRanges.map(\.factor), timeline.speedRanges.map(\.factor), note)
        // Hidden areas and captions.
        let marks = recipe.effects?.annotations ?? []
        func expected(_ kind: String) -> Int {
            edit.annotations.filter { $0.kind == kind && timeline.finalSpan(timelineStart: $0.start, timelineEnd: $0.end,
                                                                          minimum: kind == "blur" ? 0.001 : 0.1) != nil }.count
        }
        XCTAssertEqual(marks.filter { $0.kind == .blur }.count, expected("blur"), note)
        XCTAssertEqual(marks.filter { $0.kind == .text }.count, expected("text"), note)
        XCTAssertEqual(recipe.voiceURLs.map(\.lastPathComponent), voices ? ["me.wav"] : [], note)
        XCTAssertEqual(recipe.overlayAudio != nil, memory.changes.contains { $0.kind == .music }, note)
        guard export else { return }
        let out = folder.appendingPathComponent("agree.mp4")
        try await RoomEditRender.export(take: take, to: out)
        let file = AVURLAsset(url: out)
        let made = try await file.load(.duration).seconds
        XCTAssertEqual(made, model.state.kept, accuracy: 0.15, note)
        let sound = try await file.loadTracks(withMediaType: .audio)
        if voices || recipe.overlayAudio != nil { XCTAssertFalse(sound.isEmpty, "sound, \(note)") }
        // Where the whole picture is covered, the file shows nothing of it.
        let whole = marks.filter { $0.kind == .blur && $0.rect.width > 0.99 && $0.rect.height > 0.99 }
        if let cover = whole.first(where: { $0.end - $0.start > 0.4 }) {
            let at = (cover.start + min(cover.end, made)) / 2
            if at < made - 0.1, let frame = try await frames(out).first(where: { $0.time >= at }) {
                XCTAssertTrue(frame.flat(RoomEditRect(x: 0, y: 0, width: 1, height: 1)),
                              "covered at \(at) frame \(frame.time) of \(made), cover \(cover.start)-\(cover.end), "
                                  + "range \(frame.range), marks \(marks.map { "\($0.kind) \($0.rect) \($0.start)-\($0.end)" }), \(note)")
            }
        }
    }

    private func XCTAssertThrows<T>(_ work: @autoclosure () async throws -> T, _ note: String) async {
        do { _ = try await work(); XCTFail("nothing left should not build, \(note)") } catch {}
    }

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }

    // MARK: Made-up files

    private struct Frame {
        var time: Double
        var width: Int, height: Int
        var luma: [UInt8]

        var range: ClosedRange<UInt8> { (luma.min() ?? 0)...(luma.max() ?? 0) }

        /// Whether nothing of the checkerboard can be made out there: no two points a square apart differ by more
        /// than a blur's slope. (The whole range would also count a blurred label's soft gradient.)
        func flat(_ rect: RoomEditRect) -> Bool {
            let left = Int(rect.x * Double(width)) + 3, right = Int((rect.x + rect.width) * Double(width)) - 3
            let top = Int(rect.y * Double(height)) + 3, bottom = Int((rect.y + rect.height) * Double(height)) - 3
            let step = max(4, width / 20)
            var worst = 0
            for y in stride(from: top, to: max(top + 1, bottom), by: 3) {
                for x in stride(from: left, to: max(left + 1, right), by: 3) {
                    let v = Int(luma[y * width + x])
                    if x + step < right { worst = max(worst, abs(v - Int(luma[y * width + x + step]))) }
                    if y + step < bottom { worst = max(worst, abs(v - Int(luma[(y + step) * width + x]))) }
                }
            }
            return worst < 24
        }
    }

    private static func frame(_ buffer: CVPixelBuffer, at time: Double) -> Frame {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let row = CVPixelBufferGetBytesPerRow(buffer)
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        var luma = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height { for x in 0..<width { luma[y * width + x] = base[y * row + x * 4 + 1] } }
        return Frame(time: time, width: width, height: height, luma: luma)
    }

    private func frames(_ url: URL) async throws -> [Frame] {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: tracks[0], outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var out: [Frame] = []
        while let sample = output.copyNextSampleBuffer() {
            if let buffer = CMSampleBufferGetImageBuffer(sample) {
                out.append(Self.frame(buffer, at: CMSampleBufferGetPresentationTimeStamp(sample).seconds))
            }
        }
        return out
    }

    /// What the preview shows: its item's picture read through its own composition.
    private func frames(item: AVPlayerItem, times: StrideTo<Double>) async throws -> [Frame] {
        let generator = AVAssetImageGenerator(asset: item.asset)
        generator.videoComposition = item.videoComposition
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        var out: [Frame] = []
        for time in times {
            let image = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
            var luma = [UInt8](repeating: 0, count: image.width * image.height)
            let context = CGContext(data: &luma, width: image.width, height: image.height, bitsPerComponent: 8,
                                    bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            out.append(Frame(time: time, width: image.width, height: image.height, luma: luma))
        }
        return out
    }

    private func makeTake() async throws -> URL {
        let clip = try await makeClip("Source.mp4", seconds: 4)
        return try makeTake(from: clip, voices: nil, old: false, name: "one")
    }

    /// A recording in a folder of its own, with words, and if asked a separate voice and an old editor's edit.
    private func makeTake(from clip: URL, voices tone: URL?, old: Bool, name: String) throws -> URL {
        let home = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let take = home.appendingPathComponent("Take.mp4")
        try FileManager.default.copyItem(at: clip, to: take)
        let said = ["um", "hello", "hello", "this.", "is", "made", "up."]
        RoomEditWordsFile(words: said.enumerated().map {
            RoomEditWord(text: $0.element, start: 0.2 + Double($0.offset) * 0.5, end: 0.5 + Double($0.offset) * 0.5)
        }, verbatim: true).save(for: take)
        if let tone {
            let voicesFolder = VoiceStore.folder(for: take)
            try FileManager.default.createDirectory(at: voicesFolder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: tone, to: voicesFolder.appendingPathComponent("me.wav"))
            XCTAssertTrue(VoiceStore.save([VoiceEntry(name: "Me", userID: 1, file: "me.wav", firstHeardMs: 0, secondsHeard: 4)],
                                          in: voicesFolder))
        }
        if old {
            var edit = TakeEditDocument()
            edit.cuts = [.init(id: UUID(), start: 3.5, end: 3.8)]
            edit.annotations = [.init(id: UUID(), kind: "blur", rect: NormRect(x: 0.1, y: 0.1, width: 0.2, height: 0.2), start: 0.5,
                                      end: 3, text: "", color: "yellow")]
            XCTAssertTrue(TakeFolder.saveEdit(edit, for: take))
        }
        return take
    }

    private func makeTone(_ name: String, seconds: Double) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let frames = AVAudioFrameCount(seconds * 16_000)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        for i in 0..<Int(frames) {
            let t = Double(i) / 16_000
            buffer.floatChannelData![0][i] = Int(t) % 2 == 0 ? Float(sin(t * 440 * 2 * .pi) * 0.4) : 0
        }
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        return url
    }

    /// A black and white checkerboard, 160 by 90 at 30 frames: a blur over it can be told from the recording.
    private func makeClip(_ name: String, seconds: Double) async throws -> URL {
        let url = folder.appendingPathComponent(name)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 90])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 160, kCVPixelBufferHeightKey as String: 90])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<Int(seconds * 30) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            CVPixelBufferLockBaseAddress(buffer!, [])
            let base = CVPixelBufferGetBaseAddress(buffer!)!.assumingMemoryBound(to: UInt8.self)
            let row = CVPixelBufferGetBytesPerRow(buffer!)
            for y in 0..<90 {
                for x in 0..<160 {
                    let v: UInt8 = (x / 8 + y / 8) % 2 == 0 ? 235 : 20
                    for c in 0..<3 { base[y * row + x * 4 + c] = v }
                    base[y * row + x * 4 + 3] = 255
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer!, [])
            adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        return url
    }
}
