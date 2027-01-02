//
//  RoomLayoutEditorPictures.swift
//  Greenroom Rooms
//
//  The layout editor's pictures: "Add > Picture", "Change picture" and a file dropped on the canvas. One picture is
//  brought into the room as the shelf brings one (`RoomPictureActions.bring`), and goes on no screen before Save.
//

import SwiftUI

extension RoomLayoutEditorPage {
    /// My display shows none, and a room that is not made yet has nowhere to keep one.
    var takesPictures: Bool { !editor.request.forMine && editor.request.keep == nil }

    /// "Picture" under "Add": the room's pictures and "Choose a picture"; with none kept, the chooser at once.
    var addPictureRow: RoomsMenuRow {
        let title = RoomLayoutRole.picture.title
        let id = RoomLayoutRole.picture.rawValue
        guard editor.pictures.isEmpty else { return RoomsMenuRow(id: id, title: title, choices: .init(rows: pictureRows)) }
        return RoomsMenuRow(id: id, title: title, action: { bringPicture(nil) })
    }

    func pictureRows() -> [RoomsMenuRow] {
        let now = editor.editing.draft.parts.first { $0.known == .picture }?.picture
        var rows = editor.pictures.enumerated().map { index, picture in
            RoomsMenuRow(title: RoomPictureRules.name(index),
                         isChosen: now == RoomPictureRules.key(picture.id),
                         accessory: AnyView(RoomsPictureDrawing(url: picture.url).frame(width: 40, height: 22.5)
                            .clipShape(RoundedRectangle(cornerRadius: 4))),
                         action: { editor.pictureNote = nil; editor.use(picture) })
        }
        if takesPictures {
            rows.append(RoomsMenuRow(title: RoomPictureRules.choose, startsGroup: !rows.isEmpty,
                                     action: { bringPicture(nil) }))
        }
        return rows
    }

    @ViewBuilder var changePicture: some View {
        if editor.pictures.isEmpty {
            item(RoomPictureRules.change) { bringPicture(nil) }
        } else {
            RoomsMenuButton(name: RoomPictureRules.change, rows: pictureRows) {
                Text(RoomPictureRules.change).font(.rooms(.small, .semibold)).foregroundStyle(Brand.ink)
                    .lineLimit(1).fixedSize()
                    .padding(.horizontal, 9).frame(height: 30)
                    .contentShape(Capsule())
            }
        }
    }

    /// Nil: the Mac's chooser. Cancel there brings nothing, and nothing is said.
    func bringPicture(_ file: URL?) {
        editor.pictureNote = nil
        actions.pictures.bring(editor.request.room, file) { [weak editor] in editor?.took($0) }
    }
}

/// A picture file dropped on the canvas is chosen; why it was not kept is said over the canvas.
struct RoomEditorPictureDrop: ViewModifier {
    @ObservedObject var editor: RoomLayoutEditorModel
    let bring: (URL?) -> Void

    func body(content: Content) -> some View {
        content
            .dropDestination(for: URL.self) { files, _ in
                guard !editor.request.forMine, editor.request.keep == nil,
                      let file = files.first(where: \.isFileURL) else { return false }
                bring(file)
                return true
            }
            .overlay(alignment: .top) {
                if let note = editor.pictureNote {
                    Text(note).font(.rooms(.small, .semibold)).foregroundStyle(Brand.ink)
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(Brand.surface, in: Capsule())
                        .padding(RoomsSpace.x2)
                }
            }
    }
}
