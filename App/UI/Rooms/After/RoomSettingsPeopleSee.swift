//
//  RoomSettingsPeopleSee.swift
//  Greenroom Rooms
//
//  "Participants see" on Room settings (day 29): Screen and camera or One picture, each with a small drawing, and
//  One picture\u{2019}s layout. Always here; the Share menu has it only while somebody can see it.
//

import SwiftUI

extension RoomSettingsView {
    private var see: RoomPeopleSeeShown {
        RoomPeopleSeeShown(onePicture: setup.onePicture, layout: setup.pictureLayout, own: setup.ownLayouts,
                           blurry: page.videoSmall, recording: setup.separateRecording ? setup.recordingLayout : nil)
    }

    @ViewBuilder var peopleSeeSection: some View {
        let see = see
        heading(RoomPictureLayout.heading)
        white {
            RoomsSegments(items: [
                drawn(RoomPictureLayout.screenAndCamera, RoomPictureDrawings.screenAndCamera, chosen: !see.onePicture) {
                    actions.setup.onePicture(false)
                },
                drawn(RoomPictureLayout.onePicture, RoomPictureDrawings.tiles(see.chosen, see: see), chosen: see.onePicture) {
                    actions.setup.onePicture(true)
                },
            ], fills: true)
            .padding(.horizontal, RoomsSpace.x1)
            .padding(.vertical, RoomsSpace.x1)
            if see.blurry {
                Text(RoomPictureLayout.blurry).font(.rooms(.small)).foregroundStyle(Brand.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.bottom, RoomsSpace.x2)
            }
        }
        if see.onePicture {
            heading(RoomPictureLayout.layoutHeading)
            RoomsTileGrid(tiles: pictureTiles(see))
            if let layout = see.made.first(where: { $0.id == renamingLayout }) {
                RoomLayoutNameField(layout: layout, save: { actions.setup.own.rename(layout.id, $0) },
                                    done: { renamingLayout = nil })
                    .id(layout.id)
            }
            RoomMakeYourOwn { askPicture(.picture(see.chosen), see) }
            if let chosen = see.chosen {
                QuietButton(RoomBarMenus.editLayout, size: .small) {
                    let own = see.own.first { RoomPictureLayout.word(own: $0.id) == chosen }
                    askPicture(own.map(RoomLayoutAsk.edit) ?? .picture(chosen), see)
                }
            }
        }
    }

    private func drawn(_ title: String, _ tiles: [RoomRecordingViewRules.Tile], chosen: Bool,
                       _ press: @escaping () -> Void) -> RoomsSegments.Item {
        RoomsSegments.Item(title: title, isChosen: chosen,
                           drawing: AnyView(RoomsLayoutDrawing(tiles: tiles).frame(width: 64, height: 36)), action: press)
    }

    private func pictureTiles(_ see: RoomPeopleSeeShown) -> [RoomsTile] {
        func tile(_ word: String?, _ title: String) -> RoomsTile {
            RoomsTile(id: "picture-\(word ?? RoomPictureLayout.sameWord)", title: title, chosen: see.chosen == word,
                      // What follows the recording says so, as the audience screen\u{2019}s tile does.
                      drawing: AnyView(RoomsLayoutDrawing(tiles: RoomPictureDrawings.tiles(word, see: see))
                        .overlay(alignment: .bottomTrailing) { if word == nil { RoomOwnMark(icon: "link") } }),
                      press: { actions.setup.pictureLayout(word) })
        }
        var tiles = [tile(nil, RoomPictureLayout.same)]
        tiles += RoomPictureLayout.Preset.listed(chosen: see.chosen).map { tile($0.rawValue, $0.title) }
        tiles += see.made.map { layout in
            var made = tile(RoomPictureLayout.word(own: layout.id), layout.name)
            made.context = {
                RoomLayoutTiles.menu(RoomRecordingViewRules.card(layout), own: see.own, actions: actions.setup.own,
                                     editing: actions.editedLayout(), ask: { askPicture($0, see) },
                                     rename: { renamingLayout = $0 })
            }
            return made
        }
        return tiles
    }

    private func askPicture(_ ask: RoomLayoutAsk, _ see: RoomPeopleSeeShown) {
        actions.editLayout(.make(ask, room: page.room.id, own: see.own, screen: true, others: 1, fromSettings: true,
                                 secondCamera: page.secondCamera.chosen != nil, pictures: page.pictures))
    }
}
