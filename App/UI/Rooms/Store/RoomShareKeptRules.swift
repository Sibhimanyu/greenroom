//
//  RoomShareKeptRules.swift
//  Greenroom Rooms
//
//  A room remembers what you last shared in it and, when it opens, offers it again. Nothing is ever shared without
//  the yes. Plain values: what is kept, the one card, and what each answer does.
//

import Foundation

/// What was last shared by you in a room, kept with it. A presenter\u{2019}s laptop is never kept here.
struct RoomKeptShare: Codable, Equatable {
    enum What: String, Codable { case screen, window, whiteboard }
    var what = What.screen
    /// The display\u{2019}s identity and name. Empty is this Mac\u{2019}s main screen.
    var display = ""
    var name = ""
    /// A window: its app and title.
    var appID = ""
    var app = ""
    var title = ""
    /// "Share my screen" in Room settings.
    var on = true
    /// Your screen was on when the room last ended: only then does the next opening ask. A share made in code is on
    /// now; nil in a file from before, which is not known and so does not ask.
    var atEnd: Bool? = true

    /// What is coming in now, to be kept. The switch stays as the person left it; the first share turns it on.
    static func kept(_ old: RoomKeptShare?, sharing now: RoomKeptShare) -> RoomKeptShare {
        var out = now
        out.on = old?.on ?? true
        return out
    }

    /// The switch. A room that never shared offers the whole screen.
    static func switched(_ old: RoomKeptShare?, on: Bool) -> RoomKeptShare? {
        var out = old ?? RoomKeptShare()
        out.on = on
        out.atEnd = true   // turned on by hand: asked for, once
        return old == nil && !on ? nil : out
    }

    /// What Room settings says beside the switch.
    static func line(_ kept: RoomKeptShare?) -> String {
        switch kept?.what {
        case .window: return kept?.app ?? "A window"
        case .whiteboard: return "Whiteboard"
        case .screen, nil: return (kept?.name).flatMap { $0.isEmpty ? nil : $0 } ?? "Whole screen"
        }
    }
}

struct RoomShareDisplay: Equatable {
    var id: String
    var name: String
    var isMain = false
}

/// What the card is decided from.
struct RoomShareFacts: Equatable {
    var displays: [RoomShareDisplay] = []
    /// Read only when a window is kept.
    var windows: [RoomWindowChoice] = []
    /// macOS lets this app record the screen.
    var allowed = true
    var someoneElseShares = false
    /// You are sharing (asked for, whether or not its picture is in).
    var sharing = false
    /// A picture of what you share is coming in.
    var live = false
    /// A take is rolling or counting down.
    var recording = false
    /// "Which window?" is up.
    var choosing = false
    /// Something that must be seen to first, such as the camera\u{2019}s card.
    var trouble = false
    /// The displays the room uses for something else (the audience screen, people and chat).
    var taken: [String] = []
    /// The window that is shared now, by its number.
    var sharedWindow: String? = nil

    /// The screen a share takes: the one asked for, else the main one, else the next; never one the room is using.
    func screen(_ wanted: String) -> RoomShareDisplay? {
        let free = displays.filter { !taken.contains($0.id) }
        return free.first { $0.id == wanted } ?? free.first(where: \.isMain) ?? free.first
    }
}

enum RoomShareChoice: Equatable {
    case share, start, recordWithout, notNow, chooseWindow, wholeScreen

    var title: String {
        switch self {
        case .share: return "Share"
        case .start: return "Start"
        case .recordWithout: return "Record without sharing"
        case .notNow: return "Not now"
        case .chooseWindow: return "Choose a window"
        case .wholeScreen: return "Share whole screen"
        }
    }
}

/// The one card over the picture.
struct RoomShareCard: Equatable {
    /// What a small still could show.
    enum Subject: Equatable { case screen(String), window(String), whiteboard }

    var title = ""
    var what = ""
    var note: String? = nil
    var subject: Subject? = nil
    /// The filled button. Nil while there is nothing to answer yet. No key presses it from elsewhere.
    var main: RoomShareChoice? = nil
    var others: [RoomShareChoice] = []
    var waiting = false
    /// The room records by itself and has not started: it waits for this answer.
    var owes = false

    /// Where the card is not on screen (another page, a closed window, the menu bar).
    var pill: String {
        let words = title == RoomShareAsk.recordTitle ? title : RoomShareAsk.question
        return owes ? "\(words) Not recording yet" : words
    }
}

extension RoomModel {
    /// Escape is Not now only while nothing else that is open would take it.
    var cardTakesEscape: Bool { card == nil && !menuOpen && sheet == nil && windowChooser == nil && countdown == nil }
}

/// What an answer does, through the share\u{2019}s own presses.
enum RoomShareStep: Equatable {
    case screen(String), window(String), whiteboard, chooseWindow, record, stopShare
}

/// One opening\u{2019}s question, from asked to answered.
struct RoomShareAsk: Equatable {
    /// How long a yes waits for the picture before it asks about recording without it.
    static let patience: TimeInterval = 5

    static let question = "Share your screen?"
    static let withRecording = "Share your screen and start recording?"
    static let recordTitle = "Start recording?"
    static let notStarted = "Recording has not started."
    static let noFreeScreen = "Every screen is in use by the room."
    static let waitingTitle = "Waiting for your screen\u{2026}"
    static let failedTitle = "Your screen isn\u{2019}t coming in. Record without it?"

    /// `failed(coming:)`: the card\u{2019}s own share is still on, so its picture may yet come.
    /// `recordOnly`: something else is shared, which never starts a recording by itself.
    enum Stage: Equatable { case asking, waiting(since: TimeInterval), failed(coming: Bool), recordOnly, choosing, done }

    let kept: RoomKeptShare
    private(set) var stage = Stage.asking
    /// Recording waits for this answer.
    private(set) var record: Bool

    var isDone: Bool { stage == .done }

    /// Nil: no card, and the room opens (and records) exactly as it would have.
    static func opening(_ kept: RoomKeptShare?, record: Bool, facts: RoomShareFacts) -> RoomShareAsk? {
        guard let kept, kept.on, kept.atEnd == true, !facts.someoneElseShares, !facts.sharing else { return nil }
        if kept.what == .screen && facts.displays.isEmpty { return nil }
        return RoomShareAsk(kept: kept, record: record && !facts.recording)
    }

    /// The window that was shared: the one of that app with the same title. Never a guess.
    static func window(_ kept: RoomKeptShare, in windows: [RoomWindowChoice]) -> RoomWindowChoice? {
        let found = titled(kept, in: windows)
        return found.count == 1 ? found[0] : nil
    }

    static func titled(_ kept: RoomKeptShare, in windows: [RoomWindowChoice]) -> [RoomWindowChoice] {
        windows.filter { $0.appID == kept.appID && $0.title == kept.title }
    }

    /// Why the card names another screen than the one shared before.
    private func elsewhere(_ facts: RoomShareFacts, takes id: String) -> String? {
        let main = facts.displays.first(where: \.isMain)
        let wanted = kept.display.isEmpty ? main?.id ?? "" : kept.display
        guard id != wanted else { return nil }
        let here = facts.displays.first { $0.id == wanted }
        let name = kept.name.isEmpty ? here?.name ?? "The screen you shared" : kept.name
        if here != nil && facts.taken.contains(wanted) { return "\(name) is in use by the room." }
        return kept.display.isEmpty ? nil : "\(name) isn\u{2019}t plugged in."
    }

    func card(_ facts: RoomShareFacts) -> RoomShareCard? {
        guard !facts.trouble, var card = drawn(facts) else { return nil }
        card.owes = record
        return card
    }

    private func drawn(_ facts: RoomShareFacts) -> RoomShareCard? {
        switch stage {
        case .done, .choosing: return nil
        case .waiting:
            return RoomShareCard(title: Self.waitingTitle, others: [.recordWithout, .notNow], waiting: true)
        case .failed:
            return RoomShareCard(title: Self.failedTitle, main: .recordWithout, others: [.notNow])
        case .recordOnly:
            return RoomShareCard(title: Self.recordTitle, main: .start, others: [.notNow])
        case .asking: break
        }
        var card = RoomShareCard(title: record ? Self.withRecording : Self.question)
        card.main = record ? .start : .share
        card.others = record ? [.recordWithout, .notNow] : [.notNow]
        switch kept.what {
        case .whiteboard:
            card.what = "Whiteboard"
            card.subject = .whiteboard
        case .screen:
            guard let screen = facts.screen(kept.display) else {
                if facts.displays.isEmpty { return nil }
                // Nothing to share, but a recording that waits still has its answer.
                card.note = Self.noFreeScreen
                card.main = record ? .recordWithout : nil
                card.others = [.notNow]
                break
            }
            card.what = screen.name
            card.note = elsewhere(facts, takes: screen.id)
            card.subject = .screen(screen.id)
        case .window:
            if !facts.allowed {
                // Which windows are open cannot be told: the yes says what macOS wants.
                card.what = kept.app
            } else if let window = Self.window(kept, in: facts.windows) {
                card.what = window.title.isEmpty ? window.app : "\(window.app): \(window.title)"
                card.subject = .window(window.id)
            } else {
                card.what = kept.app
                let name = kept.title.isEmpty ? kept.app : kept.title
                card.note = Self.titled(kept, in: facts.windows).isEmpty
                    ? "\(name) is not open." : "More than one window is called \(name)."
                card.main = .chooseWindow
                if facts.screen("") != nil { card.others.insert(.wholeScreen, at: 0) }
            }
        }
        if !facts.allowed && card.subject != .whiteboard { card.subject = nil }
        return card
    }

    /// A button on the card. Only what the card shows does anything.
    mutating func press(_ choice: RoomShareChoice, facts: RoomShareFacts) -> [RoomShareStep] {
        guard let card = card(facts), card.main == choice || card.others.contains(choice) else { return [] }
        switch choice {
        case .notNow:
            let stop = ownShare && facts.sharing
            stage = .done
            return stop ? [.stopShare] : []
        case .recordWithout:
            let stop = ownShare && facts.sharing
            stage = .done
            return (stop ? [.stopShare] : []) + [.record]
        case .chooseWindow:
            stage = .choosing
            return [.chooseWindow]
        case .wholeScreen:
            return facts.screen("").map { [.screen($0.id)] } ?? []
        case .share, .start:
            if stage == .recordOnly {
                stage = .done
                return [.record]
            }
            switch kept.what {
            case .whiteboard: return [.whiteboard]
            case .screen: return facts.screen(kept.display).map { [.screen($0.id)] } ?? []
            case .window:
                // Without the permission the way in is the window list\u{2019}s own, which says what is needed.
                guard facts.allowed, let window = Self.window(kept, in: facts.windows) else {
                    stage = .choosing
                    return [.chooseWindow]
                }
                return [.window(window.id)]
            }
        }
    }

    /// What is shared now is there because of this card, so No takes it away again.
    private var ownShare: Bool {
        switch stage {
        case .waiting: return true
        case .failed(let coming): return coming
        case .asking, .recordOnly, .choosing, .done: return false
        }
    }

    /// After a share was pressed: it is waited for, or it was refused.
    mutating func tried(_ facts: RoomShareFacts, at now: TimeInterval) -> [RoomShareStep] {
        if !facts.sharing {
            stage = record ? .failed(coming: false) : .done
            return []
        }
        stage = record ? .waiting(since: now) : .done
        return follow(facts, at: now)
    }

    /// The room\u{2019}s beat.
    mutating func follow(_ facts: RoomShareFacts, at now: TimeInterval) -> [RoomShareStep] {
        if stage == .done { return [] }
        // Recorded by hand meanwhile: nothing is left to wait for.
        if facts.recording && record {
            record = false
            if stage != .asking && stage != .choosing { stage = .done }
        }
        switch stage {
        case .done: return []
        case .asking:
            // Shared by hand, from the web or by someone else: the share question is answered, the recording is not.
            if facts.sharing || facts.someoneElseShares { stage = record ? .recordOnly : .done }
        case .choosing:
            if facts.choosing { return [] }
            if facts.sharing { return tried(facts, at: now) }
            stage = .asking
        case .waiting(let since):
            if facts.sharing && facts.live { return arrived() }
            if !facts.sharing || now - since >= Self.patience { stage = .failed(coming: facts.sharing) }
        case .failed(let coming):
            if coming {
                if facts.sharing && facts.live { return arrived() }
                if !facts.sharing { stage = .failed(coming: false) }
            } else if facts.sharing {
                stage = .recordOnly
            }
        case .recordOnly: break
        }
        return []
    }

    private mutating func arrived() -> [RoomShareStep] {
        stage = .done
        return record ? [.record] : []
    }
}
