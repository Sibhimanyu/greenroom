//
//  LayoutBuiltIns.swift
//  Greenroom
//
//  The four built-in workspaces (Q28, R39, R56; six from P9 until 2026-11-26): what each places, plus the
//  one-line description the Workspaces inspector shows when nothing is selected. Also Restore original
//  for one built-in, and what "Leave my windows alone" means for the Start path. A workspace only tiles
//  windows (layouts-builder R50): no camera, no share.
//
//  Pure (Foundation only), and compiled by the test target as it is.
//
import Foundation

extension LayoutLibrary {
    /// Retired built-ins (Q28): no longer shipped; an install that had them keeps them as the owner's own.
    static let talkToMeeting = "talk-to-meeting"
    static let present = "present"
    static let retiredStarterKeys = [teachFromBrowser, talkToMeeting, present]
    static let roomLaptop = "room-laptop"
    static let leaveAlone = "leave-alone"
    static let producer = "producer"

    /// The four, in the order the strip shows them (R39.1).
    static func builtIns() -> [LayoutTemplate] {
        let third = 1.0 / 12
        func browser(width: Double) -> LayoutPiece {
            LayoutPiece(kind: .app(AppPiece(bundleID: builtInBrowserBundleID)), rect: UnitRect(x: 0, y: 0, w: width, h: 1))
        }
        func chat(x: Double, w: Double, top: Double = 5.0 / 12) -> LayoutPiece {
            LayoutPiece(kind: .chat, rect: UnitRect(x: x, y: top, w: w, h: 1 - top))
        }
        // The Projector is on Second.
        let room = LayoutTemplate(
            name: "Room + laptop", starter: roomLaptop,
            oneDisplay: [browser(width: 9 * third), chat(x: 9 * third, w: 3 * third, top: 0)],
            twoDisplays: TwoDisplay(second: [LayoutPiece(kind: .roomScreen, rect: .full)]))
        // No pieces: no window moves.
        let leave = LayoutTemplate(name: "Leave my windows alone", starter: leaveAlone)
        // Raj San Mode (owner, 2026-12-13, three displays): the main display is the one that is shared, so the
        // browser with the meeting Chat at its top right; the second is the owner's own (the Recording panel on
        // the left third, everyone's Gallery on the right two thirds); the third holds the Projector. All on the
        // 12 x 12 grid: the browser is columns 1 to 9, Chat columns 10 to 12 and rows 1 to 7 (so the browser and
        // Chat never overlap), the panel columns 1 to 4 and the Gallery columns 5 to 12, both full height.
        let rajChat = LayoutPiece(kind: .chat, rect: UnitRect(x: 0.75, y: 0, w: 0.25, h: 7.0 / 12))
        let rajPanel = LayoutPiece(kind: .recordingPanel, rect: UnitRect(x: 0, y: 0, w: 4 * third, h: 1))
        let rajGallery = LayoutPiece(kind: .view(.gallery, startsHidden: false), rect: UnitRect(x: 4 * third, y: 0, w: 8 * third, h: 1))
        let raj = LayoutTemplate(
            name: "Raj San Mode", starter: rajMode,
            oneDisplay: [browser(width: 0.75), rajChat],
            extraDisplays: [ExtraDisplay(pieces: [rajPanel, rajGallery]),
                            ExtraDisplay(pieces: [LayoutPiece(kind: .roomScreen, rect: .full)])])
        // Producer (R56, owner, 2026-12-22): for whoever runs the recording and does not present. Everyone on the left two
        // thirds, the Recording panel (scenes, Cut, who is shown) full height beside it, nothing over anything.
        // Both open hidden from everyone (owner, 2026-12-22): they are the producer's own tools, never part of a share.
        let studio = LayoutTemplate(
            name: "Producer", starter: producer,
            oneDisplay: [LayoutPiece(kind: .meeting(fillsDisplay: false, startsHidden: false), rect: UnitRect(x: 0, y: 0, w: 8 * third, h: 1),
                                     opensHiddenFromShare: true),
                         LayoutPiece(kind: .recordingPanel, rect: UnitRect(x: 8 * third, y: 0, w: 4 * third, h: 1))])
        return [leave, raj, room, studio]
    }

    /// The id of Leave my windows alone, the layout there is always an answer to fall back to.
    var leaveAloneID: UUID? { templates.first { $0.starter == Self.leaveAlone }?.id }

    /// No None (Q3): with nothing active, Leave my windows alone is. Stays nil only in a library without it.
    mutating func ensureActive() {
        if active == nil { activeID = leaveAloneID }
    }

    /// The shipped version of a built-in, if this key has one (the retired "meeting-chat" has none).
    static func shipped(_ key: String?) -> LayoutTemplate? {
        key.flatMap { k in builtIns().first { $0.starter == k } }
    }

    /// Restore original (Q6) applies to a layout that began as a built-in with a shipped version.
    func canRestore(_ id: UUID) -> Bool { Self.shipped(template(id: id)?.starter) != nil }

    /// Leave my windows alone is the fallback for "nothing active", so it is never deleted.
    func canDelete(_ id: UUID) -> Bool { template(id: id)?.starter != Self.leaveAlone }

    /// Puts one built-in back as shipped, in its place and with its id; every other layout is untouched.
    @discardableResult
    mutating func restoreOriginal(_ id: UUID) -> Bool {
        guard let i = templates.firstIndex(where: { $0.id == id }),
              var fresh = Self.shipped(templates[i].starter) else { return false }
        fresh.id = id
        templates[i] = fresh
        return true
    }

    /// + on Leave my windows alone (Q22): copies it into a new "My layout" ("My layout 2"...), selects it,
    /// and returns its id. The built-in stays clean. nil for any other layout.
    @discardableResult
    mutating func forkLeaveAlone() -> UUID? {
        guard let source = active, source.starter == Self.leaveAlone else { return nil }
        var copy = source
        copy.id = UUID()
        copy.starter = nil
        var name = "My workspace"
        var n = 1
        while templates.contains(where: { $0.name == name }) { n += 1; name = "My workspace \(n)" }
        copy.name = name
        templates.append(copy)
        activeID = copy.id
        lastRealID = copy.id
        return copy.id
    }

    /// The dashed strip (R29.3, R51): adds one more empty display arrangement to the active layout (up to
    /// `LayoutTemplate.maxDisplays`). Leave my windows alone cannot take pieces, so it is forked first,
    /// like +. Returns the layout that now has it.
    @discardableResult
    mutating func addDisplayToActive() -> UUID? {
        if active?.starter == Self.leaveAlone { forkLeaveAlone() }
        guard let i = templates.firstIndex(where: { $0.id == activeID }),
              templates[i].displayCount < LayoutTemplate.maxDisplays else { return nil }
        templates[i].addDisplay()
        return templates[i].id
    }

    /// R29.3: the first extra display; a workspace that has one already is left as it is.
    @discardableResult
    mutating func addSecondDisplayToActive() -> UUID? {
        if active?.starter == Self.leaveAlone { forkLeaveAlone() }
        guard let i = templates.firstIndex(where: { $0.id == activeID }) else { return nil }
        templates[i].addSecondDisplay()
        return templates[i].id
    }

    // MARK: Existing installs (Q8)

    static let builtInsV2MigratedKey = "layoutLibrary.builtInsV2Migrated"
    static let threeBuiltInsMigratedKey = "layoutLibrary.threeBuiltInsMigrated"

    /// One time, with its own key, set only after `save` worked (R40, Q28): Teach from a browser, Talk to the
    /// meeting and Present lose their built-in tag and are the owner's own layouts, unchanged. Nothing is
    /// deleted and the active layout is kept. The built-ins this library has go first, in their order, then
    /// every other layout as it was; Leave my windows alone is always there (a Raj or Room the owner deleted
    /// stays deleted). Runs after the earlier migrations, so an install that never ran them ends the same.
    @discardableResult
    mutating func migrateThreeBuiltIns(defaults: UserDefaults, save: (LayoutLibrary) -> Bool) -> Bool {
        guard !defaults.bool(forKey: Self.threeBuiltInsMigratedKey) else { return false }
        for i in templates.indices where Self.retiredStarterKeys.contains(templates[i].starter ?? "") { templates[i].starter = nil }
        if leaveAloneID == nil, let fresh = Self.shipped(Self.leaveAlone) { templates.append(fresh) }
        let order = Self.builtIns().compactMap(\.starter)
        let first = order.compactMap { key in templates.first { $0.starter == key } }
        templates = first + templates.filter { t in !first.contains { $0.id == t.id } }
        ensureActive()
        guard save(self) else { return false }
        defaults.set(true, forKey: Self.threeBuiltInsMigratedKey)
        return true
    }

    static let rajThreeDisplaysMigratedKey = "layoutLibrary.rajThreeDisplaysMigrated"

    /// Raj San Mode as the last build shipped it (browser 3/4 and Chat beside it on the main display, a full-display
    /// Meeting on the second), pieces and rectangles only (ids and Starts hidden are ignored).
    private static func isPreviousShippedRaj(_ t: LayoutTemplate) -> Bool {
        let third = 1.0 / 12
        let browser = LayoutPiece(kind: .app(AppPiece(bundleID: builtInBrowserBundleID)), rect: UnitRect(x: 0, y: 0, w: 0.75, h: 1))
        let chat = LayoutPiece(kind: .chat, rect: UnitRect(x: 0.75, y: 0, w: 0.25, h: 7 * third))
        let meeting = LayoutPiece(kind: .meeting(fillsDisplay: true, startsHidden: false), rect: .full)
        return t.name == "Raj San Mode" && sameArrangement(t.oneDisplay, [browser, chat])
            && t.extraDisplays.count == 1 && sameArrangement(t.extraDisplays[0].pieces, [meeting])
    }

    /// One time, with its own key, set only after `save` worked (owner, 2026-12-13, three displays): a Raj San Mode
    /// that is exactly the one the last build shipped becomes the new one (same id and place, so a selection
    /// stays; a saved display choice is kept). One the owner edited in any way is left as it is, theirs;
    /// "Restore original" brings the new one back. A Raj the owner deleted stays deleted.
    @discardableResult
    mutating func migrateRajThreeDisplays(defaults: UserDefaults, save: (LayoutLibrary) -> Bool) -> Bool {
        guard !defaults.bool(forKey: Self.rajThreeDisplaysMigratedKey) else { return false }
        for i in templates.indices where templates[i].starter == Self.rajMode && Self.isPreviousShippedRaj(templates[i]) {
            guard var fresh = Self.shipped(Self.rajMode) else { continue }
            fresh.id = templates[i].id
            if let uuid = templates[i].extraDisplays.first?.displayUUID, !fresh.extraDisplays.isEmpty {
                fresh.extraDisplays[0].displayUUID = uuid
            }
            templates[i] = fresh
        }
        guard save(self) else { return false }
        defaults.set(true, forKey: Self.rajThreeDisplaysMigratedKey)
        return true
    }

    /// One time, with its own key, set only after `save` worked (R16.1):
    /// - Raj stays as the owner edited it;
    /// - Teach from a browser is left alone (since Q28 it is not built in; `migrateThreeBuiltIns` frees it);
    /// - Meeting and chat stays, as the owner's own (starter tag cleared);
    /// - the built-ins this library lacks are added; nothing is deleted;
    /// - no active layout (None) becomes Leave my windows alone.
    /// Returns whether it ran and saved.
    @discardableResult
    mutating func migrateBuiltInsV2(defaults: UserDefaults, save: (LayoutLibrary) -> Bool) -> Bool {
        guard !defaults.bool(forKey: Self.builtInsV2MigratedKey) else { return false }
        // Meeting and chat is the owner's now.
        for i in templates.indices where templates[i].starter == Self.meetingAndChat { templates[i].starter = nil }
        // Only the new ones (since Q28 that is Room + laptop and Leave my windows alone); a Raj San Mode the owner deleted stays deleted.
        let added = [Self.roomLaptop, Self.leaveAlone]
        for fresh in Self.builtIns() {
            guard let key = fresh.starter, added.contains(key), !templates.contains(where: { $0.starter == key }) else { continue }
            templates.append(fresh)
        }
        if active == nil {
            activeID = nil
            ensureActive()
        }
        guard save(self) else { return false }
        defaults.set(true, forKey: Self.builtInsV2MigratedKey)
        return true
    }

    /// The one line the inspector shows for a built-in that is as shipped.
    static func description(forStarter key: String) -> String? {
        switch key {
        case roomLaptop: return "People in the room watch the audience screen while you work on the laptop."
        case producer: return "For whoever runs the recording: see everyone, with the scenes and controls beside them."
        case leaveAlone: return "Moves no windows. Add a window to start your own workspace from it."
        case rajMode: return "Share the browser with chat; your Recording panel and everyone on the second screen; the audience screen on the third."
        default: return nil
        }
    }
}

extension LayoutTemplate {
    /// False for Leave my windows alone: Start, Snap Back and live edits place no window for it
    /// (what "no layout" did).
    var movesWindows: Bool { starter != LayoutLibrary.leaveAlone }

    /// Unedited: same name and pieces as the shipped version (piece ids ignored).
    var isAsShipped: Bool {
        guard let s = LayoutLibrary.shipped(starter) else { return false }
        func same(_ a: [LayoutPiece], _ b: [LayoutPiece]) -> Bool {
            a.count == b.count && zip(a, b).allSatisfy { $0.kind == $1.kind && $0.rect.isClose(to: $1.rect) }
        }
        guard name == s.name, same(oneDisplay, s.oneDisplay) else { return false }
        guard extraDisplays.count == s.extraDisplays.count else { return false }
        return zip(extraDisplays, s.extraDisplays).allSatisfy { same($0.pieces, $1.pieces) }
    }
}

/// What a fresh install starts with where nothing is saved yet (studio-recording R23). Pure.
/// No layout is Leave my windows alone, which `LayoutLibrary.ensureActive` already makes active; auto-record
/// is `SavedSettings.autoRecordOnStart` (default false); share is off ("Just me") because a recording
/// that starts as a camera-only picture is the common first use.
enum FreshInstallDefaults {
    /// Share off needs a camera on screen (R18.3). With no camera the picture would be an empty backdrop, so
    /// the whole screen stays (the way a layout shipped before this).
    static func share(cameraAvailable: Bool) -> ShareTarget {
        let whole = ShareTarget()
        return cameraAvailable ? SharePopoutRules.settingShared(false, in: whole) : whole
    }
}

/// What every launch starts with (studio-recording R23.7 to R23.9). Pure. The person's changes stand for the
/// run; the next launch begins here again. The workspace library itself is never edited beyond which workspace
/// is active; the camera and the share are the Meeting setup's own saved values (`MeetingSetupStore`).
enum LaunchDefaults {
    /// Auto-record starts off (R23.9).
    static let autoRecord = false
    /// R30.19: the Settings toggle resets at every launch, so it says so.
    static let autoRecordCaption = "Turns off each time Greenroom opens."

    /// Leave my windows alone active (R23.7), remembering the workspace that was on (R26.2).
    /// Other workspaces are returned untouched.
    static func applying(to library: LayoutLibrary) -> LayoutLibrary {
        var out = library
        guard let i = out.templates.firstIndex(where: { $0.starter == LayoutLibrary.leaveAlone }) else { return out }
        // R26.2: off at launch, but the workspace that was on is the one the switch brings back.
        if let was = out.active, was.starter != LayoutLibrary.leaveAlone { out.lastRealID = was.id }
        out.activeID = out.templates[i].id
        return out
    }

    /// Share off (R23.8), keeping the last real kind it remembers; with no camera the share stays on, as on a
    /// fresh install (R23.5). R18.10: the camera starts on, whatever was saved. The camera piece is kept.
    static func applying(to values: MeetingSetup.Values, cameraAvailable: Bool) -> MeetingSetup.Values {
        var out = values
        out.cameraState = .everyoneAndMe
        out.share = SharePopoutRules.settingShared(!cameraAvailable, in: values.share)
        return out
    }
}
