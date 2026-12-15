//
//  ProgramDirector.swift
//  Greenroom
//
//  The one module that decides which shot (look) is on the recording (docs/specs/studio-recording.md, R65). The
//  coordinator sends it events (a program started, the mode or a setting changed, a share started or ended, a cut
//  asked for by the panel or a key, a tick of the clock, a take started) and applies the one `Decision` that comes
//  back. Everything that used to be spread over `setShot`, the starting look rules, the scenes switch, Record mode's
//  arrangement, the share-ended cut and the switcher's automatic parts is behind `handle(_:)`.
//
//  Pure: Foundation only (with ShotDesign, ShotTileRules, SwitcherRules, RecordArrangementRules, StudioPageRules). The
//  tests compile this file as it is; the interface is the test surface.
//  Spec: studio-recording R65
//

import Foundation

/// Who and what is in the room right now, as the tiles need it (from the roster tick).
struct DirectorRoom: Equatable {
    var others: [PanelPerson] = []
    var owner = PanelPerson(id: SpeakerDwell.owner, name: "You")
    /// Someone else's share, or the owner's own screen (`SpeakerDwell.owner`).
    var share: ShotTileRules.Share?
    var recentSpeakers: [UInt32] = []
    var corner: Corner = DirectorRules.defaultCorner
    var widthFraction: Double = DirectorRules.defaultWidthFraction
    var chatOn = false
    var reactionsOn = false
}

struct ProgramDirector {

    // MARK: State

    struct State: Equatable {
        var mode: SessionMode = .meeting
        /// A program exists to decide for.
        var programUp = false
        /// A meeting is live (its start task or its picture): the starting scene no longer follows the settings.
        var meetingLive = false
        var scenesOn = true
        var startingSceneID = StartingScene.fallbackID
        var library = ShotLibrary()
        var arrangement = RecordArrangement()
        var combo = RecordCombo(twoCameras: false, screen: false)
        /// Stage S15: the host's own slide on air: alone, or with the camera in the corner (never the last picked layout).
        var ownSlide: OwnSlideRules.Look = .off
        var room = DirectorRoom()
        var switcher = SwitcherState()
        /// The shot on the recording.
        var shot: Shot = .myStage
        /// What the panel offers (empty while Scenes are off: nothing to switch).
        var tiles: [ShotTile] = []
        /// Whether Back has somewhere to go.
        var canGoBack = false
        /// Someone else's share, and the tile's shot that stands for it.
        var sharerID: UInt32?
        var sharerShot: Shot?
        /// R80: my own screen is on (a share is chosen), told by the coordinator.
        var ownerSharing = false
        /// R80: the scene on air is the Share + camera the director put there because I share; `returnShot` is what it
        /// replaced. A cut by hand clears it (the owner's choice wins until the share changes).
        var followingOwnerShare = false
        var returnShot: Shot?
        /// R110: the owner picked the starting scene by hand while sharing: it is what the recording starts on, not Share +
        /// camera in its place. Kept across programs (it is about the setting); the next share change clears it (R80.3).
        var startPickedWhileSharing = false
        /// R120: the meeting's video is this scene (In my video) and a screen is chosen. The screen is then only seen by the
        /// meeting through the scene, so a starting scene picked by hand never keeps it out (R110's pick gives way).
        var screenInMyVideo = false
    }

    private(set) var state = State()

    init(state: State = State()) { self.state = state }

    // MARK: Events and the decision

    /// What the panel or a key asks for. Tiles are named by their id.
    enum CutRequest: Equatable {
        case lineUp(tileID: String)
        case hotCut(tileID: String)
        /// Return (cut) or F (fade): Next goes on air.
        case take(SwitcherTransition)
        case back
        case toggleAuto
        case resumeAuto
        /// S: line up the sharer's shot, again to cut.
        case sharerKey
        /// The same scene on air, changed (a corner): no history, no switcher change.
        case refine(Shot)
    }

    enum Event: Equatable {
        case programStarted
        case programStopped
        case sessionChanged(meetingLive: Bool)
        case modeChanged(SessionMode)
        case scenesSwitched(Bool)
        case startingSceneChanged(String)
        /// R110: the owner picked a starting scene on a tile (even the one already saved): their choice wins over R80's
        /// "my screen is on, so Share + camera".
        case startingScenePicked(String)
        /// The library was replaced (a save, a delete, a reset, an undo, an import): the scene on air follows.
        case libraryChanged(ShotLibrary)
        case arrangementChanged(RecordArrangement)
        case comboChanged(RecordCombo)
        /// Stage S15: an own slide of the host's went on air (alone or with the camera) or off air.
        case ownSlideLookChanged(OwnSlideRules.Look)
        case shareStarted(sharer: UInt32, name: String?, now: TimeInterval)
        case shareEnded(otherPeople: Int, now: TimeInterval)
        /// R80: my own screen went on or off (the share chosen is something / nothing). Zoom reports neither before a
        /// meeting nor with "In my video".
        case ownerShareChanged(on: Bool)
        /// R120: In my video with a screen chosen (the meeting sees the screen only inside the scene), or not.
        case screenInMyVideoChanged(Bool)
        case cutRequested(CutRequest, now: TimeInterval)
        /// The clock: the room as it is now; the switcher's automatic parts (a new share lines up, a lost source
        /// clears Next, notices fade). Needs no panel.
        case autoTick(DirectorRoom, now: TimeInterval)
        case takeStarted
    }

    /// The shot to put on the recording, how, and why (the take's timeline says so, R30.8).
    struct Decision: Equatable {
        var shot: Shot
        /// The switcher's choice (R35.4); nil keeps the 0.3 s fade the Fades switch turns off.
        var transition: SwitcherTransition?
        var reason: String?
    }

    // MARK: Handling

    mutating func handle(_ event: Event) -> Decision? {
        let decision = decide(event)
        retile()
        return decision
    }

    private mutating func decide(_ event: Event) -> Decision? {
        switch event {
        case .programStarted:
            state.programUp = true
            return put(followedStart(), transition: .cut)   // R62.3: the first is a hard cut onto the starting shot

        case .programStopped:
            state.programUp = false
            state.shot = .myStage
            state.followingOwnerShare = false
            state.returnShot = nil
            state.switcher = SwitcherRules.fresh
            state.room = DirectorRoom()
            return nil

        case .sessionChanged(let live):
            state.meetingLive = live
            return nil

        case .modeChanged(let mode):
            guard mode != state.mode else { return nil }
            state.mode = mode
            return restart()

        case .scenesSwitched(let on):
            guard on != state.scenesOn else { return nil }
            state.scenesOn = on
            guard state.programUp else { return nil }
            if state.mode == .record { return settleRecord() }
            if !on { return put(scenesOffShot(), reason: "scenes off") }   // off cuts at once; on leaves the picture alone
            return restart()

        case .startingSceneChanged(let id):
            guard id != state.startingSceneID else { return nil }
            state.startingSceneID = id
            return restart()

        case .startingScenePicked(let id):
            state.startingSceneID = id
            state.startPickedWhileSharing = state.ownerSharing
            return restart()

        case .libraryChanged(let library):
            state.library = library
            guard state.programUp, state.mode == .meeting else { return nil }
            let next = StudioSwitchRules.shotAfterReplacing(live: state.shot, in: library)
            guard next != state.shot else { return nil }
            return put(next, reason: liveDesignGone(in: library) ? "deleted" : "edited")

        case .arrangementChanged(let arrangement):
            state.arrangement = arrangement
            return settleRecord()

        case .comboChanged(let combo):
            state.combo = combo
            return settleRecord()

        case .ownSlideLookChanged(let look):
            guard state.ownSlide != look else { return nil }
            state.ownSlide = look
            return settleRecord()

        case .shareStarted(let sharer, let name, let now):
            state.room.share = ShotTileRules.Share(sharerID: sharer)
            retile()
            observe(now: now, nameOverride: name)
            return nil

        case .ownerShareChanged(let on):
            guard on != state.ownerSharing else { return nil }
            state.ownerSharing = on
            state.startPickedWhileSharing = false   // R110: a pick by hand holds until the share changes (R80.3)
            return followOwnerShare()

        case .screenInMyVideoChanged(let on):
            guard on != state.screenInMyVideo else { return nil }
            state.screenInMyVideo = on
            // R120: In my video came on while a pick held a scene with no screen on air: the screen goes in now (as R80's
            // follow, so stopping the share goes back to the scene that was there).
            guard on, state.programUp, state.startPickedWhileSharing, followsOwnerShare else { return nil }
            state.startPickedWhileSharing = false
            let next = OwnerShareFollowRules.shot(state.shot, ownerSharing: true, shareScene: scenesOffShot())
            guard next != state.shot else { return nil }
            let before = state.shot
            let decision = put(next, reason: "your screen is in your video")
            state.followingOwnerShare = true
            state.returnShot = before
            return decision

        case .shareEnded(let others, let now):
            state.room.share = nil
            guard state.mode == .meeting, state.programUp, state.shot.isShareScene else { return nil }
            guard !state.ownerSharing else { return nil }   // R80: my own screen is still on air
            // R30.8: the program was on a share and there is none now: Active speaker (My stage when alone), as the library has them.
            let next = libraryShot(others == 0 ? ShotBuiltIns.myStageID : ShotBuiltIns.activeSpeakerID)
            let decision = put(next, reason: ShareEndRules.timelineReason)
            state.switcher = SwitcherRules.shareEnded(backTo: state.shot, in: state.switcher, now: now)   // R35.7: one line
            return decision

        case .cutRequested(let request, let now):
            let decision = cut(request, now: now)
            if decision != nil, !isRefine(request) { state.followingOwnerShare = false }   // R80: a cut by hand wins
            return decision

        case .autoTick(let room, let now):
            state.room = room
            retile()
            observe(now: now, nameOverride: nil)
            return nil

        case .takeStarted:
            return settleRecord()
        }
    }

    // MARK: The shot

    /// R38.3, R61, R41.2: the first shot of a meeting or take.
    private func startShot() -> Shot {
        if state.mode == .record { return recordShot() }   // R61: a Record take is the arrangement of its pieces, not a scene
        guard state.scenesOn else { return scenesOffShot() }   // R41.2, R60.8
        return StartingScene.shot(state.startingSceneID, library: state.library)
    }

    /// R80: the starting shot, or Share + camera in its place while my own screen is on and the starting scene shows none.
    /// Remembers what it replaced, for when the share stops.
    private mutating func followedStart() -> Shot {
        let start = startShot()
        let next = startsOn
        state.followingOwnerShare = next != start
        state.returnShot = next != start ? start : nil
        return next
    }

    /// R110: THE answer to "what does the recording start on": the starting scene, or (R80) Share + camera in its place
    /// while my screen is on, unless the owner picked the scene by hand while sharing. The program starts on it and every
    /// surface (the Recording panel's tiles and line, the preview's words) shows it, so they cannot disagree.
    var startsOn: Shot {
        let start = startShot()
        // R120: with In my video the pick gives way, or the meeting would not see the screen at all.
        guard followsOwnerShare, !state.startPickedWhileSharing || state.screenInMyVideo else { return start }
        return OwnerShareFollowRules.shot(start, ownerSharing: true, shareScene: scenesOffShot())
    }

    /// R110: the recording starts on Share + camera in place of the starting scene (my screen is on, no pick by hand).
    var startFollowsMyShare: Bool { startsOn != startShot() }

    /// R80: Meeting mode with Scenes on (Scenes off already follows sharing; Record mode has its own arrangement).
    private var followsOwnerShare: Bool { state.ownerSharing && state.mode == .meeting && state.scenesOn }

    /// R80: my screen went on or off while a program is up. On: a scene with no screen gives way to Share + camera. Off:
    /// back to what it was, unless the owner cut by hand meanwhile.
    private mutating func followOwnerShare() -> Decision? {
        guard state.programUp, state.mode == .meeting, state.scenesOn else { return nil }
        if state.ownerSharing {
            let next = OwnerShareFollowRules.shot(state.shot, ownerSharing: true, shareScene: scenesOffShot())
            guard next != state.shot else { return nil }
            let before = state.shot
            let decision = put(next, reason: "you share")
            state.followingOwnerShare = true
            state.returnShot = before
            return decision
        }
        guard state.followingOwnerShare, let back = state.returnShot else { return nil }
        state.followingOwnerShare = false
        state.returnShot = nil
        return put(back, reason: "you stopped sharing")
    }

    private func isRefine(_ request: CutRequest) -> Bool {
        if case .refine = request { return true }
        return false
    }

    /// R61.1: the design of the live combination.
    private func recordShot() -> Shot {
        switch state.ownSlide {
        case .alone: return .design(RecordArrangementRules.screenOnlyDesign())
        case .withCamera: return .design(RecordArrangementRules.screenWithCameraDesign())
        case .off: return .design(RecordArrangementRules.design(combo: state.combo, arrangement: state.arrangement))
        }
    }

    /// R41.2, R60.8: Scenes off follows sharing by itself: Share + camera (that scene is Me when nobody shares).
    private func scenesOffShot() -> Shot {
        // R61.8: the library's copy, so editing that scene on the preview reaches the recording.
        libraryShot(ShotBuiltIns.shareCameraID)
    }

    /// The built-in scene `id` as the library has it (an edited copy goes on air as edited), uncast.
    private func libraryShot(_ id: String) -> Shot { (state.library.design(id) ?? ShotBuiltIns.design(id)).map { Shot($0) } ?? .myStage }

    /// Whether the scene on air is a library scene that is gone from `library`.
    private func liveDesignGone(in library: ShotLibrary) -> Bool {
        state.shot.design.id != RecordArrangementRules.designID && library.design(state.shot.design.id) == nil
    }

    /// Puts a shot on the recording. Record mode ignores scenes (R61): whatever is asked, the take is the arrangement.
    private mutating func put(_ requested: Shot, reason: String? = nil, transition: SwitcherTransition? = nil) -> Decision {
        let next: Shot
        if state.mode == .record { next = recordShot() }
        else { next = state.scenesOn ? requested : scenesOffShot() }
        state.shot = next
        state.switcher = SwitcherRules.programChanged(to: next, in: state.switcher)
        return Decision(shot: next, transition: transition, reason: reason)
    }

    /// A setting that the starting shot follows changed: before a meeting is live the program follows it at once (so
    /// Home's pick shows in the panel and the preview); during one it only changes the next.
    private mutating func restart() -> Decision? {
        guard state.programUp, !state.meetingLive else { return nil }
        return put(followedStart())
    }

    /// Record mode keeps the shot equal to the arrangement (R61.1, R65.3): nothing in a meeting or without a program,
    /// and nothing when it already is.
    private mutating func settleRecord() -> Decision? {
        guard state.mode == .record, state.programUp else { return nil }
        let next = recordShot()
        return next == state.shot ? nil : put(next)
    }

    // MARK: The switcher

    private mutating func cut(_ request: CutRequest, now: TimeInterval) -> Decision? {
        let live = state.shot
        func take(_ r: (state: SwitcherState, cut: SwitcherCut?)) -> Decision? {
            state.switcher = r.state
            guard let cut = r.cut else { return nil }
            return put(cut.shot, transition: cut.transition)
        }
        // R65.3: Record mode ignores scene cuts; only lining up (Next shows what is offered) still works.
        let recording = state.mode == .record
        let tiles = allTiles(queued: state.switcher.next)
        switch request {
        case .lineUp(let id):
            guard let tile = tiles.first(where: { $0.id == id }) else { return nil }
            let room = state.room
            var names: [UInt32: String] = [:]
            for pid in tile.shot.people { names[pid] = room.others.first { $0.id == pid }?.name ?? room.owner.name }
            let cameras = Set(room.others.filter(\.cameraOn).map(\.id))
            // The twin that stands for a hidden shot is clicked as the shot itself.
            let shot = tile.isQueued ? (state.switcher.next ?? tile.shot) : tile.shot
            state.switcher = SwitcherRules.lineUp(shot, in: state.switcher, live: live, names: names, camerasOn: cameras)
            return nil
        case .hotCut(let id):
            guard !recording, let tile = tiles.first(where: { $0.id == id }) else { return nil }
            return take(SwitcherRules.hotCut(to: tile.shot, in: state.switcher, live: live, now: now))
        case .take(let transition):
            guard !recording else { return nil }
            return take(SwitcherRules.take(transition, queued: tiles.first(where: \.isQueued)?.shot, in: state.switcher,
                                           live: live, now: now))
        case .back:
            guard !recording else { return nil }
            return take(SwitcherRules.goBack(in: state.switcher, live: live,
                                             available: { shot in tiles.first { ShotTileRules.sameShot($0.shot, shot) }?.shot },
                                             now: now))
        case .toggleAuto:
            guard !recording else { return nil }
            return take(SwitcherRules.toggleAuto(in: state.switcher, live: live, now: now))
        case .resumeAuto:
            guard !recording else { return nil }
            return take(SwitcherRules.resume(in: state.switcher, live: live, now: now))
        case .sharerKey:
            guard !recording else { return nil }
            let who = state.sharerID.flatMap { id in state.room.others.first { $0.id == id } }
            return take(SwitcherRules.sharerKey(sharerShot: state.sharerShot, in: state.switcher, live: live, now: now,
                                                names: who.map { [$0.id: $0.name] } ?? [:]))
        case .refine(let shot):
            guard !recording, shot != live else { return nil }
            return put(shot)
        }
    }

    /// R35.6, R35.9, R35.7: the automatic parts, in the order the panel used to run them.
    private mutating func observe(now: TimeInterval, nameOverride: String?) {
        let room = state.room
        var sw = state.switcher
        var list = allTiles(queued: sw.next)
        let sharer = room.share?.sharerID.flatMap { $0 == SpeakerDwell.owner ? nil : $0 }
        let sharerTile = sharer.flatMap { id in list.first { $0.id == "share-\(id)" } }
        let sharerName = nameOverride ?? sharer.flatMap { id in room.others.first { $0.id == id }?.name }
        sw = SwitcherRules.observeShare(sharer: sharer, name: sharerName, shot: sharerTile?.shot, in: sw, live: state.shot, now: now)
        if sw.next != nil {
            list = allTiles(queued: sw.next)
            let queued = list.first(where: \.isQueued)
            sw = SwitcherRules.reconcile(sw, queuedIsOffered: queued != nil, queuedIsLive: queued?.isLive == true,
                                         others: room.others, shareExists: room.share != nil, now: now)
        }
        state.switcher = SwitcherRules.expire(sw, now: now)
    }

    // MARK: The tiles

    private func allTiles(queued: Shot?) -> [ShotTile] {
        let room = state.room
        return ShotTileRules.tiles(others: room.others, owner: room.owner, share: room.share, recentSpeakers: room.recentSpeakers,
                                   live: state.shot, queued: queued, corner: room.corner, widthFraction: room.widthFraction,
                                   library: state.library, chatOn: room.chatOn, reactionsOn: room.reactionsOn, mode: state.mode)
    }

    /// Brings the published picture of the panel up to date: the tiles, Back, the sharer.
    private mutating func retile() {
        let list = allTiles(queued: state.switcher.next)
        state.tiles = state.scenesOn ? list : []   // R41.2: with Scenes off there is nothing to switch (and no keys)
        state.canGoBack = state.switcher.back.contains { shot in
            list.contains { ShotTileRules.sameShot($0.shot, shot) } && !ShotTileRules.sameShot(shot, state.shot)
        }
        let sharer = state.room.share?.sharerID.flatMap { $0 == SpeakerDwell.owner ? nil : $0 }
        state.sharerID = sharer
        state.sharerShot = sharer.flatMap { id in list.first { $0.id == "share-\(id)" }?.shot }
    }
}
