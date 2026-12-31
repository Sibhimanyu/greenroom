//
//  RoomLaptopCable.swift
//  Greenroom Rooms
//
//  Which machine has the audience screen, as one value: what comes in from the pages and this Mac's screens, and
//  what comes out for the card and the question. Foundation only, so the test target compiles it.
//

import Foundation

struct RoomLaptopCable: Equatable {
    struct Laptop: Equatable {
        var slot: Int
        var name: String
        /// nil: an older page, which is not offered.
        var report: StageBigReport?
        /// The same through a reload; "" where nobody says (then the name has to do).
        var who = ""
        /// Gone a moment ago and expected back: `report` is the last one.
        var reconnecting = false
        /// "Hide my screen": said on their card, and nothing else follows from it.
        var hidden = false
    }
    /// The audience screen as this Mac sees it.
    struct Screen: Equatable {
        var name = ""
        /// A screen the audience screen could go on is plugged in here.
        var plugged = false
        /// The audience screen is on, or would be but for the laptop.
        var showing = false
    }
    private struct Question: Equatable {
        var slot: Int
        var name: String
    }

    private(set) var chosen: Int?
    /// Goes up by one for each "Remind"; the page compares it.
    private(set) var ask = 0
    private var chosenName = ""
    private var chosenWho = ""
    private var wasLive = false
    /// The laptop that was showing it and left, and why it is off a laptop that is still here.
    private var goneName: String?
    private var goneWho = ""
    /// Back from a reload with the choice kept: their page asks for one press, and nothing has come off.
    private var resuming = false
    private var question: Question?
    /// The laptops already seen with a second display: each plugging in is asked about once.
    private var second: Set<Int> = []
    private var wasShowing = false
    /// This Mac's screen was plugged back in since a laptop was chosen; its own report may still lag.
    private var returned = false
    /// The room keeps a laptop for the audience screen, and it was so at the last look.
    private var wasWanted = false
    /// The cable came back to this Mac: the room\u{2019}s laptop does not take it again this visit.
    private var heldBack = false
    private(set) var laptops: [Laptop] = []
    private(set) var screen = Screen()

    private var offered: [Laptop] { laptops.filter { $0.report != nil } }
    private func able(_ slot: Int) -> Laptop? { offered.first { $0.slot == slot && $0.report?.can == true } }
    private var report: StageBigReport? { laptops.first { $0.slot == chosen }?.report }

    private var chosenLaptop: Laptop? { laptops.first { $0.slot == chosen } }
    /// The chosen one is reloading, or its connection dropped.
    private var holding: Bool { chosenLaptop?.reconnecting == true }
    var isLive: Bool { chosen != nil && !holding && report?.can == true && report?.state == .live }
    var drawsCards: Bool { isLive && report?.cards == true }
    /// Whose laptop it came off.
    private var lostName: String? { goneName ?? (chosen != nil && wasLive && !isLive && !holding && !resuming ? chosenName : nil) }
    /// This Mac's audience window is closed: it is up on their laptop, or it came off and nothing is chosen yet.
    var keepsMyScreenClosed: Bool { isLive || lostName != nil || ((holding || resuming) && wasLive) }
    var asking: String? { question?.name }
    var askingSlot: Int? { question?.slot }

    /// The laptops and this Mac's screen as they are now. Returns what is to be said over the room.
    /// `remembered`: the room\u{2019}s laptop for the audience screen, by the presenter\u{2019}s name; nil while it keeps none.
    mutating func step(_ now: [Laptop], screen seen: Screen, onAir: Int?, remembered: String? = nil) -> [String] {
        var say: [String] = []
        let before = lostName
        let wasHolding = holding
        laptops = now
        screen = seen
        // Back after longer than a reload takes: it is still theirs, on their own card.
        if chosen == nil, goneName != nil, !goneWho.isEmpty,
           let back = now.first(where: { $0.who == goneWho && $0.report != nil }) {
            (chosen, chosenName, chosenWho, goneName) = (back.slot, back.name, back.who, nil)
        }
        if let slot = chosen {
            if let found = now.first(where: { chosenWho.isEmpty ? $0.slot == slot && $0.name == chosenName : $0.who == chosenWho }) {
                chosen = found.slot
                if wasHolding && !found.reconnecting && wasLive { resuming = true }
                // Live again, or their page says why it is not.
                if isLive || found.report?.why != nil { resuming = false }
                if isLive { wasLive = true }
            } else {
                if wasLive { (goneName, goneWho) = (chosenName, chosenWho) } else { say.append("\(chosenName) left.") }
                chosen = nil
                wasLive = false
                resuming = false
            }
        }
        // Plugged back in here soon enough to be the same visit: it is this Mac's again.
        if chosen != nil || goneName != nil, seen.showing && !wasShowing { returned = true }
        if returned && seen.showing && lostName != nil { takeBack(); heldBack = true }
        if let remembered {
            // It comes on by itself, on the one it was on if that one is here. Their page asks for any press.
            let can = offered.filter { $0.report?.can == true && !$0.reconnecting }
            // An audience screen already up on this Mac wins (day 29): it is never taken over on a remembered wish.
            if !heldBack, chosen == nil, goneName == nil, !seen.showing,
               let who = can.first(where: { $0.name == remembered }) ?? can.first { choose(who.slot) }
        } else {
            if wasWanted { takeBack() }   // turned off in Room settings
            heldBack = false
        }
        wasWanted = remembered != nil
        if let lost = lostName, before == nil { say.append(RoomLaptopWords.off(lost, why: report?.why, gone: goneName != nil)) }
        let free = chosen == nil && goneName == nil
        let able = offered.filter { $0.report?.can == true }
        let plugged = Set(able.filter { $0.report?.second == true }.map(\.slot))
        // This Mac\u{2019}s own audience screen up again wins over a question already asked.
        if seen.showing && !wasShowing { question = nil }
        // Only ever about a laptop with a second display: the screen unplugged here asks about one that has it already.
        let ready = able.filter { plugged.contains($0.slot) && !$0.reconnecting }
        if free && wasShowing && !seen.showing && !seen.plugged,
           let who = ready.first(where: { $0.slot == onAir }) ?? ready.first {
            question = Question(slot: who.slot, name: who.name)
        }
        if free && question == nil, let who = ready.first(where: { !second.contains($0.slot) }) {
            question = Question(slot: who.slot, name: who.name)
        }
        second = plugged
        wasShowing = seen.showing
        if let q = question, !free || !plugged.contains(q.slot) { question = nil }
        return say
    }

    /// Day 31: a presenter joining now would be given the audience screen (`step`'s remembered wish), so their page may
    /// open it ahead. Also while the one that has it reloads.
    func offersNext(remembered: String?, showing: Bool) -> Bool {
        remembered != nil && !showing && (chosen != nil ? holding : goneName == nil && !heldBack)
    }

    /// A card was pressed, or the question answered. nil: My Mac, which also is Cancel. One whose browser can\u{2019}t do
    /// it is chosen too: it is waited for, and their page says what to open.
    mutating func choose(_ slot: Int?) {
        if let slot {
            guard slot != chosen, let who = offered.first(where: { $0.slot == slot }) else { return }
            (chosenName, chosenWho) = (who.name, who.who)
        }
        chosen = slot
        wasLive = false
        resuming = false
        goneName = nil
        returned = false
        question = nil
        if isLive { wasLive = true }
    }

    /// "Audience screen" or "Turn it on" for a screen on this Mac: a laptop that had it, or was to, has it no more.
    mutating func takeBack() {
        if chosen != nil || goneName != nil { choose(nil) }
    }

    mutating func remind() {
        if chosen != nil && !isLive { ask += 1 }
    }

    mutating func notNow() { question = nil }

    /// nil while nobody presents from a laptop that knows about this.
    var panel: RoomLaptopPanel? {
        guard !offered.isEmpty || goneName != nil else { return nil }
        var panel = RoomLaptopPanel()
        let lost = lostName
        var mine = screen.plugged ? screen.name : "Plug it in here"
        if screen.showing && !keepsMyScreenClosed { mine = "\(screen.name), showing now" }
        else if chosen != nil || goneName != nil {
            mine = screen.plugged ? "Switch back to \(screen.name)" : "Plug it in here to switch back"
        }
        panel.rows = [RoomLaptopPanel.Row(slot: nil, title: RoomLaptopWords.myMac, detail: mine,
                                          selected: chosen == nil && goneName == nil)]
        panel.rows += offered.map { laptop in
            let report = laptop.report!
            let selected = laptop.slot == chosen
            let off = selected && lost != nil ? RoomLaptopWords.card(lost ?? "", why: report.why) : nil
            return RoomLaptopPanel.Row(slot: laptop.slot, title: RoomLaptopWords.laptop(laptop.name),
                                       detail: laptop.reconnecting ? RoomLaptopWords.reconnecting
                                           : off ?? detail(laptop.name, report, selected: selected),
                                       selected: selected, needsChrome: !report.can, reconnecting: laptop.reconnecting,
                                       hidden: laptop.hidden, click: selected && report.click)
        }
        if let lost {
            panel.lost = goneName != nil ? RoomLaptopWords.notConnected : RoomLaptopWords.card(lost, why: report?.why)
        } else if isLive {
            panel.live = chosenName
        } else if holding {
            panel.reconnecting = chosenName
        } else if chosen != nil {
            panel.waiting = chosenName
        }
        if lost != nil { panel.lostName = lost }
        return panel
    }

    private func detail(_ name: String, _ report: StageBigReport, selected: Bool) -> String {
        if !report.can { return selected ? "Waiting for \(name) to open it in Ulaa, Chrome or Edge" : "" }
        guard selected else { return report.second ? "A second screen is plugged in there" : "Plug it in there" }
        if report.click { return RoomLaptopWords.needsClick(name) }
        if report.state == .live { return "Showing now" }
        switch report.state {
        case .plug: return "Waiting for the cable in \(RoomLaptopWords.laptop(name))"
        case .reshare: return "Waiting for \(name) to share the whole screen"
        case .blocked: return "\(name) needs to allow it in the browser"
        case .idle, .ready, .live, .left: return "Waiting for \(name) to press the button"
        }
    }
}

/// Who the presenters are as the room shows them: one who reloads, or whose connection drops, stays for 20 seconds
/// as "Reconnecting\u{2026}" with what their page last said.
struct RoomPresenterPresence: Equatable {
    struct Entry: Equatable {
        var presenter: HotSwitchRules.Presenter
        var report: StageBigReport?
        var reconnecting = false
    }
    private struct Kept: Equatable {
        var entry: Entry
        var since: Date?
    }
    private var kept: [String: Kept] = [:]
    private(set) var entries: [Entry] = []
    /// Gone or silent, and not given up on.
    var reconnecting: Set<String> { Set(entries.filter(\.reconnecting).map(\.presenter.key)) }

    /// `away`: those who left without a goodbye. One who said goodbye, or was removed, is in neither list.
    mutating func step(here: [HotSwitchRules.Presenter], away: [HotSwitchRules.Presenter],
                       reports: [Int: StageBigReport], now: Date) {
        var next: [String: Kept] = [:]
        var out: [Entry] = []
        func held(_ presenter: HotSwitchRules.Presenter) -> Kept? {
            guard var one = kept[presenter.key] else { return nil }
            let since = one.since ?? now
            guard now.timeIntervalSince(since) < HotSwitchRules.Passes.backSeconds else { return nil }
            one.since = since
            one.entry = Entry(presenter: presenter, report: one.entry.report, reconnecting: true)
            return one
        }
        for presenter in here {
            var one = Kept(entry: Entry(presenter: presenter, report: reports[presenter.slot]))
            if one.entry.report == nil, let was = held(presenter) { one = was }
            next[presenter.key] = one
            out.append(one.entry)
        }
        let taken = Set(here.map(\.slot))
        for presenter in away where !taken.contains(presenter.slot) && next[presenter.key] == nil {
            guard let one = held(presenter) else { continue }
            next[presenter.key] = one
            out.append(one.entry)
        }
        // Only one that has said something is worth keeping.
        kept = next.filter { $0.value.entry.report != nil }
        entries = out.sorted { $0.presenter.slot < $1.presenter.slot }
    }
}
