//
//  RoomsArt.swift
//  Greenroom Rooms
//
//  The brand's own pictures (App/Pictures, plans/rooms/briefs/day-27-pictures.md), for a first look, an empty or
//  waiting screen, a kind of room and a room's card. Never behind working controls, never more than one on a screen
//  (the ready-made rooms and the room cards are the exceptions). Read and decoded off the main thread, at the size shown, and let go when
//  the view goes. In the app they are in the bundle; a render reads them from the repo it runs in.
//

import AppKit
import ImageIO
import SwiftUI

enum RoomsArt: String, CaseIterable {
    case speaker
    case emptyStage = "empty-stage"
    case chalkboard
    case twoArmchairs = "two-armchairs"
    case roundTable = "round-table"
    case laptop
    case microphone
    case emptyTray = "empty-tray"
    case homeRecording = "home-recording"
    case auditorium
    case emptyChair = "empty-chair"
    case workshopTable = "workshop-table"
    case lectern
    case planner
    case smallMeeting = "small-meeting"

    /// A room's picture of the ten, the same as on the web (`RoomWebCard.photo`).
    init(room: SavedRoom) { self = RoomsArt(rawValue: RoomWebCard.photo(of: room)) ?? .auditorium }

    /// Read at once, for the picture that grows as a room is gone into: it must be there on the first frame.
    var still: NSImage? { still(own: nil) }

    /// `own`: the room\u{2019}s own picture, in this one\u{2019}s place while it can be read.
    func still(own: URL?) -> NSImage? {
        (own.flatMap { RoomPictureStore.picture(at: $0, longSide: RoomsArt.widest) }
            ?? url.flatMap { RoomPictureStore.picture(at: $0, longSide: RoomsArt.widest) })
            .map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
    }

    var url: URL? { RoomsResource.url(rawValue, "jpg", in: "App/Pictures") }

    /// The pictures' width over height.
    static let aspect: CGFloat = 16.0 / 9
    /// As wide as the files are.
    static let widest = 1200

    /// The longest side to decode for a place this large, filled and cropped, in points. In steps, so a window
    /// being resized does not decode at every point of the way.
    static func longSide(filling size: CGSize, scale: CGFloat) -> Int {
        let points = max(size.width, size.height * aspect)
        let step = 200
        let wanted = Int((points * scale / CGFloat(step)).rounded(.up)) * step
        return min(max(wanted, step), widest)
    }

    nonisolated func decoded(longSide: Int, own: URL? = nil) async -> CGImage? {
        let url = self.url
        return await Task.detached(priority: .userInitiated) {
            own.flatMap { RoomPictureStore.picture(at: $0, longSide: longSide) }
                ?? url.flatMap { RoomPictureStore.picture(at: $0, longSide: longSide) }
        }.value
    }
}

/// A picture that fills its place, cropped toward `focus`. It says nothing the words beside it do not, so it is not
/// read out. Give it its own size and corners.
struct RoomsArtFill: View {
    let art: RoomsArt
    /// The room\u{2019}s own picture, over `art` while it can be read.
    var own: URL? = nil
    /// The part of the picture that must stay in view when it is cropped.
    var focus: Alignment = .center
    @State private var image: CGImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        GeometryReader { space in
            let longSide = RoomsArt.longSide(filling: space.size, scale: scale)
            ZStack {
                Brand.quiet
                if let image {
                    RoomsFilledPicture(Image(decorative: image, scale: 1), alignment: focus)
                }
            }
            .frame(width: space.size.width, height: space.size.height)
            .clipped()
            .task(id: "\(art.rawValue) \(own?.path ?? "") \(longSide)") {
                let made = await art.decoded(longSide: longSide, own: own)
                if !Task.isCancelled { image = made }
            }
        }
        .onDisappear { image = nil }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}
