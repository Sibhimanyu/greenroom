//
//  ShotDesign.swift
//  Greenroom
//
//  A shot made in the shot editor (docs/specs/studio-recording.md, R33; GLOSSARY.md "shot design"): boxes on
//  a 16:9 canvas in unit coordinates, each naming a ROLE ("the active speaker", "my camera", "the shared
//  screen"), never a person, so the same shot works in any meeting. This file is the model, the library of
//  built-in and saved designs, and the rules that turn a design plus what is in the meeting right now into
//  the boxes to draw (empty roles drop out; with no picture left it is My stage). Foundation and CoreGraphics
//  only; the tests compile this file as it is. The drawing is `ShotDrawing`; the editor's own rules are
//  `ShotEditorRules`.
//

import CoreGraphics
import Foundation

// MARK: The model

/// R33.1: what a box shows. A role is filled by whoever has it at the moment.
enum ShotRole: String, Codable, CaseIterable, Equatable {
    /// R49.2: "My camera": the one camera picture built in the camera settings (one camera, two, or auto-switch, with
    /// its look). Designs saved with "me", "camera1" or "camera2" decode to it (`ShotDesign` then drops the extra box).
    case myCamera
    case activeSpeaker, secondSpeaker, sharer, share, myScreen, everyoneGrid, chat, reactions
    /// R61.1: Record mode's own pieces. Each draws ONE camera with its look, never the two-camera picture; they are made by
    /// `RecordArrangementRules`, never offered in the scene editor. (New raw values: the legacy "camera1"/"camera2" names
    /// still decode to My camera.)
    case mainCamera, secondCamera

    /// R49.2: the names the camera roles had before there was one camera picture.
    static let legacyCameraNames: Set<String> = ["me", "camera1", "camera2"]

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let role = ShotRole(rawValue: Self.legacyCameraNames.contains(raw) ? "myCamera" : raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown shot role \(raw)"))
        }
        self = role
    }

    var title: String {
        switch self {
        case .myCamera: return "My camera"
        case .activeSpeaker: return "Active speaker"
        case .secondSpeaker: return "Second speaker"
        case .sharer: return "Sharer's camera"
        case .share: return "Shared screen"
        case .myScreen: return "Me"
        case .everyoneGrid: return "Everyone"
        case .chat: return "Chat"
        case .reactions: return "Reactions"
        case .mainCamera: return "Camera 1"
        case .secondCamera: return "Camera 2"
        }
    }

    /// One plain line for the role menu and the inspector.
    var detail: String {
        switch self {
        case .myCamera: return "Your camera picture, as set in Settings > Devices."
        case .activeSpeaker: return "Whoever is speaking now."
        case .secondSpeaker: return "The last other person who spoke."
        case .sharer: return "The camera of whoever is sharing."
        case .share: return "The shared screen, yours or theirs."
        case .myScreen: return "Me: your own screen and camera, with you in the corner while you share."
        case .everyoneGrid: return "Everyone with a camera on, as a grid."
        case .chat: return "The chat, in a window."
        case .reactions: return "Reactions floating up."
        case .mainCamera: return "Your first camera, with its look."
        case .secondCamera: return "Your second camera."
        }
    }

    /// R36.3: a role that has something to show with no meeting (the people, the share and the overlays need one).
    var existsWithoutMeeting: Bool { self == .myCamera || self == .myScreen || isRecordPiece }

    /// R61.1: a piece of a Record take (made by `RecordArrangementRules`, not offered in the scene editor).
    var isRecordPiece: Bool { self == .mainCamera || self == .secondCamera }

    /// The roles the scene editor offers.
    static var editable: [ShotRole] { allCases.filter { !$0.isRecordPiece && $0 != .reactions } }

    /// R139: a box of this role already shows you, so the scene's Everyone box leaves you out.
    var showsYou: Bool { self == .myCamera || self == .mainCamera || self == .secondCamera || self == .myScreen }

    /// Chat and reactions are drawn on top; they are not pictures and never keep a shot from falling back to My stage.
    var isOverlay: Bool { self == .chat || self == .reactions }

    /// What a new box of the role starts as: a screen is shown whole, a face fills its box.
    var defaultFit: ShotFit { self == .share || self == .myScreen ? .fit : .fill }
}

enum ShotFit: String, Codable, Equatable, CaseIterable {
    /// The picture covers the box, cropped to it.
    case fill
    /// The whole picture shows inside the box.
    case fit

    var title: String { self == .fill ? "Fill" : "Fit" }
}

/// R33.1: the canvas colours: DESIGN.md neutrals only (`--ink`, `--body`, `--bg-soft`).
enum ShotColour: String, Codable, Equatable, CaseIterable {
    case ink, body, soft

    var title: String {
        switch self {
        case .ink: return "Ink"
        case .body: return "Slate"
        case .soft: return "Soft"
        }
    }

    /// 0...1 sRGB.
    var rgb: (red: Double, green: Double, blue: Double) {
        switch self {
        case .ink: return (16.0 / 255, 24.0 / 255, 40.0 / 255)
        case .body: return (71.0 / 255, 84.0 / 255, 103.0 / 255)
        case .soft: return (249.0 / 255, 250.0 / 255, 251.0 / 255)
        }
    }
}

/// R33.1: behind the boxes: a colour, or a blurred copy of the share (the colour when nothing is shared).
struct ShotBackground: Codable, Equatable {
    enum Kind: String, Codable, Equatable, CaseIterable {
        case colour, blurOfShare
        var title: String { self == .colour ? "Colour" : "Blurred share" }
    }
    var kind: Kind = .colour
    var colour: ShotColour = .ink
}

/// How one picture is cut to its box when a person chose it by hand in the editor (docs/specs/editor-layers.md "Layers are free").
/// nil on a box: the standard look of the shot (`ShotStandard`) and, for a camera, the recorded camera shape.
enum LayerShape: String, Codable, CaseIterable, Equatable {
    case rectangle, rounded, circle, cutout

    var title: String {
        switch self {
        case .rectangle: return "Rectangle"
        case .rounded: return "Rounded"
        case .circle: return "Circle"
        case .cutout: return "Cutout"
        }
    }

    init(_ camera: RecordingCameraShape) {
        switch camera {
        case .rounded: self = .rounded
        case .circle: self = .circle
        case .cutout: self = .cutout
        }
    }
}

struct ShotBox: Codable, Equatable, Identifiable {
    var id: String
    var role: ShotRole
    /// 0...1 of the canvas, origin top-left.
    var rect: UnitRect
    /// 0 (square) to 1 (as round as the box allows), of half the shorter side.
    var radius: Double = 0
    var border = false
    var fit: ShotFit
    /// The person's name on a small plate at the box's foot.
    var nameChip = false
    /// The shape a person chose for this picture (the editor's layers); nil: the standard look.
    var layerShape: LayerShape?

    init(id: String = UUID().uuidString, role: ShotRole, rect: UnitRect, radius: Double = 0, border: Bool = false,
         fit: ShotFit? = nil, nameChip: Bool = false, layerShape: LayerShape? = nil) {
        self.layerShape = layerShape
        self.id = id
        self.role = role
        self.rect = rect
        self.radius = radius
        self.border = border
        self.fit = fit ?? role.defaultFit
        self.nameChip = nameChip
    }

    /// The smallest a box may be, as a fraction of the canvas (about 115 x 65 px of the 1920 x 1080 program).
    static let minimum = 0.06

    /// R33 (trivial states): on the canvas and at least the minimum size, whatever the saved numbers say.
    var clamped: ShotBox {
        var b = self
        let w = min(max(rect.w.isFinite ? rect.w : Self.minimum, Self.minimum), 1)
        let h = min(max(rect.h.isFinite ? rect.h : Self.minimum, Self.minimum), 1)
        let x = min(max(rect.x.isFinite ? rect.x : 0, 0), 1 - w)
        let y = min(max(rect.y.isFinite ? rect.y : 0, 0), 1 - h)
        b.rect = UnitRect(x: x, y: y, w: w, h: h)
        b.radius = min(max(radius.isFinite ? radius : 0, 0), 1)
        return b
    }
}

struct ShotDesign: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    /// Back to front: later boxes draw over earlier ones (the z-order).
    var boxes: [ShotBox]
    var background = ShotBackground()
    /// A built-in: it can be edited (the edit is saved as a copy that replaces it) but not deleted.
    var locked = false

    init(id: String = "custom-" + UUID().uuidString, name: String, boxes: [ShotBox] = [],
         background: ShotBackground = ShotBackground(), locked: Bool = false) {
        self.id = id
        self.name = name
        self.boxes = boxes
        self.background = background
        self.locked = locked
    }

    /// R36.3: every picture box has a role that exists with no meeting (an overlay box is ignored: Record mode hides
    /// overlays), and there is at least one picture box.
    var isForRecordMode: Bool {
        let pictures = boxes.filter { !$0.role.isOverlay }
        return !pictures.isEmpty && pictures.allSatisfy { $0.role.existsWithoutMeeting }
    }

    /// R139: some box of this scene already shows you.
    var showsYou: Bool { boxes.contains { $0.role.showsYou } }

    /// R33 (trivial states): a design with no box cannot be saved; its hint says why.
    var canSave: Bool { !boxes.isEmpty && !name.trimmingCharacters(in: .whitespaces).isEmpty }
    static let emptyHint = "Add a box to make a scene. Use + to choose what it shows."
}

// MARK: Saved designs from before the camera picture (R49.2)

extension ShotDesign {
    private struct RawBoxRole: Decodable { var role: String }
    private enum Keys: String, CodingKey { case id, name, boxes, background, locked }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let boxes = try c.decode([ShotBox].self, forKey: .boxes)
        let raw = try c.decode([RawBoxRole].self, forKey: .boxes).map(\.role)
        self.init(id: try c.decode(String.self, forKey: .id), name: try c.decode(String.self, forKey: .name),
                  boxes: Self.withoutReactions(Self.migratedBoxes(boxes, rawRoles: raw)),
                  background: try c.decodeIfPresent(ShotBackground.self, forKey: .background) ?? ShotBackground(),
                  locked: try c.decodeIfPresent(Bool.self, forKey: .locked) ?? false)
    }

    /// R149.9: there is no Reactions box any more. A saved one is left out as the scene loads; nothing else moves, and a
    /// scene left with no box stays a scene (it draws Me). The role stays, so older takes and older builds still read it.
    static func withoutReactions(_ boxes: [ShotBox]) -> [ShotBox] { boxes.filter { $0.role != .reactions } }

    /// R49.2: the two camera roles became one "My camera". Main camera boxes become it; second-camera boxes are
    /// removed, except that a design with only second-camera boxes keeps its first one as My camera. Only one My
    /// camera box is kept. `rawRoles` are the role names as saved, in the same order as `boxes`.
    static func migratedBoxes(_ boxes: [ShotBox], rawRoles: [String]) -> [ShotBox] {
        guard rawRoles.count == boxes.count else { return boxes }
        let hasMain = rawRoles.contains { $0 != "camera2" && ShotRole.legacyCameraNames.union(["myCamera"]).contains($0) }
        var out: [ShotBox] = []
        var haveCamera = false
        for (box, raw) in zip(boxes, rawRoles) {
            if box.role == .myCamera {
                if raw == "camera2" && hasMain { continue }
                if haveCamera { continue }
                haveCamera = true
            }
            out.append(box)
        }
        return out
    }
}

// MARK: Chat and reactions in a scene (R149)

extension OverlaySettings {
    /// What this scene puts on the recording: its Chat box and the Reactions switch, by the one rule (`effective(regions:)`). For the
    /// words and marks that say so; the drawing has the resolved rectangles.
    func effective(in design: ShotDesign) -> OverlaySettings {
        func box(_ role: ShotRole) -> CGRect? { design.boxes.contains { $0.role == role } ? .zero : nil }
        return effective(regions: OverlayRegions(chat: box(.chat)))
    }
}

// MARK: Built-ins

enum ShotBuiltIns {
    static let activeSpeakerID = "activeSpeaker", everyoneID = "everyone", myStageID = "myStage"
    static let shareCameraID = "shareCamera", sideBySideID = "sideBySide"
    static let discussionID = "discussion"
    /// R146: built-ins with no tile made from people (as Share + camera and Side by side have): offered like your own scenes.
    static let ownTile: Set<String> = [discussionID]
    /// R49.2: the two-camera built-ins went with the second camera box; a saved copy of either is dropped on load.
    static let removedIDs: Set<String> = ["meAndCamera2", "camera2"]

    /// The three that keep keys 1, 2 and 3 and have their own tile (R30.5); an edit of one replaces that tile.
    static let pinned: [String] = [activeSpeakerID, everyoneID, myStageID]

    private static let full = UnitRect(x: 0, y: 0, w: 1, h: 1)

    /// R85: Side by side is two 16:9 boxes centred on the Ink (was two full-height halves, which blurred a 16:9 camera).
    private static let pair = ShotStandard.row(count: 2)

    static let all: [ShotDesign] = [
        ShotDesign(id: activeSpeakerID, name: "Active speaker",
                   boxes: [ShotBox(id: "activeSpeaker-1", role: .activeSpeaker, rect: full)], locked: true),
        ShotDesign(id: everyoneID, name: "Everyone",
                   boxes: [ShotBox(id: "everyone-1", role: .everyoneGrid, rect: full)], locked: true),
        ShotDesign(id: myStageID, name: "Me",
                   boxes: [ShotBox(id: "myStage-1", role: .myScreen, rect: full)], locked: true),
        ShotDesign(id: shareCameraID, name: "Share + camera",
                   boxes: [ShotBox(id: "shareCamera-1", role: .share, rect: full),
                           ShotBox(id: "shareCamera-2", role: .sharer,
                                   rect: ShotStandard.cornerCamera,
                                   radius: ShotStandard.radius, border: true, nameChip: true)], locked: true),
        ShotDesign(id: sideBySideID, name: "Side by side",
                   boxes: [ShotBox(id: "sideBySide-1", role: .activeSpeaker, rect: pair[0], radius: ShotStandard.radius, border: true, nameChip: true),
                           ShotBox(id: "sideBySide-2", role: .secondSpeaker, rect: pair[1], radius: ShotStandard.radius, border: true, nameChip: true)],
                   locked: true),
        // R146: the shared screen with the chat under it, and the two latest speakers beside them.
        ShotStandard.normalized(ShotDesign(id: discussionID, name: "Discussion", boxes: [
            ShotBox(id: "discussion-1", role: .share, rect: ShotStandard.discussion.screen),
            ShotBox(id: "discussion-2", role: .activeSpeaker, rect: ShotStandard.discussion.first),
            ShotBox(id: "discussion-3", role: .secondSpeaker, rect: ShotStandard.discussion.second),
            ShotBox(id: "discussion-4", role: .chat, rect: ShotStandard.discussion.under)], locked: true)),
    ]

    static func design(_ id: String) -> ShotDesign? { all.first { $0.id == id } }
    static func isBuiltIn(_ id: String) -> Bool { design(id) != nil }
}

// MARK: The library

/// R33.2: the built-in designs, with an edited copy replacing each built-in the owner changed, then the
/// custom shots in their saved order. `saved` is what is stored (Codable JSON in the settings file).
struct ShotLibrary: Equatable {
    var saved: [ShotDesign] = []
    /// R41.3: the saved order of the scenes (ids). Empty is the default order (built-ins, then custom in saved order),
    /// which is what every existing user has, so nothing migrates. Ids it does not name follow, in the default order.
    var order: [String] = []

    /// R38.1: the two built-ins were once called "Me + Camera 2" and "Camera 2". A built-in cannot be renamed, so a saved
    /// copy still carrying an old default name was never renamed by the owner: it takes the new name on load.
    static let legacyBuiltInNames: [String: String] = [ShotBuiltIns.myStageID: "My stage"]

    init(saved: [ShotDesign] = [], order: [String] = []) {
        self.order = order
        self.saved = saved.filter { !ShotBuiltIns.removedIDs.contains($0.id) }.map { d in
            var d = d
            if let old = Self.legacyBuiltInNames[d.id], d.name == old, let now = ShotBuiltIns.design(d.id)?.name { d.name = now }
            // R149.9: no Reactions box.
            d.boxes = ShotDesign.withoutReactions(d.boxes)
            // R48.3: a scene saved with its own colours, radii or borders comes out standard.
            return ShotStandard.normalized(d)
        }
    }

    /// The list the editor shows: every built-in (an edited copy where there is one), then the custom shots.
    var all: [ShotDesign] {
        let defaults = defaultOrder
        guard !order.isEmpty else { return defaults }
        var placed: [ShotDesign] = []
        for id in order { if let d = defaults.first(where: { $0.id == id }), !placed.contains(where: { $0.id == id }) { placed.append(d) } }
        return placed + defaults.filter { d in !placed.contains { $0.id == d.id } }
    }

    /// Built-ins (an edited copy where there is one), then the custom shots in saved order.
    private var defaultOrder: [ShotDesign] {
        let builtIns = ShotBuiltIns.all.map { b in saved.first { $0.id == b.id } ?? b }
        return builtIns + saved.filter { !ShotBuiltIns.isBuiltIn($0.id) }
    }

    /// R41.3: move a scene one place (-1 left, +1 right). False at an end or for an unknown id.
    @discardableResult
    mutating func move(_ id: String, by step: Int) -> Bool {
        var ids = all.map(\.id)
        guard let at = ids.firstIndex(of: id) else { return false }
        let to = at + step
        guard ids.indices.contains(to) else { return false }
        ids.swapAt(at, to)
        order = ids
        return true
    }

    func design(_ id: String) -> ShotDesign? { all.first { $0.id == id } }

    /// R33.2: this built-in has an edited copy ("Reset to default" undoes it).
    func isEdited(_ id: String) -> Bool { ShotBuiltIns.isBuiltIn(id) && saved.contains { $0.id == id } }
    func canDelete(_ id: String) -> Bool { !ShotBuiltIns.isBuiltIn(id) && saved.contains { $0.id == id } }
    func canReset(_ id: String) -> Bool { isEdited(id) }

    /// A saved design replaces the one with its id, or is added after the last custom shot. A built-in's id stays
    /// locked.
    mutating func save(_ design: ShotDesign) {
        var d = ShotStandard.normalized(design)
        d.locked = ShotBuiltIns.isBuiltIn(d.id)
        if let at = saved.firstIndex(where: { $0.id == d.id }) { saved[at] = d } else { saved.append(d) }
    }

    /// Custom shots only; a built-in cannot be deleted.
    @discardableResult
    mutating func delete(_ id: String) -> Bool {
        guard canDelete(id) else { return false }
        saved.removeAll { $0.id == id }
        order.removeAll { $0 == id }
        return true
    }

    /// Back to the built-in's own design.
    @discardableResult
    mutating func reset(_ id: String) -> Bool {
        guard isEdited(id) else { return false }
        saved.removeAll { $0.id == id }
        return true
    }

    /// A copy under a new id and name, never locked, saved after the last custom shot.
    @discardableResult
    mutating func duplicate(_ id: String) -> ShotDesign? {
        guard let source = design(id) else { return nil }
        var copy = source
        copy.id = "custom-" + UUID().uuidString
        copy.name = Self.copyName(of: source.name, existing: all.map(\.name))
        copy.locked = false
        copy.boxes = source.boxes.map { var b = $0; b.id = UUID().uuidString; return b }
        saved.append(copy)
        return copy
    }

    static func copyName(of name: String, existing: [String]) -> String {
        let base = name + " copy"
        guard existing.contains(base) else { return base }
        var n = 2
        while existing.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }

    // MARK: Which designs the Studio panel offers (R33.3)

    /// The designs that get a tile of their own after the three pinned ones, in order: Discussion (R146), the edited copies
    /// of the other built-ins, then the custom shots. A design that cannot resolve to anything new is dropped by the tile
    /// rules (R32.2 applies to them too).
    var panelDesigns: [ShotDesign] {
        all.filter { d in
            !ShotBuiltIns.pinned.contains(d.id) && (!ShotBuiltIns.isBuiltIn(d.id) || isEdited(d.id) || ShotBuiltIns.ownTile.contains(d.id))
        }
    }

    /// R33.6: the scene the Studio panel's "Edit shots..." link selects in the editor: the scene on air (every shot is a design,
    /// R73).
    static func editorSelection(for live: Shot) -> String { live.design.id }

    /// R33.5: the card shows "Live on the recording" when the program is on this scene, cast or not.
    static func isLive(_ id: String, live: Shot) -> Bool { live.design.id == id }
}

// MARK: Resolving a design for the moment

/// One box that has something to show right now, in program space (1920 x 1080, top-left origin).
struct ResolvedBox: Equatable {
    let id: String
    let role: ShotRole
    /// What fills it: one source, or several for the Everyone grid; empty for Chat and Reactions.
    let sources: [ProgramSource]
    var rect: CGRect
    var radius: Double
    let border: Bool
    let fit: ShotFit
    let nameChip: Bool
    var layerShape: LayerShape? = nil
    /// A room\u{2019}s look: how many more people there are than have a tile, and a tile coming or going.
    var more = 0
    var opacity = 1.0
    /// While a room\u{2019}s tile moves: the size it is drawn at (where it is going), scaled into `rect`, so its name keeps
    /// its size and nothing is made again each frame.
    var sizedAs: CGSize? = nil
    /// A room\u{2019}s green edge round whoever is talking, 0 to 1. Drawn live; a take\u{2019}s layout does not keep it.
    var edge = 0.0
    /// A room\u{2019}s own layout: one of the room\u{2019}s pictures, by its key; and the name on a quiet tile in the editor.
    var picture: String? = nil
    var label: String? = nil
    /// A room\u{2019}s audience layout: the placeholder that stands here when the box\u{2019}s own picture is not to be had.
    var standIn: String? = nil
}

struct ResolvedShot: Equatable {
    var background: ShotBackground
    /// Back to front.
    var boxes: [ResolvedBox]
    /// No picture box had anything: the shot is My stage (R33.2).
    var fellBackToStage: Bool
    /// Greenroom Rooms: a layout's own colour behind everything (`RoomGround`); nil: the room's look.
    var ground: FaceTile.Colour? = nil
}

enum ShotDesignRules {

    /// R33.2: an empty role box is hidden; if every picture box is empty the shot is My stage (the overlay boxes
    /// still draw on top). Deterministic: the same design and sources give the same boxes.
    static func resolve(_ design: ShotDesign, _ s: DirectorSources) -> ResolvedShot { resolve(Shot(design), s) }

    /// R73: the one resolver. A shot (a design and its cast) and what is in the meeting now give the boxes to draw, to record,
    /// to tell apart, and to read overlays from.
    static func resolve(_ shot: Shot, _ s: DirectorSources) -> ResolvedShot {
        let design = shot.design
        var out: [ResolvedBox] = []
        let youShown = design.showsYou
        for raw in design.boxes {
            let box = raw.clamped
            let sources = self.sources(for: box.role, s, cast: shot.cast, youShown: youShown)
            guard !sources.isEmpty else { continue }
            let whole = resolved(box, showing: sources)
            if box.role == .everyoneGrid, s.centresLastRow {
                out.append(contentsOf: centred(whole))   // a box a person, so takes keep the places too
            } else {
                out.append(whole)
            }
        }
        let made = resolvedShot(background: design.background, boxes: out)
        return s.look == nil ? made : RoomStageLook.arrange(made, s)
    }

    /// An Everyone box as one box a person, its last row in the middle.
    static func centred(_ box: ResolvedBox) -> [ResolvedBox] {
        let cells = DirectorRules.gridCells(of: box.sources, in: box.rect)
        let columns = DirectorRules.gridColumns(for: cells.count, in: box.rect.size)
        let short = (columns - cells.count % columns) % columns
        let shift = CGFloat(short) * box.rect.width / CGFloat(columns) / 2
        return cells.enumerated().map { index, cell in
            let inLastRow = index >= cells.count - (columns - short)
            return ResolvedBox(id: "\(box.id)-\(index)", role: box.role, sources: [cell.source],
                               rect: inLastRow ? cell.rect.offsetBy(dx: shift, dy: 0) : cell.rect, radius: box.radius,
                               border: box.border, fit: box.fit, nameChip: box.nameChip, layerShape: box.layerShape)
        }
    }

    /// A box of a design, in program space, showing `sources`.
    static func resolved(_ box: ShotBox, showing sources: [ProgramSource]) -> ResolvedBox {
        let program = DirectorRules.programSize
        let rect = CGRect(x: box.rect.x * program.width, y: box.rect.y * program.height,
                          width: box.rect.w * program.width, height: box.rect.h * program.height)
        return ResolvedBox(id: box.id, role: box.role, sources: sources, rect: rect, radius: box.radius,
                           border: box.border, fit: box.fit, nameChip: box.nameChip, layerShape: box.layerShape)
    }

    /// R33.2: the boxes with something to show; with no picture box among them the shot is My stage.
    static func resolvedShot(background: ShotBackground, boxes: [ResolvedBox]) -> ResolvedShot {
        let program = DirectorRules.programSize
        var out = boxes
        var fellBack = false
        if !out.contains(where: { !$0.role.isOverlay }) {
            fellBack = true
            let stage = ResolvedBox(id: "fallback", role: .myScreen, sources: [.stage], rect: CGRect(origin: .zero, size: program),
                                    radius: 0, border: false, fit: .fit, nameChip: false)
            out.insert(stage, at: 0)
        }
        return ResolvedShot(background: background, boxes: out, fellBackToStage: fellBack)
    }

    /// The pictures a role has right now; empty when the role is empty. A role named in `cast` shows that person (a name card
    /// when their camera is off), except that the sharer's camera, cast or not, shows only while a screen is shared.
    static func sources(for role: ShotRole, _ s: DirectorSources, cast: ShotCast = ShotCast(), youShown: Bool = false) -> [ProgramSource] {
        if let who = cast.person(for: role) {
            if role == .sharer, !(s.shareOn || s.ownerScreenOn) { return [] }
            return [DirectorRules.personSource(who)]
        }
        switch role {
        case .myCamera:
            return s.ownerCameraOn || s.faces[SpeakerDwell.owner] != nil ? [.ownerCamera] : []
        case .mainCamera:
            return s.ownerCameraOn || s.faces[SpeakerDwell.owner] != nil ? [.camera1] : []
        case .secondCamera:
            return [.camera2]   // R61.6: the box exists only while the take has Camera 2; no picture yet shows its card
        case .activeSpeaker:
            // R30 (lower list): nobody has a camera on, so the speaker's own name card shows (never an empty box while someone speaks).
            return (activeSource(s) ?? s.speaker.map(DirectorRules.personSource)).map { [$0] } ?? []
        case .secondSpeaker:
            let active = activeSource(s).flatMap(id(of:))
            let next = s.recent.first { $0 != active && hasPicture($0, s) }
            return next.map { [DirectorRules.personSource($0)] } ?? []
        case .sharer:
            // Someone else sharing: their camera. The owner sharing: the owner's camera, exactly as the built-in
            // Share + camera always drew it, so an edited copy of that scene (dragged on
            // Home's preview, R61.8) never loses the owner's camera. Nobody sharing: empty (the scene falls back to Me).
            if let who = s.sharer, who != SpeakerDwell.owner {
                return hasPicture(who, s) ? [DirectorRules.personSource(who)] : []
            }
            let ownerShares = s.sharer == SpeakerDwell.owner || s.ownerScreenOn
            return ownerShares && (s.ownerCameraOn || s.faces[SpeakerDwell.owner] != nil) ? [.ownerCamera] : []
        case .share:
            if s.shareOn { return [.share] }
            return s.ownerScreenOn ? [.ownerScreen] : []
        case .myScreen:
            return [.stage]
        case .everyoneGrid:
            var list: [ProgramSource] = []
            if s.ownerCameraOn || s.keepsOwnerPlace || s.faces[SpeakerDwell.owner] != nil, !youShown { list.append(.ownerCamera) }   // R139: you once
            list += (s.everyone ?? s.people).map { .person($0) }   // R140: the grid's own steady order
            return Array(list.prefix(DirectorRules.maxGridCells))
        case .chat:
            return s.chatOn ? [.stage] : []
        case .reactions:
            return s.reactionsOn ? [.stage] : []
        }
    }

    private static func hasPicture(_ id: UInt32, _ s: DirectorSources) -> Bool {
        id == SpeakerDwell.owner ? s.ownerCameraOn : s.people.contains(id)
    }

    private static func id(of source: ProgramSource) -> UInt32? {
        switch source {
        case .person(let id): return id
        case .ownerCamera: return SpeakerDwell.owner
        default: return nil
        }
    }

    /// The active speaker's picture: the dwelled speaker if they have one, else the most recent speaker with a camera,
    /// else the owner's camera; nil when nobody has a camera (R30's speaker rule, without the name card).
    static func activeSource(_ s: DirectorSources) -> ProgramSource? {
        if let who = s.speaker, hasPicture(who, s) { return DirectorRules.personSource(who) }
        // A room's second camera is never the speaker's stand-in: your voice is the first camera's.
        if let first = s.people.first(where: { $0 != RoomSecondTile.id }) { return .person(first) }
        return s.ownerCameraOn || s.faces[SpeakerDwell.owner] != nil ? .ownerCamera : nil
    }

    /// The boxes as cells, for code that only needs where each picture goes (Everyone's grid expands).
    static func cells(of shot: ResolvedShot) -> [ProgramCell] {
        shot.boxes.flatMap { box -> [ProgramCell] in
            switch box.role {
            case .chat, .reactions: return []
            case .everyoneGrid: return DirectorRules.gridCells(of: box.sources, in: box.rect)
            default: return box.sources.first.map { [ProgramCell(source: $0, rect: box.rect)] } ?? []
            }
        }
    }

    /// R33, R149.2: where the shot's Chat box is (program space) and whether the other boxes drawing now lie under it.
    static func overlayRegions(_ shot: Shot, _ s: DirectorSources) -> OverlayRegions {
        let r = resolve(shot, s)
        let chat = r.boxes.last { $0.role == .chat }?.rect
        let others = r.boxes.filter { !$0.role.isOverlay }.map(\.rect)
        return OverlayRegions(chat: chat, reactions: r.boxes.last { $0.role == .reactions }?.rect,
                              chatSeeThrough: chat.map { ChatLookRules.seeThrough(chat: $0, under: others) } ?? false)
    }

    // MARK: Telling two shots apart (R32.2)

    /// A content signature from the resolved boxes: two designs that draw the same pictures the same way right now
    /// are one tile. A shot that is only My stage signs as "stage", like My stage itself.
    static func signature(_ shot: ResolvedShot) -> String {
        if shot.boxes.count == 1, shot.boxes[0].sources == [.stage], shot.boxes[0].role != .chat, shot.boxes[0].role != .reactions,
           shot.boxes[0].rect == CGRect(origin: .zero, size: DirectorRules.programSize) { return "stage" }
        func two(_ v: CGFloat) -> String { String(format: "%.2f", Double(v) / 1080) }
        let boxes = shot.boxes.map { b in
            let src = b.sources.map { "\($0)" }.joined(separator: ",")
            return "\(b.role.rawValue):\(src)@\(two(b.rect.minX))/\(two(b.rect.minY))/\(two(b.rect.width))/\(two(b.rect.height))"
                + "r\(Int((b.radius * 10).rounded()))\(b.border ? "b" : "")\(b.fit.rawValue)\(b.nameChip ? "n" : "")"
        }
        let bg = shot.background.kind == .blurOfShare ? "blur" : shot.background.colour.rawValue
        return "design:" + bg + "|" + boxes.joined(separator: ";")
    }

    static func signature(_ design: ShotDesign, _ sources: DirectorSources) -> String {
        signature(resolve(design, sources))
    }

    static func signature(_ shot: Shot, _ sources: DirectorSources) -> String {
        signature(resolve(shot, sources))
    }
}
