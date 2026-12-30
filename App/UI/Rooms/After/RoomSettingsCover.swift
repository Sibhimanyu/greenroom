//
//  RoomSettingsCover.swift
//  Greenroom Rooms
//
//  Room settings\u{2019} "Picture": the ten as tiles, the one in use marked, one of your own, and "Use your own".
//  A picture can be dropped on it. Reached from here and from the room\u{2019}s menu on the rooms\u{2019} page.
//

import SwiftUI

extension RoomSettingsView {
    /// The row on the first page, with the picture it is now.
    var coverRow: some View {
        let chosen = setup.cover.flatMap { id in page.ownCover.flatMap { $0.id == id ? $0.url : nil } }
        let art = RoomWebCard.photo(of: page.room)
        return Button { part = .picture } label: {
            HStack(spacing: RoomsSpace.x2) {
                Text(RoomArtRules.title).font(.rooms(.body, .semibold))
                Spacer(minLength: RoomsSpace.x2)
                Text(chosen == nil ? RoomArtRules.name(art) : RoomArtRules.ownName)
                    .font(.rooms(.small)).foregroundStyle(Brand.muted).lineLimit(1)
                RoomsPictureDrawing(url: chosen ?? RoomsArt(rawValue: art)?.url)
                    .frame(width: 64, height: 36)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                Image(systemName: "chevron.right").font(.rooms(.small, .semibold)).foregroundStyle(Brand.muted)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(RoomsHoverStyle(corner: RoomsCorner.control))
        .accessibilityLabel("\(RoomArtRules.title): \(chosen == nil ? RoomArtRules.name(art) : RoomArtRules.ownName). \(RoomArtRules.change)")
    }

    @ViewBuilder var coverPage: some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x2) {
            RoomsTileGrid(tiles: coverTiles, columns: 3)
            if let pictureNote {
                Text(pictureNote).font(.rooms(.small)).fixedSize(horizontal: false, vertical: true)
            }
        }
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { files, _ in
            guard let file = files.first(where: \.isFileURL) else { return false }
            actions.pictures.drop(file, .card, false) { pictureNote = $0 }
            return true
        }
    }

    private var coverTiles: [RoomsTile] {
        let own = page.ownCover
        let ownChosen = own != nil && setup.cover == own?.id
        let art = RoomWebCard.photo(of: page.room)
        var tiles = RoomWebCard.photos.map { name in
            RoomsTile(id: name, title: RoomArtRules.name(name), chosen: !ownChosen && name == art,
                      drawing: AnyView(RoomsPictureDrawing(url: RoomsArt(rawValue: name)?.url))) {
                pictureNote = nil
                actions.setup.picture(name)
            }
        }
        if let own {
            tiles.append(RoomsTile(id: own.id, title: RoomArtRules.ownName, chosen: ownChosen,
                                   drawing: AnyView(RoomsPictureDrawing(url: own.url))) {
                pictureNote = nil
                actions.setup.picture(RoomArtRules.key(own.id))
            })
        }
        tiles.append(RoomsTile(id: "add", title: RoomArtRules.useYourOwn,
                               drawing: AnyView(RoomsSymbolDrawing(icon: RoomsSymbol.plus))) {
            actions.pictures.add(.card, false) { pictureNote = $0 }
        })
        return tiles
    }
}
