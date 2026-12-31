//
//  SceneBoxWords.swift
//  Greenroom
//
//  The words and lists of the box controls (R148.10, R148.11): names told apart, who can be shown at a moment, who is in
//  Everyone, and what a change is called on the lane and in the list of edits. Pure; the tests compile this file.
//

import Foundation

struct SceneShowChoice: Equatable, Identifiable {
    /// A `SceneWho` word; nil: as recorded.
    var who: String?
    var title: String
    var id: String { who ?? "" }
}

struct SceneEveryoneRow: Equatable, Identifiable {
    var who: String
    var name: String
    var shown: Bool
    /// The last one still shown cannot be unticked.
    var locked: Bool
    var id: String { who }
}

enum SceneBoxWords {
    static let asRecorded = "As recorded"
    static let you = "You"
    static let showTitle = "Show"
    static let hideTitle = "Hide this box"
    static let hideHelp = "The box is not drawn. Turn it off to draw it again."
    static let everyoneHelp = "Untick a person to leave them out of Everyone."
    static let lastStays = "At least one person stays in Everyone."
    static let showHelp = "Who this box shows. Past the end of a person\u{2019}s picture it shows their name."

    /// Everyone's name, the latest one they had; the same name twice gets a number ("Asha (2)"), by Zoom id, so someone
    /// keeps it all through the take.
    static func names(people: [TakeMeetingTrack], presence: MeetingPresence) -> [UInt32: String] {
        var raw: [UInt32: String] = [:]
        for track in people { if let id = track.id { raw[id] = track.name } }
        for id in presence.namedPeople { if let name = presence.name(of: id, at: .infinity) { raw[id] = name } }
        var seen: [String: Int] = [:]
        var out: [UInt32: String] = [:]
        for (id, name) in raw.sorted(by: { $0.key < $1.key }) {
            let n = (seen[name] ?? 0) + 1
            seen[name] = n
            out[id] = n == 1 ? name : "\(name) (\(n))"
        }
        return out
    }

    /// The same, and a room take\u{2019}s second camera by its own name (the last it had).
    static func names(people: [TakeMeetingTrack], presence: MeetingPresence, timeline: ProgramLayoutTimeline) -> [UInt32: String] {
        var out = names(people: people, presence: presence)
        if let second = timeline.entries.compactMap({ $0.layout?.secondName }).last { out[RoomSecondTile.id] = second }
        return out
    }

    static func name(_ who: String, names: [UInt32: String]) -> String {
        if who == SceneWho.you { return you }
        return SceneWho.id(who).flatMap { names[$0] } ?? "A participant"
    }

    /// Recorded people who have a picture at `t`.
    static func present(_ plan: TakeComposePlan, presence: MeetingPresence, at t: Double) -> [UInt32] {
        plan.people.compactMap { track in
            guard let id = track.id, t <= (track.until ?? .infinity),
                  presence.person(id, at: t + LayerSceneIndex.frameSlack) != nil else { return nil }
            return id
        }
    }

    /// R148.11: whether your camera had a picture at `t` (the take's own clock): in the picture, with a frame. The take
    /// records it in its scenes (`showsCamera`, `cameraSourceSize`); off, the camera layer holds only clear pixels. A take
    /// that recorded no scene is taken to have had one.
    static func ownerHasPicture(_ scenes: LayerSceneIndex?, at t: Double) -> Bool {
        guard let scene = scenes?.scene(forFrameAt: t) else { return true }
        return scene.showsCamera && scene.cameraSourceSize != nil
    }

    /// The Show menu at `t`. `current` stays listed even after their picture ended.
    static func showChoices(plan: TakeComposePlan, presence: MeetingPresence, names: [UInt32: String], at t: Double,
                            current: String?, youOn: Bool = true) -> [SceneShowChoice] {
        var whos: [String] = plan.hasYou && youOn ? [SceneWho.you] : []
        whos += present(plan, presence: presence, at: t)
            .map { (id: $0, name: names[$0] ?? "") }
            .sorted { ($0.name.localizedLowercase, $0.id) < ($1.name.localizedLowercase, $1.id) }
            .map { SceneWho.word(person: $0.id) }
        if let current, !whos.contains(current) { whos.append(current) }
        return [SceneShowChoice(who: nil, title: asRecorded)] + whos.map { SceneShowChoice(who: $0, title: name($0, names: names)) }
    }

    /// The ticks of the Everyone box: the people the recording had in it now, with those left out unticked.
    static func everyoneRows(recorded sources: [String], left: [String], names: [UInt32: String]) -> [SceneEveryoneRow] {
        let whos = sources.compactMap(SceneWho.word(source:))
        let shown = whos.filter { !left.contains($0) }
        return whos.map { who in
            let on = !left.contains(who)
            return SceneEveryoneRow(who: who, name: name(who, names: names), shown: on, locked: on && shown.count <= 1)
        }
    }

    // MARK: What a change is called

    /// On a lane block and in the list of edits: "Active speaker: moved", "Shows Priya".
    static func label(_ edit: LayerEdit, meeting: Bool, names: [UInt32: String]) -> String {
        let box = edit.target.title(meeting: meeting, names: names)
        switch edit.kind {
        case .cameraPlacement, .boxPlacement: return "\(box): moved"
        case .hideBox: return "\(box): hidden"
        case .showInBox: return "Shows \(edit.show.map { name($0, names: names) } ?? "someone else")"
        case .leaveOut:
            return edit.left.count == 1 ? "Left out \(name(edit.left[0], names: names))" : "Left out \(edit.left.count) people"
        case .hideCamera, .blurRegion, .screenZoom, .followPerson: return LayerBlocks.label(for: edit)
        }
    }
}
