//
//  ShotBoxRules.swift
//  Greenroom
//
//  Spec: studio-recording R64.1, R64.3 (every shot, built-in or designed, is recorded with its real boxes).
//
//  One pure function from (shot, sources) to the boxes the take's layout timeline records (`ProgramLayoutSnapshot.Box`).
//  Every shot's boxes are `ShotDesignRules.resolve`'s (R73: a built-in scene is a design, per-person shots are cast), the very
//  rectangles and pictures the program draws (including the fallbacks to Me), so a stretch of the take composes back the same picture. Foundation only; the tests compile this file as it is.
//

import Foundation

enum ShotBoxRules {
    typealias Box = ProgramLayoutSnapshot.Box

    struct Result: Equatable {
        var boxes: [Box]
        var chatRegion: CGRect?
        var reactionsRegion: CGRect?
        var chatSeeThrough = false
    }

    /// `drawn`: the boxes the program draws when they are not the shot\u{2019}s own (a room\u{2019}s Auto).
    static func result(shot: Shot, sources: DirectorSources, drawn: ResolvedShot? = nil) -> Result {
        let resolved = drawn ?? ShotDesignRules.resolve(shot, sources)
        let boxes = resolved.boxes.map { box -> Box in
            // The owner's own camera in the Sharer's camera box is "My camera": the picture Edit mode can move.
            let role = box.role == .sharer && box.sources == [.ownerCamera] ? ShotRole.myCamera : box.role
            // A room\u{2019}s own layout keeps the shape and picture it was drawn with, so the take\u{2019}s edit opens as recorded.
            let shape = sources.look == nil ? nil : box.layerShape?.rawValue
            return Box(role: role.rawValue, sources: box.sources.map { "\($0)" }, rect: LayerRect(box.rect), radius: box.radius,
                       border: box.border, fit: box.fit.rawValue, nameChip: box.nameChip, shape: shape,
                       cast: shot.cast.person(for: box.role), more: box.more > 0 ? box.more : nil, picture: box.picture)
        }
        let regions = ShotDesignRules.overlayRegions(shot, sources)
        return Result(boxes: boxes, chatRegion: regions.chat, reactionsRegion: regions.reactions, chatSeeThrough: regions.chatSeeThrough)
    }

    static func boxes(shot: Shot, sources: DirectorSources) -> [Box] { result(shot: shot, sources: sources).boxes }

    /// The cells these boxes draw, back to front: what the tests hold against `DirectorRules.layout`. An Everyone box expands
    /// to its grid; overlay boxes draw no picture.
    static func cells(of boxes: [Box]) -> [ProgramCell] {
        boxes.flatMap { b -> [ProgramCell] in
            let rect = CGRect(x: b.rect.x, y: b.rect.y, width: b.rect.width, height: b.rect.height)
            let sources = b.sources.compactMap(source)
            switch b.role {
            case ShotRole.chat.rawValue, ShotRole.reactions.rawValue: return []
            case ShotRole.everyoneGrid.rawValue: return DirectorRules.gridCells(of: sources, in: rect)
            default: return sources.first.map { [ProgramCell(source: $0, rect: rect)] } ?? []
            }
        }
    }

    /// The source a recorded box's word names.
    static func source(_ word: String) -> ProgramSource? {
        switch word {
        case "share": return .share
        case "ownerCamera": return .ownerCamera
        case "camera1": return .camera1
        case "camera2": return .camera2
        case "ownerScreen": return .ownerScreen
        case "stage": return .stage
        default:
            guard word.hasPrefix("person("), word.hasSuffix(")"), let id = UInt32(word.dropFirst(7).dropLast()) else { return nil }
            return .person(id)
        }
    }
}
