//
//  RoomPictureShelf.swift
//  Greenroom Rooms
//
//  A room's own pictures, small: one ticked, each with its remove button, then Add a picture. The same in the
//  audience panel and in Room settings. A picture can be dropped on it.
//

import ImageIO
import SwiftUI

struct RoomPictureShelf: View {
    let pictures: [RoomPictureItem]
    /// The ticked one, by id.
    let chosen: String?
    let place: RoomPicturePlace
    /// The one got ready in Next, by id: the yellow edge.
    var ready: String? = nil
    var noScreen = false
    /// What went wrong with the last picture, said here.
    @Binding var note: String?
    let actions: RoomActions

    var body: some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x2) {
            if !pictures.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: RoomsSpace.x2)], spacing: RoomsSpace.x2) {
                    ForEach(Array(pictures.enumerated()), id: \.element.id) { index, picture in
                        thumbnail(picture, RoomPictureRules.name(index))
                    }
                }
            }
            QuietButton(RoomPictureRules.add, size: .small, fillsWidth: true) {
                actions.pictures.add(place, noScreen) { note = $0 }
            }
            if let note {
                Text(note).font(.rooms(.small)).fixedSize(horizontal: false, vertical: true)
            }
        }
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { files, _ in
            guard let file = files.first(where: \.isFileURL) else { return false }
            actions.pictures.drop(file, place, noScreen) { note = $0 }
            return true
        }
    }

    private func thumbnail(_ picture: RoomPictureItem, _ name: String) -> some View {
        let isChosen = picture.id == chosen
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button {
            note = nil
            actions.pictures.pick(picture.id, place, noScreen)
        } label: {
            Color.clear
                .aspectRatio(16.0 / 9, contentMode: .fit)
                .overlay {
                    if let image = RoomPictureThumbnails.image(picture.url) {
                        RoomsFilledPicture(Image(decorative: image, scale: 1))
                    }
                }
                .background(Brand.quiet)
                .clipShape(shape)
                .overlay(shape.strokeBorder(picture.id == ready ? Brand.honey : isChosen ? Brand.act : Brand.line,
                                            lineWidth: picture.id == ready || isChosen ? 3 : 1))
                .overlay(alignment: .bottomTrailing) {
                    if isChosen {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Brand.onAct, Brand.act).padding(4)
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityValue(picture.id == ready ? RoomRecordingNext.nextTitle : "")
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
        .overlay(alignment: .topTrailing) {
            Button { actions.pictures.remove(picture.id) } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(Brand.ink, Brand.surface).padding(4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .roomsTip("Remove")
            .accessibilityLabel("Remove \(name)")
        }
    }
}

/// Small copies, decoded once: a picture's file never changes.
@MainActor enum RoomPictureThumbnails {
    private static let kept = NSCache<NSURL, CGImage>()

    static func image(_ url: URL) -> CGImage? {
        if let image = kept.object(forKey: url as NSURL) { return image }
        guard let image = RoomPictureStore.picture(at: url, longSide: 320) else { return nil }
        kept.setObject(image, forKey: url as NSURL)
        return image
    }
}
