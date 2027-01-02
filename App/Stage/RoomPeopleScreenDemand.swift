//
//  RoomPeopleScreenDemand.swift
//  Greenroom
//
//  What the rooms people screen asks of the video feed.
//

import Foundation

/// Whether the people screen or the audience screen's People is up, and so wants everyone's camera from the program's feed.
enum RoomPeopleScreenDemand {
    /// Who is asking, by name.
    nonisolated(unsafe) static var askers: Set<String> = []
    static var isUp: Bool { !askers.isEmpty }
    /// The Faces window (day 26): only the people drawn in it, the talking one first, each at the size drawn.
    nonisolated(unsafe) static var faces: [(id: UInt32, tier: PeopleTier)] = []
    /// The Gallery window: the tiles on the page that is seen.
    nonisolated(unsafe) static var gallery: [(id: UInt32, tier: PeopleTier)] = []
    /// Both windows together: each person once, at the larger of the two sizes, Faces' first.
    static var drawn: [(id: UInt32, tier: PeopleTier)] {
        gallery.reduce(into: faces) { all, tile in
            if let at = all.firstIndex(where: { $0.id == tile.id }) { all[at].tier = max(all[at].tier, tile.tier) }
            else { all.append(tile) }
        }
    }
    /// The people in the audience screen\u{2019}s Next (`LiveAudienceNext`): asked for behind everyone on air.
    nonisolated(unsafe) static var next: [PeopleFeedRules.Drawn] = []
    /// That Next is a layout with people in it: the program knows who, so the video only has to be coming.
    nonisolated(unsafe) static var nextOwn = false
    static var wantsFeed: Bool { isUp || !faces.isEmpty || !gallery.isEmpty || !next.isEmpty || nextOwn }

    static func tier(faceLines: CGFloat) -> PeopleTier { faceLines >= 400 ? .p360 : .p180 }

    /// Everyone drawn gets a picture before anyone gets a larger one: each at the smallest size first, in order, then a
    /// size up at a time in the same order, to the size drawn, while the call's allowance has room. What the plan
    /// already holds is never lowered. Past the allowance someone is not asked for (a name is drawn).
    static func addingFaces(to plan: [UInt32: PeopleFeedRules.Ask], faces: [(id: UInt32, tier: PeopleTier)],
                            cameraOn: Set<UInt32>) -> [UInt32: PeopleFeedRules.Ask] {
        var plan = plan
        func units(_ tier: PeopleTier) -> Int { PeopleFeedRules.videoTier(tier)?.sharedUnits ?? 0 }
        var spent = plan.values.reduce(0) { $0 + units($1.tier) }
        let faces = faces.filter { cameraOn.contains($0.id) }
        for face in faces {
            if plan[face.id] != nil { plan[face.id]?.needed = true; continue }
            guard spent + units(.p90) <= VideoBudget.sharedUnits else { continue }
            spent += units(.p90)
            plan[face.id] = PeopleFeedRules.Ask(tier: .p90)
        }
        for tier in [PeopleTier.p180, .p360] {
            for face in faces where face.tier >= tier {
                guard let had = plan[face.id]?.tier, had < tier else { continue }
                let cost = units(tier) - units(had)
                let taken = plan.values.filter { $0.tier == tier }.count
                guard spent + cost <= VideoBudget.sharedUnits,
                      taken < PeopleFeedRules.videoTier(tier)?.quota ?? 0 else { continue }
                spent += cost
                plan[face.id]?.tier = tier
            }
        }
        return plan
    }

    /// Nine tiles or fewer are drawn large enough to be worth 360 lines; more, 180.
    static func tier(people: Int) -> PeopleTier { people <= 9 ? .p360 : .p180 }

    static func adding(to plan: [UInt32: PeopleFeedRules.Ask], cameraOn: [UInt32]) -> [UInt32: PeopleFeedRules.Ask] {
        let wanted = tier(people: cameraOn.count)
        return addingFaces(to: plan, faces: cameraOn.map { (id: $0, tier: wanted) }, cameraOn: Set(cameraOn))
    }
}
