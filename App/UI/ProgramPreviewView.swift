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
import VideoToolbox

/// The frames, on an object of their own so only the picture's view redraws.
@MainActor
/// The newest frame goes to the layers that show it (`LiveSurfaceView`). Views hear only when there comes to be a
/// picture, there is none, or its shape changes.
final class ProgramPreviewFeed: ObservableObject, LiveSurfaceSource {
    /// The size of what there is to show; nil with nothing.
    @Published private(set) var shape: CGSize?
    private(set) var frame: CVPixelBuffer?
    /// Kept after the feed is let go, for a picture that is to stay up.
    private(set) var lastFrame: CVPixelBuffer?
    private var still: NSImage?
    private var made: (of: CVPixelBuffer, image: NSImage)?
    private let views = NSHashTable<LiveSurfaceView>.weakObjects()

    /// The picture as an image, for who takes one now and then (a still, the helpers' pages): made only when asked
    /// for. Set by the renders, which have no frames.
    var image: NSImage? {
        get { still ?? Self.image(of: frame, &made) }
        set { still = newValue; frame = nil; if shape != newValue?.size { shape = newValue?.size } }
    }

    /// The newest there ever was, when there is none now.
    var lastImage: NSImage? { image ?? Self.image(of: lastFrame, &made) }

    /// A still picture, to be drawn by SwiftUI: nil while frames go to the layers.
    var stillImage: NSImage? { still }

    func show(_ pixels: CVPixelBuffer?) {
        frame = pixels
        still = nil
        let next = pixels.map { CGSize(width: CVPixelBufferGetWidth($0), height: CVPixelBufferGetHeight($0)) }
        if let pixels {
            lastFrame = pixels
            views.allObjects.forEach { $0.show(pixels) }
        }
        if next != shape { shape = next }
    }

    @MainActor func join(_ view: LiveSurfaceView, key: String) {
        views.add(view)
        if let pixels = frame ?? lastFrame { view.show(pixels) }
    }

    private static func image(of pixels: CVPixelBuffer?, _ made: inout (of: CVPixelBuffer, image: NSImage)?) -> NSImage? {
        guard let pixels else { return nil }
        if let made, made.of === pixels { return made.image }
        var cg: CGImage?
        VTCreateCGImageFromCVPixelBuffer(pixels, options: nil, imageOut: &cg)
        guard let cg else { return nil }
        let image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        made = (pixels, image)
        return image
    }
}

struct ProgramPreviewView<Overlay: View>: View {
    @ObservedObject var feed: ProgramPreviewFeed
    let overlay: Overlay

    init(feed: ProgramPreviewFeed, @ViewBuilder overlay: () -> Overlay = { EmptyView() }) {
        self.feed = feed
        self.overlay = overlay()
    }

    var body: some View {
        ProgramPicture(feed: feed) { overlay }
    }
}

/// The picture from plain values (the render script draws it from a sample image).
struct ProgramPicture<Overlay: View>: View {
    let image: NSImage?
    /// Frames from here go straight to a layer, in place of `image`.
    var feed: ProgramPreviewFeed?
    let overlay: Overlay

    init(image: NSImage?, @ViewBuilder overlay: () -> Overlay = { EmptyView() }) {
        self.image = image
        self.overlay = overlay()
    }

    /// `keeps`: the last picture stays up while the feed has none. Whoever passes this observes the feed.
    init(feed: ProgramPreviewFeed, keeps: Bool = false, @ViewBuilder overlay: () -> Overlay = { EmptyView() }) {
        let live = feed.stillImage == nil && (feed.shape != nil || keeps && feed.lastFrame != nil)
        self.feed = live ? feed : nil
        image = feed.stillImage
        self.overlay = overlay()
    }

    var body: some View {
        GeometryReader { geo in
            let rect = PreviewBoardView.boardRect(in: geo.size)
            ZStack(alignment: .topLeading) {
                Group {
                PreviewBoardView.ink
                if let feed {
                    RoomsLiveSurface(source: feed)
                        .frame(width: rect.width, height: rect.height)
                        .offset(x: rect.minX, y: rect.minY)
                } else if let image {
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
