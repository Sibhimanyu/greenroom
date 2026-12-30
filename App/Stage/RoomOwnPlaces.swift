//
//  RoomOwnPlaces.swift
//  Greenroom Rooms
//
//  A layout of the host\u{2019}s own as boxes of the program\u{2019}s picture, drawn by `ShotDrawing` with the room\u{2019}s look; and the
//  parts a ready-made layout is made of, so the editor starts from a copy of what is on. The places are the parts\u{2019} own;
//  the card\u{2019}s foot and "Always include me" move nothing.
//
//  Pure: Foundation and CoreGraphics only; the tests compile this file as it is.
//

import CoreGraphics
import Foundation

extension RoomGround {
    /// Nil: the room\u{2019}s own ground.
    static func colour(_ word: String?) -> FaceTile.Colour? {
        RoomGround(word: word).hex.map {
            FaceTile.Colour(red: Double(($0 >> 16) & 0xFF) / 255, green: Double(($0 >> 8) & 0xFF) / 255, blue: Double($0 & 0xFF) / 255)
        }
    }
}

extension RoomStageLook {
    /// Box ids of an own layout start with this.
    static let ownBox = "own-"

    /// The picture of an audience page of this shape: its shorter side is the program\u{2019}s 1080, as the page\u{2019}s is
    /// (`AudienceScreenLayout.page`).
    static func page(shape: Double) -> CGSize {
        let short = DirectorRules.programSize.height
        guard shape > 0 else { return DirectorRules.programSize }
        func even(_ x: Double) -> Double { (x / 2).rounded() * 2 }
        return shape >= 1 ? CGSize(width: even(short * shape), height: short) : CGSize(width: short, height: even(short / shape))
    }

    static func pixels(_ rect: UnitRect, on size: CGSize = DirectorRules.programSize) -> CGRect {
        return CGRect(x: rect.x * size.width, y: rect.y * size.height, width: rect.w * size.width, height: rect.h * size.height)
    }

    static func unit(_ rect: CGRect) -> UnitRect {
        let size = DirectorRules.programSize
        return UnitRect(x: rect.minX / size.width, y: rect.minY / size.height, w: rect.width / size.width, h: rect.height / size.height)
    }

    /// The box under a part of the audience screen\u{2019}s layout that has nothing yet: its own place and shape.
    static func placeholder(_ part: RoomLayoutPart, on size: CGSize) -> ResolvedBox {
        let rect = pixels(part.rect, on: size)
        let shape = part.drawnShape
        var box = ResolvedBox(id: ownBox + part.id + "-hold", role: .activeSpeaker, sources: [], rect: rect,
                              radius: shape == .rectangle || part.known == .code ? 0 : radius(of: rect), border: false,
                              fit: .fill, nameChip: false, layerShape: shape == .circle || shape == .cutout ? shape : nil)
        box.picture = RoomPlaceholder(part.known ?? .picture).key
        return box
    }

    /// Back to front. A part with nobody in `picture.placed` is not there; in the editor it is an example of what it
    /// will show (`example:` in place of a picture\u{2019}s key), or for your cameras a quiet tile with its name.
    /// `size` is the picture they are shares of. The code to ask is drawn for the audience screen (`audience`) and in
    /// the editor; a recording leaves it out.
    static func ownBoxes(_ layout: RoomOwnLayout, _ picture: RoomShowing, _ sources: DirectorSources,
                         on size: CGSize = DirectorRules.programSize, audience: Bool = false) -> [ResolvedBox] {
        var out: [ResolvedBox] = []
        for part in layout.parts {
            guard let role = part.known else { continue }
            if role == .code && !audience && !picture.editing { continue }
            let rect = pixels(part.rect, on: size)
            let shape = part.drawnShape
            let corners = shape == .rectangle ? 0 : radius(of: rect)
            let chosen: LayerShape? = shape == .circle || shape == .cutout ? shape : nil
            func box(_ id: String, _ kind: ShotRole, _ source: ProgramSource?, _ place: CGRect, name: Bool, more: Int = 0) -> ResolvedBox {
                var made = ResolvedBox(id: id, role: kind, sources: source.map { [$0] } ?? [], rect: place,
                                       radius: shape == .rectangle ? 0 : radius(of: place), border: false,
                                       fit: part.whole ? .fit : .fill, nameChip: name, layerShape: chosen)
                made.more = more
                return made
            }
            // Chat and the question have nobody to place: the drawing leaves out one with nothing to show.
            if role.isPanel {
                var panel = box(ownBox + part.id, .activeSpeaker, nil, rect, name: false)
                panel.picture = RoomPanelKind(role: role)?.key
                panel.label = picture.editing ? "Example \(role == .list ? "participants" : role.rawValue)" : nil
                panel.layerShape = nil
                // The code card has corners of its own.
                panel.radius = role == .code ? 0 : corners
                out.append(panel)
                continue
            }
            // In the editor a part that follows the talk is never a person: with yourself in it, it reads as "Me".
            let byTalk = picture.editing && (role == .talking || role == .next)
            guard !byTalk, let ids = picture.placed[part.id] else {
                guard picture.editing else { continue }
                var quiet = box(ownBox + part.id, .activeSpeaker, nil, rect, name: false)
                let example: (key: String, words: String)?
                switch role {
                case .screen: example = ("screen", "Example screen")
                case .talking: example = ("speaker:0", role.title)
                case .next: example = ("speaker:1", role.title)
                case .everyone: example = ("people", "Example gallery")
                case .me, .second, .list, .chat, .question, .code, .picture: example = nil
                }
                quiet.picture = example.map { "example:" + $0.key }
                quiet.label = example?.words ?? role.title
                if example == nil { quiet.layerShape = nil }
                quiet.radius = corners
                out.append(quiet)
                continue
            }
            let id = ownBox + part.id
            switch role {
            case .screen:
                var screen = box(id, .share, sources.shareOn ? .share : .ownerScreen, rect, name: false)
                // What a presenter\u{2019}s laptop, which draws its own screen, is sent in this place.
                if audience { screen.standIn = RoomPlaceholder.screen.key }
                out.append(screen)
            case .me:
                out.append(box(id, .mainCamera, .camera1, rect, name: true))
            case .second:
                out.append(box(id, .secondCamera, .camera2, rect, name: true))
            case .talking, .next:
                guard let who = ids.first else { continue }
                out.append(box(id, role == .talking ? .activeSpeaker : .secondSpeaker, DirectorRules.personSource(who), rect, name: true))
            case .everyone:
                let cells = grid(ids.count, in: rect)
                for (index, (who, cell)) in zip(ids, cells).enumerated() {
                    out.append(box("\(id)-\(who)", .activeSpeaker, DirectorRules.personSource(who), cell, name: true,
                                   more: index == cells.count - 1 ? picture.more : 0))
                }
            case .list, .chat, .question, .code:
                continue
            case .picture:
                var made = box(id, .activeSpeaker, nil, rect, name: false)
                made.picture = part.picture
                made.layerShape = nil
                if audience { made.standIn = RoomPlaceholder.blank.key }
                if shape == .circle { made.layerShape = .circle }
                out.append(made)
            }
        }
        return out
    }

    /// The parts a ready-made layout is made of now, in its own places: what the editor starts from.
    static func startingParts(of mode: RoomRecordingMode, screen: Bool, others: Int,
                              own: [RoomOwnLayout] = []) -> [RoomLayoutPart] {
        if case .own(let id) = mode, let layout = own.first(where: { $0.id == id }) { return layout.parts }
        let inside = CGRect(x: margin, y: margin, width: DirectorRules.programSize.width - 2 * margin,
                            height: DirectorRules.programSize.height - 2 * margin)
        let whole = CGRect(origin: .zero, size: DirectorRules.programSize)
        func part(_ role: RoomLayoutRole, _ rect: CGRect, _ shape: LayerShape = .rounded) -> RoomLayoutPart {
            RoomLayoutPart(role: role, rect: unit(rect), shape: shape)
        }
        func withScreen(_ people: [RoomLayoutRole]) -> [RoomLayoutPart] {
            [part(.screen, screenArea)] + zip(people, column(people.count)).map { part($0, $1) }
        }
        func pair(_ a: RoomLayoutRole, _ b: RoomLayoutRole) -> [RoomLayoutPart] {
            let two = grid(2)
            return [part(a, two[0]), part(b, two[1])]
        }
        func large(_ main: RoomLayoutRole, _ side: RoomLayoutRole) -> [RoomLayoutPart] {
            let w = inside.width - gap - columnWidth, h = w * 9 / 16
            return [part(main, CGRect(x: inside.minX, y: inside.midY - h / 2, width: w, height: h)), part(side, column(1)[0])]
        }
        switch mode {
        case .auto, .own, .audience:
            if screen { return withScreen(others > 0 ? [.talking, .me] : [.me]) }
            return others > 0 ? pair(.talking, .me) : [part(.me, whole, .rectangle)]
        case .activeSpeaker: return others > 0 ? large(.talking, .next) : [part(.me, whole, .rectangle)]
        case .screenAndSpeaker: return withScreen([.talking])
        case .sideBySide: return pair(.talking, .next)
        case .everyone: return [part(.everyone, inside, .rounded)]
        case .screenOnly: return [part(.screen, inside)]
        case .justMe: return [part(.me, whole, .rectangle)]
        case .person: return [part(.talking, grid(1)[0])]
        }
    }
}
