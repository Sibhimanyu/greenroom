//
//  StudioPageRules.swift
//  Greenroom
//
//  The pure decisions behind Settings > Studio as ONE CALM PAGE (docs/specs/studio-recording.md, R38; GLOSSARY.md
//  "look", "main camera", "second camera"): which camera cards show and what each says, picking a camera (up to two
//  in use, asking which to replace for a third), which look is the "Starts here" look and which one "the meeting
//  sees", the dimmed note on a look that needs something you do not have right now, and the right-click menu of a
//  look. UI words say look, never shot, and main / second camera, never Camera 1 / Camera 2. Internally the main
//  camera is R36's slot 1 and the second camera is slot 2. Foundation only (with ShotDesign, DirectorRules,
//  CameraSourceRules, MeetingCameraRules, StudioStartRules); the tests compile this file as it is.
//

import Foundation

// MARK: Camera cards

/// R38.2: how a camera is used right now.
enum CameraUse: Equatable {
    case main, second, free
}

struct StudioCameraCard: Identifiable, Equatable {
    let id: String
    let name: String
    let kind: CameraSourceKind
    let use: CameraUse
    /// "Main" or "In use" on a card in use; nil on the others (they show the "Use" link instead).
    let badge: String?
    /// R47.1: a paired device's state in a word ("Connected", "Ready", "Not connected"); nil for a Mac camera.
    var detail: String? = nil

    var isInUse: Bool { use != .free }
    var showsUseLink: Bool { use == .free }
}

/// R38.2: what picking a camera that is not in use does.
enum CameraUsePlan: Equatable {
    /// Already in use: nothing to do.
    case nothing
    /// A free slot: the camera takes it (the main camera first, then the second).
    case becomeMain, becomeSecond
    /// Both slots are taken: ask which of the two to replace (their ids, main first).
    case askReplace(main: String, second: String)
}

struct CameraSlots: Equatable {
    /// The main camera's id (slot 1); nil with no camera at all.
    var main: String?
    /// The second camera's id (slot 2); nil when there is none in use.
    var second: String?
}

enum CameraCardRules {
    /// R38.2: one card for every connected camera, in the connected order. The main camera and the second camera
    /// are the two in use. A saved camera that is unplugged simply has no card (its slot counts as empty).
    static func cards(sources: [CameraSource], slots: CameraSlots) -> [StudioCameraCard] {
        let connected = sources.count
        return sources.map { s in
            let use: CameraUse = s.id == slots.main ? .main : (s.id == slots.second ? .second : .free)
            let badge: String?
            switch use {
            case .main: badge = connected >= 2 ? "Main" : "In use"
            case .second: badge = "In use"
            case .free: badge = nil
            }
            return StudioCameraCard(id: s.id, name: s.name, kind: s.kind, use: use, badge: badge, detail: s.detail)
        }
    }

    /// R38.2: the line under the cards. Nothing with one camera, a plain line with none.
    static func footnote(connected: Int) -> String? {
        switch connected {
        case 0: return "No camera connected."
        case 1: return nil
        default: return "Pick up to two. The meeting sees your main camera unless a scene says otherwise."
        }
    }

    /// R43.1: under the facing switch, while it is on: which cameras it moves between. Nil with fewer than two named.
    static func switchingLine(names: [String]) -> String? {
        guard names.count >= 2 else { return nil }
        let list = names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        return "Switches between \(list)."
    }

    /// R38.2: the cards show only while some camera is connected; the one-line "No camera connected." replaces them.
    static func showsCards(connected: Int) -> Bool { connected > 0 }

    /// R38.2: "Use" on a free card.
    static func use(_ id: String, slots: CameraSlots) -> CameraUsePlan {
        if id == slots.main || id == slots.second { return .nothing }
        // R39.1: a phone is a second camera only (the Stage films the main camera from a device on this Mac).
        guard WifiCamRules.canBeMainCamera(id) else { return .becomeSecond }
        guard let main = slots.main else { return .becomeMain }
        guard let second = slots.second else { _ = main; return .becomeSecond }
        return .askReplace(main: main, second: second)
    }

    /// R38.2: the answer of the "which to replace" popover: the new camera takes the replaced one's place (replacing
    /// the main camera makes the new one the main camera; the second camera stays).
    static func replacing(_ old: String, with id: String, slots: CameraSlots) -> CameraSlots {
        var next = slots
        if old == slots.main { next.main = id } else if old == slots.second { next.second = id }
        return next
    }

    /// R38.2: the plan taken: where the camera lands.
    static func applying(_ plan: CameraUsePlan, id: String, slots: CameraSlots) -> CameraSlots {
        var next = slots
        switch plan {
        case .nothing, .askReplace: break
        case .becomeMain: next.main = id
        case .becomeSecond: next.second = id
        }
        return next
    }

    /// R38.2: right-click "Make main" on the second camera: the two swap.
    static func canMakeMain(_ id: String, slots: CameraSlots) -> Bool {
        id == slots.second && slots.main != nil && WifiCamRules.canBeMainCamera(id)
    }

    static func makingMain(_ id: String, slots: CameraSlots) -> CameraSlots {
        guard canMakeMain(id, slots: slots) else { return slots }
        return CameraSlots(main: id, second: slots.main)
    }

    /// R38.2: right-click "Stop using": the second camera is simply released; the main camera can be released only while
    /// there is a second camera to take over (one camera is always in use while any is connected).
    static func canStopUsing(_ id: String, slots: CameraSlots) -> Bool {
        id == slots.second || (id == slots.main && slots.second.map(WifiCamRules.canBeMainCamera) == true)
    }

    static func stoppingUse(of id: String, slots: CameraSlots) -> CameraSlots {
        guard canStopUsing(id, slots: slots) else { return slots }
        if id == slots.second { return CameraSlots(main: slots.main, second: nil) }
        return CameraSlots(main: slots.second, second: nil)
    }

    /// R39.3: the little card at the end of the Cameras row, and what it says.
    static let addPhoneTitle = "Add a phone"
    static let addPhoneHelp = "Use a phone on the same Wi-Fi as a second camera."
    /// R39.1: right-click on a phone's card.
    static let disconnectPhoneTitle = "Disconnect"

    /// R38.2: the popover's title and the two rows (the camera's name and its role).
    static func replaceTitle(newName: String) -> String { "Use \(newName) instead of\u{2026}" }
    static func replaceRowRole(isMain: Bool) -> String { isMain ? "Main camera" : "Second camera" }

    /// A saved second camera that is no longer connected (card gone) counts as nothing in use (R36.1 does the same
    /// for the slot itself); this is the words for the look that needed it.
    static let missingSecondNote = "Needs a second camera"

    /// R38.7: how to word a camera's name in places that must say which slot it fills ("MacBook camera (main)").
    static func nameWithRole(_ name: String, use: CameraUse) -> String {
        switch use {
        case .main: return "\(name) (main)"
        case .second: return "\(name) (second)"
        case .free: return name
        }
    }
}

// MARK: Looks

/// R38.3: a badge on a look card.
enum LookBadge: Equatable {
    case startsHere, meetingSees

    var title: String { self == .startsHere ? "Starts here" : "Meeting sees this" }
}

/// R38.3: what the right-click menu of a look can do.
enum LookAction: Equatable, CaseIterable {
    case startHere, showToMeeting, duplicate, rename, delete, reset, moveLeft, moveRight
}

struct LookMenuItem: Equatable {
    let action: LookAction
    let title: String
    let enabled: Bool
    /// The one plain line for why it is disabled; nil when enabled.
    let reason: String?
}

struct LookCard: Identifiable, Equatable {
    let id: String
    let name: String
    let badges: [LookBadge]
    /// The small dimmed note ("Needs a second camera"); nil when everything it needs is there.
    let note: String?
    let isEdited: Bool
    /// R41.3: its number key, 1 to 9 by its place in the strip; nil after the ninth.
    var key: Int? = nil
}

enum LookGalleryRules {
    /// R38.3: "Starts here" is on exactly one look: the saved starting look while it exists, else the legacy starting shot
    /// (My stage by default). So deleting the look that starts the recording falls back, never to none.
    static func startsHereID(savedID: String, startingShot: StartingShot, library: ShotLibrary) -> String {
        if !savedID.isEmpty, library.design(savedID) != nil { return savedID }
        return StartingLookRules.builtInID(startingShot)
    }

    /// R38.3: "Meeting sees this" is on at most one look: the saved one, only while it still exists and is made of cameras
    /// only. None means the meeting sees the main camera alone.
    static func meetingSeesID(saved: String, library: ShotLibrary) -> String? {
        guard !saved.isEmpty, let d = library.design(saved), d.isForMeeting else { return nil }
        return saved
    }

    /// R38.3: a look is eligible for the meeting when it is made of cameras only.
    static func canShowToMeeting(_ design: ShotDesign) -> Bool { design.isForMeeting }
    static let notForMeetingReason = "Only scenes made of cameras can go to the meeting."

    /// R38.3: the roles that need other people in a meeting.
    private static let peopleRoles: Set<ShotRole> = [.activeSpeaker, .secondSpeaker, .everyoneGrid]

    /// R38.3: the dimmed note on a look that needs something you do not have right now. A second camera that is not in
    /// use wins; people are only asked for in a live meeting with nobody else there (`othersInMeeting` nil: no meeting,
    /// nothing said, since the look is fine then).
    static func note(for design: ShotDesign, secondCameraInUse: Bool, othersInMeeting: Int?) -> String? {
        if !secondCameraInUse, design.boxes.contains(where: { $0.role == .camera2 }) { return CameraCardRules.missingSecondNote }
        if let others = othersInMeeting, others == 0, design.boxes.contains(where: { peopleRoles.contains($0.role) }) {
            return "Needs someone else in the meeting"
        }
        return nil
    }

    /// R38.3: the gallery, in library order (built-ins, then custom looks); it wraps and the page scrolls.
    static func cards(library: ShotLibrary, startsHere: String, meetingSees: String?,
                      secondCameraInUse: Bool, othersInMeeting: Int?) -> [LookCard] {
        library.all.map { d in
            var badges: [LookBadge] = []
            if d.id == startsHere { badges.append(.startsHere) }
            if d.id == meetingSees { badges.append(.meetingSees) }
            return LookCard(id: d.id, name: d.name, badges: badges,
                            note: note(for: d, secondCameraInUse: secondCameraInUse, othersInMeeting: othersInMeeting),
                            isEdited: library.isEdited(d.id), key: SceneKeyRules.key(of: d.id, in: library))
        }
    }

    /// R41.3: the right-click menu of a scene card. Delete shows for custom scenes only, Reset only for edited built-ins; the
    /// other rows always show and say why when they cannot be used. Clicking the card is what makes it the one a
    /// recording starts on, so there is no "start here" row any more.
    static func menu(for design: ShotDesign, library: ShotLibrary, startsHere: String, meetingSees: String?) -> [LookMenuItem] {
        var items: [LookMenuItem] = []
        let isMeeting = design.id == meetingSees
        if isMeeting {
            items.append(LookMenuItem(action: .showToMeeting, title: "Stop showing this to the meeting", enabled: true, reason: nil))
        } else {
            let ok = canShowToMeeting(design)
            items.append(LookMenuItem(action: .showToMeeting, title: "Show this to the meeting", enabled: ok,
                                      reason: ok ? nil : notForMeetingReason))
        }
        items.append(LookMenuItem(action: .duplicate, title: "Duplicate", enabled: true, reason: nil))
        let builtIn = ShotBuiltIns.isBuiltIn(design.id)
        items.append(LookMenuItem(action: .rename, title: "Rename\u{2026}", enabled: !builtIn,
                                  reason: builtIn ? "Built-in scenes keep their names. Duplicate it to name your own." : nil))
        if library.canDelete(design.id) {
            items.append(LookMenuItem(action: .delete, title: "Delete\u{2026}", enabled: true, reason: nil))
        }
        if library.canReset(design.id) {
            items.append(LookMenuItem(action: .reset, title: "Reset to default\u{2026}", enabled: true, reason: nil))
        }
        let at = library.all.firstIndex { $0.id == design.id } ?? 0
        items.append(LookMenuItem(action: .moveLeft, title: "Move left", enabled: at > 0, reason: at > 0 ? nil : "It is already first."))
        items.append(LookMenuItem(action: .moveRight, title: "Move right", enabled: at < library.all.count - 1,
                                  reason: at < library.all.count - 1 ? nil : "It is already last."))
        return items
    }

    /// R41.3: under the strip.
    static let hint = "Click a scene to make it the one a recording starts on. The number keys switch scenes in the Scenes panel."
}

// MARK: The starting look

enum StartingLookRules {
    /// The built-in design a legacy starting shot stands for.
    static func builtInID(_ shot: StartingShot) -> String {
        switch shot {
        case .myStage: return ShotBuiltIns.myStageID
        case .activeSpeaker: return ShotBuiltIns.activeSpeakerID
        case .shareAndCamera: return ShotBuiltIns.shareCameraID
        case .everyone: return ShotBuiltIns.everyoneID
        }
    }

    /// The legacy starting shot an unedited built-in look maps to; nil for anything else (a custom look, an edited
    /// built-in, or one that has no starting shot such as Side by side).
    static func startingShot(forBuiltIn id: String, library: ShotLibrary) -> StartingShot? {
        guard !library.isEdited(id) else { return nil }
        return StartingShot.allCases.first { builtInID($0) == id }
    }

    /// What "Start recordings here" saves: the legacy starting shot for an unedited built-in that has one (and an empty
    /// look id), else the look's id (the starting shot is left as it was).
    struct Choice: Equatable {
        var startingShot: StartingShot?
        var lookID: String
    }

    static func choice(for id: String, library: ShotLibrary) -> Choice {
        if let shot = startingShot(forBuiltIn: id, library: library) { return Choice(startingShot: shot, lookID: "") }
        return Choice(startingShot: nil, lookID: id)
    }

    /// The program's first shot for a meeting or a Record take. A custom or edited look is drawn as its design; an
    /// unedited built-in that has a starting shot takes its existing path. In Record mode a look that needs people
    /// (or anything that does not exist with no meeting) becomes My stage, as the starting shots did (R36.3).
    static func shot(savedID: String, startingShot: StartingShot, library: ShotLibrary, recordMode: Bool) -> Shot {
        let id = LookGalleryRules.startsHereID(savedID: savedID, startingShot: startingShot, library: library)
        if let legacy = Self.startingShot(forBuiltIn: id, library: library) {
            return RecordModeRules.startingShot(legacy, recordMode: recordMode).shot
        }
        guard let design = library.design(id) else { return RecordModeRules.startingShot(startingShot, recordMode: recordMode).shot }
        if recordMode, !design.isForRecordMode { return .myStage }
        return .design(design)
    }

    /// Words for a look that is not available as the starting look (Record mode, nobody else): none; it simply falls back.
    static let caption = "The scene a recording starts on."
}

// MARK: R41: Settings > Studio works like Workspaces

/// R41.4: which scene has which number key. The keys 1 to 9 go to the scenes in the strip's order, whatever is in the
/// meeting; a scene after the ninth has no key.
enum SceneKeyRules {
    static let keyCount = 9

    /// The scene's key (1 to 9), nil after the ninth or for an unknown id.
    static func key(of id: String, in library: ShotLibrary) -> Int? {
        guard let at = library.all.prefix(keyCount).firstIndex(where: { $0.id == id }) else { return nil }
        return at + 1
    }

    /// Scene ids by key, 1 first.
    static func ids(in library: ShotLibrary) -> [(key: Int, id: String)] {
        library.all.prefix(keyCount).enumerated().map { (key: $0.offset + 1, id: $0.element.id) }
    }

    /// How many of the keys 1 to 9 the scenes use; the rest go to the automatic per-person tiles.
    static func used(in library: ShotLibrary) -> Int { min(library.all.count, keyCount) }
}

/// R41.2, R41.5: the Studio switch, and the live program when the scenes change under it.
enum StudioSwitchRules {
    static let title = "Scenes"
    static let sectionHeader = "At start"
    static let resetTitle = "Reset to defaults\u{2026}"
    static let resetHelp = "Removes your scenes and your edits to the built-in ones."
    static let switchHelp = "On: the recording is mixed from your scenes, and the number keys switch scenes. Off: the recording is just My stage."
    static let offCaption = "Scenes are off. The recording is just My stage: your camera, and your screen when you share."
    static let panelOffNote = "Scenes are off. The recording is just My stage. Turn Scenes on in Settings to switch."
    static let newScene = "New scene"
    static let recordingHeader = "Recording"

    /// What a reset costs, in the person's terms.
    static func resetMessage(customCount: Int, editedCount: Int) -> String {
        var parts: [String] = []
        if customCount > 0 { parts.append("removes your \(customCount == 1 ? "1 scene" : "\(customCount) scenes")") }
        if editedCount > 0 { parts.append("undoes your edits to \(editedCount == 1 ? "1 built-in scene" : "\(editedCount) built-in scenes")") }
        let lost = parts.isEmpty ? "Your scenes are already the built-in ones." : "This " + parts.joined(separator: " and ") + "."
        return lost + " The order goes back to the default, and recordings start on My stage."
    }

    /// Home's Studio tile value.
    static func dockValue(on: Bool) -> String { on ? "Scenes" : "Scenes off" }

    /// R41.2: the program's shot after the switch is on or off: Off is always My stage.
    static func effective(_ shot: Shot, studioOn: Bool) -> Shot { studioOn ? shot : .myStage }

    /// R41.5: the live shot after the library was replaced (an undo, a reset, an edit): the scene that is on air follows its
    /// saved version; one that is gone cuts to My stage.
    static func shotAfterReplacing(live: Shot, in library: ShotLibrary) -> Shot {
        guard case .design(let d) = live else { return live }
        if let now = library.design(d.id) { return .design(now) }
        return .myStage
    }

    /// R41.7: which scene the strip shows as selected: the one a recording starts on.
    static func selectedID(savedID: String, startingShot: StartingShot, library: ShotLibrary) -> String {
        LookGalleryRules.startsHereID(savedID: savedID, startingShot: startingShot, library: library)
    }

    /// R41.7: the starting scene after the scene `id` was deleted: the saved id falls back through `StartingLookRules`.
    /// A deep link (the panel's "Edit scenes") selects this card; an unknown id is My stage.
    static func requestedID(_ id: String, library: ShotLibrary) -> String { library.design(id) != nil ? id : ShotBuiltIns.myStageID }
}

// MARK: The page's words

enum StudioPageWords {
    static let title = "Scenes"
    static let subtitle = "How your recordings look. Everything here can also be changed during a meeting."
    static let camerasHeader = "Cameras"
    static let looksHeader = "Scenes"
    static let recordingHeader = "On the recording"
    static let newLook = "New scene"
    static let chatTitle = "Chat and reactions"
    static let chatDetail = "Messages appear as live comments."
    static let chatDetailOff = "Chat and reactions stay off the recording."
    static let chatDetailWindow = "Messages show in a window on the recording."
    static let startTitle = "Start recording with the meeting"
    static let startDetail = "Turns off each time Greenroom opens."
    static let moderate = "Moderate\u{2026}"
    static let moderateTitle = "Moderate the chat"
    static let moderateNote = "Applies to chat on the recording."

    /// R38.4: the line under the chat row, by what is chosen.
    static func chatDetail(_ style: ChatOverlayStyle) -> String {
        switch style {
        case .off: return chatDetailOff
        case .window: return chatDetailWindow
        case .liveComments: return chatDetail
        }
    }

    /// R38.4: the three segments, in this order, with these short names.
    static let chatChoices: [ChatOverlayStyle] = [.off, .liveComments, .window]
    static func chatSegment(_ style: ChatOverlayStyle) -> String {
        switch style {
        case .off: return "Off"
        case .liveComments: return "Comments"
        case .window: return "Window"
        }
    }

    /// R38.4: picking a segment: reactions follow chat (Off hides both, Comments and Window show both). The corner and the
    /// moderation are left as they were.
    static func settingChat(_ style: ChatOverlayStyle, from s: OverlaySettings) -> OverlaySettings {
        var next = s
        next.chatStyle = style
        next.reactionsChosen = style != .off
        return next
    }

    /// R38.4: Moderate shows only while there is a chat to moderate (it folds away with chat Off).
    static func showsModerate(style: ChatOverlayStyle) -> Bool { StudioSettingsRules.showsModeration(style: style) }
}
