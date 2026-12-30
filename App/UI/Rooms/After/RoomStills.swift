//
//  RoomStills.swift
//  Greenroom Rooms
//
//  The frame of a row. The live store puts real stills here by row id; sample data leaves it empty and gets the
//  drawings. A live row with no still asks for `.none`, the plain tinted square.
//

import AppKit
import SwiftUI

@MainActor final class RoomStills: ObservableObject {
    static let shared = RoomStills()
    @Published private(set) var images: [String: NSImage] = [:]
    /// A row came on screen: the live store makes its picture and length. Empty on sample data.
    var want: (String) -> Void = { _ in }
    var drop: (String) -> Void = { _ in }

    /// Only a change is said, so the rows are not drawn again for nothing.
    func show(_ next: [String: NSImage]) {
        if next.count != images.count || next.contains(where: { images[$0.key] !== $0.value }) { images = next }
    }
}

struct RoomStillTile: View {
    let id: String
    let still: RoomStill
    @ObservedObject private var stills = RoomStills.shared

    var body: some View {
        picture.onAppear { stills.want(id) }
            .onDisappear { stills.drop(id) }
            .onChange(of: id) { _, id in stills.want(id) }
    }

    @ViewBuilder private var picture: some View {
        if let image = stills.images[id] {
            RoomsFilledPicture(Image(nsImage: image))
                .accessibilityHidden(true)
        } else {
            SampleStill(still: still)
        }
    }
}
