//
//  RoomAudienceRising.swift
//  Greenroom Rooms
//
//  Day 28: the reactions rising over the audience screen (`RoomFloatRules`): what on the page they keep off, and
//  what draws them.
//

import CoreImage
import Foundation

enum RoomAudienceRising {
    /// What the page holds, for them: never over a camera or the words.
    static func parts(_ page: AudienceScreenContent, program: ProgramCompositor?) -> RoomFloatParts {
        let places = page.places
        var parts = RoomFloatParts()
        if places.page == .chat || places.page == .questions {
            parts.words = [CGRect(origin: .zero, size: page.page)]
            return parts
        }
        if let rect = places.screen {
            // A whole picture of the room\u{2019}s holds cameras of its own, placed inside it.
            let composed = !page.parts.isDisjoint(with: [.recording, .room])
            if composed, let inside = program?.roomPictureParts(mine: page.parts.contains(.room)) {
                func placed(_ r: CGRect) -> CGRect {
                    let kx = rect.width / DirectorRules.programSize.width, ky = rect.height / DirectorRules.programSize.height
                    return CGRect(x: rect.minX + r.minX * kx, y: rect.minY + r.minY * ky, width: r.width * kx, height: r.height * ky)
                }
                parts.content = inside.content.map(placed)
                parts.cameras = inside.cameras.map(placed)
                parts.words = inside.words.map(placed)
            } else {
                parts.content = [rect]
            }
        }
        parts.cameras += places.people
        parts.words += [places.questions, places.chat, places.code].compactMap { $0 }
        return parts
    }
}

/// The emoji over the audience screen\u{2019}s page, drawn on whichever queue composes it.
final class RoomFloatPainter: @unchecked Sendable {
    private let lock = NSLock()
    private let drawing = OverlayDrawing()

    func draw(_ floats: RoomFloats, at now: Double, page: CGSize, parts: RoomFloatParts, still: Bool, over base: CIImage) -> CIImage {
        let drawn = RoomFloatRules.shown(floats.risen, at: now, canvas: page, parts: parts, still: still)
        lock.lock(); defer { lock.unlock() }
        return drawing.floats(drawn, canvas: page, over: base)
    }
}
