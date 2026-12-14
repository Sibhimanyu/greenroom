//
//  ProgramPreviewView.swift
//  Greenroom
//
//  Home's Recording preview (docs/specs/studio-recording.md, R62.1): the program's own small picture, fitted 16:9 in the card over
//  the compositor's backdrop. It draws nothing of the recording itself (no scenes, no camera shape, no chat): all of that is in the
//  picture the `ProgramCompositor` made. `overlay` is the slot for whatever sits on top of the preview (a drag arranger, a card).
//
import AppKit
import SwiftUI

/// The frames, on an object of their own so only the picture's view redraws.
@MainActor
final class ProgramPreviewFeed: ObservableObject {
    @Published var image: NSImage?
}

struct ProgramPreviewView<Overlay: View>: View {
    @ObservedObject var feed: ProgramPreviewFeed
    let overlay: Overlay

    init(feed: ProgramPreviewFeed, @ViewBuilder overlay: () -> Overlay = { EmptyView() }) {
        self.feed = feed
        self.overlay = overlay()
    }

    var body: some View {
        ProgramPicture(image: feed.image) { overlay }
    }
}

/// The picture from plain values (the render script draws it from a sample image).
struct ProgramPicture<Overlay: View>: View {
    let image: NSImage?
    let overlay: Overlay

    init(image: NSImage?, @ViewBuilder overlay: () -> Overlay = { EmptyView() }) {
        self.image = image
        self.overlay = overlay()
    }

    var body: some View {
        GeometryReader { geo in
            let rect = PreviewBoardView.boardRect(in: geo.size)
            ZStack(alignment: .topLeading) {
                Group {
                PreviewBoardView.ink
                if let image {
                    Image(nsImage: image).resizable()
                        .frame(width: rect.width, height: rect.height)
                        .offset(x: rect.minX, y: rect.minY)
                } else {
                    // Not here yet: the plain plate, never a flash of black.
                    PreviewCardFace(title: nil, note: nil, size: geo.size)
                }
                }
                // The picture is decoration; the overlay (the arranger's boxes and their actions) stays reachable (R61.5, R61.8).
                .accessibilityHidden(true)
                // Over the picture, in the picture's own box, so what sits on it lines up with what is recorded.
                overlay
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
            }
        }
    }
}
