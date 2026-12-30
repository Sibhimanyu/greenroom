//
//  PeopleFeedRules.swift
//  Greenroom
//
//  Whose camera the recording asks Zoom for, and at what size (docs/specs/studio-recording.md, R142). Zoom allows one
//  1080p or two 720p, four 360p, 17 x 180p, 34 x 90p from one shared pool (`VideoTier`, `VideoBudget.sharedUnits`), so
//  in a big meeting only the people the pictures need are asked for, each at the size of the box that draws them.
//  `demand` says who is drawn where, `target` what that should cost, and `PeopleFeedPlanner` moves what is held
//  towards it without churn. The SDK side (`ZoomPeopleVideoFeed`) only carries out the plan. Foundation and
//  CoreGraphics only; the tests compile this file as it is.
//
import CoreGraphics
import Foundation

enum PeopleFeedRules {
    /// Up to this many others with a camera on, every one is asked for, as before.
    static let smallMeeting = 8
    /// Up to this many, sizes are not held to the budget (as before).
    static let unbudgeted = 4
    static let maxWanted = 10
    static let releaseAfter: Double = 5
    static let raiseAfter: Double = 1
    static let lowerAfter: Double = 5
    static let newPerTick = 4
    /// The clock that plans is 0.5 s; a little under, so a timer that fires early still gets its four.
    static let tickSpan: Double = 0.45
    static let recentWanted = 2

    /// One person drawn somewhere, and how tall their biggest box there is, in program pixels.
    struct Drawn: Equatable {
        var id: UInt32
        var height: CGFloat
    }

    struct Demand: Equatable {
        /// Everyone else with a camera on, in roster order.
        var onCamera: [UInt32] = []
        /// Everyone else in the meeting: someone gone from here is let go at once.
        var present: Set<UInt32> = []
        var onAir: [Drawn] = []
        var next: [Drawn] = []
        /// The dwelled speaker, the raw pending one, then the two most recent.
        var speakers: [UInt32] = []
        var previews: [Drawn] = []
    }

    /// What the SDK side is to hold for one person. `needed` false: no longer wanted, kept a moment.
    struct Ask: Equatable {
        var tier: PeopleTier
        var needed = true
    }

    /// Who the shots draw, and how tall: the one resolver, so what is asked for is what is drawn.
    static func drawn(_ shot: Shot, _ sources: DirectorSources) -> [Drawn] {
        ShotDesignRules.cells(of: ShotDesignRules.resolve(shot, sources)).compactMap { cell in
            guard case .person(let id) = cell.source else { return nil }
            return Drawn(id: id, height: cell.rect.height)
        }
    }

    static func demand(onAir: Shot, next: Shot?, previews: [Shot], sources: DirectorSources, pending: UInt32?,
                       onCamera: [UInt32], present: Set<UInt32>) -> Demand {
        let speakers = [sources.speaker, pending].compactMap { $0 }
            + sources.recent.filter { $0 != SpeakerDwell.owner }.prefix(recentWanted)
        return Demand(onCamera: onCamera, present: present, onAir: drawn(onAir, sources),
                      next: next.map { drawn($0, sources) } ?? [], speakers: speakers,
                      previews: previews.flatMap { drawn($0, sources) })
    }

    /// `extra` as previews, one at a time, and only those that leave everyone already wanted at their size or larger.
    static func adding(_ extra: [Drawn], to demand: Demand) -> Demand {
        var out = demand
        let base = target(demand)
        let asked = Set((demand.onAir + demand.next + demand.previews).map(\.id) + demand.speakers)
        for one in extra where !asked.contains(one.id) {
            var with = out
            with.previews.append(one)
            let made = Dictionary(target(with).map { ($0.id, $0.tier) }, uniquingKeysWith: { a, _ in a })
            if base.allSatisfy({ wish in made[wish.id].map { $0 >= wish.tier } == true }) { out = with }
        }
        return out
    }

    static func tier(boxHeight: CGFloat) -> PeopleTier {
        if boxHeight >= 500 { return .p720 }
        if boxHeight >= 250 { return .p360 }
        if boxHeight >= 120 { return .p180 }
        return .p90
    }

    struct Wish: Equatable {
        var id: UInt32
        var tier: PeopleTier
    }

    /// Who is wanted and at what size, most important first, inside the budget.
    static func target(_ d: Demand) -> [Wish] {
        let eligible = Set(d.onCamera)
        var groups: [[UInt32]] = [d.onAir.map(\.id), d.next.map(\.id), d.speakers, d.previews.map(\.id)]
        if d.onCamera.count <= smallMeeting { groups.append(d.onCamera) }
        var taken: Set<UInt32> = []
        var ranked: [(id: UInt32, group: Int)] = []
        for (group, ids) in groups.enumerated() {
            for id in ids where eligible.contains(id) && ranked.count < maxWanted && taken.insert(id).inserted {
                ranked.append((id, group))
            }
        }
        var height: [UInt32: CGFloat] = [:]
        for box in d.onAir + d.next + d.previews { height[box.id] = max(height[box.id] ?? 0, box.height) }
        let unboxed = PeopleRules.tier(count: d.onCamera.count)
        var tiers = ranked.map { height[$0.id].map(tier(boxHeight:)) ?? unboxed }
        if d.onCamera.count > unbudgeted { fit(&tiers, groups: ranked.map(\.group)) }
        return zip(ranked, tiers).map { Wish(id: $0.id, tier: $1) }
    }

    /// Lowers the least important until the sizes fit: the 720p places first, then the shared units, the least important
    /// group a step each from its end before a more important one is touched.
    private static func fit(_ tiers: inout [PeopleTier], groups: [Int]) {
        while over720(tiers), let at = tiers.lastIndex(of: .p720) { tiers[at] = .p360 }
        while overUnits(tiers) {
            let lowerable = tiers.indices.filter { tiers[$0] == .p360 || tiers[$0] == .p180 }
            guard let group = lowerable.map({ groups[$0] }).max() else { return }
            let inGroup = lowerable.filter { groups[$0] == group }
            guard let top = inGroup.map({ tiers[$0] }).max(), let at = inGroup.last(where: { tiers[$0] == top }),
                  let down = tiers[at].lower else { return }
            tiers[at] = down
        }
    }

    // MARK: The budget (Zoom's own numbers, `VideoTier`)

    static func videoTier(_ tier: PeopleTier) -> VideoTier? { VideoTier(rawValue: tier.rawValue) }

    static func count(_ tier: PeopleTier, in tiers: [PeopleTier]) -> Int { tiers.filter { $0 == tier }.count }

    static func units(_ tiers: [PeopleTier]) -> Int { tiers.reduce(0) { $0 + (videoTier($1)?.sharedUnits ?? 0) } }

    static func over720(_ tiers: [PeopleTier]) -> Bool { count(.p720, in: tiers) > VideoTier.p720.quota }

    static func overUnits(_ tiers: [PeopleTier]) -> Bool { units(tiers) > VideoBudget.sharedUnits }

    // MARK: A refusal

    /// What a person Zoom has refused is asked next: one size lower.
    static func askTier(_ planned: PeopleTier, refused: Bool) -> PeopleTier {
        refused ? planned.lower ?? planned : planned
    }

    // MARK: The log line (no names)

    static func summary(_ plan: [UInt32: Ask], windowUnits: Int, share: Bool) -> String {
        let tiers = plan.values.map(\.tier)
        return "wants \(plan.values.filter(\.needed).count) (720:\(count(.p720, in: tiers)) 360:\(count(.p360, in: tiers))"
            + " 180:\(count(.p180, in: tiers)) 90:\(count(.p90, in: tiers))), windows use \(windowUnits) units,"
            + " share \(share ? "yes" : "no")"
    }
}

/// What is held, moved towards the target a tick at a time (R142, no churn): someone no longer needed is kept 5 s unless
/// their room is needed, a size is raised after 1 s and lowered after 5 s, and at most 4 new people in a tick.
struct PeopleFeedPlanner: Equatable {
    private struct Held: Equatable {
        var tier: PeopleTier
        /// The size wanted instead, and since when.
        var change: (tier: PeopleTier, since: Double)?
        var unneededSince: Double?

        static func == (a: Held, b: Held) -> Bool {
            a.tier == b.tier && a.change?.tier == b.change?.tier && a.change?.since == b.change?.since && a.unneededSince == b.unneededSince
        }
    }

    private var held: [UInt32: Held] = [:]
    private var newAt: [Double] = []

    mutating func plan(_ demand: PeopleFeedRules.Demand, now: Double) -> [UInt32: PeopleFeedRules.Ask] {
        let target = PeopleFeedRules.target(demand)
        let goal = Dictionary(uniqueKeysWithValues: target.map { ($0.id, $0.tier) })
        newAt.removeAll { now - $0 >= PeopleFeedRules.tickSpan }
        held = held.filter { demand.present.contains($0.key) }

        for (id, var entry) in held where goal[id] == nil {
            let since = entry.unneededSince ?? now
            entry.unneededSince = since
            entry.change = nil
            held[id] = now - since >= PeopleFeedRules.releaseAfter ? nil : entry
        }
        for wish in target {
            guard var entry = held[wish.id] else {
                if newAt.count < PeopleFeedRules.newPerTick { held[wish.id] = Held(tier: wish.tier); newAt.append(now) }
                continue
            }
            entry.unneededSince = nil
            if wish.tier == entry.tier {
                entry.change = nil
            } else {
                let since = entry.change.flatMap { $0.tier == wish.tier ? $0.since : nil } ?? now
                entry.change = (wish.tier, since)
                let wait = wish.tier > entry.tier ? PeopleFeedRules.raiseAfter : PeopleFeedRules.lowerAfter
                if now - since >= wait { entry.tier = wish.tier; entry.change = nil }
            }
            held[wish.id] = entry
        }
        makeRoom(target: target, budgeted: demand.onCamera.count > PeopleFeedRules.unbudgeted)
        return held.mapValues { PeopleFeedRules.Ask(tier: $0.tier, needed: $0.unneededSince == nil) }
    }

    /// Someone who is needed never waits for someone who is not: over the cap or the budget, those kept a moment go
    /// first (longest unneeded first), then the least important are lowered to their target at once.
    private mutating func makeRoom(target: [PeopleFeedRules.Wish], budgeted: Bool) {
        /// Those kept a moment, longest unneeded first.
        func spare() -> [UInt32] {
            held.compactMap { id, e in e.unneededSince.map { (id: id, since: $0) } }
                .sorted { ($0.since, $0.id) < ($1.since, $1.id) }.map(\.id)
        }
        while held.count > PeopleFeedRules.maxWanted, let id = spare().first { held[id] = nil }
        guard budgeted else { return }
        while true {
            let tiers = held.values.map(\.tier)
            let places = PeopleFeedRules.over720(tiers), units = PeopleFeedRules.overUnits(tiers)
            guard places || units else { return }
            func costs(_ tier: PeopleTier) -> Bool { places && tier == .p720 || units && tier < .p720 }
            if let id = spare().first(where: { held[$0].map { costs($0.tier) } == true }) {
                held[id] = nil
            } else if let wish = target.last(where: { wish in held[wish.id].map { costs($0.tier) && $0.tier > wish.tier } == true }) {
                held[wish.id]?.tier = wish.tier
                held[wish.id]?.change = nil
            } else {
                return
            }
        }
    }
}
