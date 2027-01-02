//
//  RoomLayoutDoor.swift
//  Greenroom Rooms
//
//  The layout editor while it is up. The store owns one: `actions.editLayout` opens it, from the Recording panel
//  (in the room or in its own window) and from Room settings, and the room\u{2019}s window (`RoomsScreen`) shows the
//  page. The draft stays here while the page is put away for a question or the sharing bar. Also which place opened
//  it (`RoomLayoutPlace`), and "Reset layouts" (`RoomLayoutReset`).
//

import Combine
import Foundation

/// The questions and sheets on the screen now (`roomsAsks`). A key monitor under one passes its keys on.
@MainActor enum RoomAskingNow {
    static var up = 0
}

/// Where "Describe it" takes the saved layout. Two requests are not told apart by it.
struct RoomLayoutKeep: Equatable {
    let take: (RoomOwnLayout) -> Void
    func callAsFunction(_ layout: RoomOwnLayout) { take(layout) }
    static func == (_: RoomLayoutKeep, _: RoomLayoutKeep) -> Bool { true }
}

/// Where the editor was opened from.
enum RoomLayoutPlace: Equatable {
    case recording
    case audience
    /// "Participants see", One picture.
    case participants
    /// One of your own screens.
    case mine
}

extension RoomLayoutEditRequest {
    /// Opened for the audience screen: Code to ask can be added, and Save picks the layout for that screen.
    var forAudience: Bool { place == .audience }
    /// Opened for My display: only what it can show is offered, and Save puts the layout there.
    var forMine: Bool { place == .mine }
    /// Opened for One picture.
    var forPicture: Bool { place == .participants }

    func title(_ role: RoomLayoutRole) -> String {
        if forPicture && role == .everyone { return RoomLayoutRole.list.title }
        return forMine ? RoomMineLayouts.title(role) : role.title
    }

    /// What "Add" offers for the place. A recording takes every part it can hold.
    func addable(_ draft: RoomOwnLayout) -> [RoomLayoutRole] {
        let roles = draft.addable(secondCamera: secondCamera, audience: forAudience)
            // A picture can be brought from the editor, except for a room that is not made yet.
            .filter { $0 != .picture || keep == nil || !pictures.isEmpty }
            .filter { !forMine || RoomMineLayouts.roles.contains($0) }
        guard forPicture else { return roles }
        return RoomPictureLayout.roles.filter(roles.contains)
    }

    /// The editor for a room that is not made yet, or not saved yet: sample tiles, Save calls `keep`, nothing is
    /// written to any room. `room` is nobody\u{2019}s.
    static func forBuilder(_ ask: RoomLayoutAsk, own: [RoomOwnLayout], secondCamera: Bool,
                           pictures: [RoomPictureItem], keep: @escaping (RoomOwnLayout) -> Void) -> RoomLayoutEditRequest {
        var request = make(ask, room: UUID(), own: own, screen: true, others: 1, place: .recording,
                           secondCamera: secondCamera, pictures: pictures)
        request.keep = RoomLayoutKeep(take: keep)
        return request
    }

    /// What the editor\u{2019}s changes count as while not saved.
    var unsavedPlace: RoomUnsaved { keep == nil ? .layout : .builderLayout }
}

/// What stands under every screen\u{2019}s layouts, the same in every place and in this order (day 31).
enum RoomLayoutFootPress: CaseIterable {
    case make, edit, reset

    var title: String {
        switch self {
        case .make: return RoomOwnRules.make
        case .edit: return RoomDisplaysRules.editLayout
        case .reset: return RoomLayoutReset.title
        }
    }

    /// `edit`: the chosen layout has something to edit. `reset`: there is something to reset (`RoomLayoutReset`).
    static func offered(edit: Bool, reset: Bool) -> [RoomLayoutFootPress] {
        allCases.filter { $0 == .make || ($0 == .edit && edit) || ($0 == .reset && reset) }
    }

    /// The right click\u{2019}s rows that "Edit layout" does the same as: an own layout is edited, a ready-made one opens
    /// as a copy.
    static let ownEdit = "Edit"
    static func edits(_ row: String) -> Bool { row == ownEdit || row == RoomRecordingViewRules.editCopy }
}

extension RoomLayoutEditRequest {
    /// Before Save keeps the changes: a live screen that shows the layout now keeps it as it was until it is taken.
    func holdScreens(_ actions: RoomActions, settings: Bool) {
        guard !isNew, !settings else { return }
        actions.audience.keepLayout(layout)
        actions.keepRecordingLayout(layout)
    }

    /// Save: the layout goes on the screen the editor was opened for, new or changed. `settings`: Room settings of a
    /// room that is not the open one.
    func put(_ made: RoomOwnLayout, _ actions: RoomActions, settings: Bool) {
        switch place {
        case .participants:
            (settings ? actions.setup.pictureLayout : actions.choosePictureLayout)(RoomPictureLayout.word(own: made.id))
        case .mine:
            let pieces = RoomMineLayouts.pieces(made)
            if let screen { actions.audience.editScreen(.layout(screen, pieces, own: made.id)) }
            else { (fromSettings ? actions.setup.pieces : actions.audience.pieces)(pieces, made.id) }
        case .audience:
            // A screen that is live gets it in Next; any other takes it at once.
            if settings { actions.setup.audienceLayout(.own(made.id)) } else { actions.audience.stage(.own(made.id)) }
        case .recording:
            if settings { actions.setup.layout(made.mode) } else { actions.stageRecordingLayout(made.mode) }
        }
        // "Saved: \u{2026}" with its one button for the other side, over the room it is about.
        if isNew && !settings && (place == .recording || place == .audience) {
            actions.audience.savedLayout(made, place == .audience)
        }
    }
}

/// "Reset layouts" (day 31): every screen back to the layouts a new room has (`RoomSetup()`, the one owner of that),
/// and every layout of the room\u{2019}s own deleted. Said as the changes every other press makes, so the web\u{2019}s card follows.
/// Recordings, names, displays and anything that is not a layout stay.
enum RoomLayoutReset {
    static let title = "Reset layouts"
    static let question = "Reset layouts?"
    static let standard = "Recording, the audience screen and your displays go back to the standard layouts."
    static let atOnce = "The recording changes at once."
    static let done = "Layouts are reset"

    static func deletes(_ count: Int) -> String? {
        count == 0 ? nil : count == 1 ? "Your own layout is deleted." : "Your \(count) own layouts are deleted."
    }

    /// The screens first, then the deletions. Empty where everything is already as in a new room.
    static func changes(_ setup: RoomSetup) -> [RoomChange] {
        let new = RoomSetup(), standard = new.myScreens[0]
        var out: [RoomChange] = []
        if setup.separateRecording != new.separateRecording { out.append(.separateRecording(new.separateRecording)) }
        if setup.recordingLayout != new.recordingLayout { out.append(.recordingLayout(new.recordingLayout)) }
        if setup.alwaysIncludeMe != new.alwaysIncludeMe { out.append(.includeMe(new.alwaysIncludeMe)) }
        if setup.audience.layout != new.audience.layout { out.append(.audienceLayout(new.audience.layout)) }
        if setup.onePicture != new.onePicture { out.append(.onePicture(new.onePicture)) }
        if setup.pictureLayout != new.pictureLayout { out.append(.pictureLayout(new.pictureLayout)) }
        // Your screens\u{2019} names and displays stay.
        let screens = setup.myScreens.map { screen -> RoomMyScreen in
            guard !RoomScreenRoles.same(screen, standard.pieces, standard.own) else { return screen }
            var out = screen
            (out.pieces, out.own) = (standard.pieces, standard.own)
            return out
        }
        if screens != setup.myScreens { out.append(.myScreens(screens)) }
        return out + setup.ownLayouts.map { .deleteLayout($0.id) }
    }

    /// Whether there is anything to see go: a screen that differs, or a layout of the room\u{2019}s own. A choice kept for
    /// when recording or One picture is turned on again shows nowhere.
    static func shows(_ setup: RoomSetup) -> Bool {
        let new = RoomSetup()
        if !setup.ownLayouts.isEmpty || setup.separateRecording != new.separateRecording || setup.onePicture != new.onePicture {
            return true
        }
        return changes(setup).contains {
            switch $0.kind {
            case .audienceLayout, .myScreens: return true
            default: return false
            }
        }
    }

    static func question(_ setup: RoomSetup, recordingNow: Bool) -> RoomDeleteQuestion {
        let text = [standard, deletes(setup.ownLayouts.count), recordingNow ? atOnce : nil]
        return RoomDeleteQuestion(title: question, text: text.compactMap { $0 }.joined(separator: " "), button: title)
    }
}

extension RoomActions {
    /// The "Reset layouts" link\u{2019}s press. Nil, and no link: nothing to reset, or an editor is up, whose layout would
    /// go from under it. `kept`: Room settings of a room that is not the open one.
    func layoutReset(_ room: RoomSetup?, kept: Bool = false) -> (() -> Void)? {
        guard editedLayout() == nil, RoomLayoutReset.shows(room ?? RoomSetup()) else { return nil }
        let press = kept ? setup.resetLayouts : resetLayouts
        return { if editedLayout() == nil { press() } }
    }
}

@MainActor final class RoomLayoutEditorModel: ObservableObject {
    let request: RoomLayoutEditRequest
    @Published var editing: RoomLayoutEditing
    /// "Discard changes?" is up.
    @Published var asking = false
    /// Presses of "Tidy up": with Reduce Motion the canvas fades from one to the next.
    @Published var tidies = 0
    /// The shapes of the pictures arriving now, read as `refresh` is asked; `arriving` is set by the live room.
    @Published var shapes = RoomSourceShapes()
    /// The room\u{2019}s pictures now: as asked with, and after each one brought here.
    @Published var pictures: [RoomPictureItem]
    /// Why the last picture brought was not kept.
    @Published var pictureNote: String?

    func took(_ brought: RoomPictureBrought) {
        pictures = brought.pictures
        pictureNote = brought.words
        guard let picture = brought.pictures.first(where: { $0.id == brought.id }) else { return }
        use(picture)
    }

    /// The picture part shows this one; with none yet, one is added.
    func use(_ picture: RoomPictureItem) {
        let key = RoomPictureRules.key(picture.id)
        shapes.pictures[key] = RoomPictureStore.shape(of: picture.url)
        editing.usePicture(key)
    }

    var arriving: () -> RoomSourceShapes = { RoomSourceShapes() }

    func refresh() {
        let now = shapes.keeping(arriving())
        if now != shapes { shapes = now }
    }

    /// The shape of the chosen part\u{2019}s picture.
    var ownShape: Double? { editing.part.flatMap(shape(of:)) }

    /// A panel of yours has no shape of its own to go back to.
    func shape(of part: RoomLayoutPart) -> Double? {
        RoomPartShape.isTall(part.known, mine: request.forMine) ? nil : shapes.shape(of: part)
    }

    init(_ request: RoomLayoutEditRequest) {
        self.request = request
        editing = RoomLayoutEditing(request.layout, mine: request.forMine)
        pictures = request.pictures
    }

    /// The editor\u{2019}s keys are its own only while nothing is over it.
    func takesKeys(menuOpen: Bool) -> Bool { !asking && !menuOpen && RoomAskingNow.up == 0 }
}

extension RoomLayoutEditing {
    /// A layout has one picture part: it keeps its place and shows this one.
    mutating func usePicture(_ key: String) {
        guard let part = draft.parts.first(where: { $0.known == .picture }) else { return add(.picture, picture: key) }
        choose(part.id)
        change { $0.picture = key }
    }
}

@MainActor final class RoomLayoutDoor: ObservableObject {
    @Published private(set) var editor: RoomLayoutEditorModel?
    /// Counted up by every press that asks for it: the host brings its window forward and unfolds the room.
    @Published private(set) var asks = 0

    /// One at a time: asked again while it is up, the one there stays, and comes forward.
    func open(_ request: RoomLayoutEditRequest) {
        if editor == nil { editor = RoomLayoutEditorModel(request) }
        asks += 1
    }

    func close() { editor = nil }

    /// "Describe it" was left: its editor goes with it. A room\u{2019}s own editor stays.
    func leaveBuilder() {
        if editor?.request.keep != nil { close() }
    }
}
