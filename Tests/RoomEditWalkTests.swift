import AVFoundation
import XCTest

/// Seeded random walks over the live editor (night 2, round 11), on made-up recordings in a temporary folder. After
/// every step the rules below must hold. A failure prints its seed and steps.
/// `ROOM_EDIT_WALKS=2000 ROOM_SEED=n bash scripts/rooms-test.sh RoomEditWalkTests` for more.
@MainActor final class RoomEditWalkTests: XCTestCase {
    private var folder: URL!
    private var other: URL!
    private var music: URL!
    private var roomsWereOn = false
    /// The recording that gets joined has an edit of its own, in this walk.
    private var otherIsEdited = false
    /// The old editor's file beside this walk's recording cannot be read.
    private var oldUnreadable = false
    /// The old editor hid a chat message and a reaction, in this walk.
    private var oldHidesChat = false

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("RoomEditWalkTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        other = folder.appendingPathComponent("other.mp4")
        try await RoomEditFixtures.clip(other, seconds: 3, on: [0.5...2.5])
        RoomEditWordsFile(words: [RoomEditWord(text: "joined.", start: 1, end: 1.5)], verbatim: true).save(for: other)
        music = other
        roomsWereOn = RoomShareEditedOnly.roomsOn
        RoomShareEditedOnly.roomsOn = true
    }

    override func tearDown() async throws {
        RoomShareEditedOnly.roomsOn = roomsWereOn
        try? FileManager.default.removeItem(at: folder)
    }

    func testRandomEditsKeepTheRules() async throws {
        let environment = ProcessInfo.processInfo.environment
        let walks = environment["ROOM_EDIT_WALKS"].flatMap(Int.init) ?? 12
        let first = environment["ROOM_SEED"].flatMap(UInt64.init) ?? 1
        let clip = folder.appendingPathComponent("source.mp4")
        try await RoomEditFixtures.clip(clip, seconds: 12, on: [1...2, 6...7, 10.5...11.5])
        let bytes = try Data(contentsOf: clip)
        for seed in first..<(first + UInt64(walks)) {
            var random = Seeded(state: seed &* 0x2545_F491_4F6C_DD1D)
            let home = folder.appendingPathComponent("w\(seed)")
            let said = ["um", "hello", "hello", "this.", "is", "made", "up."]
            let take = try RoomEditFixtures.take(from: clip, in: home, words: said.enumerated().map {
                RoomEditWord(text: $0.element, start: 1 + Double($0.offset) * 0.9, end: 1.4 + Double($0.offset) * 0.9)
            })
            if seed % 4 == 1 {
                var old = TakeEditDocument()
                old.cuts = [.init(id: UUID(), start: 8, end: 8.4)]
                old.joins = [.init(id: UUID(), path: other.path, trimStart: 0, trimEnd: 3, duration: 3)]
                XCTAssertTrue(TakeFolder.saveEdit(old, for: take))
            }
            oldUnreadable = seed % 4 == 3
            if oldUnreadable { try Data(#"{"version":999}"#.utf8).write(to: TakeFiles.url(.edit, for: take)) }
            otherIsEdited = seed % 3 == 0
            try? FileManager.default.removeItem(at: RoomEditStore.url(for: other))
            if otherIsEdited {
                var theirs = RoomEditDocument()
                theirs.apply { $0.changes.append(RoomEditChange(kind: .remove, spans: [RoomEditSpan(start: 1, end: 2)])) }
                XCTAssertTrue(RoomEditStore.save(theirs, for: other))
            }
            oldHidesChat = !oldUnreadable && seed % 2 == 1
            if oldHidesChat {
                var removals = TimelineEdits()
                removals.hiddenChatIDs = ["secret"]
                removals.hiddenReactionIDs = ["wave"]
                XCTAssertTrue(TakeFolder.saveRemovals(removals, for: take))
            }
            var model = try await open(take)
            var steps: [String] = []
            for _ in 0..<25 {
                let step = try await act(model, take: take, &random)
                steps.append(step)
                if step == "reopen" || step == "newTake" { model = try await reopen(model, take: take, "seed \(seed): \(steps)") }
                if step == "add" { try await RoomEditFixtures.settle(model) }
                if step == "theirs" { model = try await reopen(model, take: take, "seed \(seed): \(steps)") }
                if step == "spoil" { model = try await startAgain(model, take: take, "seed \(seed): \(steps)") }
                if step == "hear" { try await heard(model, "seed \(seed): \(steps)") }
                check(model, take: take, "seed \(seed): \(steps.joined(separator: " "))")
                if testRun?.failureCount ?? 0 > 0 { return }
            }
            let told = "seed \(seed): \(steps.joined(separator: " "))"
            try undoToTheStartAndBack(model, told)
            model = try await reopen(model, take: take, told)
            check(model, take: take, told)
            if oldUnreadable {
                do {
                    try await RoomEditRender.writeCopy(of: take, to: home.appendingPathComponent("out.mp4"))
                    XCTFail("a copy was made, \(told)")
                } catch {}
                _ = try await RoomEditRender.playerItem(take: take)
            }
            XCTAssertEqual(try Data(contentsOf: take), bytes, "the recording, \(told)")
            model.close()
            try await RoomEditFixtures.settle(model)
            try FileManager.default.removeItem(at: home)
            if testRun?.failureCount ?? 0 > 0 { return }
        }
    }

    /// The rooms edit goes bad from outside; the way out leaves no edit and keeps what was set aside.
    private func startAgain(_ model: RoomEditModel, take: URL, _ note: String) async throws -> RoomEditModel {
        model.close()
        try await RoomEditFixtures.settle(model)
        try Data(#"{"version":999}"#.utf8).write(to: RoomEditStore.url(for: take))
        let now = try await open(take)
        XCTAssertTrue(now.state.canStartAgain, note)
        now.confirmStartAgain = { true }
        now.actions.startAgain()
        try await RoomEditFixtures.settle(now)
        oldUnreadable = false
        oldHidesChat = false
        XCTAssertNil(RoomEditRender.refusal(for: take), note)
        XCTAssertFalse(now.state.canStartAgain, note)
        XCTAssertEqual(now.state.changes, [], note)
        let kept = try FileManager.default.contentsOfDirectory(atPath: take.deletingLastPathComponent().path)
        XCTAssertTrue(kept.contains { $0.contains(".rooms-edit.unreadable-") }, note)
        return now
    }

    private func open(_ take: URL) async throws -> RoomEditModel {
        let model = RoomEditModel(take: take, name: "Made up", done: {}, sendPart: { url, _, _ in
            try? FileManager.default.removeItem(at: url)
        })
        model.chooseFile = { [other, music] types, _ in types == [.audio] ? music : other }
        try await RoomEditFixtures.settle(model)
        model.player.isMuted = true
        model.assume(RoomEditCast(hasYou: true, hasScreen: true, people: [.init(id: 7, name: "Maya")]))
        return model
    }

    /// Close and open again: what comes back is what was closed.
    private func reopen(_ model: RoomEditModel, take: URL, _ note: String) async throws -> RoomEditModel {
        let was = (model.document, model.state.changes, model.state.removed, model.state.kept, model.state.canUndo, model.state.canRedo)
        model.close()
        try await RoomEditFixtures.settle(model)
        let now = try await open(take)
        XCTAssertEqual(now.document, was.0, note)
        XCTAssertEqual(now.state.changes, was.1, note)
        XCTAssertEqual(now.state.removed, was.2, note)
        XCTAssertEqual(now.state.kept, was.3, accuracy: 0.001, note)
        XCTAssertEqual(now.state.canUndo, was.4, note)
        XCTAssertEqual(now.state.canRedo, was.5, note)
        return now
    }

    private func undoToTheStartAndBack(_ model: RoomEditModel, _ note: String) throws {
        let was = model.document
        var steps = 0
        while model.state.canUndo {
            model.actions.undo()
            steps += 1
            if steps > RoomEditDocument.historyLimit { break }
        }
        XCTAssertEqual(model.document.changes, [], "undone to the start, \(note)")
        XCTAssertFalse(model.document.ignoresOld, note)
        XCTAssertNil(model.document.placed.flatMap { $0.isEmpty ? nil : $0 }, note)
        for _ in 0..<steps { model.actions.redo() }
        XCTAssertEqual(model.document.changes, was.changes, "redone, \(note)")
        XCTAssertEqual(model.document.ignoresOld, was.ignoresOld, note)
        XCTAssertEqual(model.document.placed, was.placed, note)
    }

    private func check(_ model: RoomEditModel, take: URL, _ note: String) {
        let doc = model.document, state = model.state
        switch RoomEditStore.read(for: take) {
        case .readable(let saved): XCTAssertEqual(saved, doc, "the file says what is shown, \(note)")
        case .missing: XCTAssertTrue(doc.isEmpty && doc.history.isEmpty, "a change with no file, \(note)")
        case .unreadable: XCTFail("unreadable, \(note)")
        }
        let old = RoomEditRender.old(for: take, rooms: doc)
        let files = RoomEditRender.files(takeDuration: 12, old: old, changes: doc.changes)
        XCTAssertEqual(state.duration, files.duration, accuracy: 0.05, note)
        // What is made: the same pieces the length on screen is of.
        let timeline = RoomEditDrawn.timeline(of: doc, old: RoomEditRender.old(for: take, rooms: RoomEditDocument()), take: take,
                                              takeDuration: state.duration - files.joins.reduce(0) { $0 + $1.duration })
        XCTAssertFalse(timeline.isEmpty, "nothing left of the recording, \(note)")
        XCTAssertEqual(state.kept, timeline.finalDuration, accuracy: 0.001, "length shown, \(note)")
        var end = 0.0
        for piece in timeline.pieces {
            XCTAssertGreaterThan(piece.length, 0, "empty or reversed piece, \(note)")
            XCTAssertGreaterThanOrEqual(piece.timelineStart, end - 0.001, "overlapping pieces, \(note)")
            XCTAssertLessThanOrEqual(piece.timelineEnd, files.duration + 0.001, "outside the recording, \(note)")
            end = piece.timelineEnd
        }
        for change in doc.changes where [.remove, .faster, .hide, .text, .picture].contains(change.kind) {
            XCTAssertFalse(change.spans.isEmpty, "\(change.kind) with nothing in it, \(note)")
            for span in change.spans {
                XCTAssertGreaterThan(span.length, 0, note)
                XCTAssertGreaterThanOrEqual(span.start, -0.001, note)
                XCTAssertNotNil(files.offset(of: span.source), "a piece of a file that is gone, \(note)")
            }
        }
        let oldRows = old.map { ($0.editingIsEmpty ? 0 : 1) + ($0.removals.isEmpty ? 0 : 1) } ?? 0
        XCTAssertEqual(state.changes.count, doc.changes.count + oldRows, "\u{201C}n changes\u{201D}, \(note)")
        XCTAssertEqual(state.canStartAgain, RoomEditRender.unreadable(for: take) != nil, "the way out, \(note)")
        nothingHiddenThereShowsHere(model, take: take, note)
        if oldHidesChat {
            // Hidden in everything that is made until its own row is taken back.
            let shown = Set(doc.shownOld ?? [])
            let made = RoomEditRender.compile(takeDuration: 12, old: old, changes: doc.changes).removals
            XCTAssertEqual(made.hidesChat("secret"), !shown.contains("chat secret"), note)
            XCTAssertEqual(made.hidesReaction("wave"), !shown.contains("reaction wave"), note)
            XCTAssertEqual(state.changes.contains { $0.id == RoomEditState.hiddenRow }, shown.isEmpty, note)
        }
        if let pick = state.picked {
            XCTAssertLessThanOrEqual(pick.upperBound, state.duration + 0.001, "pick past the end, \(note)")
            XCTAssertGreaterThanOrEqual(pick.lowerBound, 0, note)
        }
        if oldUnreadable {
            XCTAssertNotNil(RoomEditRender.refusal(for: take), note)
            XCTAssertFalse(state.canSendPart, "an unreadable old edit, \(note)")
            XCTAssertNil(state.sendPart, note)
            let home = take.deletingLastPathComponent()
            if !FileManager.default.fileExists(atPath: home.appendingPathComponent("Take 2.mp4").path) {
                // Never sent as an edited copy: nothing of the folder is sent at all.
                XCTAssertNotNil(ShareScanner.scan(folder: home, options: ShareOptions()).held, "it would be sent, \(note)")
            }
        }
        if let box = state.chosenBox { XCTAssertTrue(state.boxes.contains(box), "a chosen box that is not there, \(note)") }
        if case .tidy(let tidy) = state.card {
            for range in tidy.found.flatMap(\.ranges) {
                XCTAssertFalse(RoomRanges.covers(range.lowerBound, range.upperBound, in: state.removed), "stale card, \(note)")
            }
        }
    }

    /// The joined recording\u{2019}s edit: what is joined is made from it as it is now, or nothing is made from this one.
    private func nothingHiddenThereShowsHere(_ model: RoomEditModel, take: URL, _ note: String) {
        let doc = model.document
        let edited = RoomEditRender.hasEdit(take: other)
        var behind = !doc.ignoresOld && edited && (RoomOldEdit.read(take).document.joins.isEmpty == false)
        for change in doc.changes where change.kind == .join {
            XCTAssertEqual(change.from, other.path, note)
            if change.made != RoomJoined.mark(other) { behind = true; continue }
            XCTAssertEqual(change.path != other.path, edited, "the recording itself went in, \(note)")
        }
        if behind {
            XCTAssertNotNil(RoomEditRender.refusal(for: take), "what is hidden there would show, \(note)")
        } else if RoomEditRender.unreadable(for: take) == nil {
            XCTAssertNil(RoomEditRender.refusal(for: take), note)
        }
    }

    /// After a press on the strip while Tidy up was playing: the picture gets to that moment.
    private func heard(_ model: RoomEditModel, _ note: String) async throws {
        try await RoomEditFixtures.settle(model)
        let wanted = model.document.changes.isEmpty && model.state.changes.isEmpty ? model.state.playhead : model.state.shown
        for _ in 0..<200 where abs(model.player.currentTime().seconds - wanted) > 0.1 {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(model.player.currentTime().seconds, wanted, accuracy: 0.1, "the press, \(note)")
    }

    /// One thing a person could do, or that could happen under the editor.
    private func act(_ model: RoomEditModel, take: URL, _ random: inout Seeded) async throws -> String {
        let a = model.actions
        let length = max(1, model.state.duration)
        func time() -> Double {
            // The very start and end come up often: that is where the faults are.
            switch Int.random(in: 0..<8, using: &random) {
            case 0: return 0
            case 1: return length
            default: return Double.random(in: 0...length, using: &random)
            }
        }
        func pick() {
            let t = time()
            a.pick(t...min(length, t + [0.05, 0.3, 1.5, 4, length][Int.random(in: 0..<5, using: &random)]))
        }
        let names = ["undo", "redo", "remove", "faster", "hide", "text", "add", "trim", "bring", "word", "words", "tidy",
                     "tidyApply", "untick", "picture", "move", "nudge", "uncover", "takeBack", "takeBack", "everything",
                     "handle", "handle", "hear", "keys", "seek", "close", "reopen", "newTake", "diskFull", "gone", "sendPart",
                     "emptyFile", "spoil", "theirs"]
        let name = names.randomElement(using: &random)!
        switch name {
        case "undo":
            let was = model.document
            if model.state.canUndo {
                a.undo()
                a.redo()
                XCTAssertEqual(model.document.changes, was.changes, "undo then redo")
                XCTAssertEqual(model.document.placed, was.placed, "undo then redo")
                a.undo()
            }
        case "redo": a.redo()
        case "theirs":
            // The recording that gets joined is edited, or its edit taken back.
            var theirs = RoomEditRender.rooms(for: other)
            if theirs.changes.isEmpty {
                theirs.apply { $0.changes.append(RoomEditChange(kind: .remove, spans: [RoomEditSpan(start: 1, end: 2)])) }
            } else {
                theirs.apply { $0.changes = [] }
            }
            XCTAssertTrue(RoomEditStore.save(theirs, for: other))
        case "remove": pick(); a.remove()
        case "faster": pick(); a.faster()
        case "hide": if Bool.random(using: &random) { pick() } else { a.pick(nil); a.seek(time()) }; a.hideSomething()
        case "text": a.seek(time()); a.openText(); a.typeText("Note"); a.addText()
        case "add": if Bool.random(using: &random) { a.addMusic() } else { a.addRecording() }
        case "trim": if Bool.random(using: &random) { a.trim(time(), nil) } else { a.trim(nil, time()) }
        case "bring": a.bringBack(model.state.removed.randomElement(using: &random)?.lowerBound ?? time()); a.bringBackHere()
        case "word": if !model.state.words.isEmpty { a.clickWord(Int.random(in: 0..<model.state.words.count, using: &random)) }
        case "words": if model.state.words.count > 2 { a.pickWords(0, 1); a.remove() }
        case "tidy": a.openTidy()
        case "tidyApply":
            a.openTidy()
            guard case .tidy(let tidy) = model.state.card, !tidy.ticked.isEmpty else { a.closeCard(); break }
            let was = model.document
            a.applyTidy()
            if model.document != was { XCTAssertEqual(model.state.kept, tidy.after, accuracy: 0.001, "the card\u{2019}s length") }
        case "untick": a.tickTidy([.ums, .quiet, .before, .after].randomElement(using: &random)!)
        case "picture": if Bool.random(using: &random) { pick() }; a.openPicture()
            a.choosePicture([RoomPictureChoice.screen, .justYou, .screenAndPeople].randomElement(using: &random)!)
        case "move":
            a.seek(time())
            if let mark = model.state.marks.first {
                a.moveMark(mark.id, RoomEditRect(x: Double.random(in: 0...0.6, using: &random), y: 0.2, width: 0.3, height: 0.2))
            }
        case "nudge": a.chooseBox(model.state.boxes.first); a.nudge(.down, Bool.random(using: &random))
        case "uncover": a.uncover()
        case "takeBack":
            // Only its own goes: everything else is left as it was.
            guard let row = model.state.changes.randomElement(using: &random),
                  let gone = model.document.changes.first(where: { $0.id == row.id }), gone.kind != .join else {
                if let row = model.state.changes.randomElement(using: &random) { a.takeBack(row.id) }
                break
            }
            let others = model.document.changes.filter { $0.id != row.id }
            a.takeBack(row.id)
            if model.state.problem == nil { XCTAssertEqual(model.document.changes, others, "take back") }
        case "everything": if Int.random(in: 0..<3, using: &random) == 0 { a.takeBackEverything() }
        case "keys": a.seek(time()); a.mark(true, false); a.seek(time()); a.mark(false, false)
            if Bool.random(using: &random) { a.mark(Bool.random(using: &random), true) }
        case "seek": a.seek(time())
        case "handle":
            // A handle that is there goes back out when dragged to the end; where there is none, that drag would have
            // done nothing.
            let start = Bool.random(using: &random)
            let state = model.state, at = start ? state.startsAt : state.endsAt
            guard start ? at > 0.5 : at < state.duration - 0.5 else { break }
            let was = model.document
            a.trim(start ? 0 : nil, start ? nil : state.duration)
            let now = start ? model.state.startsAt : model.state.endsAt
            if start ? state.startMoves : state.endMoves {
                XCTAssertTrue(start ? now < at - 0.01 : now > at + 0.01, "a handle that did not move, \(start) \(at) \(now)")
            } else {
                XCTAssertEqual(now, at, accuracy: 0.05, "a handle that would have moved, \(start)")
                if model.document != was { a.undo() }
            }
        case "hear":
            a.openTidy()
            guard case .tidy(let tidy) = model.state.card, let found = tidy.found.first else { a.closeCard(); return "no parts" }
            a.hearTidy(found.kind)
            let t = time()
            a.seek(t)
            XCTAssertEqual(model.state.playhead, min(t, model.state.duration), accuracy: 0.001, "the press")
            XCTAssertFalse(model.state.playing, "the press ends the hearing")
        case "close": a.closeCard()
        case "reopen", "spoil": break
        case "emptyFile":
            // A side file of no bytes is no edit: nothing about the recording changes.
            let side: [TakeFiles.Sidecar] = [.arrangement, .removals]
            let file = TakeFiles.url(side.randomElement(using: &random)!, for: take)
            guard !FileManager.default.fileExists(atPath: file.path) else { return "no empty file" }
            let was = RoomEditRender.refusal(for: take)
            try Data().write(to: file)
            XCTAssertEqual(RoomEditRender.refusal(for: take), was, "a file of no bytes")
            try FileManager.default.removeItem(at: file)
        case "newTake":
            try Data("another".utf8).write(to: take.deletingLastPathComponent().appendingPathComponent("Take 2.mp4"))
        case "diskFull", "gone":
            let was = (model.document, model.state.changes, model.state.removed)
            let away = take.appendingPathExtension("away")
            let home = take.deletingLastPathComponent().path
            if name == "gone" { try FileManager.default.moveItem(at: take, to: away) }
            else { try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: home) }
            pick()
            a.remove()
            let changed = model.document != was.0
            if name == "gone" { try FileManager.default.moveItem(at: away, to: take) }
            else { try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: home) }
            XCTAssertFalse(changed, "a change that could not be kept, \(name)")
            XCTAssertEqual(model.state.changes, was.1, name)
            XCTAssertEqual(model.state.removed, was.2, name)
        case "sendPart": pick(); a.openSendPart(); a.cancelSend()
        default: break
        }
        return name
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
}
