//
//  HotSwitchRules.swift
//  Greenroom
//
//  Several presenters at once, with a hot switch (docs/specs/stage-webrtc.md S28, owner 2026-12-18): "I should be able to add
//  multiple presenters and pick which one from the screens layout, so I can hot switch into the recording and the projection."
//  Up to four presenters are let in together, in every room screen mode (owner 2026-12-20: the presenter's laptop too). One is ON AIR
//  (its picture feeds the recording and the Projector); the others STAND BY: connected and sharing, sending a small slow picture that
//  reaches neither the recording nor anything else. Nobody is ever switched automatically: only the host's press (card, number key).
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

    /// Several presenters may be in whatever draws the room screen (owner 2026-12-20: the presenter's laptop included). Kept as a
    /// function so every caller reads the one rule.
    static func allowsSeveral(place: HopRules.Place) -> Bool { true }

    /// With the presenter's laptop as the room screen a switch swaps cables, so the room screen goes dark in between; This Mac and a
    /// hop device switch with no gap. One line for the console, shown only while two or more presenters are in on a laptop.
    static let laptopSwapHint = "Two presenters on laptops: the audience screen goes dark while cables are swapped. Hop device or This Mac switch without a gap."
    static func laptopHint(place: HopRules.Place, presenterCount: Int) -> String? {
        place == .presenterLaptop && presenterCount >= 2 ? laptopSwapHint : nil
    }

    // MARK: Letting one in

    /// The slot an allowed presenter takes: the lowest free one in every mode, and the new one STANDS BY (the one on air stays on air).
    /// Nil when all four are taken (the Allow button says why).
    static func slotForAllow(place: HopRules.Place, occupied: Set<Int>) -> Int? {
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

    /// How long an Allow keeps its place for somebody who has not joined.
    static let allowHoldSeconds: TimeInterval = 60

    /// The places taken: those joined, and those just given by an Allow.
    static func taken(joined: Set<Int>, allowed: [(slot: Int, at: TimeInterval)], now: TimeInterval) -> Set<Int> {
        joined.union(allowed.filter { now - $0.at < allowHoldSeconds }.map(\.slot))
    }

    /// A room\u{2019}s owner of who holds which place. Who somebody is, is the pass they were let in on, never their name or
    /// slot: a reload says "left" and then "joined" with no knock, and is the same presenter.
    struct Passes {
        private struct Held {
            var who: String
            var pass: String?
            var name: String
            var hidden = false
            /// Gone without saying goodbye, since when.
            var left: TimeInterval?
        }
        private var held: [Int: Held] = [:]
        /// How long a place is kept for one who left without a goodbye: nobody new is given it.
        static let backSeconds: TimeInterval = 20

        /// `allowed`: the name of a knock this Mac just let in there, who is therefore somebody new. `pass` and `was`
        /// are the service\u{2019}s short names for the pass and the one it replaces; nil from a service that sends none.
        mutating func joined(_ slot: Int, allowed: String?, pass: String?, was: String?) -> Presenter {
            var one: Held
            if allowed == nil, let kept = held[slot], pass == nil || kept.pass == nil || kept.pass == pass || kept.pass == was {
                one = kept
                // Another browser or laptop shares its screen as it is: a page there that is hidden says so itself.
                if pass != kept.pass { one.hidden = false }
                one.pass = pass ?? kept.pass
                one.left = nil
            } else {
                one = Held(who: UUID().uuidString, pass: pass, name: allowed ?? "")
            }
            held[slot] = one
            return Presenter(slot: slot, name: one.name, who: one.who, hidden: one.hidden)
        }

        /// "Hide my screen" is theirs, so it lasts through a reload (the same pass) until their page says otherwise.
        mutating func hide(_ slot: Int, _ on: Bool) { held[slot]?.hidden = on }
        mutating func left(_ slot: Int, at now: TimeInterval) { held[slot]?.left = now }
        /// Removed by the host, or their own Leave.
        mutating func forget(_ slot: Int) { held[slot] = nil }

        /// The places kept for those who may be back any moment.
        func reserved(now: TimeInterval) -> Set<Int> {
            Set(held.filter { $0.value.left.map { now - $0 < Self.backSeconds } == true }.keys)
        }
    }

    /// Who has left and may come back without asking: still the host's to remove. One for a slot, in slot order.
    static func away(_ list: [Presenter], left: Presenter) -> [Presenter] {
        (list.filter { $0.slot != left.slot } + [left]).sorted { $0.slot < $1.slot }
    }

    /// The presenter on air whose connection went and is not back.
    struct Drop: Equatable {
        private(set) var slot: Int?
        private var wasUp: Set<Int> = []
        mutating func up(_ slot: Int) { wasUp.insert(slot); back(slot) }
        /// One that never connected has nothing to drop.
        mutating func dropped(_ slot: Int) { if wasUp.contains(slot) { self.slot = slot } }
        /// A new page in that place, somebody else put on air, or gone for good.
        mutating func back(_ slot: Int) { if self.slot == slot { self.slot = nil } }
        mutating func gone(_ slot: Int) { wasUp.remove(slot); back(slot) }
    }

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

    /// What `caps.standby` says to this slot: whether it stands by (true unless it is the one on air), in every room screen mode.
    static func standbyFlag(slot: Int, onAir: Int?, place: HopRules.Place) -> Bool? {
        slot != onAir
    }

    // MARK: The Screen row

    struct Presenter: Equatable {
        var slot: Int
        var name: String
        /// A room only: the same through a reload (`Passes`). "" otherwise.
        var who = ""
        /// A room only: they hid their screen, and everyone gets the logo in its place.
        var hidden = false
        /// What tells two apart: `who`, or the name where there is none.
        var key: String { who.isEmpty ? name : who }
    }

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
    /// The standby card's label (owner 2026-12-20): it says plainly that nothing of this presenter is in the recording.
    static let standingByWord = "Standby \u{00B7} not in the recording"
    static let onAirWord = "On air"
}
