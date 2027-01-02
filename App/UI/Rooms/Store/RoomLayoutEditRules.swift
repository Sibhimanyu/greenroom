//
//  RoomLayoutEditRules.swift
//  Greenroom Rooms
//
//  The layout editor's state and the pointer's and keys' rules (plans/rooms/briefs/day-26-own-layouts.md): what
//  was pressed, where a drag or a corner takes a part (with `ShotEditorRules` and its guides), undo and redo, the
//  keys' moving, sizing and stepping through parts, and where a part is in words. Places are shares of the picture. Pure: the tests compile this file as it is.
//

import CoreGraphics
import Foundation

/// Why the editor was asked for.
enum RoomLayoutAsk: Equatable {
    /// "Make your own": a copy of the layout in use.
    case make(RoomRecordingMode)
    /// "Edit a copy" of a ready-made one, with its name.
    case copy(RoomRecordingMode, String)
    /// The same two for the audience screen, from a set of its parts; the name is the ready-made one copied.
    case audience(Set<RoomAudiencePart>, String? = nil)
    case edit(RoomOwnLayout)
    /// For One picture: a copy of the layout in use there (nil: it shows the recording\u{2019}s).
    case picture(String?)
}

/// One opening of the editor: the layout it starts from and what there is to add.
struct RoomLayoutEditRequest: Equatable {
    var room: UUID
    var layout: RoomOwnLayout
    var isNew: Bool
    /// Asked from Room settings: its presses are used unless the room is open.
    var fromSettings = false
    /// Which place opened it (never read off the layout): its title, what can be added and what Save does.
    var place: RoomLayoutPlace
    /// Asked for one screen of yours (`RoomMyScreen.id`): Save gives it the layout. Nil: the first one\u{2019}s.
    var screen: String? = nil
    /// Asked about one display: its name, for the title.
    var display: String? = nil
    /// The shape (width over height) of the screen it is for, where that is known. A recording\u{2019}s layout takes no
    /// notice of it.
    var shape: CGFloat = 16.0 / 9
    var secondCamera = false
    var pictures: [RoomPictureItem] = []
    /// A layout that was not on, changed while the recording runs: Save keeps it and leaves the recording as it is.
    var staysOff = false
    /// Set by `forBuilder`: Save hands the layout here, and no room is written.
    var keep: RoomLayoutKeep? = nil

    /// The shape of the editor\u{2019}s canvas and of everything on it.
    var canvasShape: CGFloat { (forAudience || forMine) && shape > 0 ? shape : 16.0 / 9 }

    /// The draft as the engine is to draw it.
    func drawn(_ draft: RoomOwnLayout) -> RoomOwnLayout {
        var out = draft
        out.canvasShape = forAudience ? Double(canvasShape) : nil
        return out
    }

    /// An audience layout of the open room, asked for while its screen is on, takes that screen\u{2019}s shape.
    func shaped(_ screen: CGFloat?, openRoom: UUID?) -> RoomLayoutEditRequest {
        guard forAudience, room == openRoom, let screen else { return self }
        var out = self
        out.shape = screen
        return out
    }

    /// `screen` and `others`: what is here now, which a copy of a ready-made layout is made of. `picture`: the id of
    /// the picture that is up (nil: the first).
    static func make(_ ask: RoomLayoutAsk, room: UUID, own: [RoomOwnLayout], screen: Bool, others: Int,
                     place: RoomLayoutPlace, fromSettings: Bool = false, secondCamera: Bool = false,
                     pictures: [RoomPictureItem] = [], picture: String? = nil,
                     shape: CGFloat = 16.0 / 9) -> RoomLayoutEditRequest {
        var layout: RoomOwnLayout
        var isNew = true
        func fresh(_ name: String, _ mode: RoomRecordingMode) -> RoomOwnLayout {
            var made = RoomOwnLayout(name: name, parts: RoomStageLook.startingParts(of: mode, screen: screen, others: others, own: own))
            made.name = RoomOwnRules.name(RoomOwnRules.suggested(made) ?? name, in: own)
            if case .own(let id) = mode { made.ground = own.first { $0.id == id }?.ground }
            return made
        }
        switch ask {
        case .make(let mode): layout = fresh(RoomOwnRules.newName, mode)
        case .copy(let mode, let title): layout = fresh("\(title) copy", mode)
        case .edit(let kept): (layout, isNew) = (kept, false)
        case .picture(let word):
            let from = RoomPictureLayout.layout(word, own: own) ?? RoomPictureLayout.Preset.beside.layout
            var made = RoomOwnLayout(name: RoomOwnRules.name("\(from.name) copy", in: own), parts: from.parts)
            made.ground = from.ground
            layout = made
        case .audience(let parts, let title):
            let wanted: Set<RoomAudiencePart> = parts.isEmpty ? [.sharedScreen] : parts
            let up = pictures.first { $0.id == picture } ?? pictures.first
            // A picture that is up keeps its own shape, and the parts are placed round it as the screen places them.
            let its = wanted.contains(.picture) && !wanted.contains(.sharedScreen)
                ? up.flatMap { RoomPictureStore.shape(of: $0.url) } : nil
            // A copy for the screen keeps the code to ask; a recording cannot hold it.
            var made = RoomAudienceLayouts.asLayout(wanted, picture: up.map { RoomPictureRules.key($0.id) },
                                                    aspect: CGFloat(its ?? 16.0 / 9),
                                                    page: RoomStageLook.page(shape: Double(shape)), code: place == .audience)
            made.id = UUID().uuidString
            made.name = title.map { "\($0) copy" } ?? RoomOwnRules.suggested(made) ?? RoomOwnRules.newName
            made.name = RoomOwnRules.name(made.name, in: own)
            layout = made
        }
        // One made from Participants see is listed there. One that was kept has its own mark, whoever edits it.
        if isNew && place == .participants { layout.forPicture = true }
        return RoomLayoutEditRequest(room: room, layout: layout, isNew: isNew, fromSettings: fromSettings,
                                     place: place, shape: shape, secondCamera: secondCamera, pictures: pictures)
    }
}

enum RoomLayoutCorner: CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight

    var handle: ShotHandle {
        switch self {
        case .topLeft: return .topLeft
        case .topRight: return .topRight
        case .bottomLeft: return .bottomLeft
        case .bottomRight: return .bottomRight
        }
    }

    func point(of rect: CGRect) -> CGPoint {
        CGPoint(x: self == .topLeft || self == .bottomLeft ? rect.minX : rect.maxX,
                y: self == .topLeft || self == .topRight ? rect.minY : rect.maxY)
    }
}

enum RoomLayoutKey: Equatable {
    case move(dx: Int, dy: Int), resize(dx: Int, dy: Int), next, previous, remove, undo, redo, cancel, tidy

    /// The Mac's key codes. Arrows move; with Shift they size: right and down grow.
    static func of(code: UInt16, command: Bool, shift: Bool) -> RoomLayoutKey? {
        if command { return code == 6 ? (shift ? .redo : .undo) : nil }
        func arrow(_ dx: Int, _ dy: Int) -> RoomLayoutKey { shift ? .resize(dx: dx, dy: dy) : .move(dx: dx, dy: dy) }
        switch code {
        case 123: return arrow(-1, 0)
        case 124: return arrow(1, 0)
        case 125: return arrow(0, 1)
        case 126: return arrow(0, -1)
        case 48: return shift ? .previous : .next
        case 51, 117: return .remove
        case 53: return .cancel
        case 17: return shift ? nil : .tidy
        default: return nil
        }
    }
}

/// Where a part is and how big, said in words for VoiceOver.
enum RoomLayoutWords {
    private static let sizes: [(share: Double, words: String)] = [
        (0.75, "three quarters"), (0.66, "two thirds"), (0.5, "half"), (0.33, "a third"), (0.25, "a quarter"),
        (0.17, "a sixth"), (0.11, "a ninth"),
    ]

    static func place(_ rect: UnitRect) -> String {
        let area = rect.w * rect.h
        if area >= 0.94 { return "the whole picture" }
        let x = rect.x + rect.w / 2, y = rect.y + rect.h / 2
        let column = x < 0.4 ? "left" : x > 0.6 ? "right" : ""
        let row = y < 0.4 ? "top" : y > 0.6 ? "bottom" : ""
        let spot = [row, column].filter { !$0.isEmpty }.joined(separator: " ")
        let size = area < 0.08 ? "a small part"
            : sizes.min { abs(log($0.share / area)) < abs(log($1.share / area)) }!.words
        return "\(spot.isEmpty ? "middle" : spot), \(size) of the picture"
    }
}

/// The draft, what is chosen on it, and the steps behind and ahead.
struct RoomLayoutEditing: Equatable {
    static let kept = 100
    /// How near a line a drag sticks, in points of the canvas.
    static let snapPoints = 8.0
    /// How near a corner a press takes it, in points.
    static let cornerPoints: CGFloat = 12

    private(set) var draft: RoomOwnLayout {
        didSet { nameItself() }
    }
    /// Until a name is typed, the layout is named after what is in it.
    private var namesItself: Bool
    private var namedItselfBefore = false
    let original: RoomOwnLayout
    private(set) var chosen: String?
    private(set) var past: [RoomOwnLayout] = []
    private(set) var future: [RoomOwnLayout] = []
    /// Guides to draw, while a drag holds on to them.
    private(set) var guidesX: [Double] = []
    private(set) var guidesY: [Double] = []
    private(set) var drag: Drag?
    /// The name as it was when its field was taken, for one left empty.
    private(set) var nameBefore: String?

    /// One press of an arrow, a share of the picture; and of Bigger or Smaller.
    static let step = 1.0 / 50
    static let growth = 1.1

    struct Drag: Equatable {
        var id: String
        /// nil moves the whole part.
        var corner: RoomLayoutCorner?
        var start: UnitRect
        var before: RoomOwnLayout
        var moved = false
        /// The magnet has the corner at the picture's own shape.
        var held = false
    }
    /// Counted up as the magnet catches (the trackpad's tap), and as it catches or lets go (the short ease).
    private(set) var catches = 0
    private(set) var turns = 0

    private let mine: Bool

    init(_ layout: RoomOwnLayout, mine: Bool = false) {
        self.mine = mine
        draft = layout
        original = layout
        namesItself = !RoomOwnRules.isOwnWords(layout, mine: mine)
    }

    private mutating func nameItself() {
        guard namesItself, let name = RoomOwnRules.suggested(draft, mine: mine),
              name != RoomOwnRules.suggested(original, mine: mine) else {
            // As it was opened: its own name, with its number.
            if namesItself, draft.name != original.name { draft.name = original.name }
            return
        }
        if draft.name != name { draft.name = name }
    }

    var changed: Bool { draft != original }
    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }
    var part: RoomLayoutPart? { chosen.flatMap(draft.part) }
    var dragging: Bool { drag?.moved == true }
    /// Something to record. The name never stops Save: an emptied one comes back.
    var hasParts: Bool { draft.parts.contains { $0.known != nil } }

    /// One change that Undo takes back.
    private mutating func commit(_ change: (inout RoomOwnLayout) -> Void) {
        let before = draft
        change(&draft)
        remember(before)
    }

    private mutating func remember(_ before: RoomOwnLayout) {
        guard before != draft else { return }
        past.append(before)
        if past.count > Self.kept { past.removeFirst() }
        future = []
    }

    mutating func choose(_ id: String?) { chosen = id.flatMap { draft.part($0)?.id } }

    /// The parts as the row under the canvas lists them: the one on top first, only those this build draws.
    var listed: [RoomLayoutPart] { draft.parts.reversed().filter { $0.known != nil } }

    /// A part's chip was pressed: chooses it; the chosen one lets go.
    mutating func pick(_ id: String) { choose(chosen == id ? nil : id) }

    mutating func add(_ role: RoomLayoutRole, picture: String? = nil) {
        var made: String?
        let mine = mine
        commit { layout in
            made = layout.add(role, picture: picture)
            // A panel of yours arrives as a column.
            if let made, RoomPartShape.isTall(role, mine: mine) {
                layout.change(made) { $0.rect = UnitRect(x: 0.66, y: 0.04, w: 0.32, h: 0.92) }
            }
        }
        if let made { chosen = made }
    }

    /// The presses of "Tidy up" that follow each other (`RoomLayoutTidy`).
    private var tidying: RoomTidyRound?
    /// A press since the last other change: the button says "Try another".
    var tidied: Bool { tidying?.answers.contains { RoomLayoutTidy.same($0, draft.parts) } == true }

    mutating func tidy(_ shapes: RoomSourceShapes, canvasShape: CGFloat) {
        guard drag == nil, let next = RoomLayoutTidy.press(draft.parts, round: tidying, shapes: shapes,
                                                           canvasShape: canvasShape, mine: mine) else { return }
        tidying = next.round
        commit { $0.parts = next.parts }
    }

    mutating func remove() {
        guard let chosen else { return }
        var next: String?
        commit { next = $0.remove(chosen) }
        self.chosen = next
    }

    mutating func change(_ change: (inout RoomLayoutPart) -> Void) {
        guard let chosen else { return }
        commit { $0.change(chosen, change) }
    }

    /// The colour behind everything.
    mutating func paint(_ ground: RoomGround) {
        commit { $0.ground = ground.word }
    }

    /// Up (1) or down (-1).
    mutating func order(_ step: Int) {
        guard let chosen else { return }
        commit { $0.move(chosen, by: step) }
    }

    func canOrder(_ step: Int) -> Bool {
        guard let at = draft.parts.firstIndex(where: { $0.id == chosen }) else { return false }
        return draft.parts.indices.contains(at + step)
    }

    /// Tab (1) and Shift-Tab (-1): the next part, round and round.
    mutating func step(_ by: Int) {
        let ids = draft.parts.filter { $0.known != nil }.map(\.id)
        guard !ids.isEmpty else { return }
        guard let at = ids.firstIndex(where: { $0 == chosen }) else { chosen = by > 0 ? ids.first : ids.last; return }
        chosen = ids[(at + by + ids.count) % ids.count]
    }

    mutating func nudge(dx: Int, dy: Int) {
        change { $0.rect = ShotEditorRules.nudged($0.rect, dx: dx, dy: dy, big: false) }
    }

    /// Wider or narrower (`dx`), taller or shorter (`dy`). It grows right and down, or the other way at an edge;
    /// never under the smallest part or over the picture.
    mutating func resize(dx: Int, dy: Int) {
        change {
            var r = $0.rect
            r.w = min(max(r.w + Double(dx) * Self.step, ShotBox.minimum), 1)
            r.h = min(max(r.h + Double(dy) * Self.step, ShotBox.minimum), 1)
            r.x = max(min(r.x, 1 - r.w), 0)
            r.y = max(min(r.y, 1 - r.h), 0)
            $0.rect = r
        }
    }

    /// Both sides together, about the middle, so the shape stays.
    mutating func scale(bigger: Bool) {
        change {
            var r = $0.rect
            let wanted = bigger ? Self.growth : 1 / Self.growth
            let most = min(1 / r.w, 1 / r.h), least = max(ShotBox.minimum / r.w, ShotBox.minimum / r.h)
            let by = min(max(wanted, min(least, 1)), max(most, 1))
            let w = r.w * by, h = r.h * by
            r.x = max(min(r.x + (r.w - w) / 2, 1 - w), 0)
            r.y = max(min(r.y + (r.h - h) / 2, 1 - h), 0)
            r.w = w
            r.h = h
            $0.rect = r
        }
    }

    /// The name is typed, not stepped through: Undo leaves it.
    mutating func rename(_ name: String) {
        // The field says its words back when it is only entered.
        guard name != draft.name else { return }
        namesItself = false
        draft.name = name
    }

    mutating func beginNaming() {
        nameBefore = draft.name
        namedItselfBefore = namesItself
    }

    mutating func endNaming() {
        if draft.name.trimmingCharacters(in: .whitespaces).isEmpty {
            // Left empty: the name it had, still following the parts if it did.
            draft.name = nameBefore ?? original.name
            namesItself = namedItselfBefore
        }
        nameBefore = nil
    }

    mutating func undo() {
        guard drag == nil, var last = past.popLast() else { return }
        future.append(draft)
        last.name = draft.name
        draft = last
        choose(chosen)
    }

    mutating func redo() {
        guard drag == nil, var next = future.popLast() else { return }
        past.append(draft)
        next.name = draft.name
        draft = next
        choose(chosen)
    }

    // MARK: The pointer

    /// A part of a page of `shape` as shares of the 16:9 program with the same size in pixels, for what draws on the
    /// program\u{2019}s size (the examples with no room open).
    static func onProgram(_ part: RoomLayoutPart, shape: CGFloat) -> RoomLayoutPart {
        let page = RoomStageLook.page(shape: Double(shape)), program = DirectorRules.programSize
        guard page != program else { return part }
        var out = part
        out.rect = UnitRect(x: 0, y: 0, w: part.rect.w * page.width / program.width, h: part.rect.h * page.height / program.height)
        return out
    }

    static func frame(_ rect: UnitRect, in canvas: CGSize) -> CGRect {
        CGRect(x: rect.x * canvas.width, y: rect.y * canvas.height, width: rect.w * canvas.width, height: rect.h * canvas.height)
    }

    /// What is under the pointer: a corner of the chosen part first, else the part on top.
    func hit(_ point: CGPoint, in canvas: CGSize) -> (id: String, corner: RoomLayoutCorner?)? {
        if let part {
            let frame = Self.frame(part.rect, in: canvas)
            let near = RoomLayoutCorner.allCases
                .map { ($0, hypot($0.point(of: frame).x - point.x, $0.point(of: frame).y - point.y)) }
                .min { $0.1 < $1.1 }
            if let near, near.1 <= Self.cornerPoints { return (part.id, near.0) }
        }
        let top = draft.parts.last { $0.known != nil && Self.frame($0.rect, in: canvas).contains(point) }
        return top.map { ($0.id, nil) }
    }

    /// A press: chooses what is under it, and is ready to drag it.
    mutating func press(_ point: CGPoint, in canvas: CGSize) {
        guides([], [])
        guard let hit = hit(point, in: canvas), let found = draft.part(hit.id) else {
            chosen = nil
            drag = nil
            return
        }
        chosen = found.id
        drag = Drag(id: found.id, corner: hit.corner, start: found.rect, before: draft)
    }

    /// The pointer has gone `by` points since the press. `snap` off (Option) moves freely, with no guides.
    /// A corner catches at `own`, the shape of the part's picture; `keep` (Shift) holds the shape it had.
    mutating func drag(by: CGSize, in canvas: CGSize, snap: Bool, own: Double? = nil, keep: Bool = false) {
        guard var drag, canvas.width > 0, canvas.height > 0 else { return }
        // A press that only trembles is a press.
        guard drag.moved || abs(by.width) > 2 || abs(by.height) > 2 else { return }
        let shape = canvas.width / canvas.height
        // One already in its picture\u{2019}s shape is held from the start: no catch, no tap.
        if !drag.moved { drag.held = snap && own.map { RoomLayoutShape.matches(drag.start, $0, canvasShape: shape) } == true }
        drag.moved = true
        self.drag = drag
        let delta = CGPoint(x: by.width / canvas.width, y: by.height / canvas.height)
        let threshold = snap ? Self.snapPoints / Double(canvas.width) : -1
        let others = draft.neighbours(of: drag.id)
        var made: ShotEditorRules.Snap
        if let corner = drag.corner {
            let free = ShotEditorRules.snapResize(drag.start, handle: corner.handle, delta: delta, neighbours: others,
                                                  threshold: -1).rect
            var shaped: ShotEditorRules.Snap?
            let wanted = keep ? RoomLayoutShape.ofBox(drag.start, canvasShape: shape) : snap ? own : nil
            if let wanted, keep || RoomLayoutShape.distance(corner, start: drag.start, free: free, shape: wanted, in: canvas)
                <= (drag.held ? RoomLayoutShape.letGoPoints : RoomLayoutShape.catchPoints) {
                shaped = RoomLayoutShape.shaped(corner, start: drag.start, free: free, shape: wanted, in: canvas,
                                                neighbours: others, threshold: snap ? Self.snapPoints : -1)
            }
            let held = !keep && shaped != nil
            if held != drag.held {
                if held { catches += 1 }
                if snap && !keep { turns += 1 }
                self.drag?.held = held
            }
            made = shaped ?? ShotEditorRules.snapResize(drag.start, handle: corner.handle, delta: delta, neighbours: others,
                                                        threshold: threshold)
        } else {
            made = ShotEditorRules.snapMove(drag.start, toOrigin: CGPoint(x: drag.start.x + delta.x, y: drag.start.y + delta.y),
                                            neighbours: others, threshold: threshold)
        }
        draft.change(drag.id) { $0.rect = made.rect }
        guides(made.guidesX, made.guidesY)
    }

    mutating func release() {
        if let drag, drag.moved { remember(drag.before) }
        drag = nil
        guides([], [])
    }

    private mutating func guides(_ x: [Double], _ y: [Double]) {
        guidesX = x
        guidesY = y
    }
}
