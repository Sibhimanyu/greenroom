import AVFoundation
import XCTest

/// Editing in rooms (plans/rooms/briefs/step15-editing.md): the list of changes, and that the recording is never
/// written to. Every file here is made up in a temporary folder.
final class RoomEditTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("RoomEditTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private let hundred = RoomEditFiles(takeDuration: 100, changes: [])

    // MARK: The list of changes

    func testTakingBackAnEarlyChangeDoesNotMoveALaterOne() {
        var doc = RoomEditDocument()
        RoomEditRules.remove(10...20, files: hundred, in: &doc)
        RoomEditRules.remove(50...60, files: hundred, in: &doc)
        let later = doc.changes[1]
        doc.takeBack(doc.changes[0].id)
        XCTAssertEqual(doc.changes, [later])
        XCTAssertEqual(RoomEditRules.removed(doc.changes, files: hundred), [50...60])
        doc.undo()
        XCTAssertEqual(RoomEditRules.removed(doc.changes, files: hundred), [10...20, 50...60])
    }

    func testUndoGoesBackOneStepAndNoChangeIsNoStep() {
        var doc = RoomEditDocument()
        doc.apply { _ in }
        XCTAssertFalse(doc.canUndo)
        RoomEditRules.remove(10...20, files: hundred, in: &doc)
        XCTAssertTrue(doc.canUndo)
        doc.undo()
        XCTAssertTrue(doc.changes.isEmpty)
        XCTAssertFalse(doc.canUndo)
    }

    func testAClickBringsBackOnlyThatStretch() {
        var doc = RoomEditDocument()
        doc.apply {
            $0.changes.append(RoomEditChange(kind: .remove, spans: [RoomEditSpan(start: 1, end: 2), RoomEditSpan(start: 5, end: 9)],
                                             tidy: .quiet))
        }
        let stretch = RoomEditRules.removedStretch(at: 6, changes: doc.changes, files: hundred)
        XCTAssertEqual(stretch, 5...9)
        RoomEditRules.bringBack(5...9, files: hundred, in: &doc)
        XCTAssertEqual(RoomEditRules.removed(doc.changes, files: hundred), [1...2])
        RoomEditRules.bringBack(1...2, files: hundred, in: &doc)
        XCTAssertTrue(doc.changes.isEmpty)
    }

    func testJoinedRecordingsKeepTheirOwnTimes() {
        var doc = RoomEditDocument()
        let first = RoomEditChange(kind: .join, path: "/a.mp4", duration: 30)
        let second = RoomEditChange(kind: .join, path: "/b.mp4", duration: 40)
        doc.apply { $0.changes = [first, second] }
        var files = RoomEditFiles(takeDuration: 100, changes: doc.changes)
        RoomEditRules.remove(135...140, files: files, in: &doc)   // 5 to 10 s of the second one
        XCTAssertEqual(doc.changes[2].spans, [RoomEditSpan(source: second.id, start: 5, end: 10)])
        doc.takeBack(first.id)
        files = RoomEditFiles(takeDuration: 100, changes: doc.changes)
        XCTAssertEqual(RoomEditRules.removed(doc.changes, files: files), [105...110])
        doc.takeBack(second.id)
        XCTAssertTrue(doc.changes.isEmpty, "what was done inside a recording goes with it")
    }

    func testTheHandlesAreOneChangeEach() {
        var doc = RoomEditDocument()
        RoomEditRules.setEnds(start: 4, end: nil, files: hundred, in: &doc)
        RoomEditRules.setEnds(start: 8, end: nil, files: hundred, in: &doc)
        RoomEditRules.setEnds(start: nil, end: 90, files: hundred, in: &doc)
        XCTAssertEqual(doc.changes.map(\.tidy), [.before, .after])
        XCTAssertEqual(RoomEditRules.removed(doc.changes, files: hundred), [0...8, 90...100])
        RoomEditRules.setEnds(start: 0, end: nil, files: hundred, in: &doc)
        XCTAssertEqual(doc.changes.map(\.tidy), [.after])
    }

    func testAPickNeverTakesTheNextWord() throws {
        let words = [word("one", 1, 1.4), word("two", 1.42, 1.8), word("three", 2.5, 3)]
        let range = try XCTUnwrap(RoomEditRules.range(of: 1, 1, words: words))
        XCTAssertGreaterThanOrEqual(range.lowerBound, 1.4)
        XCTAssertLessThanOrEqual(range.upperBound, 2.5)
        XCTAssertLessThanOrEqual(range.lowerBound, 1.42)
        XCTAssertGreaterThanOrEqual(range.upperBound, 1.8)
    }

    private func word(_ text: String, _ start: Double, _ end: Double) -> RoomEditWord {
        RoomEditWord(text: text, start: start, end: end)
    }

    // MARK: Tidy up

    func testTidyFindsTheEndsTheQuietAndTheUms() {
        let voiced: [ClosedRange<Double>] = [5...7, 15...40, 46...90, 100...102]
        let words = [word("Okay", 5, 6), word("um,", 20, 20.3), word("the", 21, 21.2), word("the", 21.3, 21.5)]
        let found = RoomEditRules.tidy(voiced: voiced, words: words, duration: 110, verbatim: true, removed: [])
        XCTAssertEqual(found.map(\.kind), [.before, .after, .quiet, .ums])
        XCTAssertEqual(found[0].ranges, [0...14.7])
        XCTAssertEqual(found[0].detail, "\u{201C}Okay\u{201D}")
        XCTAssertEqual(found[1].ranges, [90.6...110])
        XCTAssertEqual(found[2].ranges, [40.5...45.5])
        XCTAssertEqual(found[3].ranges, [20...20.3, 21...21.2])
        var doc = RoomEditDocument()
        let files = RoomEditFiles(takeDuration: 110, changes: [])
        RoomEditRules.applyTidy(found, ticked: [.quiet, .ums], files: files, in: &doc)
        XCTAssertEqual(doc.changes.map(\.tidy), [.quiet, .ums])
        XCTAssertEqual(doc.history.count, 1, "one press, one step")
        let again = RoomEditRules.tidy(voiced: voiced, words: words, duration: 110, verbatim: true,
                                       removed: RoomEditRules.removed(doc.changes, files: files))
        XCTAssertEqual(again.map(\.kind), [.before, .after])
    }

    func testWithoutWordsAsSaidOnlyRepeatsAreOffered() {
        let words = [word("um", 1, 1.3), word("so", 2, 2.2), word("so", 2.3, 2.5)]
        let found = RoomEditRules.tidy(voiced: [0...10], words: words, duration: 10, verbatim: false, removed: [])
        XCTAssertEqual(found.map(\.title), ["Repeats"])
        XCTAssertEqual(found[0].ranges, [2...2.2])
    }

    // MARK: Picture

    func testARecordingOffersOnlyWhatItsFilesCanDraw() {
        XCTAssertEqual(RoomPictureChoice.offered(RoomEditCast()), [])
        XCTAssertEqual(RoomPictureChoice.offered(RoomEditCast(hasYou: true)), [.justYou])
        let both = RoomEditCast(hasYou: true, hasScreen: true, people: [.init(id: 7, name: "Maya")], hasVoices: true)
        XCTAssertEqual(RoomPictureChoice.offered(both), [.everyone, .justYou, .just(7), .screen, .screenAndPeople, .talker])
        for choice in RoomPictureChoice.offered(both) {
            XCTAssertEqual(RoomPictureChoice(word: choice.word), choice)
            for box in choice.boxes(both) {
                XCTAssertTrue(box.x >= 0 && box.y >= 0 && box.x + box.width <= 1.001 && box.y + box.height <= 1.001,
                              "\(choice) \(box)")
            }
        }
    }

    func testWhoeverTalksDoesNotFlicker() {
        let step = 0.02
        func levels(_ loud: [ClosedRange<Double>]) -> [Float] {
            (0..<1000).map { i in loud.contains { $0.contains(Double(i) * step) } ? -20 : -80 }
        }
        let talk = RoomPictureChoice.talk(levels: [("you", levels([0...6, 8...9])), ("person.7", levels([6...8, 12...20]))],
                                          step: step, from: 0, to: 20)
        XCTAssertEqual(talk.first?.who, "you")
        XCTAssertEqual(talk.last?.who, "person.7")
        for (a, b) in zip(talk, talk.dropFirst()) { XCTAssertGreaterThanOrEqual(b.start - a.start, 3) }
    }

    @MainActor func testAChosenPictureCoversOnlyItsStretch() throws {
        let mine = ProgramLayoutSnapshot.Box(role: "mainCamera", sources: ["ownerCamera"],
                                             rect: LayerRect(x: 0, y: 0, width: 1920, height: 1080), radius: 0,
                                             border: false, fit: "fill", nameChip: false)
        let chat = ProgramLayoutSnapshot.Box(role: "chat", sources: [], rect: LayerRect(x: 1, y: 1, width: 10, height: 10),
                                             radius: 0, border: false, fit: "fit", nameChip: false)
        let was = ProgramLayoutSnapshot(shot: "Me", cameraShape: "rounded", chatOn: false, reactionsOn: false,
                                        chatRegion: nil, reactionsRegion: nil, boxes: [mine, chat])
        var timeline = ProgramLayoutTimeline()
        timeline.entries = [ProgramLayoutEntry(t: 0, layout: was)]
        let change = RoomEditChange(kind: .picture, spans: [RoomEditSpan(start: 10, end: 20)], picture: "person.7",
                                    boxes: [RoomEditBox(who: "person.7", x: 0, y: 0, width: 1, height: 1)])
        let out = RoomEditRender.pictured(timeline, changes: [change])
        XCTAssertEqual(out.layout(at: 5), was)
        XCTAssertEqual(out.layout(at: 15)?.boxes.map(\.sources), [["person(7)"], []])
        XCTAssertEqual(out.layout(at: 25), was)
    }

    // MARK: Words and the old editor

    func testTheNewSidecarsAreTheTakesOwn() {
        let take = folder.appendingPathComponent("Take.mp4")
        let owned = TakeFiles.owned(by: take).map(\.lastPathComponent)
        XCTAssertTrue(owned.contains("Take.rooms-edit.json"))
        XCTAssertTrue(owned.contains("Take.rooms-words.json"))
        XCTAssertEqual(RoomEditStore.url(for: take), TakeFiles.url(.roomsEdit, for: take))
    }

    func testAnUnreadableEditIsLeftAsItIs() throws {
        let take = folder.appendingPathComponent("Take.mp4")
        let newer = Data(#"{"version":99,"changes":[],"ignoresOld":false,"history":[]}"#.utf8)
        try newer.write(to: RoomEditStore.url(for: take))
        XCTAssertEqual(RoomEditStore.read(for: take), .unreadable)
        var doc = RoomEditDocument()
        RoomEditRules.remove(1...2, files: hundred, in: &doc)
        XCTAssertFalse(RoomEditStore.save(doc, for: take))
        XCTAssertEqual(try Data(contentsOf: RoomEditStore.url(for: take)), newer)
    }

    // MARK: The recording is never written to

    @MainActor func testEveryKindOfChangeLeavesTheRecordingByteForByte() async throws {
        let take = try await makeClip("Take.mp4", seconds: 8)
        let other = try await makeClip("Other.mp4", seconds: 2)
        let music = try makeTone("Music.wav", seconds: 3, quiet: [])
        var old = TakeEditDocument()
        old.cuts = [.init(id: UUID(), start: 7, end: 7.5)]
        XCTAssertTrue(TakeFolder.saveEdit(old, for: take))
        let before = try Data(contentsOf: take)
        let oldBefore = try Data(contentsOf: TakeFiles.url(.edit, for: take))
        let dated = try FileManager.default.attributesOfItem(atPath: take.path)[.modificationDate] as? Date

        let rect = RoomEditRect(x: 0.2, y: 0.2, width: 0.4, height: 0.2)
        let changes = [
            RoomEditChange(kind: .remove, spans: [RoomEditSpan(start: 1, end: 2)]),
            RoomEditChange(kind: .faster, spans: [RoomEditSpan(start: 2, end: 4)], factor: 2),
            RoomEditChange(kind: .picture, spans: [RoomEditSpan(start: 0, end: 8)], picture: "you",
                           boxes: [RoomEditBox(who: "you", x: 0, y: 0, width: 1, height: 1)]),
            RoomEditChange(kind: .hide, spans: [RoomEditSpan(start: 4, end: 5)], rect: rect),
            RoomEditChange(kind: .text, spans: [RoomEditSpan(start: 5, end: 6)], rect: rect, text: "Attention"),
            RoomEditChange(kind: .music, path: music.path, duration: 3),
            RoomEditChange(kind: .join, path: other.path, name: "Other", duration: 2),
        ]
        var doc = RoomEditDocument()
        for change in changes {
            doc.apply { $0.changes.append(change) }
            XCTAssertTrue(RoomEditStore.save(doc, for: take))
            XCTAssertTrue(RoomEditRender.hasEdit(take: take))
            let out = folder.appendingPathComponent("out-\(change.kind.rawValue).mp4")
            try await RoomEditRender.export(take: take, to: out)
            XCTAssertEqual(try Data(contentsOf: take), before, "after \(change.kind)")
        }
        // 8 s, less 1 removed and 0.5 cut in the old editor, 2 s twice as fast, 2 s joined.
        let whole = try await AVURLAsset(url: folder.appendingPathComponent("out-join.mp4")).load(.duration).seconds
        XCTAssertEqual(whole, 7.5, accuracy: 0.25)

        // Send this part, tall and with words, and a refusal to write over the recording.
        let words = [RoomEditWord(text: "Hello.", start: 2.5, end: 3)]
        let recipe = try await RoomEditRender.partRecipe(take: take, range: 2...4, words: words, tall: true)
        let part = folder.appendingPathComponent("part.mp4")
        try await RoomEditRender.export(recipe: recipe, take: take, to: part)
        let length = try await AVURLAsset(url: part).load(.duration).seconds
        XCTAssertEqual(length, 1, accuracy: 0.2)
        // Sent as a link it is watched in a browser: H.264, a part and a whole recording alike.
        let linked = folder.appendingPathComponent("linked.mp4"), sent = folder.appendingPathComponent("sent.mp4")
        try await RoomEditRender.export(recipe: recipe, take: take, to: linked, forLink: true)
        try await RoomEditRender.writeCopy(of: take, to: sent)
        for file in [linked, sent] {
            let track = try await AVURLAsset(url: file).loadTracks(withMediaType: .video).first
            let format = try await track?.load(.formatDescriptions).first
            XCTAssertEqual(format.map(CMFormatDescriptionGetMediaSubType), kCMVideoCodecType_H264, file.lastPathComponent)
        }
        do {
            try await RoomEditRender.export(take: take, to: take)
            XCTFail("wrote over the recording")
        } catch {}
        for id in doc.changes.map(\.id) { doc.takeBack(id) }
        XCTAssertTrue(RoomEditStore.save(doc, for: take))
        XCTAssertEqual(try Data(contentsOf: take), before)
        XCTAssertEqual(try Data(contentsOf: TakeFiles.url(.edit, for: take)), oldBefore, "the old editor's file")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: take.path)[.modificationDate] as? Date, dated)
    }

    func testTheSoundSaysWhereNobodySpeaks() async throws {
        let file = try makeTone("Talk.wav", seconds: 10, quiet: [3...7])
        let sound = await RoomEditSources.sound(of: file)
        let voiced = sound.voiced
        XCTAssertEqual(voiced.count, 2)
        XCTAssertEqual(voiced.first?.upperBound ?? 0, 3, accuracy: 0.1)
        XCTAssertEqual(voiced.last?.lowerBound ?? 0, 7, accuracy: 0.1)
    }

    // MARK: Night 1: what must stay private

    @MainActor func testATallPartKeepsWhatWasHiddenCovered() {
        for old in [nil, NormRect(x: 0.1, y: 0.05, width: 0.8, height: 0.9), NormRect(x: 0.4, y: 0, width: 0.2, height: 1)] {
            var edit = TakeEditDocument()
            edit.crop = old
            let hidden = NormRect(x: 0.3, y: 0.4, width: 0.4, height: 0.16)
            edit.annotations = [.init(id: UUID(), kind: "blur", rect: hidden, start: 0, end: 5, text: "", color: "yellow")]
            let out = RoomEditRender.partEdit(edit, range: 0...10, total: 10, words: [], tall: true)
            let was = old ?? NormRect(x: 0, y: 0, width: 1, height: 1)
            let now = out.crop!
            XCTAssertEqual(now.width * 16 / (now.height * 9), 9.0 / 16, accuracy: 0.001, "tall")
            XCTAssertGreaterThanOrEqual(now.x, was.x - 0.0001)
            XCTAssertLessThanOrEqual(now.x + now.width, was.x + was.width + 0.0001)
            // Every hidden point of the picture that is still shown is still hidden.
            for i in 0...40 {
                for j in 0...10 {
                    let px = was.x + (hidden.x + hidden.width * Double(i) / 40) * was.width
                    let py = was.y + (hidden.y + hidden.height * Double(j) / 10) * was.height
                    let x = (px - now.x) / now.width, y = (py - now.y) / now.height
                    guard x >= 0, x <= 1, y >= 0, y <= 1 else { continue }
                    let covered = out.annotations.contains {
                        x >= $0.rect.x - 0.0001 && x <= $0.rect.x + $0.rect.width + 0.0001
                            && y >= $0.rect.y - 0.0001 && y <= $0.rect.y + $0.rect.height + 0.0001
                    }
                    XCTAssertTrue(covered, "\(px), \(py) shows with \(String(describing: old))")
                }
            }
        }
    }

    @MainActor func testAPartNeverPrintsRemovedWords() async throws {
        let take = try await makeClip("Take.mp4", seconds: 8)
        var doc = RoomEditDocument()
        doc.apply { $0.changes.append(RoomEditChange(kind: .remove, spans: [RoomEditSpan(start: 2, end: 3)])) }
        XCTAssertTrue(RoomEditStore.save(doc, for: take))
        let words = [word("keep", 1, 1.4), word("secret", 2.2, 2.6), word("this.", 3.5, 4)]
        let recipe = try await RoomEditRender.partRecipe(take: take, range: 0...6, words: words, tall: false)
        let printed = recipe.effects?.annotations.map(\.text).joined(separator: " ") ?? ""
        XCTAssertEqual(printed, "keep this.")
    }

    // MARK: Night 1: saving

    @MainActor func testAPlainCutKeepsSizeFrameRateColourAndLengthAndNeverHangs() async throws {
        let take = try await makeClip("Take.mp4", seconds: 6)
        var edit = TakeEditDocument()
        edit.cuts = [.init(id: UUID(), start: 1, end: 2)]
        let recipe = try ExportRecipeBuilder.build(edit: edit, files: try await VersionRender.files(take: take, edit: edit))
        XCTAssertNil(recipe.cropRectNormalized)
        let source = try await facts(take)
        for round in 0..<6 {
            let out = folder.appendingPathComponent("cut-\(round).mp4")
            try await RoomEditRender.export(recipe: recipe, take: take, to: out)
            let made = try await facts(out)
            XCTAssertEqual(made.size, source.size)
            XCTAssertEqual(made.rate, source.rate, accuracy: 0.5)
            XCTAssertEqual(made.colour, source.colour)
            XCTAssertEqual(made.length, 5, accuracy: 0.1)
        }
    }

    private func facts(_ url: URL) async throws -> (size: CGSize, rate: Float, length: Double, colour: [String]) {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let (size, rate, formats) = try await track.load(.naturalSize, .nominalFrameRate, .formatDescriptions)
        let colour = [kCMFormatDescriptionExtension_ColorPrimaries, kCMFormatDescriptionExtension_TransferFunction,
                      kCMFormatDescriptionExtension_YCbCrMatrix].map { key in
            formats.first.flatMap { CMFormatDescriptionGetExtension($0, extensionKey: key) as? String } ?? "none"
        }
        return (size, rate, try await asset.load(.duration).seconds, colour)
    }

    func testAHungReadEndsAndAMovingOneDoesNot() async {
        func run(limit: TimeInterval, work: @escaping (ExportStop, ExportClock, DispatchGroup) -> Void) async -> ExportWatch.End {
            let group = DispatchGroup(), stop = ExportStop(), clock = ExportClock()
            group.enter()
            return await withCheckedContinuation { done in
                ExportWatch.wait(for: group, on: DispatchQueue(label: "t"), stop: stop, moved: clock, limit: limit,
                                 grace: 0.2, every: 0.05, failed: { false }) { done.resume(returning: $0) }
                work(stop, clock, group)
            }
        }
        // Never ends, never moves.
        let hung = await run(limit: 0.4) { _, _, _ in }
        XCTAssertEqual(hung, .stalled)
        // Slow, but moving for longer than the limit.
        let slow = await run(limit: 0.4) { _, clock, group in
            Task.detached {
                for _ in 0..<10 { try? await Task.sleep(nanoseconds: 100_000_000); clock.moved() }
                group.leave()
            }
        }
        XCTAssertEqual(slow, .finished)
        // Cancel does not wait for the read.
        let started = Date()
        let cancelled = await run(limit: 30) { stop, _, _ in stop.cancel() }
        XCTAssertEqual(cancelled, .stuck)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    }

    func testAChangeThatCannotBeSavedIsNotKept() throws {
        let take = folder.appendingPathComponent("gone/Take.mp4")   // no such folder
        var doc = RoomEditDocument()
        let before = doc
        RoomEditRules.remove(1...2, files: hundred, in: &doc)
        XCTAssertFalse(RoomEditStore.commit(&doc, from: before, for: take))
        XCTAssertEqual(doc, before)
    }

    func testReadingTheSoundStopsWhenItIsCancelled() async throws {
        let file = try makeTone("Long.wav", seconds: 30, quiet: [])
        let task = Task { await RoomEditSources.sound(of: file) }
        task.cancel()
        let sound = await task.value
        XCTAssertLessThan(sound.levels.count, 30 * 1000 / SpeechActivity.frameMs)
    }

    @MainActor func testWhatAJoinedPartAllows() {
        XCTAssertNil(RoomEditRender.pictureTarget(pick: 110...120, takeDuration: 100, whole: false))
        XCTAssertEqual(RoomEditRender.pictureTarget(pick: 90...120, takeDuration: 100, whole: false), 90...100)
        XCTAssertEqual(RoomEditRender.pictureTarget(pick: 110...120, takeDuration: 100, whole: true), 0...100)
        let join = UUID()
        XCTAssertFalse(RoomEditRender.soundsRead([nil: RoomEditSound()], joins: [join]))
        XCTAssertTrue(RoomEditRender.soundsRead([nil: RoomEditSound(), join: RoomEditSound()], joins: [join]))
    }

    func testMusicDipsWhileSomeoneTalksAndRampsNeverOverlap() {
        let ramps = MusicLevels.ramps(from: 0, to: 20, volume: 0.25, fades: true, talking: [0.5...3, 3.4...5, 10...12],
                                      talkingVolume: 0.08)
        for (a, b) in zip(ramps, ramps.dropFirst()) { XCTAssertLessThanOrEqual(a.end, b.start + 0.0001) }
        func level(_ t: Double) -> Float {
            guard let ramp = ramps.first(where: { $0.start <= t && t <= $0.end }) else { return 0.25 }
            return ramp.from + (ramp.to - ramp.from) * Float((t - ramp.start) / (ramp.end - ramp.start))
        }
        XCTAssertEqual(level(4), 0.08, accuracy: 0.001)
        XCTAssertEqual(level(3.2), 0.08, accuracy: 0.001, "a breath does not bring it up")
        XCTAssertEqual(level(11), 0.08, accuracy: 0.001)
        XCTAssertEqual(level(8), 0.25, accuracy: 0.001)
        XCTAssertEqual(level(0), 0, accuracy: 0.001)
        XCTAssertEqual(level(20), 0, accuracy: 0.001)
    }

    // MARK: Night 1: without a mouse

    func testUndoNeedsExactlyCommandAndShiftCommandZRedoes() {
        func key(_ letter: String, command: Bool = true, shift: Bool = false, other: Bool = false, code: UInt16 = 6,
                 typing: Bool = false, focused: Bool = false) -> RoomEditRules.Key? {
            RoomEditRules.key(code: code, letter: letter, command: command, shift: shift, other: other, typing: typing,
                              focused: focused)
        }
        XCTAssertEqual(key("z"), .undo)
        XCTAssertEqual(key("Z", shift: true), .redo)
        XCTAssertNil(key("z", other: true))
        XCTAssertNil(key("z", typing: true))
        XCTAssertEqual(key(" ", command: false, code: 49), .play)
        XCTAssertNil(key(" ", command: false, code: 49, focused: true))
        XCTAssertNil(key("", command: false, code: 123, focused: true))
        XCTAssertEqual(key("i", command: false, code: 34), .start)
        XCTAssertEqual(key("o", command: false, code: 31, focused: true), .end)
        var doc = RoomEditDocument()
        RoomEditRules.remove(10...20, files: hundred, in: &doc)
        let made = doc.changes
        doc.undo()
        XCTAssertTrue(doc.canRedo)
        doc.redo()
        XCTAssertEqual(doc.changes, made)
        doc.undo()
        RoomEditRules.remove(30...40, files: hundred, in: &doc)
        XCTAssertFalse(doc.canRedo)
    }

    func testAPickAndABoxWithoutAMouse() {
        XCTAssertEqual(RoomEditRules.pick(nil, start: true, at: 10, duration: 100), 10...15)
        XCTAssertEqual(RoomEditRules.pick(10...15, start: false, at: 30, duration: 100), 10...30)
        XCTAssertEqual(RoomEditRules.pick(nil, start: false, at: 30, duration: 100), 25...30)
        XCTAssertNil(RoomEditRules.pick(nil, start: true, at: 100, duration: 100))
        let box = RoomEditRect(x: 0.5, y: 0.5, width: 0.3, height: 0.2)
        XCTAssertEqual(RoomEditRules.nudge(box, .left, resize: false).x, 0.48, accuracy: 0.0001)
        XCTAssertEqual(RoomEditRules.nudge(box, .down, resize: true).height, 0.22, accuracy: 0.0001)
        var edge = box
        for _ in 0..<40 { edge = RoomEditRules.nudge(edge, .right, resize: false) }
        XCTAssertEqual(edge.x + edge.width, 1, accuracy: 0.0001)
    }

    // MARK: Made-up files

    private func makeTone(_ name: String, seconds: Double, quiet: [ClosedRange<Double>]) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let frames = AVAudioFrameCount(seconds * 16_000)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        for i in 0..<Int(frames) {
            let t = Double(i) / 16_000
            buffer.floatChannelData![0][i] = quiet.contains { $0.contains(t) } ? 0 : Float(sin(t * 440 * 2 * .pi) * 0.4)
        }
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        return url
    }

    /// A grey H.264 clip, 30 fps.
    private func makeClip(_ name: String, seconds: Double) async throws -> URL {
        let url = folder.appendingPathComponent(name)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180,
            // Tagged as the recorder's files are.
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 180])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<Int(seconds * 30) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            CVPixelBufferLockBaseAddress(buffer!, [])
            memset(CVPixelBufferGetBaseAddress(buffer!)!, Int32(40 + frame % 100), CVPixelBufferGetDataSize(buffer!))
            CVPixelBufferUnlockBaseAddress(buffer!, [])
            adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        return url
    }
}
