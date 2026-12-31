//
//  RoomParticipantsTile.swift
//  Greenroom Rooms
//
//  The label on your view\u{2019}s tile of what participants get, while One picture is on. The window\u{2019}s own: never in
//  the call\u{2019}s picture, the recording or any other window. The program says where the tile is.
//

import SwiftUI

/// The app sets the live one, as `RoomBoard.live`.
enum RoomParticipantsTile {
    @MainActor static var live: ((_ open: @escaping () -> Void) -> AnyView)?
    static let title = "Participants see this"
    static let tip = "Choose what participants see"
}

extension RoomModel {
    /// Where the label may stand: the room\u{2019}s own picture, with nothing of the window\u{2019}s lying over all of it.
    var showsParticipantsTile: Bool {
        notice == nil && countdown == nil && !callVideo && !(boardUp && !hasRemote)
    }
}

/// `place`: the tile, in shares of the picture, origin top-left. The label sits on the tile\u{2019}s top edge, half above
/// it, as the recording\u{2019}s does, so it covers as little as it can of what participants get.
struct RoomParticipantsLabel: View {
    let place: CGRect
    let open: () -> Void
    @Environment(\.roomsPictureSeen) private var seen

    var body: some View {
        GeometryReader { picture in
            // Cropped to fill, the program\u{2019}s places are of the whole picture, wider or taller than this.
            let drawn = seen == nil ? picture.size.width : RoomMarkPlace.picture(in: picture.size).width
            let tile = seen.map { RoomMarkPlace.place(tile: place, in: $0) }
                ?? CGRect(x: picture.size.width * place.minX, y: picture.size.height * place.minY,
                          width: picture.size.width * place.width, height: picture.size.height * place.height)
            // A picture on the room\u{2019}s own sand still reads as one tile. The corner is the program\u{2019}s (32 of 1920).
            RoundedRectangle(cornerRadius: drawn * 32 / 1920, style: .continuous)
                .strokeBorder(Brand.line, lineWidth: 1)
                .frame(width: tile.width, height: tile.height)
                .offset(x: tile.minX, y: tile.minY)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            RoomPicturePill(RoomParticipantsTile.title, icon: RoomsSymbol.onePicture,
                            spoken: "\(RoomParticipantsTile.title). \(RoomParticipantsTile.tip)", action: open)
                .roomsTip(RoomParticipantsTile.tip, above: false)
                .offset(x: tile.minX + RoomsSpace.x3, y: seen == nil ? tile.minY - RoomEdgeLabel.height * 0.75
                        : max(tile.minY - RoomEdgeLabel.height * 0.75, RoomMarkPlace.clear))
        }
    }
}
