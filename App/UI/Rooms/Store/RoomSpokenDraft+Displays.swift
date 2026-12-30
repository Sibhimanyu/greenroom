//
//  RoomSpokenDraft+Displays.swift
//  Greenroom Rooms
//
//  "Describe it", live: each screen of yours, and what was said of one, done to it here by the words at once (an
//  assistant then refines). What is said of the other screens is given back to be read as before. What is made is that
//  screen\u{2019}s own layout in the room, the same the layout editor opens. Pure.
//

import Foundation

extension RoomSpokenDraft {
    // MARK: Your screens

    /// What each screen of yours is called.
    static func titles(_ room: SavedRoom) -> [RoomLiveScreen: String] {
        let mine = (room.setup ?? RoomSetup()).myScreens
        var out: [RoomLiveScreen: String] = [:]
        for screen in mine { out[RoomSpokenDisplays.slot(screen.id)] = RoomScreenRoles.title(screen.id, in: mine) }
        return out
    }

    /// Some screen of yours is wanted.
    static func wantsMine(_ setup: RoomSetup) -> Bool {
        setup.uses?.second == true || setup.screens.contains { $0.use == .people }
    }

    func myScreens(_ snapshot: Snapshot, talked: [RoomLiveScreen]) -> RoomSpokenDisplays.Mine {
        let setup = snapshot.room.setup ?? RoomSetup()
        let mine = setup.myScreens
        let at = talked.first.flatMap(RoomSpokenDisplays.id).flatMap { id in mine.firstIndex { $0.id == id } }
        return .init(screens: mine, drawn: Self.wantsMine(setup), secondIsFirst: snapshot.secondIsFirst, talked: at)
    }

    /// The screens of yours, each with its parts where it has them.
    func displayScreens(_ setup: RoomSetup) -> [RoomLiveScreen: [RoomLayoutPart]] {
        guard Self.wantsMine(setup) else { return [:] }
        var out: [RoomLiveScreen: [RoomLayoutPart]] = [:]
        for screen in setup.myScreens { out[RoomSpokenDisplays.slot(screen.id)] = Self.mineParts(screen.pieces, own: screen.own, setup) }
        return out
    }

    /// As a screen itself would draw them.
    static func mineParts(_ pieces: [SecondPiece], own: String?, _ setup: RoomSetup) -> [RoomLayoutPart] {
        if let own, let layout = setup.ownLayouts.first(where: { $0.id == own }) {
            return layout.parts.filter { $0.known.map(RoomMineLayouts.roles.contains) ?? false }
        }
        return RoomMineLayouts.request(nil, room: UUID(), setup: setup, pieces: pieces).layout.parts.map { part in
            var part = part
            part.id = "display.\(part.role)"
            return part
        }
    }

    /// The list of yours, changed and told to the room.
    private func keep(_ edit: (inout [RoomMyScreen]) -> Void, _ run: inout Run) {
        var list = (run.state.now.room.setup ?? RoomSetup()).myScreens
        edit(&list)
        if run.state.now.room.setup?.uses?.second != true { apply([.screenUse(.people, on: true)], &run) }
        apply([.myScreens(list)], &run)
    }

    /// Gives that screen these. `made`: placed by hand or words, so it is a layout of its own.
    func putMine(_ screen: RoomLiveScreen, _ parts: [RoomLayoutPart], made: Bool, _ run: inout Run) {
        guard let id = RoomSpokenDisplays.id(screen) else { return }
        let has = Set(parts.compactMap { $0.known.flatMap(RoomMineLayouts.piece) })
        let pieces = SecondPiece.allCases.filter(has.contains)
        guard !pieces.isEmpty else { return showDisplay(screen, false, &run) }
        let setup = run.state.now.room.setup ?? RoomSetup()
        let held = setup.myScreens.first { $0.id == id }.flatMap(\.own)
        var own: String?
        // A panel nudged or sized is still no wider than high.
        let parts = made ? RoomPartShape.settled(parts, shape: shape(of: id, setup)) : parts
        if made || held != nil {
            // One that something else shows too is left as it is: this screen takes a copy.
            let elsewhere = held.map { layout in
                setup.myScreens.contains { $0.id != id && $0.own == layout }
                    || setup.audience.layout == .own(layout) || setup.recordingLayout == .own(layout)
            } ?? false
            let kept = held.flatMap { layout in elsewhere ? nil : setup.ownLayouts.first { $0.id == layout } }
            let name = kept?.id ?? "live-screen-\(id)"
            var layout = RoomOwnLayout(name: kept?.name ?? "Your layout", parts: parts.map { part in
                var part = part
                part.id = "\(name).\(part.role)"
                return part
            })
            layout.id = name
            layout.ground = setup.ownLayouts.first { $0.id == held }?.ground
            if kept == nil { layout.name = RoomOwnRules.suggested(layout, mine: true) ?? layout.name }
            apply([.saveLayout(layout)], &run)
            own = name
        }
        keep({ list in
            if !list.contains(where: { $0.id == id }) { list.append(RoomMyScreen(id: id)) }
            guard let at = list.firstIndex(where: { $0.id == id }) else { return }
            (list[at].pieces, list[at].own) = (pieces, own)
        }, &run)
    }

    /// The shape of the display that screen of yours is on; 16:9 where none is known.
    func shape(of id: String, _ setup: RoomSetup) -> CGFloat {
        guard let screen = setup.myScreens.first(where: { $0.id == id }),
              let answer = setup.screens.first(where: { answer in
                  if case .mine(let pieces, let own) = answer.show { return RoomScreenRoles.same(screen, pieces, own) }
                  return false
              }),
              let display = facts.displays.first(where: { $0.id == answer.identity.uuid }), display.height > 0 else { return 16.0 / 9 }
        return display.width / display.height
    }

    /// These on that screen, laid out again as panels and a gallery are.
    private func laid(_ list: [RoomLayoutPart], _ screen: RoomLiveScreen, _ setup: RoomSetup) -> [RoomLayoutPart] {
        RoomPartShape.myScreen(list.compactMap(\.known).map { .init(role: $0) },
                               shape: shape(of: RoomSpokenDisplays.id(screen) ?? "", setup), was: list)
    }

    func showDisplay(_ screen: RoomLiveScreen, _ on: Bool, _ run: inout Run) {
        guard let id = RoomSpokenDisplays.id(screen) else { return }
        let setup = run.state.now.room.setup ?? RoomSetup()
        let there = Self.wantsMine(setup) && setup.myScreens.contains { $0.id == id }
        if on {
            guard !there else { return }
            return keep({ list in
                if !list.contains(where: { $0.id == id }) { list.append(RoomMyScreen(id: id)) }
            }, &run)
        }
        guard there else { return }
        if setup.myScreens.count > 1 { return keep({ RoomScreenRoles.apply(.remove(id), to: &$0) }, &run) }
        // The last of yours: no display goes on showing it.
        apply(setup.screens.filter { $0.use == .people }.map { .displayRole($0.identity, .nothing) }, &run)
        apply([.screenUse(.people, on: false)], &run)
    }

    // MARK: Which words are about them

    /// One stretch of a sentence about a screen of yours.
    struct DisplayPiece: Equatable { var text: String }

    private static let placing = "left|right|top|bottom|corner|middle|centre|center|full|rest|half|underneath|below"
    private static let removing = "take \\w+( \\w+)? off|take off|remove|lose|drop|hide|get rid of|take away|no|without|off"
    private static let putting = "put|show|add|want|wanted|give|need|have|with|only|just|also|keep|see"
    private static let whole = "swap|switch|same as|same thing as|the same|copy|mirror"

    /// What was said of your screens, and what is left for the rest of the page.
    func split(_ sentence: String, lastScreens: [RoomLiveScreen], _ snapshot: Snapshot) -> (mine: [DisplayPiece], rest: String) {
        let mine = myScreens(snapshot, talked: lastScreens)
        let text = Self.padded(sentence)
        func references(_ t: String) -> [RoomSpokenDisplays.Reference] { RoomSpokenDisplays.screens(t, mine) }
        func otherScreen(_ t: String) -> Bool {
            var t = t
            for found in references(t).reversed() { t.replaceSubrange(found.range, with: "~") }
            return RoomNudgeWords.screenNames.contains { !$0.1.isDisplay && $0.0 != "recording" && t.contains(" \($0.0) ") }
                || Self.has(t, "(for|in|into) (the )?(recording|video)|the recording (should|has|gets|is|shows)")
                // "In the hall \u{2026}", "record my slides \u{2026}": what is said there is not said of yours.
                || Self.has(t, "\(RoomAssistantRules.hallWords)|record|recorded")
        }
        if references(text).isEmpty {
            // Still on the screen of yours spoken of last.
            guard let last = lastScreens.first, last.isDisplay else { return ([], sentence) }
            if Self.has(text, "(the )?same (thing )?as (the )?audience( screen)?") { return ([DisplayPiece(text: text)], "") }
            guard !otherScreen(text) else { return ([], sentence) }
            let parts = RoomSpokenDisplays.parts(text)
            let sized = Self.has(text, "bigger|smaller|larger|wider|narrower|small|big|narrow|tiny")
            let placed = Self.has(text, Self.placing) && !Self.has(text, "move|shift|nudge|push|slide")
            // "Recording and gallery", "recording small": the Recording panel and what goes with it, said bare.
            let panel = parts.contains { $0.role == .screen } && text.split(separator: " ").count <= 9
                && parts.allSatisfy { RoomMineLayouts.roles.contains($0.role) }
                && (parts.count > 1 || sized) && !Self.has(text, "bigger|smaller")
            let asked = !parts.isEmpty && (placed || panel || Self.has(text, Self.removing) || Self.has(text, Self.putting))
            let pronoun = Self.has(text, "it|that one|there") && (Self.has(text, "put|show") && !parts.isEmpty)
            guard asked || pronoun || parts.isEmpty && placed && sized else { return ([], sentence) }
            guard !(Self.has(text, "bigger|smaller") && !placed) else { return ([], sentence) }
            return ([DisplayPiece(text: text)], "")
        }
        // "Swap my two screens", "the same as the audience": one thing said of two.
        if Self.has(text, Self.whole) && (!otherScreen(text) || Self.has(text, "same as|same thing as|the same|copy|mirror")) {
            return ([DisplayPiece(text: text)], "")
        }
        var groups: [(text: String, mine: Bool?)] = []
        var waiting = ""
        let clauses = sentence.replacingOccurrences(of: "(?i),|;| and then | then | and | but ", with: "|", options: .regularExpression)
            .split(separator: "|").map(String.init)
        for clause in clauses {
            let t = Self.padded(clause)
            let anchored: Bool? = !references(t).isEmpty ? true : otherScreen(t) ? false : nil
            if let anchored {
                // Another screen with parts of its own is another piece: "chat on mine, everyone on my second screen".
                let another = anchored && groups.last.map { last in
                    let before = Self.padded(last.text)
                    return !RoomSpokenDisplays.parts(t).isEmpty && !RoomSpokenDisplays.parts(before).isEmpty
                        && Set(references(before).map { String(before[$0.range]) })
                            != Set(references(t).map { String(t[$0.range]) })
                } == true
                if let last = groups.indices.last, groups[last].mine == anchored, !another {
                    groups[last].text += ", " + waiting + clause
                } else {
                    groups.append((waiting + clause, anchored))
                }
                waiting = ""
            } else if let last = groups.indices.last {
                groups[last].text += ", " + clause
            } else {
                waiting += clause + ", "
            }
        }
        if groups.isEmpty { return ([], sentence) }
        // Commas are kept as their own mark: "chat on the right, smaller".
        let found = groups.filter { $0.mine == true }.map { group in
            DisplayPiece(text: group.text.split(separator: ",").map { Self.padded(String($0)) }.joined(separator: ","))
        }
        return (found, groups.filter { $0.mine != true }.map(\.text).joined(separator: ", "))
    }

    // MARK: Doing

    /// A device\u{2019}s words, a new name and what was said of your screens; what is left is for the rest of the page.
    func takeDisplays(_ sentence: String, original: String, settled: Bool, _ run: inout Run) -> String {
        var sentence = sentence
        if let renamed = rename(sentence, original: original, lastScreens: run.state.lastScreens, run.state.now.room) {
            if settled {
                step(&run) { run in
                    keep({ RoomScreenRoles.apply(.rename(renamed.id, renamed.name), to: &$0) }, &run)
                    run.state.lastScreens = [RoomSpokenDisplays.slot(renamed.id)]
                    run.state.notice = nil
                }
                anchor(&run)
            }
            sentence = renamed.rest
        }
        let roles = asRoles(sentence, original: original, run.state.now.room)
        if settled, !roles.give.isEmpty {
            step(&run) { apply(roles.give, &$0) }
            anchor(&run)
        }
        let cut = split(roles.text, lastScreens: run.state.lastScreens, run.state.now)
        var rest = cut.rest
        if !cut.mine.isEmpty {
            if let question = run.state.question, question.words.hasPrefix("Which screen") {
                // "My second one" answers it, and is read as any answer is.
                if Self.answer(sentence, question) != nil { return sentence }
                run.state.question = nil
            }
            for piece in cut.mine {
                var back = ""
                step(&run) { run in back = display(piece.text, on: nil, settled: settled, &run) }
                if !back.isEmpty { rest = rest.isEmpty ? back : rest + ", " + back }
            }
            anchor(&run)
        }
        if settled {
            if let line = roles.notice { run.state.notice = line }
            run.devices = roles.said
            run.refused = roles.notice
        }
        return rest
    }

    /// `on`: the screen chosen, where the page had to ask. Returns what is left for the audience screen.
    func display(_ said: String, on chosen: RoomLiveScreen?, settled: Bool, _ run: inout Run) -> String {
        var mine = myScreens(run.state.now, talked: run.state.lastScreens)
        var text = Self.padded(said)
        let commas = said.split(separator: ",").map { Self.padded(String($0)) }
        let talked = mine.talked
        let found = RoomSpokenDisplays.screens(text, mine)
        /// The screen at a place in your list; past the end, the one that would be made.
        func slot(_ i: Int) -> RoomLiveScreen {
            let list = mine.screens
            return RoomSpokenDisplays.slot(i < list.count ? list[i].id : RoomScreenRoles.nextID(list) ?? list[list.count - 1].id)
        }
        /// The one a reference means, else nil and the question is up.
        func one(_ meant: [Int]) -> Int? {
            if meant.count == 1 { return meant[0] }
            if let talked, meant.contains(talked), Self.has(text, "it|there|that one|same") { return talked }
            guard settled, meant.count > 1 else { return nil }
            let names = meant.map { RoomScreenRoles.title(mine.screens[$0].id, in: mine.screens) }
            run.state.question = RoomNudgeQuestion(
                words: "Which screen: " + names.joined(separator: " or ") + "?",
                options: zip(meant, names).map { .init(title: $1, commands: [.onDisplay(slot($0), said)]) })
            return nil
        }
        func done(_ screen: RoomLiveScreen, _ role: RoomLayoutRole? = nil) {
            run.state.lastScreens = [screen]
            run.state.lastRole = role
            run.state.lastNudge = []
            if settled && run.state.notice != RoomSpokenDisplays.onlyThese { run.state.notice = nil }
        }
        let chosenAt = chosen.flatMap(RoomSpokenDisplays.id).flatMap { id in
            mine.screens.firstIndex { $0.id == id } ?? mine.screens.count
        }

        if Self.has(text, "swap|switch") && Self.has(text, "screens|monitors|displays") && mine.count < 2 {
            if settled { run.state.notice = "There are not two screens of yours to swap." }
            return ""
        }

        // Two of yours change over.
        if Self.has(text, "swap|switch") {
            let two = Set(found.flatMap(\.meant)).sorted()
            if two.count == 2 && two.allSatisfy({ $0 < mine.count }) {
                keep({ RoomScreenRoles.apply(.swap(mine.screens[two[0]].id, mine.screens[two[1]].id), to: &$0) }, &run)
                done(slot(two[1]))
                return ""
            }
            if two.count > 2 {
                if settled { run.state.notice = "Say which two to swap." }
                return ""
            }
        }

        // "The same as the audience", "the audience screen the same as mine": what follows "as" is where it comes from.
        if let same = text.range(of: " (the same as|same as|same thing as|copy of|copy|mirror|do the same) ", options: .regularExpression) {
            let audience = text.range(of: " audience( screen| display)? ", options: .regularExpression)
            let from = found.first { $0.range.lowerBound >= same.lowerBound }
            // "My screen, the same as the audience": the audience screen is what is copied.
            if let audience, audience.upperBound > same.upperBound {
                guard let target = chosenAt ?? found.last.map({ one($0.meant) }) ?? talked ?? (mine.count < 2 ? 0 : nil)
                else { _ = one(Array(0..<mine.count)); return "" }
                let parts = run.state.screens[.audience] ?? []
                content(slot(target), parts.compactMap(\.known), &run)
                done(slot(target))
                return ""
            }
            if let from {
                guard let source = one(from.meant), source < mine.count else { return "" }
                let others = found.filter { $0 != from }
                if audience != nil {
                    content(.audience, (run.state.screens[slot(source)] ?? []).compactMap(\.known), &run)
                    run.state.lastScreens = [.audience]
                    return ""
                }
                guard let target = chosenAt ?? others.last.flatMap({ one($0.meant) })
                    ?? (others.isEmpty ? (talked != source ? talked : nil) ?? (mine.count == 2 ? 1 - source : nil) : nil),
                    target != source else { return "" }
                let original = mine.screens[source]
                let made = slot(target)
                showDisplay(made, true, &run)
                keep({ list in
                    guard let at = list.firstIndex(where: { RoomSpokenDisplays.slot($0.id) == made }) else { return }
                    (list[at].pieces, list[at].own) = (original.pieces, original.own)
                }, &run)
                done(made)
                return ""
            }
        }

        // The last one said is the one meant: "my screen, sorry, my second screen".
        guard let index = chosenAt ?? (found.last.map { one($0.meant) } ?? talked ?? (mine.count < 2 ? 0 : nil))
        else { return "" }
        for reference in found.reversed() { text.replaceSubrange(reference.range, with: "~") }
        let screen = slot(index)
        // Asked for as "a second screen" before there was any: the words go on meaning it.
        if !mine.drawn && index == 0 && Self.has(Self.padded(said), "second (private )?(screen|monitor|display)") {
            run.state.now.secondIsFirst = true
        }
        /// The words without the screen\u{2019}s own.
        func stripped(_ clause: String) -> String {
            var t = clause
            for reference in RoomSpokenDisplays.screens(t, mine).reversed() { t.replaceSubrange(reference.range, with: "~") }
            return t
        }
        let parts = commas.flatMap { RoomSpokenDisplays.parts(stripped($0)).map(\.role) }

        // Nothing on it.
        if parts.isEmpty && Self.has(text, "nothing|blank|turn (~ )?off|switch (~ )?off|~ off|not use|dont (use|want|need)|no ~|without ~|remove ~|lose ~") {
            showDisplay(screen, false, &run)
            done(screen)
            return ""
        }

        let capable = parts.filter(RoomMineLayouts.roles.contains)
        if capable.count < parts.count && settled { run.state.notice = RoomSpokenDisplays.onlyThese }
        if capable.isEmpty && !parts.isEmpty {
            run.state.lastScreens = [screen]
            return ""
        }

        var list = run.state.screens[screen] ?? []
        let had = run.state.screens[screen] != nil
        var made = false
        var last = run.state.lastScreens.first == screen ? run.state.lastRole : nil
        var told: [RoomLayoutRole: RoomSpokenPicture.Item] = [:]
        let only = Self.has(text, "only|nothing but|nothing else|instead")
        if only && !capable.isEmpty { list.removeAll { $0.known.map { !capable.contains($0) } ?? true } }

        for clause in commas {
            let t = stripped(clause)
            let named = RoomSpokenDisplays.parts(t).map(\.role).filter(RoomMineLayouts.roles.contains)
            if Self.has(t, Self.removing) && !named.isEmpty {
                list.removeAll { $0.known.map(named.contains) ?? false }
                continue
            }
            let across: RoomSpokenPicture.Side? = Self.lastSaid(t, ["left": .left, "right": .right, "middle": .middle,
                                                                   "centre": .middle, "center": .middle])
            let up: RoomSpokenPicture.Side? = Self.lastSaid(t, ["top": .top, "bottom": .bottom, "underneath": .bottom, "below": .bottom])
            let fill = Self.has(t, "rest|full screen|fullscreen|whole screen|fill|fills|everything else")
            let relative = Self.has(t, "bigger|larger|wider|smaller|narrower")
            let size: RoomSpokenPicture.Size? = Self.has(t, "small|narrow|tiny|little|thin") ? .small
                : Self.has(t, "big|large|wide|huge") ? .big : Self.has(t, "half") ? .half : nil
            for role in named where !list.contains(where: { $0.known == role }) {
                list.append(RoomLayoutPart(id: "display.\(role)", role: role, rect: UnitRect(x: 0, y: 0, w: 0, h: 0)))
            }
            // "The recording on the right with the gallery": the side is said of what is named before it.
            var subjects = named.isEmpty ? [last].compactMap { $0 } : named
            if across != nil, let with = t.range(of: "\\b(left|right)( side)?( of (my|the) screen)? (with|beside|next to)\\b",
                                                 options: .regularExpression) {
                let before = RoomSpokenDisplays.parts(String(t[..<with.lowerBound]) + " ").map(\.role).filter(named.contains)
                if !before.isEmpty { subjects = before }
            }
            if let role = named.last { last = role }
            let fresh = list.contains { $0.rect.w == 0 }
            if across != nil || up != nil || size != nil || fill {
                list = Self.placed(list, subjects, told: &told, shape: shape(of: RoomSpokenDisplays.id(screen) ?? "", run.state.now.room.setup ?? RoomSetup())) { item in
                    if let across { item.across = across; item.fill = false }
                    if let up { item.up = up; item.fill = false }
                    if let size { item.size = size }
                    if fill { item = .init(role: item.role, fill: true) }
                }
                if !subjects.isEmpty { made = true }
            } else if fresh {
                // Joining what is there: all of it is laid out again.
                list = laid(list, screen, run.state.now.room.setup ?? RoomSetup())
                made = made || had && Self.ownHeld(run.state.now.room, screen)
            }
            if relative, let role = subjects.last,
               let changed = RoomLiveMoves.apply(.size(screen, role, bigger: Self.has(t, "bigger|larger|wider"), Self.amount(t)), to: list) {
                if changed != list { made = true }
                list = changed
            }
            if Self.has(t, "move|shift|nudge|slide|push"), let role = subjects.last,
               let way = Self.lastSaid(t, ["left": RoomLiveDirection.left, "right": .right, "up": .up, "down": .down]),
               across == nil && up == nil || Self.has(t, "a bit|a little"),
               let changed = RoomLiveMoves.apply(.move(screen, role, way, Self.amount(t)), to: list) {
                made = true
                list = changed
            }
        }

        // Taking off what was never there puts nothing up.
        if list.isEmpty && !had && commas.contains(where: { Self.has($0, Self.removing) }) {
        } else if list.isEmpty {
            if had && parts.isEmpty == false { showDisplay(screen, false, &run) }
            else { showDisplay(screen, true, &run) }
        } else {
            if list.contains(where: { $0.rect.w == 0 }) { list = laid(list, screen, run.state.now.room.setup ?? RoomSetup()) }
            if list != (run.state.screens[screen] ?? []) || !had {
                // The same things as a ready-made one, unplaced, stay a ready-made one.
                putMine(screen, list, made: made, &run)
            }
        }
        mine = myScreens(run.state.now, talked: [screen])
        done(screen, last)
        return ""
    }

    private static func ownHeld(_ room: SavedRoom, _ screen: RoomLiveScreen) -> Bool {
        room.setup?.myScreens.first { RoomSpokenDisplays.slot($0.id) == screen }?.own != nil
    }

    private static func amount(_ t: String) -> Double {
        has(t, "a bit|a little|slightly|a touch") ? RoomLiveAmount.little : has(t, "a lot|much|way") ? RoomLiveAmount.lot
            : RoomLiveAmount.usual
    }

    /// Of these words, what the one said last means: "left, no, right".
    private static func lastSaid<T>(_ t: String, _ words: [String: T]) -> T? {
        t.split(separator: " ").reversed().lazy.compactMap { words[String($0)] }.first
    }

    /// The parts laid out again with these ones told where and how big. `told`: what this piece has already said of
    /// each; the others stay on the side they are on.
    static func placed(_ list: [RoomLayoutPart], _ roles: [RoomLayoutRole],
                       told: inout [RoomLayoutRole: RoomSpokenPicture.Item], shape: CGFloat = 16.0 / 9,
                       _ change: (inout RoomSpokenPicture.Item) -> Void) -> [RoomLayoutPart] {
        guard !roles.isEmpty else { return list }
        let items = list.compactMap { part -> RoomSpokenPicture.Item? in
            guard let role = part.known else { return nil }
            var item = told[role] ?? RoomSpokenPicture.Item(role: role)
            let r = part.rect
            if roles.contains(role) {
                change(&item)
                // Only a size: it stays on its side.
                if item.across == nil && item.up == nil && !item.fill && r.w > 0 && r.w < 0.5 {
                    item.across = r.x + r.w / 2 > 0.5 ? .right : .left
                }
                told[role] = item
            } else if told[role] == nil && list.count > 2 && r.w > 0 && r.w < 0.4 {
                item.across = r.x + r.w / 2 > 0.5 ? .right : .left
            }
            return item
        }
        return RoomPartShape.myScreen(items, shape: shape, was: list)
    }
}
