//
//  RoomScreenDrawing.swift
//  Greenroom Rooms
//
//  Room settings’ small drawing of a screen.
//

import SwiftUI

/// A screen in small: the real layout functions on a big screen\u{2019}s size, with blocks for what is on it.
struct RoomScreenDrawing: View {
    private enum Kind { case picture, camera, face, words, code, panel }
    /// The room\u{2019}s own picture, drawn where the big picture goes.
    private let image: CGImage?
    private let places: [(rect: CGRect, kind: Kind)]
    private static let screen = CGSize(width: 1920, height: 1080)
    /// At a button\u{2019}s size: plain blocks a point apart.
    @Environment(\.roomsSmallDrawing) private var small

    /// The audience screen with everything wanted there. With Picture on, it is what is up until a share takes its
    /// place, so it is what is drawn.
    init(audience wanted: Set<RoomAudiencePart>, picture: RoomPictureItem? = nil) {
        // The recording takes the share's and the people's place.
        var parts = wanted.contains(.recording) ? wanted.subtracting([.room, .sharedScreen, .people]) : wanted
        let image = parts.contains(.picture) ? picture.flatMap { RoomPictureThumbnails.image($0.url) } : nil
        if image != nil { parts.remove(.sharedScreen) } else { parts.remove(.picture) }
        self.image = image
        let aspect = image.map { CGFloat($0.width) / CGFloat(max($0.height, 1)) } ?? 16.0 / 9
        let made = AudienceScreenLayout.arrange(page: Self.screen, parts: parts, people: 3, aspect: aspect)
        var out: [(CGRect, Kind)] = []
        if let rect = made.screen { out.append((rect, .picture)) }
        out += made.people.map { ($0, .face) }
        out += [made.questions, made.chat].compactMap { $0 }.map { ($0, .words) }
        if let code = made.code { out.append((code, .code)) }
        places = out
    }

    init(second pieces: [SecondPiece]) {
        image = nil
        let made = SecondDisplayLayout.arrange(pieces, in: Self.screen)
        var out: [(CGRect, Kind)] = []
        for piece in pieces {
            guard let place = made.places[piece] else { continue }
            switch piece {
            // A gallery is many faces.
            case .everyone:
                let size = CGSize(width: (place.width - 40) / 3, height: (place.height - 20) / 2)
                for i in 0..<6 {
                    out.append((CGRect(x: place.minX + CGFloat(i % 3) * (size.width + 20),
                                       y: place.minY + CGFloat(i / 3) * (size.height + 20),
                                       width: size.width, height: size.height), i % 3 == 1 ? .face : .camera))
                }
            case .speaker: out.append((place, .picture))
            case .recording: out.append((place, .panel))
            case .questions, .list, .chat: out.append((place, .words))
            }
        }
        places = out
    }

    var body: some View {
        GeometryReader { space in
            let scale = space.size.width / Self.screen.width
            ForEach(places.indices, id: \.self) { i in
                let place = places[i]
                block(place.kind)
                    .frame(width: max(1, place.rect.width * scale - (small ? 1 : 0)),
                           height: max(1, place.rect.height * scale - (small ? 1 : 0)))
                    .position(x: place.rect.midX * scale, y: place.rect.midY * scale)
            }
        }
        .aspectRatio(Self.screen.width / Self.screen.height, contentMode: .fit)
        .padding(small ? 0.5 : RoomsSpace.x1)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: small ? 4 : RoomsCorner.tile, style: .continuous))
        .accessibilityHidden(true)
    }

    @ViewBuilder private func block(_ kind: Kind) -> some View {
        let shape = RoundedRectangle(cornerRadius: small ? 1.5 : RoomsSpace.x2, style: .continuous)
        switch kind {
        case .picture:
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFit().clipShape(shape)
            } else {
                shape.fill(RoomTint.honey.color)
            }
        case .camera: shape.fill(RoomTint.sage.color)
        case .face: shape.fill(RoomTint.terracotta.color)
        case .code: shape.fill(Brand.quietDeep)
        case .panel: RoomPanelMark().clipShape(shape).overlay(shape.strokeBorder(Brand.quietDeep, lineWidth: 1))
        case .words where small: shape.fill(Brand.quietDeep)
        case .words:
            shape.fill(Brand.quiet).overlay(alignment: .bottom) {
                VStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { _ in Capsule().fill(Brand.surface).frame(height: 8) }
                }
                .padding(RoomsSpace.x1)
            }
            .clipShape(shape)
        }
    }
}
