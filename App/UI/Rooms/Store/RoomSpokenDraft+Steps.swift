//
//  RoomSpokenDraft+Steps.swift
//  Greenroom Rooms
//
//  An assistant\u{2019}s steps in the live draft: taken as they are written, over the room as it was before the words
//  they answer. While it has not answered, the word lists show the screens named and set the switches, and leave the
//  parts to it, so nothing is placed twice. Pure.
//

import Foundation

extension RoomSpokenDraft {
    /// The answer to the sayings from number `from` to number `to`.
    struct Answered: Equatable {
        var from: Int
        var to: Int
        /// The words asked, for the checks made at the end.
        var words = ""
        var steps: [RoomBuildStep] = []
        /// From an asking these words overtook: left up until the newer answer is whole, so nothing blinks.
        var stale: [RoomBuildStep] = []
        var done = false
        /// A second voice\u{2019}s reading of the whole description: what it does not have, the room does not.
        var whole = false
    }

    private func answer(from: Int) -> Int? {
        entries.firstIndex { if case .answer(let a) = $0 { return a.from == from }; return false }
    }

    private mutating func edit(from: Int, to: Int, _ body: (inout Answered) -> Void) {
        if let at = answer(from: from), case .answer(var made) = entries[at] {
            entries.remove(at: at)
            made.to = max(made.to, to)
            body(&made)
            insert(made)
        } else {
            var made = Answered(from: from, to: to)
            body(&made)
            insert(made)
        }
    }

    /// Right after the last words it answers: what is pressed after them stands over it.
    private mutating func insert(_ made: Answered) {
        let after = entries.lastIndex { if case .said(let id, _, _) = $0 { return id <= made.to }; return false }
        entries.insert(.answer(made), at: after.map { $0 + 1 } ?? entries.count)
    }

    /// Asking again, with more words: what the last asking drew stays until this one has answered.
    mutating func asking(from: Int, to: Int, words: String) {
        guard answer(from: from) != nil else { return }
        edit(from: from, to: to) { made in
            made.words = words
            made.stale += made.steps
            made.steps = []
            made.done = false
        }
    }

    mutating func take(_ step: RoomBuildStep, from: Int, to: Int, words: String) {
        edit(from: from, to: to) { made in
            made.words = words
            made.steps.append(step.meant(in: words))
        }
    }

    /// The settling voice\u{2019}s reading of every saying from `from` to `to`, over what was already drawn. It goes before
    /// the first move the page\u{2019}s own words made (`moved`), so that stands. One undo still takes back one saying.
    mutating func checked(_ steps: [RoomBuildStep], from: Int, to: Int, words: String, moved: Int? = nil) {
        entries.removeAll { if case .answer(let a) = $0 { return a.whole && a.from == from }; return false }
        var made = Answered(from: from, to: to, words: words, steps: steps.map { $0.meant(in: words) }, done: true,
                            whole: true)
        let last = moved.map { min($0 - 1, to) } ?? to
        // After the fast answers up to there.
        let said = entries.lastIndex { if case .said(let id, _, _) = $0 { return id <= last }; return false }
        var at = said.map { $0 + 1 } ?? entries.count
        while at < entries.count, case .answer = entries[at] { at += 1 }
        made.to = max(to, from)
        entries.insert(.answer(made), at: at)
    }

    /// The whole answer is in.
    mutating func finished(from: Int) {
        guard let at = answer(from: from), case .answer(var made) = entries[at] else { return }
        made.done = true
        made.stale = []
        entries[at] = .answer(made)
    }

    /// The sayings with steps over them: the word lists place nothing for these.
    var stepped: [ClosedRange<Int>] {
        entries.compactMap {
            guard case .answer(let a) = $0, !(a.steps.isEmpty && a.stale.isEmpty) else { return nil }
            return a.from...max(a.from, a.to)
        }
    }

    // MARK: Folding

    /// Over what the words alone made: one undo takes the words and their answer back together.
    func settle(_ answered: Answered, _ run: inout Run) {
        let steps = answered.stale + answered.steps
        guard !steps.isEmpty || answered.done else { return }
        run.state.question = nil
        step(&run) { run in
            let guess = Self.roles(run.state.screens)
            for one in steps { take(one, &run) }
            if answered.done { own(steps, answered, guess, &run) }
        }
        if let mark = run.marks[answered.whole ? answered.to : answered.from], run.history.count > mark + 1 {
            run.history.removeSubrange((mark + 1)...)
        }
        run.state.notice = run.refused ?? deviceLine(run.devices, run.state)
        anchor(&run)
    }

    /// The parts a screen is told it has, as items, so one can be changed without losing the others.
    private func seed(_ run: inout Run) {
        var picture = run.state.now.picture
        picture.seed(run.state.screens)
        run.state.now.picture = picture
    }

    private func take(_ one: RoomBuildStep, _ run: inout Run) {
        seed(&run)
        if let screen = one.screen, screen.isDisplay {
            takeMine(one, screen, &run)
            return noteTalked(one, &run)
        }
        switch one {
        case .copy(let screen, let from) where from.isDisplay:
            let roles = (run.state.screens[from] ?? []).compactMap(\.known)
            guard !roles.isEmpty else { return }
            run.state.now.picture.items[screen] = roles.map { .init(role: $0) }
            draw(screen, &run)
        case .screen(let screen, let on):
            show(screen, on, &run)
        case .put(let screen, let new):
            var list = run.state.now.picture.items[screen] ?? []
            var made = list.first { $0.role == new.role } ?? RoomSpokenPicture.Item(role: new.role)
            if let across = new.across { made.across = across; made.fill = false }
            if let up = new.up { made.up = up; made.fill = false }
            if let size = new.size { made.size = size; made.fill = false }
            if let shape = new.shape { made.shape = shape }
            if new.fill {
                made = .init(role: new.role, fill: true, shape: made.shape)
                for i in list.indices { list[i].fill = false }
            }
            if let at = list.firstIndex(where: { $0.role == new.role }) {
                // Already so: nothing is drawn again, so nothing moves.
                if list[at] == made && run.state.screens[screen]?.contains(where: { $0.known == new.role }) == true { return }
                list[at] = made
            } else {
                list.append(made)
            }
            place(screen, list, new.role, &run)
        case .remove(let screen, let role):
            guard let list = run.state.now.picture.items[screen], list.contains(where: { $0.role == role }) else { return }
            place(screen, list.filter { $0.role != role }, role, &run)
        case .copy(let screen, let from):
            guard let list = run.state.now.picture.items[from], !list.isEmpty else { return }
            let kept = list.filter { screen == .audience || $0.role != .code }
            run.state.now.picture.items[screen] = kept
            run.state.now.picture.hand.removeAll { $0.spot?.screen == screen }
            draw(screen, &run)
        case .view:
            apply([.separateRecording(false)], &run)
            run.state.now.mentioned.remove(.recording)
            run.state.now.picture.items[.recording] = nil
        case .room: apply([.screenUse(.audience, on: true), .audiencePart(.room, on: true)], &run)
        case .share(let on): apply([.shareOnOpen(on)], &run)
        case .questions(let on): apply([.questions(on)], &run)
        case .unclear: return
        }
        noteTalked(one, &run)
    }

    private func noteTalked(_ one: RoomBuildStep, _ run: inout Run) {
        run.state.screens = screens(run.state.now)
        if let screen = one.screen {
            run.state.lastScreens = [screen] + run.state.lastScreens.filter { $0 != screen }
            run.state.lastRole = one.spot?.role
            run.state.lastNudge = []
        }
    }

    /// A step for a screen of yours, done to it as it is drawn.
    private func takeMine(_ one: RoomBuildStep, _ screen: RoomLiveScreen, _ run: inout Run) {
        var list = run.state.screens[screen] ?? []
        switch one {
        case .screen(_, let on):
            showDisplay(screen, on, &run)
        case .put(_, let new):
            let has = list.contains { $0.known == new.role }
            let placing = new.across != nil || new.up != nil || new.size != nil || new.fill
            if has && !placing { return }
            if !has { list.append(RoomLayoutPart(id: "display.\(new.role)", role: new.role, rect: UnitRect(x: 0, y: 0, w: 0, h: 0))) }
            if placing {
                var told: [RoomLayoutRole: RoomSpokenPicture.Item] = [:]
                let room = run.state.now.room.setup ?? RoomSetup()
                list = Self.placed(list, [new.role], told: &told, shape: shape(of: RoomSpokenDisplays.id(screen) ?? "", room)) { item in
                    if let across = new.across { item.across = across; item.fill = false }
                    if let up = new.up { item.up = up; item.fill = false }
                    if let size = new.size { item.size = size; item.fill = false }
                    if new.fill { item = .init(role: new.role, fill: true) }
                }
            }
            if !placing || list.contains(where: { $0.rect.w == 0 }) {
                list = RoomPartShape.myScreen(list.compactMap(\.known).map { .init(role: $0) }, was: list)
            }
            putMine(screen, list, made: placing, &run)
        case .remove(_, let role):
            guard list.contains(where: { $0.known == role }) else { return }
            putMine(screen, list.filter { $0.known != role }, made: false, &run)
        case .copy(_, let from):
            let roles = (run.state.screens[from] ?? []).compactMap(\.known).filter(RoomMineLayouts.roles.contains)
            guard !roles.isEmpty else { return }
            content(screen, roles, &run)
        default: return
        }
    }

    /// Takes these parts off a screen of yours.
    private func drop(_ going: (RoomLayoutRole) -> Bool, from screen: RoomLiveScreen, _ run: inout Run) {
        let list = run.state.screens[screen] ?? []
        let kept = list.filter { !($0.known.map(going) ?? false) }
        guard kept.count != list.count, !kept.isEmpty else { return }
        putMine(screen, kept, made: false, &run)
        run.state.screens = screens(run.state.now)
    }

    private func place(_ screen: RoomLiveScreen, _ list: [RoomSpokenPicture.Item], _ role: RoomLayoutRole, _ run: inout Run) {
        run.state.now.picture.items[screen] = list
        run.state.now.picture.hand.removeAll { $0.spot.map { $0.screen == screen && $0.role == role } ?? false }
        draw(screen, &run)
    }

    static func roles(_ screens: [RoomLiveScreen: [RoomLayoutPart]]) -> RoomSpokenMerge.Screens {
        screens.mapValues { $0.compactMap(\.known) }
    }

    /// The whole answer is in: what it did not leave on a screen goes (`RoomSpokenMerge`).
    private func own(_ steps: [RoomBuildStep], _ answered: Answered, _ guess: RoomSpokenMerge.Screens, _ run: inout Run) {
        var certain: [RoomLiveScreen: Set<RoomLayoutRole>] = [:]
        for case .said(let id, let text, _) in entries where self.certain.contains(id) && id >= answered.from && id <= answered.to {
            for plain in Self.sentences(text).compactMap(Self.plainParts) { certain[plain.screen, default: []].formUnion(plain.roles) }
        }
        let before = run.befores[answered.from] ?? [:]
        let made = RoomSpokenMerge.screens(before: before, guess: guess, lines: steps, sentence: answered.words, certain: certain)
        for (screen, roles) in made {
            if screen.isDisplay {
                drop({ !roles.contains($0) }, from: screen, &run)
                continue
            }
            seed(&run)
            guard let list = run.state.now.picture.items[screen], list.contains(where: { !roles.contains($0.role) })
            else { continue }
            run.state.now.picture.items[screen] = list.filter { roles.contains($0.role) }
            draw(screen, &run)
        }
        // A screen these words made that the second reading does not speak of goes, one of yours only when it
        // writes another of yours. One that was there before them stays. A reading that places nothing says nothing.
        if answered.whole && !made.isEmpty {
            let spoken = Set(steps.compactMap { step in
                if case .remove = step { return nil as RoomLiveScreen? }
                return step.screen
            })
            let mineSpoken = spoken.contains(where: \.isDisplay)
            for screen in RoomAssistantRoom.asked where (!screen.isDisplay || mineSpoken) && !spoken.contains(screen)
                && before[screen] == nil && run.state.screens[screen] != nil {
                show(screen, false, &run)
            }
        }
        run.state.screens = screens(run.state.now)
    }

    // MARK: What the page\u{2019}s own words settle

    /// A move, a size or a removal said of parts already there: done at once, and no answer may take it back.
    /// `all`: that is all the sentence asks, so nobody else is asked.
    func settledByCode(_ sentence: String, over state: State) -> (spots: Set<RoomLiveSpot>, all: Bool) {
        let words = RoomSpokenPicture.repaired(sentence)
        guard !RoomSpokenPicture.describes(words) || Self.changes(words) else { return ([], false) }
        let context = context(state)
        var spots: Set<RoomLiveSpot> = [], all = true
        for piece in Self.pieces(words).flatMap({ Self.halves($0, context) }) {
            guard case .commands(let commands) = RoomNudgeWords.read(piece, context: context) else { all = false; continue }
            var touched = commands.compactMap(\.spot)
            // Changing the sides over is about every part on that screen.
            for case .mirror(let screen) in commands {
                touched += (state.screens[screen] ?? []).compactMap { part in part.known.map { RoomLiveSpot(screen: screen, role: $0) } }
            }
            guard !touched.isEmpty else { all = false; continue }
            spots.formUnion(touched)
        }
        return (spots, all && !spots.isEmpty)
    }

    /// It asks for a change to what is there, not for a description of a picture.
    static func changes(_ words: String) -> Bool {
        RoomSpokenPicture.isMove(words) || words.contains("other side")
            || words.split(separator: " ").count <= 8
            && words.range(of: "\\b(lose|drop|remove|get rid of|take away)\\b", options: .regularExpression) != nil
    }

    /// "Make the chat wider and put me on the other side": two asks, when each half is one.
    static func halves(_ piece: String, _ context: RoomNudgeContext) -> [String] {
        let both = piece.components(separatedBy: " and ")
        guard both.count > 1, both.allSatisfy({ RoomNudgeWords.read($0, context: context) != nil }) else { return [piece] }
        return both
    }
}
