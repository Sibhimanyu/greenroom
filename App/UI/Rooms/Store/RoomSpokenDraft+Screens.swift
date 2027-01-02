//
//  RoomSpokenDraft+Screens.swift
//  Greenroom Rooms
//
//  What the live draft does to the room for a command or a change, and what each screen then shows. Pure.
//

import Foundation

extension RoomSpokenDraft {
    // MARK: Described

    static func isPicture(_ change: RoomChange) -> Bool {
        switch change.kind {
        case .audiencePart, .audienceLayout, .audiencePicture, .recordingLayout, .separateRecording, .includeMe, .saveLayout,
             .makeLayout: return true
        default: return false
        }
    }

    /// A sentence that says what is where. True: something was made of it.
    func describe(_ sentence: String, settled: Bool, _ run: inout Run) -> Bool {
        var picture = run.state.now.picture
        picture.seed(run.state.screens)
        let before = picture.items
        let fallback = run.state.lastScreens.first { $0.pictured }
            ?? (run.state.screens[.recording] != nil && run.state.screens[.audience] == nil ? .recording : .audience)
        if run.held { picture.note(sentence) }
        else { picture.read(sentence, settled: settled, fallback: fallback) }
        var switches = heard(sentence, run.state.now.room).changes.filter { !Self.isPicture($0) }
        // Speaking of sharing the screen you put on a picture is asking for it.
        // With the parts an assistant\u{2019}s to place, what was said of sharing is still this page\u{2019}s to hear.
        let shown = run.held || picture.items.values.joined().contains { $0.role == .screen }
        if shown && sentence.range(of: "\\bshar(e|ing)\\b", options: .regularExpression) != nil
            && sentence.range(of: "\\b(not|dont|never|wont|no)\\b", options: .regularExpression) == nil {
            switches.append(.shareOnOpen(true))
        }
        apply(switches, &run)
        var touched: [RoomLiveScreen] = []
        for screen in RoomLiveScreen.allCases where screen.pictured && picture.items[screen] != before[screen] {
            touched.append(screen)
            // What the words place again is no longer where a hand left it.
            let moved = Set((picture.items[screen] ?? []).filter { !(before[screen] ?? []).contains($0) }.map(\.role))
            picture.hand.removeAll { $0.spot.map { $0.screen == screen && moved.contains($0.role) } ?? false }
        }
        run.state.now.picture = picture
        for screen in touched { draw(screen, &run) }
        if !touched.isEmpty {
            run.state.lastScreens = touched
            run.state.lastRole = picture.last
            run.state.lastNudge = []
        }
        for screen in picture.named where picture.items[screen] == nil {
            run.state.now.mentioned.insert(screen)
            if screen == .audience { apply([.screenUse(.audience, on: true)], &run) }
        }
        return !touched.isEmpty || !switches.isEmpty
    }

    /// One picture as it is described, with what was done by hand since.
    func draw(_ screen: RoomLiveScreen, _ run: inout Run) {
        var parts = RoomSpokenPicture.layout(run.state.now.picture.items[screen] ?? [])
        for command in run.state.now.picture.hand where command.spot?.screen == screen {
            parts = RoomLiveMoves.apply(command, to: parts) ?? parts
        }
        guard !parts.isEmpty else { return show(screen, false, &run) }
        layout(screen, parts, &run)
        run.state.screens = screens(run.state.now)
    }

    // MARK: Doing

    func apply(_ changes: [RoomChange], _ run: inout Run) {
        for var change in changes {
            // Said of one thing and a side, nothing else: it fills the picture rather than leave half of it bare.
            if case .makeLayout(let name, var wish, let id) = change, wish.parts.count == 1, wish.parts[0].size == nil,
               [.left, .right, .top, .bottom].contains(wish.parts[0].at) {
                wish.parts[0].at = .full
                change = .makeLayout(name: name, wish: wish, id: id)
            }
            // A screen whose parts were moved takes a part by its own layout.
            if case .audiencePart(let part, let on) = change, run.state.now.room.setup?.audience.layout == .own(Self.audienceLayout),
               let role = Self.role(part) {
                perform([on ? .put(.audience, role) : .take(.audience, role)], &run, quietly: true)
                continue
            }
            var strict = facts
            strict.strict = true
            let result = RoomChangeRules.apply([change], to: run.state.now.room, strict, confirmed: true)
            guard result.done.contains(change) else { continue }
            run.state.now.room = result.room
            run.state.now.said.insert(change.kind)
            if change.kind == .name { run.state.now.called = true }
            if case .audiencePart(.room, let on) = change { run.state.now.wantsRoom = on }
            run.applied.append(change)
        }
    }

    func perform(_ commands: [RoomSpokenCommand], _ run: inout Run, quietly: Bool = false) {
        var screensTouched: [RoomLiveScreen] = [], nudged: [RoomSpokenCommand] = []
        for command in commands {
            let parts = screens(run.state.now)
            switch command {
            case .show(let screen): show(screen, true, &run)
            case .hide(let screen): show(screen, false, &run)
            case .put(let screen, let role) where run.state.now.picture.engaged && screen.pictured:
                var list = run.state.now.picture.items[screen] ?? []
                if !list.contains(where: { $0.role == role }) { list.append(.init(role: role)) }
                run.state.now.picture.items[screen] = list
                draw(screen, &run)
            case .take(let screen, let role) where run.state.now.picture.engaged && screen.pictured:
                run.state.now.picture.items[screen]?.removeAll { $0.role == role }
                draw(screen, &run)
            case .put(let screen, let role):
                var roles = (parts[screen] ?? []).compactMap(\.known)
                if !roles.contains(role) { roles.append(role) }
                content(screen, roles, &run)
            case .take(let screen, let role):
                guard let now = parts[screen], now.contains(where: { $0.known == role }) else { continue }
                content(screen, now.compactMap(\.known).filter { $0 != role }, &run)
            case .copy(let from, let to):
                guard let now = parts[from] else { continue }
                content(to, now.compactMap(\.known), &run)
            case .set(let what, let on):
                switch what {
                case .questions: apply([.questions(on)], &run)
                case .share: apply([.shareOnOpen(on)], &run)
                case .record: apply([.recordOnOpen(on)], &run)
                case .guests: apply([.guests(on)], &run)
                }
            case .countdown(let seconds): apply([.countdown(seconds)], &run)
            case .background(let choice): apply([.background(choice)], &run)
            case .move, .size, .swap, .mirror, .place, .shape, .front:
                guard let screen = Self.screen(of: command), screen.movable, let now = parts[screen],
                      let made = RoomLiveMoves.apply(command, to: now) else { continue }
                if made == now {
                    guard let spot = command.spot else { continue }
                    run.state.bumps += 1
                    if case .move(_, _, let way, _) = command { run.state.bumped = (spot, way) } else { run.state.bumped = (spot, nil) }
                } else {
                    layout(screen, made, &run)
                    if run.state.now.picture.engaged && screen.pictured {
                        if case .mirror = command { run.state.now.picture.mirrored(screen, to: made) }
                        else { run.state.now.picture.hand.append(command) }
                    }
                }
                if command.isNudge { nudged.append(command) }
            case .onDisplay(let screen, let words): _ = display(words, on: screen, settled: true, &run)
            case .undo, .unclear: continue
            }
            if let screen = Self.screen(of: command), !screensTouched.contains(screen) { screensTouched.append(screen) }
            if let spot = command.spot { run.state.lastRole = spot.role }
        }
        guard !quietly else { return }
        if !screensTouched.isEmpty { run.state.lastScreens = screensTouched }
        run.state.lastNudge = nudged
    }

    static func screen(of command: RoomSpokenCommand) -> RoomLiveScreen? {
        switch command {
        case .show(let s), .hide(let s), .mirror(let s): return s
        case .copy(_, let to): return to
        default: return command.spot?.screen
        }
    }

    func show(_ screen: RoomLiveScreen, _ on: Bool, _ run: inout Run) {
        if screen.isDisplay { return showDisplay(screen, on, &run) }
        if on { run.state.now.mentioned.insert(screen) } else { run.state.now.mentioned.remove(screen) }
        if !on { run.state.now.picture.items[screen] = run.state.now.picture.engaged ? [] : nil }
        switch screen {
        case .audience: apply([.screenUse(.audience, on: on)], &run)
        case .display, .display2, .display3, .display4: break
        case .laptop: apply([.presenterLaptop(on)], &run)
        case .recording: if !on { apply([.separateRecording(false)], &run); run.state.now.said.remove(.separateRecording)
            run.state.now.said.remove(.recordingLayout) }
        }
    }

    static func part(_ role: RoomLayoutRole) -> RoomAudiencePart? {
        [.screen: .sharedScreen, .chat: .chat, .question: .questions, .code: .code, .everyone: .people, .picture: .picture][role]
    }

    static func role(_ part: RoomAudiencePart) -> RoomLayoutRole? {
        [.sharedScreen: .screen, .chat: .chat, .questions: .question, .code: .code, .people: .everyone, .picture: .picture][part]
    }

    /// These parts on that screen: by its own switches where they can say it, else a layout.
    func content(_ screen: RoomLiveScreen, _ roles: [RoomLayoutRole], _ run: inout Run) {
        let setup = run.state.now.room.setup ?? RoomSetup()
        if screen == .audience, setup.audience.layout != .own(Self.audienceLayout) {
            let wanted = roles.compactMap(Self.part)
            if wanted.count == roles.count {
                var changes: [RoomChange] = [.screenUse(.audience, on: true)]
                let lit = RoomSetupRules.lit(setup)
                changes += lit.filter { !wanted.contains($0) }.map { .audiencePart($0, on: false) }
                changes += wanted.filter { !lit.contains($0) }.map { .audiencePart($0, on: true) }
                run.state.now.wantsRoom = false
                return apply(changes, &run)
            }
        }
        if screen.isDisplay {
            let setup = run.state.now.room.setup ?? RoomSetup()
            let wanted = SecondPiece.allCases.filter { roles.contains(RoomMineLayouts.role($0)) }
            if wanted.count < Set(roles).count { run.state.notice = RoomSpokenDisplays.onlyThese }
            let parts = wanted.isEmpty ? [] : Self.mineParts(wanted, own: nil, setup)
            return putMine(screen, parts, made: false, &run)
        }
        guard screen.movable, !roles.isEmpty else { return }
        layout(screen, RoomLiveMoves.arranged(roles, id: screen == .recording ? Self.recordingLayout : Self.audienceLayout), &run)
    }

    /// The screen shows these, where they are.
    func layout(_ screen: RoomLiveScreen, _ parts: [RoomLayoutPart], _ run: inout Run) {
        if screen.isDisplay { return putMine(screen, parts, made: true, &run) }
        let id = screen == .recording ? Self.recordingLayout : Self.audienceLayout
        var made = RoomOwnLayout(name: "Your layout", parts: parts.map { part in
            var part = part
            part.id = "\(id).\(part.role)"
            return part
        })
        made.id = id
        made.ground = run.state.now.room.setup?.ownLayouts.first { $0.id == id }?.ground
        made.name = RoomOwnRules.suggested(made) ?? made.name
        apply([.saveLayout(made)], &run)
        if screen == .recording { apply([.separateRecording(true), .recordingLayout(.own(id))], &run) }
        else { apply([.screenUse(.audience, on: true), .audienceLayout(.own(id))], &run) }
    }

    /// A model may add what the words did not find, and only about what its own words spoke of.
    func correct(with lines: [RoomSpokenCommand], _ text: String, _ run: inout Run) {
        let said = " " + RoomWordRules.words(text).joined(separator: " ") + " "
        let kept = lines.filter { Self.grounded($0, said) }
        guard !kept.isEmpty else { return }
        step(&run) { run in
            perform(kept, &run, quietly: true)
        }
        anchor(&run)
    }

    static func grounded(_ command: RoomSpokenCommand, _ said: String) -> Bool {
        func speaks(_ words: [String]) -> Bool { words.contains { said.contains(" \($0) ") } }
        func screen(_ s: RoomLiveScreen) -> Bool {
            speaks(RoomNudgeWords.screenNames.filter { $0.1 == s }.map(\.0))
        }
        func part(_ r: RoomLayoutRole) -> Bool { speaks(RoomNudgeWords.names.filter { $0.1 == r }.map(\.0)) }
        switch command {
        case .show(let s), .hide(let s): return screen(s)
        case .put(let s, let r), .take(let s, let r): return screen(s) && part(r)
        case .copy(let a, let b): return screen(a) || screen(b)
        case .set(.guests, _): return speaks(RoomHearing.cues(.guests))
        case .set(let what, _):
            return speaks([.questions: ["questions", "question", "doubts", "ask"], .share: ["share", "sharing"],
                           .record: ["record", "recording"]][what] ?? [])
        case .countdown: return speaks(RoomHearing.cues(.countdown))
        case .background: return speaks(RoomHearing.cues(.background))
        // Moving is the words\u{2019} own to read: a model is never let move what the words did not.
        default: return false
        }
    }

    // MARK: What is on each screen

    func screens(_ snapshot: Snapshot) -> [RoomLiveScreen: [RoomLayoutPart]] {
        let setup = snapshot.room.setup ?? RoomSetup()
        var out: [RoomLiveScreen: [RoomLayoutPart]] = [:]
        let recorded = !snapshot.said.isDisjoint(with: [.separateRecording, .recordingLayout, .includeMe])
        if recorded || snapshot.mentioned.contains(.recording) || editing && setup.separateRecording {
            out[.recording] = recordingParts(setup)
        }
        if setup.uses?.audience == true { out[.audience] = audienceParts(snapshot) }
        out.merge(displayScreens(setup)) { a, _ in a }
        if setup.laptop != nil { out[.laptop] = [] }
        return out
    }

    func recordingParts(_ setup: RoomSetup) -> [RoomLayoutPart] {
        guard setup.separateRecording else { return [] }
        if case .own(let id) = setup.recordingLayout, let own = setup.ownLayouts.first(where: { $0.id == id }) {
            return own.parts.filter { $0.known != nil }
        }
        let roles: [RoomLayoutRole]
        switch setup.recordingLayout {
        case .screenOnly: roles = [.screen]
        case .justMe: roles = [.me]
        case .screenAndMe, .meCorner: roles = [.screen, .me]
        case .screenAndSpeaker, .auto: roles = [.screen, .talking]
        case .activeSpeaker: roles = [.talking]
        case .everyone: roles = [.everyone]
        case .sideBySide: roles = [.screen, .me]
        default: roles = [.screen]
        }
        return RoomLiveMoves.arranged(roles, id: "recording")
    }

    func audienceParts(_ snapshot: Snapshot) -> [RoomLayoutPart] {
        let setup = snapshot.room.setup ?? RoomSetup()
        switch setup.audience.layout {
        case .own(let id):
            if let own = setup.ownLayouts.first(where: { $0.id == id }) { return own.parts.filter { $0.known != nil } }
        case .recording: return recordingParts(setup)
        default: break
        }
        // Nothing said of it yet: an empty screen that parts arrive on.
        guard !snapshot.said.isDisjoint(with: [.audiencePart, .audienceLayout, .audiencePicture]) || editing else { return [] }
        var wanted = RoomSetupRules.wanted(setup)
        if wanted.count > 1 && !snapshot.wantsRoom { wanted.remove(.room) }
        if wanted.contains(.recording) { return recordingParts(setup) }
        var roles = RoomAudiencePart.allCases.filter(wanted.contains).compactMap(Self.role)
        if wanted.contains(.room) { roles += [.screen, .everyone].filter { !roles.contains($0) } }
        return RoomLiveMoves.arranged(roles, id: "audience")
    }
}
