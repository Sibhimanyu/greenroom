//
//  ShotTileRules.swift
//  Greenroom
//
//  The pure decisions behind the Studio panel as a control room (docs/specs/
//  studio-recording.md, R20): which tiles there are and in what order, their
//  labels and number keys, which one is live, how many columns a width gets, how
//  long a hover waits, and which tiles are in the scroll range (only those get a
//  preview drawn). Foundation and CoreGraphics only (with DirectorRules and
//  RecordingPanelRules); the tests compile this file as it is.
//

import CoreGraphics
import Foundation

struct PanelPerson: Equatable, Identifiable {
    let id: UInt32
    let name: String
    /// Their camera is on (a tile for someone with it off shows their name card, R13.2).
    var cameraOn = true
}

/// One tile: one concrete shot, ready to cut to.
struct ShotTile: Equatable, Identifiable {
    let id: String
    let shot: Shot
    /// "Active speaker", "Priya", "Share + Arun", "Priya + Arun".
    let label: String
    /// 1 to 9; nil after the ninth tile (click only). R41.4: the scene's number in the strip.
    let key: Int?
    /// R41.4: more keys that pick this tile: a scene R32.2 hid as a duplicate keeps its number, and its key picks its kept twin.
    var extraKeys: [Int] = []
    let isLive: Bool
    /// R35.2: this tile stands for the shot lined up in Next (the shot itself, or the twin that hid it, R32.2).
    var isQueued = false
    /// Share + camera with a camera on: whose face is in the corner (the preview names it, R32.3).
    var cameraName: String? = nil
    /// R123 (P1): the scene shows someone's share and no picture of it has arrived yet.
    var isWaiting = false

    /// The corner and size of a Share + camera tile.
    var cornerCamera: (corner: Corner, widthFraction: Double)? { shot.cornerCamera }

    /// Share + camera keeps a corner, changed from the tile's right-click menu (R20.3).
    var hasCorner: Bool { shot.isShareScene }
}

enum ShotTileRules {

    /// R20.5: a preview is at most this big and this slow; the program itself stays 30 fps.
    static let previewSize = CGSize(width: 320, height: 180)
    static let previewFramesPerSecond = 5

    /// R20.2: the keys 1 to 9.
    static let keyCount = 9

    /// Whether a share exists, and whose it is (`SpeakerDwell.owner` for the owner's own screen;
    /// nil when it is not known whose).
    struct Share: Equatable {
        var sharerID: UInt32?
        /// R123 (P1): someone else's share the program has no picture of yet: its tiles wait, Auto does not cut to it.
        var waiting = false
    }

    // MARK: The tiles (R20.2)

    /// Active speaker, Everyone, My stage; then One person for each other participant and the owner;
    /// then, while a share exists, Share + camera for each of them (the sharer's camera first); then
    /// Side by side for the two most recent speakers still in the meeting.
    static func tiles(others: [PanelPerson], owner: PanelPerson, share: Share?, recentSpeakers: [UInt32],
                      live: Shot, queued: Shot? = nil, corner: Corner, widthFraction: Double,
                      library: ShotLibrary = ShotLibrary(), chatOn: Bool = false, reactionsOn: Bool = false,
                      mode: SessionMode = .meeting, hidden: Set<UInt32> = []) -> [ShotTile] {
        // R73: every tile is the scene as the library has it (an edited copy replaces the built-in), cast for a person tile.
        func scene(_ id: String) -> ShotDesign { library.design(id) ?? ShotBuiltIns.design(id) ?? ShotBuiltIns.all[2] }
        func shot(_ id: String, _ cast: ShotCast = ShotCast()) -> Shot { Shot(scene(id), cast: cast) }
        func onePerson(_ id: UInt32) -> Shot { shot(ShotBuiltIns.activeSpeakerID, ShotCast(activeSpeaker: id)) }
        func shareWith(_ id: UInt32) -> Shot {
            let s = shot(ShotBuiltIns.shareCameraID, ShotCast(sharer: id))
            // A corner the person chose from the menu applies to the built-in scene only; an edited copy owns its box (R84: the
            // scene's saved rectangle is what the arranger shows and the program draws, as `shotAfterReplacing` already holds),
            // and the default leaves the scene's own box alone.
            guard !library.isEdited(ShotBuiltIns.shareCameraID) else { return s }
            guard corner != DirectorRules.defaultCorner || widthFraction != DirectorRules.defaultWidthFraction else { return s }
            return s.movingCorner(to: corner, widthFraction: widthFraction)
        }
        let everybody = others + [owner]
        let people = everybody
        let sharing = share != nil
        // R30 (lower list): alone in the meeting there is nobody to switch between, so only the shots that differ.
        // Active speaker and Everyone would all be you. My stage; then You only when it differs from My stage, that
        // is while a screen is shared (alone and not sharing, My stage is already your camera).
        var shots: [(id: String, shot: Shot, label: String)] = []
        if others.isEmpty {
            shots.append(("myStage", shot(ShotBuiltIns.myStageID), "Me"))
            if share != nil {
                shots.append(("one-\(owner.id)", onePerson(owner.id), owner.name))
                shots.append(("share-\(owner.id)", shareWith(owner.id), "Share + \(owner.name)"))
            }
        } else {
            shots = [
                ("activeSpeaker", shot(ShotBuiltIns.activeSpeakerID), "Active speaker"),
                ("everyone", shot(ShotBuiltIns.everyoneID), "Everyone"),
                ("myStage", shot(ShotBuiltIns.myStageID), "Me"),
            ]
            for p in everybody { shots.append(("one-\(p.id)", onePerson(p.id), p.name)) }
            if let share {
                var order = everybody
                if let sharer = share.sharerID, let at = order.firstIndex(where: { $0.id == sharer }) {
                    order.insert(order.remove(at: at), at: 0)
                }
                for p in order {
                    shots.append(("share-\(p.id)", shareWith(p.id), "Share + \(p.name)"))
                }
            }
            // R20.8: someone else's share tile leads the whole grid.
            if let share, let sharer = share.sharerID, sharer != owner.id,
               let at = shots.firstIndex(where: { $0.id == "share-\(sharer)" }) {
                shots.insert(shots.remove(at: at), at: 0)
            }
            var pair: [PanelPerson] = []
            for id in recentSpeakers {
                guard let person = everybody.first(where: { $0.id == id }), !pair.contains(where: { $0.id == id }) else { continue }
                pair.append(person)
                if pair.count == 2 { break }
            }
            if pair.count == 2 {
                shots.append(("side-\(pair[0].id)-\(pair[1].id)",
                              shot(ShotBuiltIns.sideBySideID, ShotCast(activeSpeaker: pair[0].id, secondSpeaker: pair[1].id)),
                              "\(pair[0].name) + \(pair[1].name)"))
            }
        }

        // R33.3: an edited Active speaker, Everyone or My stage is its tile (it keeps its key); the other edited
        // built-ins and the custom shots follow the pinned tiles, in their saved order.
        let pinnedCount = (shots.lastIndex { pinnedKeys[$0.id] != nil } ?? -1) + 1   // a sharer's tile may lead them (R20.8)
        // R36.3: with no meeting only the designs whose roles exist without one (Me, My camera) are offered.
        let designs = library.panelDesigns
            .filter { RecordModeRules.offers($0, mode: mode) }
            // R146: Discussion is about other people; alone it would only be you again.
            .filter { !others.isEmpty || !ShotBuiltIns.ownTile.contains($0.id) || library.isEdited($0.id) }
        shots.insert(contentsOf: designs.map { (id: "design-\($0.id)", shot: Shot.design($0), label: $0.name) }, at: pinnedCount)

        // R36.3: in a Record take the owner's own tiles are named for the slot, not by name.
        if mode.takesTheRecordPath {
            for index in shots.indices {
                if shots[index].id == "one-\(owner.id)" { shots[index].label = RecordModeRules.cameraLabel }
                if shots[index].id == "share-\(owner.id)" { shots[index].label = RecordModeRules.cameraAndScreenLabel }
            }
        }

        // R33.2: what each role has right now, for telling designs apart.
        let roleSources = DirectorSources(
            people: DirectorRules.peopleOrder(onCamera: others.filter(\.cameraOn).map(\.id), recentSpeakers: recentSpeakers),
            ownerCameraOn: owner.cameraOn, ownerScreenOn: share?.sharerID == owner.id,
            shareOn: share != nil && share?.sharerID != owner.id && share?.waiting != true, speaker: recentSpeakers.first, recent: recentSpeakers,
            sharer: share?.sharerID, chatOn: chatOn, reactionsOn: reactionsOn,
            everyone: EveryoneSeats.eligible(others: others, hidden: hidden))

        // R32.2: only shots that would look different right now.
        func signature(_ shot: Shot) -> String {
            func cameraOn(_ id: UInt32?) -> Bool { id.flatMap { id in people.first { $0.id == id }?.cameraOn } ?? false }
            func grid(_ ids: [UInt32]) -> String { "grid:" + ids.sorted().map(String.init).joined(separator: ",") }
            let d = shot.design, c = shot.cast
            // A cast shot is told apart by who it names, as it always was.
            if let a = c.activeSpeaker, d.id == ShotBuiltIns.activeSpeakerID { return "cam:\(a)" }
            if let a = c.activeSpeaker, let b = c.secondSpeaker, d.id == ShotBuiltIns.sideBySideID { return grid([a, b]) }
            if d.id == ShotBuiltIns.shareCameraID, let id = c.sharer { return cameraOn(id) ? "share+cam:\(id)" : "share" }
            // An unedited built-in is told apart by what it shows; an edited or custom scene by its resolved boxes.
            if c.isEmpty, ShotBuiltIns.design(d.id) == d {
                switch d.id {
                case ShotBuiltIns.activeSpeakerID: return "active"
                case ShotBuiltIns.everyoneID: return grid(people.map(\.id))
                case ShotBuiltIns.myStageID: return sharing ? "myStage" : "cam:\(owner.id)"
                default: break
                }
            }
            let sig = ShotDesignRules.signature(shot, roleSources)
            return sig == "stage" ? (sharing ? "myStage" : "cam:\(owner.id)") : sig
        }
        func priority(_ shot: Shot) -> Int {
            let cast = !shot.cast.isEmpty
            switch shot.design.id {
            case ShotBuiltIns.activeSpeakerID: return cast ? 4 : 0
            case ShotBuiltIns.everyoneID where !cast: return 1
            case ShotBuiltIns.myStageID where !cast: return 2
            case ShotBuiltIns.shareCameraID where cast: return 3
            case ShotBuiltIns.sideBySideID where cast: return 5
            default: return 6
            }
        }
        // A replaced pinned tile keeps the priority of the tile it replaces.
        func rank(_ t: (id: String, shot: Shot, label: String)) -> Int { pinnedKeys[t.id].map { $0 - 1 } ?? priority(t.shot) }
        var keptFor: [String: String] = [:]   // signature -> id of the tile that holds it
        for t in shots.enumerated().sorted(by: { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }) {
            let sig = signature(t.element.shot)
            if t.element.id == "activeSpeaker" || keptFor[sig] == nil { keptFor[sig] = keptFor[sig] ?? t.element.id }
        }
        let kept = Set(keptFor.values).union(["activeSpeaker"])
        // R41.4: the keys 1 to 9 follow the strip. Each scene's key picks its tile, or the kept twin of the tile R32.2 hid.
        let sceneKeys = Self.sceneKeys(shots: shots, library: library, twin: { keptFor[signature($0)] })
        shots = shots.filter { kept.contains($0.id) }
        // A share-alone tile (that person's camera is off) is named by the share, not by the person.
        for index in shots.indices {
            guard shots[index].shot.isShareScene, let id = shots[index].shot.cast.sharer, signature(shots[index].shot) == "share" else { continue }
            let sharer = share?.sharerID
            if let sharer, sharer == owner.id { shots[index].label = "Your screen" }
            else if let sharer, let who = people.first(where: { $0.id == sharer }) { shots[index].label = "\(who.name)'s screen" }
            else if sharer == nil, id == owner.id { shots[index].label = "Your screen" }
            else { shots[index].label = "Shared screen" }
        }
        let liveSignature = signature(live)
        let liveID = shots.first { sameShot($0.shot, live) }?.id
            ?? shots.first { signature($0.shot) == liveSignature }?.id
        // R35.2: the lined-up shot is found the same way, so a shot R32.2 hid still lights its twin.
        let queuedID = queued.flatMap { q in
            shots.first { sameShot($0.shot, q) }?.id ?? shots.first { signature($0.shot) == signature(q) }?.id
        }
        return numbered(shots, liveID: liveID, queuedID: queuedID, people: people, sceneKeys: sceneKeys,
                        firstFreeKey: SceneKeyRules.used(in: library) + 1, waiting: share?.waiting == true)
    }

    /// R41.4: the tile id each scene key picks, 1 first. A scene with no tile right now (a Camera 2 scene with no second
    /// camera, Share + camera with nothing shared, a scene a Record take does not offer) picks nothing, and its number
    /// stays its own, so the numbers never shift mid-meeting.
    private static func sceneKeys(shots: [(id: String, shot: Shot, label: String)], library: ShotLibrary,
                                  twin: (Shot) -> String?) -> [(key: Int, tileID: String)] {
        var result: [(key: Int, tileID: String)] = []
        for (key, sceneID) in SceneKeyRules.ids(in: library) {
            let own: String?
            if ShotBuiltIns.pinned.contains(sceneID) { own = sceneID }
            else if library.isEdited(sceneID) || !ShotBuiltIns.isBuiltIn(sceneID) || ShotBuiltIns.ownTile.contains(sceneID) { own = "design-\(sceneID)" }
            else if sceneID == ShotBuiltIns.shareCameraID || sceneID == ShotBuiltIns.sideBySideID {
                // A built-in with a person tile: its first tile (the scene, cast).
                own = shots.first { $0.shot.design.id == sceneID && !$0.shot.cast.isEmpty }?.id
            } else { own = nil }
            guard let own, let entry = shots.first(where: { $0.id == own }) else { continue }
            result.append((key, twin(entry.shot) ?? own))
        }
        return result
    }

    /// R41.4: the scenes' keys come first (1 to 9 by the strip's order); the automatic per-person tiles take the keys
    /// the scenes leave over (`firstFreeKey` to 9), in the order they sit. Exactly one tile is live: the program's shot,
    /// or its kept twin when R32.2 hid the shot it is on.
    private static func numbered(_ shots: [(id: String, shot: Shot, label: String)], liveID: String?, queuedID: String?,
                                 people: [PanelPerson], sceneKeys: [(key: Int, tileID: String)], firstFreeKey: Int,
                                 waiting: Bool) -> [ShotTile] {
        var next = firstFreeKey
        return shots.map { t in
            let mine = sceneKeys.filter { $0.tileID == t.id }.map(\.key)
            let key: Int?
            if let first = mine.first { key = first }
            else if next <= keyCount { key = next; next += 1 }
            else { key = nil }
            var camera: String?
            if t.shot.isShareScene, let id = t.shot.cast.sharer, let who = people.first(where: { $0.id == id }), who.cameraOn {
                camera = who.name
            }
            let waits = waiting && t.shot.design.boxes.contains { $0.role == .share }
            return ShotTile(id: t.id, shot: t.shot, label: t.label, key: key, extraKeys: Array(mine.dropFirst()), isLive: t.id == liveID,
                            isQueued: t.id == queuedID, cameraName: camera, isWaiting: waits)
        }
    }

    /// R30.5, superseded by R41.4: the default strip puts these three first, so they still have keys 1, 2, 3 until the
    /// scenes are reordered.
    static let pinnedKeys: [String: Int] = ["activeSpeaker": 1, "everyone": 2, "myStage": 3]

    /// The same scene with the same people cast; a Share + camera tile is live whatever its corner and size (the corner is
    /// the scene's box, not who is in it), and Side by side is the same pair in either order (R30.5). A design is the same shot
    /// by its id: an edit does not make it another tile, and an edited built-in is the built-in it replaces.
    static func sameShot(_ a: Shot, _ b: Shot) -> Bool {
        guard a.design.id == b.design.id else { return false }
        if a.design.id == ShotBuiltIns.sideBySideID, let a1 = a.cast.activeSpeaker, let a2 = a.cast.secondSpeaker,
           let b1 = b.cast.activeSpeaker, let b2 = b.cast.secondSpeaker {
            return (a1 == b1 && a2 == b2) || (a1 == b2 && a2 == b1)
        }
        return a.cast == b.cast
    }

    // MARK: The corner camera in a Share + X tile (R32.3)

    /// The corner camera's rectangle in a tile of `size` (top-left origin): the program's own rectangle, scaled.
    static func cornerCamera(in size: CGSize, corner: Corner, widthFraction: Double) -> CGRect {
        let r = DirectorRules.cornerCameraRect(corner: corner, widthFraction: widthFraction)
        let k = size.width / DirectorRules.programSize.width
        return CGRect(x: r.minX * k, y: r.minY * k, width: r.width * k, height: r.height * k)
    }

    /// The name label goes bottom-left unless the camera is on the left; then bottom-right.
    static func labelOnLeading(corner: Corner?) -> Bool {
        guard let corner else { return true }
        return corner == .bottomRight || corner == .topRight
    }

    /// The widest the label may be so it never reaches under the corner camera (4 pt padding each side).
    static func labelMaxWidth(tileWidth: CGFloat, widthFraction: Double?) -> CGFloat {
        guard let widthFraction else { return tileWidth - 8 }
        let f = CGFloat(min(max(widthFraction, 0.1), 0.5))
        let cameraSpan = DirectorRules.margin / DirectorRules.programSize.width * tileWidth + tileWidth * f
        return max(0, tileWidth - 8 - cameraSpan - 4)
    }

    /// The name chip on the corner camera (R32.3): sized by its own text, not by the camera's small
    /// rectangle, so a short name fits whole and a long one truncates. It hangs from the camera's edge that
    /// faces the tile's middle, so it stays inside the tile; `trailing` is the right-hand corners.
    struct CameraChip: Equatable {
        var maxWidth: CGFloat
        var trailing: Bool
    }

    static func cameraChip(camera: CGRect, tile: CGSize) -> CameraChip {
        let trailing = camera.midX > tile.width / 2
        let room = trailing ? camera.maxX - 2 - 2 : tile.width - camera.minX - 2 - 2
        return CameraChip(maxWidth: max(camera.width - 4, room), trailing: trailing)
    }

    static func tile(forKey key: Int, in tiles: [ShotTile]) -> ShotTile? {
        guard key >= 1, key <= keyCount else { return nil }
        return tiles.first { $0.key == key || $0.extraKeys.contains(key) }
    }
}
