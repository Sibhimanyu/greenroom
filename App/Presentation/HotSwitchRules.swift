//
//  HotSwitchRules.swift
//  Greenroom
//
//  Several presenters at once, with a hot switch (docs/specs/stage-webrtc.md S28, owner 2026-12-18): "I should be able to add
//  multiple presenters and pick which one from the screens layout, so I can hot switch into the recording and the projection."
//  Up to four presenters are let in together, but only when this Mac draws the room screen (This Mac or a hop device). One is ON AIR
//  (its picture feeds the recording and the Projector); the others STAND BY: connected and sharing, sending a small slow picture.
//  Slots are numbered 1 to 4; the service calls slot 1 `presenter` and the others `presenter2` to `presenter4`, and the console's
//  Screen row uses the same words as card ids. Pure decisions; Foundation only (the test target compiles this file as it is).
//
import Foundation

enum HotSwitchRules {
    static let maxPresenters = 4

    // MARK: Slots

    /// The service's word for a slot (and the Screen row's card id): `presenter`, `presenter2`, `presenter3`, `presenter4`.
    static func role(slot: Int) -> String { slot <= 1 ? "presenter" : "presenter\(min(slot, maxPresenters))" }

    /// The slot a role word names; nil for anything else (`host`, `hop`, `presenter5`, `presenter0`).
    static func slot(role: String) -> Int? {
        if role == "presenter" { return 1 }
        guard role.hasPrefix("presenter"), let n = Int(role.dropFirst("presenter".count)), (2...maxPresenters).contains(n) else { return nil }
        return n
    }

    /// Several presenters may be in only while this Mac draws the room screen.
    static func allowsSeveral(place: HopRules.Place) -> Bool { place != .presenterLaptop }

    // MARK: Letting one in

    /// The slot an allowed presenter takes. With the presenter's laptop as the room screen there is one presenter, as always: slot 1,
    /// and a new one replaces the one in. Otherwise the lowest free slot; nil when all four are taken (the Allow button says why).
    static func slotForAllow(place: HopRules.Place, occupied: Set<Int>) -> Int? {
        guard allowsSeveral(place: place) else { return 1 }
        return (1...maxPresenters).first { !occupied.contains($0) }
    }

    /// The Allow button's words: "Allow", or "Allow as presenter 2" when it matters which slot.
    static func allowTitle(place: HopRules.Place, occupied: Set<Int>) -> String {
        guard allowsSeveral(place: place), !occupied.isEmpty else { return "Allow" }
        guard let slot = slotForAllow(place: place, occupied: occupied) else { return fullTitle }
        return "Allow as presenter \(slot)"
    }
    static let fullTitle = "Four presenters are already in"
    static let fullReason = "Four presenters are already in. Remove one first."

    // MARK: Who is on air

    /// Who is on air after `joined` came in (let in, or came back by reload): the first presenter goes on air by itself. A later one
    /// stands by while someone is on air. With nobody on air and others in (the on-air one left), the host picks: nobody goes on.
    static func onAirAfterJoin(current: Int?, joined: Int, others: Set<Int>) -> Int? {
        if let current { return current }
        return others.subtracting([joined]).isEmpty ? joined : nil
    }

    /// Who is on air after `left` went (bye, removed). When the on-air one leaves nobody takes its place: the room screen shows the
    /// waiting card and the host picks (S27 rules).
    static func onAirAfterLeave(current: Int?, left: Int) -> Int? { current == left ? nil : current }

    /// The host picked `picked`: it goes on air if it is in, at once; otherwise nothing changes.
    static func onAirAfterPick(current: Int?, picked: Int, inRoom: Set<Int>) -> Int? { inRoom.contains(picked) ? picked : current }

    /// What `caps.standby` says to this slot: nil while only one presenter is possible (the presenter's laptop), else whether it stands by.
    static func standbyFlag(slot: Int, onAir: Int?, place: HopRules.Place) -> Bool? {
        guard allowsSeveral(place: place) else { return nil }
        return slot != onAir
    }

    // MARK: The room screen goes back to the presenter's laptop

    struct Cut: Equatable {
        /// The one that stays (nil when nobody was in).
        var keep: Int?
        /// The others, told plainly and disconnected.
        var end: [Int]
    }

    /// Switching the room screen to the presenter's laptop with several presenters in (owner decision): the on-air one stays, the
    /// standby ones go. With nobody on air the lowest slot stays (and goes on air).
    static func cutForLaptop(inRoom: Set<Int>, onAir: Int?) -> Cut {
        let keep = onAir.flatMap { inRoom.contains($0) ? $0 : nil } ?? inRoom.min()
        return Cut(keep: keep, end: inRoom.subtracting(keep.map { [$0] } ?? []).sorted())
    }

    /// The service's reason word for that kick; the page shows `roomScreenEndedLine`.
    static let roomScreenReason = "room-screen"
    static let roomScreenEndedLine = "The host switched the room screen to the presenter\u{2019}s laptop. You\u{2019}re no longer needed on stage."

    // MARK: The Screen row

    struct Presenter: Equatable { var slot: Int; var name: String }

    /// One presenter's card in the Screen row.
    struct Tile: Equatable {
        var slot: Int
        var title: String
        /// This presenter feeds the recording and the room screen.
        var onAir: Bool
        var standby: Bool { !onAir }
    }

    /// The tiles: one per presenter let in, in slot order, named by their own name. The empty name is "Presenter 2".
    static func tiles(_ presenters: [Presenter], onAir: Int?) -> [Tile] {
        presenters.sorted { $0.slot < $1.slot }.map { p in
            let name = p.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return Tile(slot: p.slot, title: name.isEmpty ? "Presenter \(p.slot)" : name, onAir: p.slot == onAir)
        }
    }

    /// The number key that picks a tile: "1" to "4" (the slot), nil for anything else.
    static func slot(forKey key: Character) -> Int? {
        guard let n = key.wholeNumberValue, (1...maxPresenters).contains(n) else { return nil }
        return n
    }

    static func tileHelp(title: String, onAir: Bool, slot: Int) -> String {
        onAir ? "\(title) is on air." : "Puts \(title) on air now, in the recording and in the room. Key \(slot)."
    }
    static let standingByWord = "Standing by"
    static let onAirWord = "On air"
}
