//
//  ShotStandard.swift
//  Greenroom
//
//  R48: only the layout of a scene is the owner's. Everything else about how a scene looks is one fixed standard,
//  so every scene looks designed and nothing in the editor can confuse anyone: one background, one corner
//  radius, one border rule, one margin and gap, one picture fit per role, the name chip
//  decided by the role, and the stacking order decided by the role. `normalized` applies it to any design (a
//  saved one with its own colours and radii comes out standard on load and on every save). Foundation only;
//  the tests compile this file as it is.
//

import Foundation

enum ShotStandard {
    /// R48.2: the one background of every scene: the dark Ink canvas, never a blurred share.
    static let background = ShotBackground(kind: .colour, colour: .ink)

    /// R48.3: the one corner rounding of a box that sits inside the canvas (0...1 of half its shorter side).
    static let radius = 0.2

    /// R48.4: the margin a box keeps from the canvas edge when it is not full-bleed, and the gap between two boxes,
    /// as a fraction of the canvas width (the height uses the same pixels: `marginY`, `gapY`).
    static let margin = 0.02
    static let gap = 0.02
    static let marginY = margin * 16.0 / 9.0
    static let gapY = gap * 16.0 / 9.0

    /// R54: the one corner the camera takes over a shared screen (Me, and Share + camera): bottom right, a quarter of the
    /// canvas wide and 16:9, inside the margin. Drawn at the standard rounding with a border.
    /// R71: derived from the standard margin, so the one corner is the same everywhere (the two-camera picture, the
    /// Share + camera corner and the Stage's presence box all read it).
    static let cornerCamera = UnitRect(x: 1 - margin - 0.25, y: 1 - marginY - 0.25, w: 0.25, h: 0.25)

    /// R73: the corner camera in any of the four corners at `widthFraction` of the canvas width (clamped to 0.1 to 0.5), 16:9,
    /// a standard margin in from the corner. Bottom right at a quarter is `cornerCamera`.
    static func cornerRect(corner: Corner, widthFraction: Double) -> UnitRect {
        let f = min(max(widthFraction, 0.1), 0.5)
        let left = corner == .topLeft || corner == .bottomLeft, top = corner == .topLeft || corner == .topRight
        return UnitRect(x: left ? margin : 1 - margin - f, y: top ? marginY : 1 - marginY - f, w: f, h: f)
    }

    /// R85: the area a box may use: inside the standard margins (the same pixels on every side).
    static var safeArea: UnitRect { UnitRect(x: margin, y: marginY, w: 1 - 2 * margin, h: 1 - 2 * marginY) }

    /// R85 (owner, 2026-12-14: "plain bg here, blur bg there, uniformize it"): the largest `count` camera boxes side by side
    /// in `area`, each 16:9 (equal fractions of the 16:9 canvas), `gap` apart, the group centred in the area both ways. A
    /// 16:9 camera fills its box, so no blur; the Ink shows around, like the Everyone grid. `area` defaults to the safe area.
    static func row(count: Int, in area: UnitRect? = nil, gap: Double = ShotStandard.gap) -> [UnitRect] {
        guard count > 0 else { return [] }
        let a = area ?? safeArea
        let n = Double(count)
        let side = max(0, min((a.w - gap * (n - 1)) / n, a.h))
        let total = side * n + gap * (n - 1)
        let x0 = a.x + (a.w - total) / 2, y = a.y + (a.h - side) / 2
        return (0..<count).map { UnitRect(x: x0 + Double($0) * (side + gap), y: y, w: side, h: side) }
    }

    /// R146: two columns that fill the safe area exactly: a screen with a box under it on the left, two people on the right.
    /// The screen and both people are 16:9, every gap is the standard one and all the outer edges line up. The two people
    /// share the height, which sets their size; the screen takes the width that is left; the box under it takes the rest.
    static var discussion: (screen: UnitRect, under: UnitRect, first: UnitRect, second: UnitRect) {
        let a = safeArea
        let person = (a.h - gapY) / 2
        let screen = a.w - gap - person
        let right = a.x + screen + gap
        return (screen: UnitRect(x: a.x, y: a.y, w: screen, h: screen),
                under: UnitRect(x: a.x, y: a.y + screen + gapY, w: screen, h: a.h - screen - gapY),
                first: UnitRect(x: right, y: a.y, w: person, h: person),
                second: UnitRect(x: right, y: a.y + person + gapY, w: person, h: person))
    }

    /// A box that touches the canvas edge is flush, so it is square and has no border (a picture meeting the edge).
    static func isFlush(_ rect: UnitRect) -> Bool {
        let e = 0.002
        return rect.x <= e || rect.y <= e || rect.maxX >= 1 - e || rect.maxY >= 1 - e
    }

    /// A box that covers the whole canvas: one picture, so no name chip.
    static func coversCanvas(_ rect: UnitRect) -> Bool {
        let e = 0.002
        return rect.x <= e && rect.y <= e && rect.maxX >= 1 - e && rect.maxY >= 1 - e
    }

    /// Pictures that show a person (a name chip is offered on them); the people grid draws its own names.
    static func showsPerson(_ role: ShotRole) -> Bool {
        switch role {
        case .activeSpeaker, .secondSpeaker, .sharer: return true
        default: return false
        }
    }

    /// R48.1: stacking by role: screens at the back, people above them, chat and reactions on top. Within a layer the
    /// order boxes were added in is kept.
    static func layer(_ role: ShotRole) -> Int {
        switch role {
        case .share, .myScreen, .everyoneGrid: return 0
        case .myCamera, .mainCamera, .secondCamera, .activeSpeaker, .secondSpeaker, .sharer: return 1
        case .chat, .reactions: return 2
        }
    }

    /// The box with the standard look. Its role and rectangle (the layout) are untouched.
    static func normalized(_ box: ShotBox) -> ShotBox {
        var b = box.clamped
        let flush = isFlush(b.rect)
        b.radius = b.role.isOverlay || flush ? 0 : radius
        b.border = !b.role.isOverlay && !flush
        b.fit = b.role.defaultFit
        b.nameChip = showsPerson(b.role) && !coversCanvas(b.rect)
        return b
    }

    static func normalized(_ design: ShotDesign) -> ShotDesign {
        var d = design
        d.background = background
        let boxes = design.boxes.map(normalized)
        // Stable: a sort that keeps the added order inside a layer.
        d.boxes = boxes.enumerated().sorted {
            let a = layer($0.element.role), b = layer($1.element.role)
            return a != b ? a < b : $0.offset < $1.offset
        }.map(\.element)
        return d
    }

    /// True when the design already has the standard look.
    static func isStandard(_ design: ShotDesign) -> Bool { normalized(design) == design }
}
