//
//  RoomEditRender.swift
//  Greenroom Rooms
//
//  A rooms edit made into what plays: the changes (`RoomEditDocument`) laid over the old editor's file become the
//  one edit document the export pipeline already reads, and the chosen pictures are written into a copy of the
//  take's layout timeline in memory. Watch, the editor, Save and Send all come through here, so they cannot show
//  different things. Nothing here writes to the recording or to any file beside it.
//

import AVFoundation
import Foundation

extension Notification.Name {
    /// A recording's edit changed (object: the recording's file URL). Send and its link follow the latest one.
    static let roomEditChanged = Notification.Name("roomEditChanged")
    /// A change was just saved and the editor is still open: a link to the recording is behind from now.
    static let roomEditSaved = Notification.Name("roomEditSaved")
}

@MainActor enum RoomEditRender {
    /// Music sits this loud when nobody speaks, and this loud under the talking.
    static let musicVolume = 0.25
    static let musicUnderTalking: Float = 0.08

    // MARK: Rules of the live editor

    /// The part of the recording itself a picture choice is for: the pick, or all of it. Nil when the pick is all
    /// in a recording joined after it, whose picture can't be changed.
    static func pictureTarget(pick: ClosedRange<Double>?, takeDuration: Double, whole: Bool) -> ClosedRange<Double>? {
        guard !whole, let pick else { return 0...max(0.1, takeDuration) }
        guard pick.lowerBound < takeDuration - 0.05 else { return nil }
        return pick.lowerBound...min(pick.upperBound, takeDuration)
    }

    /// Tidy up waits for the sound of the recording and of everything joined to it.
    static func soundsRead(_ sounds: [UUID?: RoomEditSound], joins: [UUID]) -> Bool {
        sounds[nil] != nil && joins.allSatisfy { sounds[$0] != nil }
    }

    // MARK: Music under the talking

    /// Loudness of the files that have been read for the music, by what they were then.
    private static var heard: [String: [ClosedRange<Double>]] = [:]

    private static func voiced(_ file: URL) async -> [ClosedRange<Double>] {
        let facts = try? FileManager.default.attributesOfItem(atPath: file.path)
        let key = "\(file.path)|\(facts?[.size] ?? 0)|\(facts?[.modificationDate] ?? Date.distantPast)"
        if let known = heard[key] { return known }
        let found = await RoomEditSources.sound(of: file).voiced
        if !Task.isCancelled { heard[key] = found }
        return found
    }

    /// When someone speaks, on the edited video's own time.
    static func talking(edit: TakeEditDocument, take: URL, takeDuration: Double) async -> [ClosedRange<Double>] {
        let timeline = timeline(of: edit, take: take, takeDuration: takeDuration)
        var files = [(url: take, offset: 0.0)]
        var at = takeDuration
        for join in edit.joins {
            files.append((URL(fileURLWithPath: join.path), at))
            at += join.duration ?? 0
        }
        var out: [ClosedRange<Double>] = []
        for file in files {
            for range in await voiced(file.url) {
                guard let span = timeline.finalSpan(timelineStart: file.offset + range.lowerBound,
                                                    timelineEnd: file.offset + range.upperBound),
                      span.end > span.start else { continue }
                out.append(span.start...span.end)
            }
        }
        return out
    }

    // MARK: What the file says

    static func rooms(for take: URL) -> RoomEditDocument {
        if case .readable(let doc) = RoomEditStore.read(for: take) { return doc }
        return RoomEditDocument()
    }

    /// What is left of the old editor's edit, when it can be read (`RoomOldEdit.kept`).
    static func old(for take: URL, rooms doc: RoomEditDocument) -> TakeEditDocument? {
        let reading = RoomOldEdit.read(take)
        return reading.problem == nil ? RoomOldEdit.kept(reading.document, rooms: doc) : nil
    }

    /// Why nothing to send or save may be made from this recording: an edit of it cannot be read, or a recording
    /// joined to it may show what that one hides (`RoomJoined`). Watching it on this Mac is not refused.
    static func refusal(for take: URL) -> String? { unreadable(for: take) ?? RoomJoined.why(take) }

    /// An edit of this recording, made here or in the old editor, cannot be read, and may hide something.
    static func unreadable(for take: URL) -> String? {
        if let why = RoomEditStore.refusal(for: take) { return why }
        return RoomOldEdit.read(take).problem == nil ? nil : RoomEditStore.Unreadable().errorDescription
    }

    /// The recording as it is edited, for a link; the recording itself when nothing is changed.
    static func writeCopy(of take: URL, to destination: URL,
                          onProgress: @escaping (Double) -> Void = { _ in }) async throws {
        try check(take)
        if needsMaking(take: take) { return try await export(take: take, to: destination, forLink: true, onProgress: onProgress) }
        try FileManager.default.copyItem(at: take, to: destination)
    }

    /// Why, as an error.
    struct Held: LocalizedError { var errorDescription: String? }

    private static func check(_ take: URL) throws {
        if unreadable(for: take) != nil { throw RoomEditStore.Unreadable() }
        if let why = RoomJoined.why(take) { throw Held(errorDescription: why) }
    }

    static func hasEdit(take: URL) -> Bool {
        let doc = rooms(for: take)
        return !doc.changes.isEmpty || doc.reactions != nil || doc.reactionsShown != nil || old(for: take, rooms: doc) != nil
    }

    // MARK: Changes into the one edit document

    static func files(takeDuration: Double, old: TakeEditDocument?, changes: [RoomEditChange]) -> RoomEditFiles {
        RoomEditFiles(takeDuration: takeDuration, changes: changes,
                      extra: (old?.joins ?? []).map { ($0.id, $0.duration ?? 0) })
    }

    /// The old editor moved the picture about, so what is placed with it on is not placed without it.
    static func movesPicture(_ old: TakeEditDocument?) -> Bool {
        guard let old else { return false }
        return old.crop != nil || old.arrangement != TakeArrangement()
    }

    /// The old editor's blurs, to be held to the picture they were placed over like any other.
    static func oldHidden(_ old: TakeEditDocument?) -> [RoomEditHidden] {
        (old?.annotations ?? []).filter { $0.kind == "blur" }.map {
            RoomEditHidden(mark: $0.id, rect: RoomEditRect(x: $0.rect.x, y: $0.rect.y, width: $0.rect.width, height: $0.rect.height),
                           seen: movesPicture(old) ? "old|" : "", ranges: [$0.start...max($0.start, $0.end)])
        }
    }

    /// Every hidden thing of an edit, with what covers it over time.
    static func covers(takeDuration: Double, old: TakeEditDocument?, changes: [RoomEditChange],
                       placed: [RoomEditPlaced]) -> [(hidden: RoomEditHidden, stretches: [RoomEditStretch])] {
        let files = files(takeDuration: takeDuration, old: old, changes: changes)
        return (oldHidden(old) + RoomEditHiding.own(changes, files: files)).map {
            ($0, RoomEditHiding.stretches($0, placed: placed, changes: changes, old: movesPicture(old)))
        }
    }

    static func compile(takeDuration: Double, old: TakeEditDocument?, changes: [RoomEditChange],
                        placed: [RoomEditPlaced] = []) -> TakeEditDocument {
        var out = old ?? TakeEditDocument()
        let files = files(takeDuration: takeDuration, old: old, changes: changes)
        for change in changes {
            let ranges = RoomEditRules.ranges(of: change, files: files)
            switch change.kind {
            case .remove:
                out.cuts += ranges.map { .init(id: UUID(), start: $0.lowerBound, end: $0.upperBound) }
            case .faster:
                out.speed += ranges.map { .init(id: UUID(), start: $0.lowerBound, end: $0.upperBound,
                                                factor: change.factor ?? RoomEditRules.faster) }
            case .text:
                guard let r = change.rect else { continue }
                out.annotations += ranges.map {
                    .init(id: change.id, kind: "text", rect: NormRect(x: r.x, y: r.y, width: r.width, height: r.height),
                          start: $0.lowerBound, end: $0.upperBound, text: change.text ?? "", color: "white")
                }
            case .hide:
                continue
            case .music:
                guard let path = change.path, let length = change.duration else { continue }
                out.music = .init(path: path, volume: musicVolume, start: 0, duration: length, clipStart: 0,
                                  clipEnd: length, loops: true, fades: true)
            case .join:
                guard let path = change.path, let length = change.duration else { continue }
                out.joins.append(.init(id: change.id, path: path, trimStart: 0, trimEnd: length, duration: length))
            case .picture:
                continue
            }
        }
        // A hidden area is placed on the picture as it stands still. A zoom over clicks moves what is under it, so
        // with something hidden here there is no zoom.
        if changes.contains(where: { $0.kind == .hide }) || !placed.isEmpty { out.effects.autoZoom = false }
        // Blurs last, each held to the picture it was placed over.
        let covered = covers(takeDuration: takeDuration, old: old, changes: changes, placed: placed)
        let ids = Set(covered.map(\.hidden.mark))
        out.annotations.removeAll { $0.kind == "blur" && ids.contains($0.id) }
        for item in covered {
            out.annotations += item.stretches.map { stretch in
                let r = stretch.rect ?? RoomEditHiding.everything
                let edge = stretch.rect == nil ? RoomEditHiding.edge : 0
                return .init(id: item.hidden.mark, kind: "blur", rect: NormRect(x: r.x, y: r.y, width: r.width, height: r.height),
                             start: max(0, stretch.range.lowerBound - edge), end: stretch.range.upperBound + edge, text: "",
                             color: ExportRecipeBuilder.strongBlur)
            }
        }
        return out
    }

    // MARK: The edit's own timeline

    /// What is kept of the recording and of what was joined, the ends and speed included.
    static func timeline(of edit: TakeEditDocument, take: URL, takeDuration: Double) -> EditTimeline {
        var segments = [EditSegment(id: UUID(), url: take, fileDuration: takeDuration,
                                    srcStart: min(edit.trimStart, takeDuration),
                                    srcEnd: min(edit.trimEnd ?? takeDuration, takeDuration))]
        segments += edit.joins.map {
            EditSegment(id: $0.id, url: URL(fileURLWithPath: $0.path), fileDuration: $0.duration ?? 0,
                        srcStart: $0.trimStart, srcEnd: $0.trimEnd)
        }
        return EditSequence(segments: segments).timeline(
            cuts: edit.cuts.map { (start: $0.start, end: $0.end) },
            speed: edit.speed.map { EditSpeedSpan(start: $0.start, end: $0.end, factor: $0.factor) })
    }

    /// The words that are still in the edit: a removed one is never printed or used as a name.
    static func kept(_ words: [RoomEditWord], in timeline: EditTimeline) -> [RoomEditWord] {
        words.filter { word in
            let middle = (word.start + word.end) / 2
            return timeline.pieces.contains { middle >= $0.timelineStart && middle < $0.timelineEnd }
        }
    }

    // MARK: The picture

    /// The take's layout timeline with the chosen pictures written into it (a later choice wins). The chat and
    /// reactions boxes stay where the recording had them.
    static func pictured(_ timeline: ProgramLayoutTimeline, changes: [RoomEditChange]) -> ProgramLayoutTimeline {
        var out = timeline
        // A room\u{2019}s take keeps the room\u{2019}s places for what was chosen, and its camera-off tiles as they came and went.
        func placed(_ boxes: [ProgramLayoutSnapshot.Box], _ snapshot: ProgramLayoutSnapshot) -> [ProgramLayoutSnapshot.Box] {
            guard snapshot.roomLook != nil else { return boxes }
            var sources = DirectorSources()
            sources.faces = snapshot.faceTiles
            let chosen = boxes.compactMap { b -> ResolvedBox? in
                guard let role = ShotRole(rawValue: b.role) else { return nil }
                return ResolvedBox(id: b.role, role: role, sources: b.sources.compactMap(ShotBoxRules.source),
                                   rect: CGRect(x: b.rect.x, y: b.rect.y, width: b.rect.width, height: b.rect.height),
                                   radius: b.radius, border: b.border, fit: ShotFit(rawValue: b.fit) ?? .fill, nameChip: b.nameChip)
            }
            let shot = ResolvedShot(background: ShotStandard.background, boxes: chosen, fellBackToStage: false)
            return RoomStageLook.arrange(shot, sources).boxes.map { box in
                ProgramLayoutSnapshot.Box(role: box.role.rawValue, sources: box.sources.map { "\($0)" }, rect: LayerRect(box.rect),
                                          radius: box.radius, border: box.border, fit: box.fit.rawValue, nameChip: box.nameChip,
                                          more: box.more > 0 ? box.more : nil)
            }
        }
        for change in changes where change.kind == .picture {
            for span in change.spans where span.source == nil && span.length > 0.05 {
                var steps: [(t: Double, boxes: [RoomEditBox])] = []
                if let talk = change.talk, !talk.isEmpty {
                    for turn in talk where turn.start < span.end {
                        steps.append((max(turn.start, span.start),
                                      [RoomEditBox(who: turn.who, x: 0, y: 0, width: 1, height: 1)]))
                    }
                    if let first = steps.first, first.t > span.start { steps.insert((span.start, first.boxes), at: 0) }
                } else if let boxes = change.boxes, !boxes.isEmpty {
                    steps = [(span.start, boxes)]
                }
                guard !steps.isEmpty, let base = out.layout(at: span.start) else { continue }
                let after = out.layout(at: span.end)
                out.entries.removeAll { $0.layout != nil && $0.t >= span.start && $0.t <= span.end }
                // The first entry also covers the time before it: keep what was there before the stretch.
                if span.start > 0, !out.entries.contains(where: { $0.layout != nil && $0.t < span.start }) {
                    out.entries.append(ProgramLayoutEntry(t: 0, layout: base))
                }
                for (index, step) in steps.enumerated() {
                    let end = index + 1 < steps.count ? steps[index + 1].t : span.end
                    // A camera that went off or on inside the stretch starts a piece of its own.
                    var faces = timeline.layout(at: step.t)?.faces
                    var pieces = [(t: step.t, faces: faces)]
                    for entry in timeline.entries where entry.t > step.t && entry.t < end {
                        guard let layout = entry.layout, layout.faces != faces else { continue }
                        faces = layout.faces
                        pieces.append((entry.t, faces))
                    }
                    for piece in pieces {
                        var snapshot = base
                        snapshot.shot = "Edit"
                        snapshot.faces = piece.faces
                        snapshot.boxes = placed(step.boxes.map(box), snapshot)
                            + base.boxes.filter { $0.role == "chat" || $0.role == "reactions" }
                        out.entries.append(ProgramLayoutEntry(t: piece.t, layout: snapshot))
                    }
                }
                if let after { out.entries.append(ProgramLayoutEntry(t: span.end, layout: after)) }
                out.entries = out.entries.enumerated().sorted { ($0.element.t, $0.offset) < ($1.element.t, $1.offset) }
                    .map(\.element)
            }
        }
        return out
    }

    private static func box(_ b: RoomEditBox) -> ProgramLayoutSnapshot.Box {
        let size = TakeComposeRules.programSize
        let role: String, source: String
        switch b.who {
        case "you": (role, source) = ("mainCamera", "ownerCamera")
        case "screen": (role, source) = ("share", "ownerScreen")
        case "share": (role, source) = ("share", "share")
        default: (role, source) = ("activeSpeaker", SceneWho.source(b.who) ?? b.who)
        }
        let whole = b.width > 0.99 && b.height > 0.99
        return ProgramLayoutSnapshot.Box(
            role: role, sources: [source],
            rect: LayerRect(x: b.x * size.width, y: b.y * size.height, width: b.width * size.width, height: b.height * size.height),
            radius: whole ? 0 : ShotStandard.radius, border: !whole,
            fit: role == "share" ? "fit" : "fill", nameChip: role == "activeSpeaker" && !whole,
            shape: whole ? "rectangle" : "rounded")
    }

    /// Who the take kept a picture of.
    static func cast(take: URL) -> RoomEditCast {
        let contents = TakeFolder.read(take)
        guard TakeEditRules.defaultsOn(contents.capabilities), let source = contents.composeSource else { return RoomEditCast() }
        let plan = source.plan
        let presence = MeetingPresence(events: source.document.events)
        return RoomEditCast(
            hasYou: plan.hasYou,
            hasScreen: plan.needs.contains(.screen),
            hasShare: plan.share != nil,
            people: plan.people.compactMap { track in
                track.id.map { .init(id: $0, name: presence.name(of: $0, at: 0) ?? track.name) }
            },
            hasVoices: !contents.voices.isEmpty)
    }

    // MARK: What plays

    static func recipe(take: URL) async throws -> ExportRecipe {
        if RoomEditStore.refusal(for: take) != nil { throw RoomEditStore.Unreadable() }
        let doc = rooms(for: take)
        let old = old(for: take, rooms: doc)
        let length = (try? await AVURLAsset(url: take).load(.duration))?.seconds ?? 0
        let (edit, joined) = switched(doc.reactions, doc.reactionsShown, silenced(
            compile(takeDuration: length, old: old, changes: doc.changes, placed: doc.placed ?? []),
            take: take, takeDuration: length))
        let files = try await VersionRender.files(take: take, edit: edit)
        var recipe = try ExportRecipeBuilder.build(edit: edit, files: files)
        recipe.joinedRemovals = joined
        if var program = recipe.program {
            program.timeline = pictured(program.timeline, changes: doc.changes)
            recipe.program = program
        }
        // Only music added here dips; an old editor's music plays as it was set.
        if doc.changes.contains(where: { $0.kind == .music }), recipe.overlayAudio != nil {
            recipe.overlayAudio?.talking = await talking(edit: edit, take: take, takeDuration: length)
            recipe.overlayAudio?.talkingVolume = musicUnderTalking
        }
        return recipe
    }

    static func playerItem(take: URL) async throws -> AVPlayerItem {
        try await VersionRender.playerItem(recipe: try await recipe(take: take))
    }

    // MARK: Send this part

    /// Extra cover round a hidden part after the picture is cut narrower, as a fraction of the new picture.
    static let hiddenMargin = 0.015

    private static let wholePicture = NormRect(x: 0, y: 0, width: 1, height: 1)

    /// The tall picture (9:16), from the middle of what the edit shows now: an old editor's crop stays inside it.
    static func tallCrop(within old: NormRect?, canvasAspect: Double) -> NormRect {
        let was = old ?? wholePicture
        let width = was.height * 9 / 16 / canvasAspect
        if width <= was.width {
            return NormRect(x: was.x + (was.width - width) / 2, y: was.y, width: width, height: was.height)
        }
        let height = was.width * canvasAspect * 16 / 9
        return NormRect(x: was.x, y: was.y + (was.height - height) / 2, width: was.width, height: height)
    }

    /// Marks are fractions of the picture that is shown, so a new crop moves them. What was hidden stays covered, with
    /// a little more; nil when none of it is in the new picture. Words are kept whole inside it.
    static func moved(_ mark: TakeEditDocument.Annotation, from old: NormRect, into new: NormRect) -> TakeEditDocument.Annotation? {
        var out = mark
        let r = mark.rect
        var x = (old.x + r.x * old.width - new.x) / new.width
        var y = (old.y + r.y * old.height - new.y) / new.height
        var width = r.width * old.width / new.width
        var height = r.height * old.height / new.height
        switch mark.kind {
        case "blur":
            let left = max(0, min(x, x + width) - hiddenMargin), right = min(1, max(x, x + width) + hiddenMargin)
            let top = max(0, min(y, y + height) - hiddenMargin), bottom = min(1, max(y, y + height) + hiddenMargin)
            guard right > left, bottom > top else { return nil }
            (x, y, width, height) = (left, top, right - left, bottom - top)
        case "text":
            width = min(1, width)
            height = min(1, height)
            x = min(max(0, x), 1 - width)
            y = min(max(0, y), 1 - height)
        default:
            break
        }
        out.rect = NormRect(x: x, y: y, width: width, height: height)
        return out
    }

    /// The edit with everything outside `range` cut too, with the words written on the picture and a tall crop
    /// when asked. `range` is in the strip's seconds; `words` are the ones still in the edit.
    static func partEdit(_ edit: TakeEditDocument, range: ClosedRange<Double>, total: Double,
                         words: [RoomEditWord], tall: Bool, canvasAspect: Double = 16.0 / 9) -> TakeEditDocument {
        var out = edit
        if range.lowerBound > 0.05 { out.cuts.append(.init(id: UUID(), start: 0, end: range.lowerBound)) }
        if range.upperBound < total - 0.05 { out.cuts.append(.init(id: UUID(), start: range.upperBound, end: total)) }
        if tall {
            let was = out.crop ?? wholePicture
            let crop = tallCrop(within: out.crop, canvasAspect: canvasAspect)
            out.annotations = out.annotations.compactMap { moved($0, from: was, into: crop) }
            out.crop = crop
        }
        var line: [RoomEditWord] = []
        func write() {
            guard let first = line.first, let last = line.last else { return }
            out.annotations.append(.init(id: UUID(), kind: "text",
                                         rect: NormRect(x: 0.08, y: 0.8, width: 0.84, height: tall ? 0.06 : 0.1),
                                         start: first.start, end: last.end, text: line.map(\.text).joined(separator: " "),
                                         color: "white"))
            line = []
        }
        for word in words where word.start >= range.lowerBound && word.end <= range.upperBound + 0.1 {
            line.append(word)
            if line.count >= (tall ? 3 : 7) || word.text.last.map({ ".?!".contains($0) }) == true { write() }
        }
        write()
        return out
    }

    static func partRecipe(take: URL, range: ClosedRange<Double>, words: [RoomEditWord], tall: Bool) async throws -> ExportRecipe {
        try check(take)
        let doc = rooms(for: take)
        let old = old(for: take, rooms: doc)
        let length = (try? await AVURLAsset(url: take).load(.duration))?.seconds ?? 0
        let total = files(takeDuration: length, old: old, changes: doc.changes).duration
        let whole = compile(takeDuration: length, old: old, changes: doc.changes, placed: doc.placed ?? [])
        var aspect = 16.0 / 9
        if let track = try? await AVURLAsset(url: take).loadTracks(withMediaType: .video).first,
           let (natural, transform) = try? await track.load(.naturalSize, .preferredTransform) {
            let shown = natural.applying(transform)
            if shown.width != 0 && shown.height != 0 { aspect = abs(shown.width) / abs(shown.height) }
        }
        let cut = partEdit(whole, range: range, total: total,
                           words: kept(words, in: timeline(of: whole, take: take, takeDuration: length)),
                           tall: tall, canvasAspect: aspect)
        // What is outside the part is removed from it, what was said there too.
        let (edit, joined) = switched(doc.reactions, doc.reactionsShown, silenced(cut, take: take, takeDuration: length))
        var recipe = try ExportRecipeBuilder.build(edit: edit, files: try await VersionRender.files(take: take, edit: edit))
        recipe.joinedRemovals = joined
        if var program = recipe.program {
            program.timeline = pictured(program.timeline, changes: doc.changes)
            recipe.program = program
        }
        return recipe
    }

    /// The edited recording as a file of its own. Refuses to write over anything the edit reads.
    /// `forLink`: watched in a browser, so H.264; not every browser plays HEVC.
    static func export(take: URL, to destination: URL, forLink: Bool = false, onProgress: @escaping (Double) -> Void = { _ in }) async throws {
        try check(take)
        try await export(recipe: try await recipe(take: take), take: take, to: destination, forLink: forLink,
                         onProgress: onProgress)
    }

    static func export(recipe: ExportRecipe, take: URL, to destination: URL, forLink: Bool = false,
                       onProgress: @escaping (Double) -> Void = { _ in }) async throws {
        try await VideoExporter.export(recipe: recipe, to: destination, hevc: !forLink, maxHeight: nil, fileType: .mp4,
                                       protecting: [take], onProgress: onProgress)
    }
}
