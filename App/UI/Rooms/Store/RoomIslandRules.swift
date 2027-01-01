//
//  RoomIslandRules.swift
//  Greenroom Rooms
//
//  Everything that happens by itself in an open room is said on the island at the top of the screen, and nowhere
//  else (day 31). Here: what waits there until it is answered (in order of importance), what is news and passes,
//  and which of the two is up. Pure; time comes in. Tests `Tests/RoomIslandRulesTests.swift`.
//

import Foundation

enum RoomIslandSaid {
    static let notNow = "Not now"
    static let more = "More"
    static let mirrored = "The displays are mirrored"
    static let letIn = "Let in"
    static let show = "Show"
    static let ok = "OK"
    static let seeWho = "See who"
    static let recording = "Recording"
    static let paused = "Recording paused"
    static let resumed = "Recording resumed"
    static let sharing = "Sharing your screen"
    static let board = "Sharing the whiteboard"
    static let stopped = "Screen sharing stopped"
    static let back = "The connection is back"
    static func hand(_ name: String) -> String { "\(name) raised a hand" }
}

enum RoomIslandRules {
    /// What waits to be answered, the most important first. The island shows the first; an urgent one is before
    /// everything, the count down too.
    static func standing(_ m: RoomModel) -> [IslandCard] {
        var out: [IslandCard] = []
        if let problem = m.problem, problem.isUrgent { out.append(card(problem, urgent: true)) }
        if let ending = m.callEnding { out.append(card(ending)) }
        if let door = door(m.knocks) { out.append(door) }
        if let audience = m.audience {
            if let ask = audience.ask {
                out.append(display(ask, picking: audience.picking, setup: m.room.setup ?? RoomSetup()))
            } else if audience.saysMirrored {
                out.append(IslandCard(key: "mirrored", title: RoomIslandSaid.mirrored, detail: RoomAudienceRules.mirrored,
                                      symbol: VisibilitySymbol.twoDisplays.name, tone: .attention,
                                      buttons: [.init(label: RoomIslandSaid.ok, press: .closeMirrored)]))
            }
        }
        if let ask = m.shareAsk { out.append(share(ask)) }
        if let name = m.laptopAsking {
            out.append(IslandCard(key: "laptop|\(name)", title: RoomLaptopWords.sharing(name), symbol: "laptopcomputer",
                                  tone: .attention,
                                  buttons: [.init(label: RoomIslandSaid.show, press: .showLaptop),
                                            .init(label: RoomIslandSaid.notNow, press: .laptopNotNow)]))
        }
        if let name = m.cableAsking {
            out.append(IslandCard(key: "cable|\(name)", title: RoomLaptopWords.questionWords(name), symbol: "cable.connector",
                                  tone: .attention,
                                  buttons: [.init(label: RoomLaptopWords.yesWords, press: .cableYes),
                                            .init(label: RoomIslandSaid.notNow, press: .cableNotNow)]))
        }
        if let note = m.helperNotes.first {
            out.append(IslandCard(key: "helper|\(note.id)", title: note.line, detail: RoomHelperNotes.more(m.helperNotes.count - 1),
                                  symbol: "bubble.left.fill", tone: .attention,
                                  buttons: [.init(label: RoomHelperNotes.okButton, press: .helperOK(note.id))]))
        }
        if let problem = m.problem, !problem.isUrgent, problem.asks { out.append(card(problem, urgent: false)) }
        if m.callOnAgain {
            out.append(IslandCard(key: "callOnAgain", title: RoomCallWords.onAgain, symbol: "phone.fill", tone: .attention,
                                  buttons: [.init(label: m.linkCopied ? RoomCallWords.copied : RoomCallWords.copyLink, press: .copyLink),
                                            .init(label: RoomCallWarning.ok, press: .closeCallOnAgain)]))
        }
        if let take = m.justSaved, take.failed, !m.isRecording {
            let there = take.problem != .missing
            out.append(IslandCard(key: "failed|\(take.id)|\(take.line)", title: take.line, symbol: "exclamationmark.triangle.fill",
                                  tone: .problem,
                                  buttons: there ? [.init(label: "Show in Finder", press: .showInFinder(take.id)),
                                                    .init(label: RoomIslandSaid.ok, press: .dismissSaved)]
                                                 : [.init(label: RoomIslandSaid.ok, press: .dismissSaved)]))
        }
        if m.slideShowOffer {
            out.append(IslandCard(key: "slideShow", title: RoomSlideShowWords.opened, symbol: "play.rectangle.fill",
                                  tone: .attention,
                                  buttons: [.init(label: RoomSlideShowWords.show, press: .showSlideShow),
                                            .init(label: RoomSlideShowWords.keep, press: .keepWindow)]))
        }
        if let missing = m.recordingInfo?.sounds.first(where: { $0.missing }) {
            out.append(IslandCard(key: "sound|\(missing.text)", title: missing.text, symbol: "mic.slash", tone: .problem,
                                  buttons: [.init(label: RoomIslandSaid.ok, press: .putAway(missing.text))]))
        }
        // A message with something to do about it, which the room does not take back by itself.
        if let toast = m.toast, !toast.passes, toast.button != RoomIslandSaid.ok { out.append(card(toast)) }
        return out
    }

    /// "Share your screen?" as the room opens: what would be shared and its still, and every answer, the main one
    /// filled. No key presses them.
    static func share(_ card: RoomShareCard) -> IslandCard {
        let answers = (card.main.map { [$0] } ?? []) + card.others
        let owed = card.owes ? RoomShareAsk.notStarted : nil
        return IslandCard(key: ["share", card.title, card.what, card.note ?? "", owed ?? ""].joined(separator: "|"),
                          title: card.title, detail: card.what.isEmpty ? nil : card.what,
                          symbol: VisibilitySymbol.share.name, tone: .attention,
                          buttons: answers.map { .init(label: $0.title, press: .share($0), chosen: $0 == card.main) },
                          still: card.what.isEmpty ? nil : card.subject.map { .share($0) }, note: card.note,
                          owed: owed, waiting: card.waiting, stacked: true)
    }

    /// The display just plugged in: "Show it" for one this room has met, else what it can be. The same words, rules
    /// and presses as the card it replaces (`DisplayAsk`).
    static func display(_ ask: DisplayAsk, picking: String?, setup: RoomSetup) -> IslandCard {
        let detail = [ask.name, RoomDisplaysRules.count(ask)].compactMap { $0 }.joined(separator: " \u{00B7} ")
        let has: RoomScreenRole? = ask.last.map { last in
            if case .mine = last { return .mine(ask.role ?? "") }
            return .audience
        }
        if let has, picking != ask.id {
            return IslandCard(key: "display|\(ask.id)", title: RoomDisplaysRules.again(has, in: setup.myScreens),
                              detail: detail, symbol: "display", tone: .attention,
                              buttons: [.init(label: RoomDisplaysRules.showIt, press: .displayShow(ask.id, role: has.word)),
                                        .init(label: RoomDisplaysRules.somethingElse, press: .displayPick(ask.id)),
                                        .init(label: RoomIslandSaid.notNow, press: .displayNotNow(ask.id))])
        }
        let options = RoomDisplayOptions.screens(setup, current: has).map {
            IslandCard.Button(label: $0.title, press: .displayShow(ask.id, role: $0.role.word), chosen: $0.chosen)
        }
        let later = IslandCard.Button(label: RoomIslandSaid.notNow, press: .displayLater(ask.id))
        return IslandCard(key: "display|\(ask.id)|choose", title: RoomDisplaysRules.question(ask), detail: detail,
                          symbol: "display", tone: .attention, buttons: fitted(options, then: later), grid: true)
    }

    /// The width the choices have, and what a pill takes of it: by the letters, on the generous side.
    static let gridWidth = 408.0
    static func pill(_ label: String) -> Double { Double(label.count) * 7.4 + 24 }
    static func rows(_ labels: [String]) -> Int {
        var rows = 0, used = 0.0
        for label in labels {
            let width = pill(label)
            if rows == 0 || used + 8 + width > gridWidth { rows += 1; used = width } else { used += 8 + width }
        }
        return rows
    }

    /// Three rows at most; what does not fit is behind "More", which opens Displays.
    static func fitted(_ options: [IslandCard.Button], then later: IslandCard.Button) -> [IslandCard.Button] {
        if rows((options + [later]).map(\.label)) <= 3 { return options + [later] }
        let more = IslandCard.Button(label: RoomIslandSaid.more, press: .seeDisplays)
        var kept = options
        while !kept.isEmpty && rows((kept + [later, more]).map(\.label)) > 3 { kept.removeLast() }
        return kept + [later, more]
    }

    /// News the model holds: said once, and gone when the model no longer holds it.
    static func news(_ m: RoomModel) -> [IslandCard] {
        var out: [IslandCard] = []
        if let toast = m.toast, toast.passes || toast.button == RoomIslandSaid.ok { out.append(card(toast)) }
        if let problem = m.problem, !problem.isUrgent, !problem.asks {
            // A lost connection is left in place, so its coming back is seen.
            let kept = [.offline, .remoteLost, .guestStopped].contains(problem.kind)
            out.append(IslandCard(key: "problem|\(problem.text)", title: problem.text, symbol: problem.kind.symbol,
                                  tone: problem.kind == .guestLost ? .plain : .problem,
                                  seconds: problem.kind == .guestLost ? 3 : 4,
                                  after: kept || problem.button != RoomIslandSaid.ok ? nil : .dismissProblem))
        }
        if let take = m.justSaved, !take.failed, !m.isRecording {
            let watch = take.problem == nil
            out.append(IslandCard(key: "saved|\(take.id)|\(take.line)", title: take.title, detail: take.line,
                                  symbol: "checkmark.circle.fill",
                                  buttons: watch ? [.init(label: "Watch", press: .watchSaved)] : [],
                                  seconds: watch ? 6 : 4))
        }
        return out
    }

    /// What changed between two looks at the same room that the model does not hold as a message.
    /// `counted`: a count down ran just now, which has said "Recording" itself.
    static func events(from old: RoomModel, to new: RoomModel, counted: Bool) -> [IslandCard] {
        guard old.room.id == new.room.id else { return [] }
        func said(_ words: String, _ symbol: String, _ tone: IslandTone = .plain, buttons: [IslandCard.Button] = []) -> IslandCard {
            IslandCard(key: "event|\(words)", title: words, symbol: symbol, tone: tone, buttons: buttons, seconds: 3)
        }
        var out: [IslandCard] = []
        switch (old.recording, new.recording) {
        case (nil, .some): if !counted { out.append(said(RoomIslandSaid.recording, "record.circle", .record)) }
        case let (.some(before), .some(now)) where before.paused != now.paused:
            out.append(now.paused ? said(RoomIslandSaid.paused, "pause.fill", .attention)
                                  : said(RoomIslandSaid.resumed, "record.circle", .record))
        default: break
        }
        if !old.iAmSharing && new.iAmSharing {
            out.append(said(new.boardUp ? RoomIslandSaid.board : RoomIslandSaid.sharing, "rectangle.on.rectangle"))
        } else if old.iAmSharing && !new.iAmSharing && old.toast == new.toast {
            // A share that ends for a reason says the reason instead.
            out.append(said(RoomIslandSaid.stopped, "rectangle.on.rectangle"))
        }
        if let before = old.problem?.kind, [.offline, .remoteLost].contains(before), new.problem == nil {
            out.append(said(RoomIslandSaid.back, "wifi"))
        }
        let up = Set(old.people.filter { $0.hand != nil }.map(\.id))
        for person in new.people where person.hand != nil && !person.isYou && !up.contains(person.id) {
            out.append(said(RoomIslandSaid.hand(person.name), "hand.raised.fill", .attention,
                            buttons: [.init(label: RoomIslandSaid.show, press: .showPeople)]))
        }
        let asked = Set(old.questions.map(\.id))
        let came = new.questions.filter { !asked.contains($0.id) }.count
        if new.room.questionsOn && came > 0 {
            out.append(said(RoomsWords.count(came, "new question"), "questionmark.bubble.fill", .attention,
                            buttons: [.init(label: RoomIslandSaid.show, press: .showQuestions)]))
        }
        return out
    }

    /// The card at the door: one by name, or several at once; nil with nobody waiting.
    static func door(_ knocks: [RoomKnock]) -> IslandCard? {
        // Somebody being let in does not hold up the next.
        let asking = knocks.filter { !$0.lettingIn }
        guard let first = asking.first else { return lettingIn(knocks) }
        if let several = RoomLetAll.list(asking) {
            var buttons: [IslandCard.Button] = []
            // Every name is seen before one press lets them all in.
            if RoomLetAll.namesEveryone(several.count) {
                buttons.append(.init(label: RoomLetAll.button(several.count), press: .letAll(several.map(\.id))))
            }
            buttons.append(.init(label: RoomIslandSaid.seeWho, press: .seeDoor))
            return IslandCard(key: "door|" + several.map(\.id).joined(separator: ","),
                              title: RoomLetAll.words(several.map(\.name)),
                              detail: RoomLetAll.said(failed: several.filter { $0.problem != nil }.map(\.name)),
                              symbol: "person.2.fill", tone: .attention, buttons: buttons)
        }
        if let helper = first.helper {
            let roles = helper.roles.map { IslandCard.Button(label: $0.word, press: .letHelper(first.id, role: $0.rawValue)) }
            return IslandCard(key: "door|\(first.id)|\(helper.failed)", title: RoomHelperCodeRules.wants(first.name),
                              detail: first.detail == first.name ? nil : first.detail, symbol: "person.badge.plus",
                              tone: .attention,
                              buttons: roles + [.init(label: RoomIslandSaid.notNow, press: .notNow(first.id))])
        }
        return IslandCard(key: "door|\(first.id)", title: "\(first.name) is here",
                          detail: first.problem ?? (first.detail.isEmpty ? nil : first.detail), symbol: "person.fill",
                          tone: .attention,
                          buttons: [.init(label: RoomIslandSaid.letIn, press: .letIn(first.id)),
                                    .init(label: RoomIslandSaid.notNow, press: .notNow(first.id))])
    }

    /// Everyone at the door is on their way in: said, with nothing to press.
    private static func lettingIn(_ knocks: [RoomKnock]) -> IslandCard? {
        guard let first = knocks.first else { return nil }
        let ids = knocks.map(\.id), names = knocks.map(\.name), several = knocks.count > 1
        let said = several ? RoomLetAll.count(names) : first.name
        return IslandCard(key: "door|" + ids.joined(separator: ","),
                          title: several ? RoomLetAll.words(names) : "\(first.name) is here",
                          symbol: several ? "person.2.fill" : "person.fill", tone: .attention,
                          buttons: [.init(label: RoomLettingIn.button, press: several ? .letAll(ids) : .letIn(first.id),
                                          busy: true, spoken: RoomLettingIn.spoken(said))])
    }

    private static func card(_ problem: RoomProblem, urgent: Bool) -> IslandCard {
        var buttons: [IslandCard.Button] = []
        if problem.unavailable == nil && !problem.button.isEmpty {
            buttons.append(.init(label: problem.button,
                                 press: problem.button == RoomIslandSaid.ok ? .dismissProblem : .fixProblem))
        }
        if let second = problem.second { buttons.append(.init(label: second, press: .dismissProblem)) }
        return IslandCard(key: "problem|\(problem.text)", title: problem.text, symbol: problem.kind.symbol, tone: .problem,
                          buttons: buttons, urgent: urgent)
    }

    private static func card(_ ending: RoomCallEnding) -> IslandCard {
        var buttons: [IslandCard.Button] = []
        switch ending.press {
        case .tell: buttons.append(.init(label: RoomCallWarning.tell, press: .tellCallEnding))
        case .copyLink(let copied): buttons.append(.init(label: RoomCallEnding.Press.copyLink(copied: copied).title, press: .copyLink))
        case .sent, nil: break
        }
        buttons.append(.init(label: RoomCallWarning.ok, press: .closeCallEnding))
        return IslandCard(key: "ending|\(ending.text)", title: ending.text,
                          detail: ending.press == .sent ? RoomCallWarning.sentWord : nil, symbol: "clock.fill",
                          tone: .attention, buttons: buttons, urgent: false)
    }

    private static func card(_ toast: RoomToast) -> IslandCard {
        var buttons: [IslandCard.Button] = []
        if toast.button != RoomIslandSaid.ok { buttons.append(.init(label: toast.button, press: .toast)) }
        if let second = toast.second { buttons.append(.init(label: second, press: .toastSecond)) }
        let news = toast.passes || buttons.isEmpty
        let seconds: TimeInterval = toast.still ? 5 : !buttons.isEmpty ? 6 : toast.text.count > 46 ? 4 : 3
        return IslandCard(key: "toast|\(toast.text)|\(toast.button)", title: toast.text,
                          symbol: toast.still ? "film" : "info.circle.fill", buttons: buttons, still: toast.still ? .recorded : nil,
                          seconds: news ? seconds : nil, after: news && buttons.isEmpty ? .toast : nil)
    }
}

extension RoomProblem {
    /// It has something to do about it, so it stays until that is done.
    var asks: Bool { unavailable == nil && !button.isEmpty && button != RoomIslandSaid.ok }
}

/// Which card is up, and whose turn it is in the whole room (`RoomAskingQueue`): the island shows the one question
/// whose turn it is, "Share your screen?" among them. News waits while anything is asked, and is then told if it is
/// still true and not old. "Text may look blurry" comes after everything.
struct RoomIslandDesk {
    static let stale: TimeInterval = 20
    /// How much longer news stays while VoiceOver reads it.
    static let voiceOver: Double = 3
    /// How long after the last question before the blurry line.
    static let quiet: TimeInterval = 1
    static let blurryCard = "blurry"
    /// Said with the count down, question or not.
    static let recordingCard = "event|" + RoomIslandSaid.recording

    private var last: RoomModel?
    private var standing: [IslandCard] = []
    private var queue = RoomAskingQueue()
    /// Whose turn it is; the store puts it on the model.
    private(set) var turn = RoomTurn.nothing
    private var waits: [IslandCard] = []
    /// Something is asked, up or about to be.
    private var asked = false
    private var quietSince: TimeInterval?
    /// A dialog or a sheet is open in the room\u{2019}s window.
    private var dialog = false
    private var saidBlurry = false
    private var passing: IslandCard?
    private var passingSince: TimeInterval = 0
    private var shownFor: TimeInterval = 0
    private var line: [(card: IslandCard, since: TimeInterval)] = []
    /// News the model still holds that has been said.
    private var heard: Set<String> = []
    private var putAway: Set<String> = []
    private var clock: TimeInterval?
    private var countedAt: TimeInterval = -.infinity

    var card: IslandCard? {
        if let passing, passing.key == Self.recordingCard, waits.first?.urgent != true { return passing }
        return waits.first ?? passing
    }

    /// The room went: nothing of it is said in the next.
    mutating func clear() { self = RoomIslandDesk() }

    /// A new look at the room.
    mutating func take(_ m: RoomModel, at now: TimeInterval) {
        if m.countdown != nil { countedAt = now }
        standing = RoomIslandRules.standing(m).filter { !putAway.contains($0.key) }
        let held = RoomIslandRules.news(m)
        let keys = Set(held.map(\.key))
        heard.formIntersection(keys)
        // What the model no longer holds is not said late.
        let ours = { (card: IslandCard) in !card.key.hasPrefix("event|") && card.key != Self.blurryCard }
        if let showing = passing, ours(showing), !keys.contains(showing.key) { passing = nil }
        line.removeAll { ours($0.card) && !keys.contains($0.card.key) }
        if m.room.setup?.onePicture != true { saidBlurry = false }
        if passing?.key == Self.blurryCard && !m.pictureBlurry { passing = nil }
        var fresh: [IslandCard] = []
        if let last, last.room.id == m.room.id {
            fresh = RoomIslandRules.events(from: last, to: m, counted: now - countedAt < 15)
        } else if let saved = held.first(where: { $0.key.hasPrefix("saved|") }) {
            heard.insert(saved.key)   // saved before this look at the room: not news
        }
        for card in held where !heard.contains(card.key) {
            heard.insert(card.key)
            fresh.append(card)
        }
        line += fresh.map { ($0, now) }
        last = m
        settle(at: now)
    }

    /// Whose turn it is now, and what that leaves of the news.
    private mutating func settle(at now: TimeInterval) {
        guard let m = last else { return }
        turn = queue.take(standing.map { RoomQuestionWaiting(key: $0.key, urgent: $0.urgent) },
                          countingDown: m.countdown != nil, roomUp: m.phase != .opening,
                          displaysRead: m.audience?.displaysRead == true, at: now)
        if case .island(let key) = turn { waits = standing.filter { $0.key == key } } else { waits = [] }
        // On the count down the share is not asked, and holds nothing back.
        asked = standing.contains { m.countdown == nil || !RoomQuestionWaiting(key: $0.key).isShare }
        let busy = asked || dialog || m.sheet != nil || m.confirm != nil || m.windowChooser != nil
        quietSince = busy || m.phase == .opening || !queue.opened ? nil : quietSince ?? now
        if let up = passing {
            if up.key == Self.blurryCard {
                if busy { passing = nil }   // said again, after
            } else if asked && up.key != Self.recordingCard {
                line.insert((up, passingSince), at: 0)
                passing = nil
            }
        }
        next(at: now)
    }

    /// Time goes by. `showing`: the island has the desk\u{2019}s card up (not a count down); `held`: the pointer is on
    /// it; `dialog`: one is open in the room. Returns what to run when a piece of news ends.
    mutating func tick(at now: TimeInterval, showing: Bool, held: Bool, voiceOver: Bool = false,
                       dialog: Bool = false) -> IslandCardPress? {
        defer { clock = now }
        self.dialog = dialog
        line.removeAll { now - $0.since > Self.stale }
        settle(at: now)
        guard let up = passing, card?.key == up.key else { return nil }
        if showing && !held { shownFor += max(0, now - (clock ?? now)) }
        guard shownFor >= (up.seconds ?? 3) * (voiceOver ? Self.voiceOver : 1) else { return nil }
        passing = nil
        if up.key == Self.blurryCard { saidBlurry = true }
        next(at: now)
        return up.after
    }

    /// A button was pressed on the card with this key.
    mutating func answered(_ key: String) {
        if passing?.key == key {
            passing = nil
            if key == Self.blurryCard { saidBlurry = true }
        }
        if key.hasPrefix("sound|") {
            putAway.insert(key)
            standing.removeAll { $0.key == key }
            waits.removeAll { $0.key == key }
        }
    }

    private mutating func next(at now: TimeInterval) {
        guard passing == nil else { return }
        if let at = line.firstIndex(where: { !asked || ($0.card.key == Self.recordingCard && waits.first?.urgent != true) }) {
            (passing, passingSince) = line.remove(at: at)
        } else if line.isEmpty, !saidBlurry, last?.pictureBlurry == true, let quietSince,
                  now - quietSince >= Self.quiet {
            passing = IslandCard(key: Self.blurryCard, title: RoomPictureLayout.blurry, symbol: "info.circle.fill", seconds: 4)
            passingSince = now
        } else {
            return
        }
        shownFor = 0
        clock = now
    }
}
