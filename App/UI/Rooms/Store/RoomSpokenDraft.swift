//
//  RoomSpokenDraft.swift
//  Greenroom Rooms
//
//  "Describe it", live: the room is always worked out again from what was said (settled), the presses in between and
//  what is still being heard. A guess that changes its mind leaves nothing behind; a press stands over what was said
//  before it, and a later sentence over an earlier one. Words that set things are read together, so a correction
//  reaches back; a move, a size or a swap is done to the room as it then stands (`RoomNudgeWords`). Nothing is made
//  or saved from here: it only says which `RoomChange`s the room would take. Pure.
//

import Foundation

struct RoomSpokenDraft {
    enum Entry: Equatable {
        /// One finished stretch of speech or typing, with what a model made of it.
        case said(id: Int, text: String, lines: [RoomSpokenCommand])
        /// The assistant\u{2019}s steps for some of them: the word that counts.
        case answer(Answered)
        /// A press: the same change a sentence would make.
        case press([RoomSpokenCommand], [RoomChange])
    }

    let base: SavedRoom
    var facts: RoomChangeFacts
    /// A room you have: what it holds is shown before anything is said.
    let editing: Bool
    var entries: [Entry] = []
    /// Still being heard or typed.
    var partial = ""
    /// An assistant is asked about the sayings from this number on, and what is being heard: the word lists place
    /// no parts for them yet.
    var holding: Int? = nil
    /// Sayings so plain that the words place their parts at once, whoever else is reading them.
    var certain: Set<Int> = []
    /// Under the pointer, else pressed last.
    var pointed: RoomLiveSpot? = nil
    /// Model lines that were not commands.
    private(set) var dropped = 0
    private var next = 0
    private let cache = Cache()

    static let recordingLayout = "live-recording", audienceLayout = "live-audience"

    private final class Cache {
        var heard: [String: RoomUnderstood] = [:]
        /// The room after what is settled, and what it was worked out from: a long talk is not read again for every word.
        var folded: Folded? = nil
        var read = 0
    }

    private struct Folded {
        /// Each entry, and whether its parts were the assistant\u{2019}s to place.
        var entries: [(Entry, Bool)]
        var pointed: RoomLiveSpot?
        var facts: RoomChangeFacts
        var run: Run
    }

    /// How many entries have been worked through, for a test to count.
    var entriesRead: Int { cache.read }

    init(base: SavedRoom = SavedRoom(name: RoomPreset.empty.roomName), facts: RoomChangeFacts = .forBuilder(), editing: Bool = false) {
        self.base = base
        self.facts = facts
        self.editing = editing
    }

    // MARK: Writing

    /// Settled words. Returns the entry\u{2019}s number, for a model\u{2019}s lines to come to.
    @discardableResult
    mutating func say(_ text: String) -> Int {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        partial = ""
        next += 1
        if !words.isEmpty {
            // An answer given while these were still being heard comes after them.
            let early = entries.lastIndex { if case .answer(let a) = $0 { return a.to >= next }; return false }
            if let early {
                let made = entries.remove(at: early)
                entries += [.said(id: next, text: words, lines: []), made]
            } else {
                entries.append(.said(id: next, text: words, lines: []))
            }
        }
        return next
    }

    /// A line from a model for that stretch of words.
    mutating func add(line: String, to id: Int) {
        guard let at = entries.firstIndex(where: { if case .said(id, _, _) = $0 { return true }; return false }),
              case .said(_, let text, let lines) = entries[at] else { return }
        guard let command = RoomSpokenCommand.parse(line) else { dropped += 1; return }
        entries[at] = .said(id: id, text: text, lines: lines + [command])
    }

    mutating func press(_ commands: [RoomSpokenCommand] = [], changes: [RoomChange] = []) {
        entries.append(.press(commands, changes))
    }

    /// The number the next saying will have.
    var upcoming: Int { next + 1 }

    /// Everything said, as it can be read and edited.
    var text: String {
        entries.compactMap { if case .said(_, let text, _) = $0 { return text }; return nil }.joined(separator: " ")
    }

    /// The whole text was edited: it is one saying now, and the presses still stand after it.
    mutating func replaceText(_ text: String) {
        let presses = entries.filter { if case .press = $0 { return true }; return false }
        entries = []
        say(text)
        entries += presses
    }

    // MARK: Working it out

    struct Snapshot: Equatable {
        var room: SavedRoom
        /// Screens spoken of, whatever they hold.
        var mentioned: Set<RoomLiveScreen> = []
        /// What a sentence or a press set.
        var said: Set<RoomChange.Kind> = []
        /// The audience screen was told to show the room itself.
        var wantsRoom = false
        /// They said what to call it: a name guessed from what it is for no longer counts.
        var called = false
        /// The first screen of yours was asked for as "a second screen".
        var secondIsFirst = false
        /// What is where on each picture, once the words say.
        var picture = RoomSpokenPicture()
    }

    struct State {
        var now: Snapshot
        var screens: [RoomLiveScreen: [RoomLayoutPart]] = [:]
        var lastScreens: [RoomLiveScreen] = []
        var lastRole: RoomLayoutRole? = nil
        var lastNudge: [RoomSpokenCommand] = []
        var question: RoomNudgeQuestion? = nil
        /// "I didn\u{2019}t get: \u{2026}", or why something cannot be done.
        var notice: String? = nil
        /// How often a move could go no further, and where it last did.
        var bumps = 0
        var bumped: (spot: RoomLiveSpot, way: RoomLiveDirection?)? = nil
        var canUndo = false
        /// What each screen of yours is called.
        var titles: [RoomLiveScreen: String] = [:]
    }

    func state() -> State { fold().state }

    /// The room and what `RoomChanger` is to be told, worked out once.
    func read() -> (state: State, changes: [RoomChange]) {
        let folded = fold()
        return (folded.state, Self.last(folded.applied))
    }

    /// What `RoomChanger` is to be told.
    var changes: [RoomChange] { Self.last(fold().applied) }

    /// The last saying of each thing, in the order of those last sayings.
    static func last(_ applied: [RoomChange]) -> [RoomChange] {
        var out: [(key: String, change: RoomChange)] = []
        for change in applied {
            var key = change.slot
            if case .saveLayout(let layout) = change { key = "saveLayout.\(layout.id)" }
            out.removeAll { $0.key == key }
            out.append((key, change))
        }
        return out.map(\.change)
    }

    struct Run {
        var state: State
        var applied: [RoomChange] = []
        var history: [(Snapshot, [RoomChange])] = []
        var words = ""
        var wordsBase: (Snapshot, [RoomChange])
        var before = ""
        /// The sentence being read is an assistant\u{2019}s to place.
        var held = false
        /// How much history there was before each saying, so one undo takes back its words and their answer.
        var marks: [Int: Int] = [:]
        /// What each screen held before each saying.
        var befores: [Int: RoomSpokenMerge.Screens] = [:]
        /// The devices named in the saying being read, and what was said to one that has no screen.
        var devices: [DeviceSaid] = []
        var refused: String? = nil
    }

    private func fold() -> (state: State, applied: [RoomChange]) {
        let stepped = stepped
        func held(_ id: Int) -> Bool {
            !certain.contains(id) && (stepped.contains { $0.contains(id) } || holding.map { id < 0 || id >= $0 } ?? false)
        }
        let keys: [(Entry, Bool)] = entries.map { entry in
            if case .said(let id, _, _) = entry { return (entry, held(id)) }
            return (entry, false)
        }
        var run: Run, from = 0
        if let kept = cache.folded, kept.pointed == pointed, kept.facts == facts, kept.entries.count <= keys.count,
           zip(kept.entries, keys).allSatisfy({ $0.0 == $1.0 && $0.1 == $1.1 }) {
            (run, from) = (kept.run, kept.entries.count)
        } else {
            var first = Snapshot(room: base)
            if editing { first.said = [] }
            run = Run(state: State(now: first), wordsBase: (first, []))
            run.state.screens = screens(first)
        }
        for i in from..<keys.count { read(keys[i].0, held: keys[i].1, &run) }
        cache.folded = Folded(entries: keys, pointed: pointed, facts: facts, run: run)
        let heard = Self.firm(partial)
        if !heard.trimmingCharacters(in: .whitespaces).isEmpty {
            read(.said(id: -1, text: heard, lines: []), held: held(-1), &run)
        }
        run.state.canUndo = !run.history.isEmpty
        asSpoken(&run)
        run.state.titles = Self.titles(run.state.now.room)
        return (run.state, run.applied)
    }

    private func read(_ entry: Entry, held: Bool, _ run: inout Run) {
        cache.read += 1
        switch entry {
        case .press(let commands, let changes):
            step(&run) { run in
                run.state.question = nil
                perform(commands, &run)
                apply(changes, &run)
            }
            anchor(&run)
        case .answer(let answered):
            settle(answered, &run)
        case .said(let id, let text, let lines):
            run.marks[id] = run.history.count
            run.befores[id] = Self.roles(run.state.screens)
            run.held = held
            for sentence in Self.sentences(text) {
                run.devices = []
                run.refused = nil
                let words = takeDisplays(RoomSpokenPicture.repaired(sentence), original: sentence, settled: id >= 0, &run)
                if !words.isEmpty { take(words, settled: id >= 0, &run) }
                if id >= 0, run.refused == nil, run.state.question == nil,
                   let line = deviceLine(run.devices, run.state), run.state.notice != RoomSpokenDisplays.onlyThese {
                    run.state.screens = screens(run.state.now)
                    run.state.notice = line
                }
                if id >= 0 { nameAfter(sentence, &run) }
            }
            if !lines.isEmpty { correct(with: lines, text, &run) }
            // What the words placed for sure stands: the words that follow are read by themselves.
            if certain.contains(id) { anchor(&run) }
        }
    }

    /// "For my physics lesson": a room not made yet is called by what it is for, until they say what to call it.
    private func nameAfter(_ sentence: String, _ run: inout Run) {
        guard !editing, !run.state.now.called,
              let name = RoomWordRules.suggested(sentence.replacingOccurrences(of: "\u{2019}", with: "'")),
              name != run.state.now.room.name else { return }
        step(&run) { run in
            let was = run.state.now.called
            apply([.name(name)], &run)
            run.state.now.called = was
        }
        anchor(&run)
    }

    /// Does something, and keeps the room as it was if it changed.
    func step(_ run: inout Run, _ body: (inout Run) -> Void) {
        let was = (run.state.now, run.applied)
        body(&run)
        run.state.screens = screens(run.state.now)
        if run.state.now.room != was.0.room || run.state.now.mentioned != was.0.mentioned { run.history.append(was) }
    }

    /// Words said after this are read by themselves, so they cannot take back what was done in between.
    func anchor(_ run: inout Run) {
        run.before += " " + run.words
        run.words = ""
        run.wordsBase = (run.state.now, run.applied)
    }

    static func sentences(_ text: String) -> [String] {
        text.split { ".!?\n".contains($0) }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func pieces(_ sentence: String) -> [String] {
        sentence.replacingOccurrences(of: "(?i),|;| and then | then | and also ", with: "|", options: .regularExpression)
            .split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    func context(_ state: State) -> RoomNudgeContext {
        RoomNudgeContext(screens: state.screens, lastScreens: state.lastScreens, lastRole: state.lastRole,
                         pointed: pointed, lastNudge: state.lastNudge, titles: Self.titles(state.now.room))
    }

    /// One sentence: a description of the pictures, or else a press, a move or a setting said in words. Never silent
    /// when it named a part or a place and nothing came of it.
    private func take(_ sentence: String, settled: Bool, _ run: inout Run) {
        let was = (run.state.now.room, run.state.screens, run.state.now.mentioned)
        let engaged = run.state.now.picture.engaged
        var understood = false
        let undo = RoomNudgeWords.isUndo(sentence)
        if Self.onlyJoins(sentence) {
            understood = hear(sentence, settled: settled, &run)
        } else if !undo && (Self.listsTheHall(sentence, run.state.lastScreens) || RoomSpokenPicture.describes(sentence) && !(engaged && Self.changes(sentence)) || engaged
            && !Self.changes(sentence) && run.state.question == nil && RoomSpokenPicture.speaks(sentence)) {
            step(&run) { run in understood = describe(sentence, settled: settled, &run) }
            anchor(&run)
        } else {
            run.state.now.picture.note(sentence)
            understood = hear(sentence, settled: settled, &run)
        }
        guard settled, run.state.question == nil else { return }
        let unchanged = run.state.now.room == was.0 && run.state.screens == was.1 && run.state.now.mentioned == was.2
        if !understood && unchanged && (Self.isWish(sentence) || RoomSpokenPicture.speaks(sentence)) {
            if run.state.notice?.hasPrefix("I didn") != false { run.state.notice = "I didn\u{2019}t get: \(Self.plainly(sentence))." }
        }
    }

    private func hear(_ sentence: String, settled: Bool, _ run: inout Run) -> Bool {
        var understood = false
        var opening = true
        let notice = run.state.notice
        // Taking back is read whole: the comma in "back to the right, like it was" does not make it two asks.
        let pieces = RoomNudgeWords.isUndo(sentence) ? [sentence] : Self.pieces(sentence).flatMap { Self.halves($0, context(run.state)) }
        for piece in pieces {
            if let question = run.state.question, let option = Self.answer(piece, question) {
                understood = true
                step(&run) { run in
                    run.state.question = nil
                    perform(option.commands, &run)
                }
                anchor(&run)
                continue
            }
            if let read = RoomNudgeWords.read(piece, context: context(run.state)) {
                understood = true
                switch read {
                case .nothing: break
                case .ask(let question): run.state.question = question
                case .commands([.undo]):
                    // Only once the words are settled: a half-heard one must take nothing back.
                    guard settled, let last = run.history.popLast() else { break }
                    (run.state.now, run.applied) = last
                    run.state.screens = screens(run.state.now)
                    run.state.lastNudge = []
                case .commands(let commands):
                    step(&run) { perform(commands, &$0) }
                }
                anchor(&run)
                continue
            }
            step(&run) { run in if words(piece, opening: opening, &run) { understood = true } }
            opening = false
        }
        if understood && run.state.notice == notice { run.state.notice = nil }
        return understood
    }

    // MARK: Words that set things

    func heard(_ text: String, _ room: SavedRoom) -> RoomUnderstood {
        let key = "\(room.setup?.ownLayouts.map(\.name) ?? [])|\(text)"
        if let found = cache.heard[key] { return found }
        let own = (room.setup?.ownLayouts ?? []).map(\.name)
        let lists = RoomWordRules.heard(text, ownLayouts: own)
        let situations = RoomSituations.read(text)
        var sure = RoomHearing.filling(lists, with: situations.plain)
        var all = RoomHearing.filling(sure, with: situations.guessed)
        // What each picture is made of, read over all of it, stands over the clause by clause reading (as the builder does).
        var follows = RoomHeard()
        for item in all.items where sure[item.setting] == nil { follows.add(item.setting, item.value) }
        RoomPartsRules.apply(text, to: &sure, guessed: &follows)
        // A part guessed onto a screen nobody put anything on would arrive on the page unasked.
        if RoomPartsRead.read(text).parts(.audience).isEmpty {
            follows.items.removeAll { $0.setting.rawValue.hasPrefix("audience") && $0.setting != .audienceScreen }
        }
        all = sure
        for item in follows.items { all.add(item.setting, item.value) }
        let out = RoomMeaning.understand(all, room, facts)
        if cache.heard.count > 400 { cache.heard = [:] }
        cache.heard[key] = out
        return out
    }

    /// Reads all the words since the last move or press again, with this piece. True: the piece asked for something.
    private func words(_ piece: String, opening: Bool, _ run: inout Run) -> Bool {
        let alone = heard(piece, run.wordsBase.0.room)
        let earlier = heard(run.before + " " + run.words, run.wordsBase.0.room).changes
        run.words += run.words.isEmpty ? piece : (opening ? ". " : ", ") + piece
        let together = heard(run.words, run.wordsBase.0.room)
        var changes = alone.changes
        if !run.before.isEmpty {
            let was = heard(run.before, run.wordsBase.0.room).changes
            changes += heard(run.before + ", " + run.words, run.wordsBase.0.room).changes.filter { !was.contains($0) }
        }
        changes += together.changes
        // Where a setting has one value, the words just said are the ones that stand.
        changes += alone.changes.filter { $0.kind == .countdown || $0.kind == .background || $0.kind == .name }
        let previous = run.state.now
        // Once the pictures are described, the word lists only set what is not a picture.
        if previous.picture.engaged || run.held { changes.removeAll(where: Self.isPicture) }
        // The run is read afresh over where it began: what a later word corrects is not left behind.
        (run.state.now, run.applied) = run.wordsBase
        run.state.now.picture = previous.picture
        run.state.now.mentioned.formUnion(previous.mentioned)
        apply(changes, &run)
        // A screen only named is not in any change the words make again, and stays.
        for use: ScreenUse in [.audience, .people] where Self.has(previous.room, use) && !Self.has(run.state.now.room, use)
            && !changes.contains(.screenUse(use, on: false)) {
            apply([.screenUse(use, on: true)], &run)
        }
        // Turning a screen off in this very piece stands over what the earlier words asked of it, and stays.
        let off = alone.changes.filter { change in
            if case .screenUse(_, false) = change { return true }
            return false
        }
        apply(off, &run)
        for case .screenUse(let use, _) in off {
            run.state.now.mentioned.remove(use == .audience ? .audience : .display)
        }
        let mentions = mention(piece, alone, &run)
        for why in alone.unplaced { run.state.notice = why.hasSuffix(".") || why.hasSuffix("?") ? why : why + "." }

        let touched = touched(previous, run.state.now, mentions)
        if !touched.screens.isEmpty {
            // Every screen this sentence changed is as recent as the others.
            run.state.lastScreens = opening ? touched.screens
                : run.state.lastScreens.filter { !touched.screens.contains($0) } + touched.screens
            run.state.lastRole = touched.role
            run.state.lastNudge = []
        }
        if !off.isEmpty { anchor(&run) }
        return !alone.changes.isEmpty || !mentions.isEmpty || !alone.unplaced.isEmpty || together.changes != earlier
    }

    private static func has(_ room: SavedRoom, _ use: ScreenUse) -> Bool {
        use == .audience ? room.setup?.uses?.audience == true : room.setup?.uses?.second == true
    }

    /// A screen spoken of by name is shown, though nothing is said of what is on it.
    private func mention(_ piece: String, _ alone: RoomUnderstood, _ run: inout Run) -> [RoomLiveScreen] {
        let said = RoomNudgeWords.words(piece)
        let text = " " + said.joined(separator: " ") + " "
        let no = said.contains { ["no", "not", "dont", "without", "never", "remove", "off"].contains($0) }
        let opening = said.contains { ["open", "opens", "opening", "automatically"].contains($0) }
        var out: [RoomLiveScreen] = []
        for (phrase, screen) in RoomNudgeWords.screenNames where text.contains(" \(phrase) ") && !out.contains(screen) { out.append(screen) }
        for screen in out {
            switch screen {
            case .recording where !opening && !no: run.state.now.mentioned.insert(.recording)
            case .audience where !no && run.state.now.room.setup?.uses?.audience != true
                    && !alone.changes.contains(.screenUse(.audience, on: false)):
                apply([.screenUse(.audience, on: true)], &run)
            case .display where !no && !Self.wantsMine(run.state.now.room.setup ?? RoomSetup()):
                apply([.screenUse(.people, on: true)], &run)
            default: break
            }
        }
        return out.filter { run.state.now.mentioned.contains($0) || screens(run.state.now)[$0] != nil }
    }

    /// Which screens this changed or named, and the part.
    private func touched(_ before: Snapshot, _ after: Snapshot, _ named: [RoomLiveScreen]) -> (screens: [RoomLiveScreen], role: RoomLayoutRole?) {
        let a = screens(before), b = screens(after)
        var changed: [RoomLiveScreen] = [], roles: [RoomLayoutRole] = []
        for screen in RoomLiveScreen.allCases where a[screen] != b[screen] && b[screen] != nil {
            changed.append(screen)
            for part in b[screen]! where a[screen]?.contains(part) != true { if let role = part.known { roles.append(role) } }
        }
        // Named ones are what was talked about, whatever else moved with them.
        let talked = named.isEmpty ? changed : named
        return (talked, Set(roles).count == 1 ? roles[0] : nil)
    }
}
