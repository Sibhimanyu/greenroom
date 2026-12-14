//
//  ShotBoxRules.swift
//  Greenroom
//
//  Spec: studio-recording R64.1, R64.3 (every shot, built-in or designed, is recorded with its real boxes).
//
//  One pure function from (shot, sources) to the boxes the take's layout timeline records (`ProgramLayoutSnapshot.Box`).
//  A designed shot's boxes are `ShotDesignRules.resolve`'s; a built-in shot's boxes are `DirectorRules.layout`'s cells, the
//  very rectangles and pictures the program draws (including the R60.8 fallbacks to Me), so a stretch of the take composes back
//  the same picture. Foundation only; the tests compile this file as it is.
//

import Foundation

enum ShotBoxRules {
    typealias Box = ProgramLayoutSnapshot.Box

    struct Result: Equatable {
        var boxes: [Box]
        var chatRegion: CGRect?
        var reactionsRegion: CGRect?
    }

    static func result(shot: Shot, sources: DirectorSources) -> Result {
        if case .design(let design) = shot {
            let resolved = ShotDesignRules.resolve(design, sources)
            let boxes = resolved.boxes.map {
                Box(role: $0.role.rawValue, sources: $0.sources.map { "\($0)" }, rect: LayerRect($0.rect), radius: $0.radius,
                    border: $0.border, fit: $0.fit.rawValue, nameChip: $0.nameChip)
            }
            let regions = ShotDesignRules.overlayRegions(shot, sources)
            return Result(boxes: boxes, chatRegion: regions.chat, reactionsRegion: regions.reactions)
        }
        return Result(boxes: builtInBoxes(shot, sources), chatRegion: nil, reactionsRegion: nil)
    }

    static func boxes(shot: Shot, sources: DirectorSources) -> [Box] { result(shot: shot, sources: sources).boxes }

    /// A built-in shot: one box per cell the program draws, back to front, except Everyone's grid, which is one box holding
    /// every picture (as a designed Everyone box does; `cells(of:)` expands it the way the program does).
    private static func builtInBoxes(_ shot: Shot, _ sources: DirectorSources) -> [Box] {
        let cells = DirectorRules.layout(for: shot, sources: sources)
        func box(_ role: ShotRole, _ cell: ProgramCell, corner: Bool = false) -> Box {
            return Box(role: role.rawValue, sources: ["\(cell.source)"], rect: LayerRect(cell.rect), radius: corner ? ShotStandard.radius : 0,
                       border: corner, fit: ShotFit.fit.rawValue, nameChip: false)
        }
        // Whatever fell back to Me (R60.8) is the Me picture, whichever shot it was.
        if cells.count == 1, cells[0].source == .stage, cells[0].rect == CGRect(origin: .zero, size: DirectorRules.programSize) {
            return [box(.myScreen, cells[0])]
        }
        switch shot {
        case .myStage, .design:
            return cells.map { box(.myScreen, $0) }
        case .activeSpeaker, .onePerson:
            return cells.map { box(.activeSpeaker, $0) }
        case .sideBySide:
            return cells.enumerated().map { box($0.offset == 0 ? .activeSpeaker : .secondSpeaker, $0.element) }
        case .everyone:
            let rect = CGRect(origin: .zero, size: DirectorRules.programSize)
            return [Box(role: ShotRole.everyoneGrid.rawValue, sources: cells.map { "\($0.source)" }, rect: LayerRect(rect),
                        radius: 0, border: false, fit: ShotFit.fit.rawValue, nameChip: false)]
        case .shareAndCamera:
            return cells.enumerated().map { i, cell in
                guard i > 0 else { return box(.share, cell) }
                // The owner's own camera is "My camera" (the picture Edit mode can move); anyone else's is the sharer's.
                return box(cell.source == .ownerCamera ? .myCamera : .sharer, cell, corner: true)
            }
        }
    }

    /// The cells these boxes draw, back to front: what the tests hold against `DirectorRules.layout`. An Everyone box expands
    /// to its grid; overlay boxes draw no picture.
    static func cells(of boxes: [Box]) -> [ProgramCell] {
        boxes.flatMap { b -> [ProgramCell] in
            let rect = CGRect(x: b.rect.x, y: b.rect.y, width: b.rect.width, height: b.rect.height)
            let sources = b.sources.compactMap(programSource)
            switch b.role {
            case ShotRole.chat.rawValue, ShotRole.reactions.rawValue: return []
            case ShotRole.everyoneGrid.rawValue: return DirectorRules.gridCells(of: sources, in: rect)
            default: return sources.first.map { [ProgramCell(source: $0, rect: rect)] } ?? []
            }
        }
    }

    private static func programSource(_ word: String) -> ProgramSource? {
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
