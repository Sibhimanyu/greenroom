//
//  PreviewModeViews.swift
//  Greenroom
//
//  Drawing for Home's two preview modes (docs/specs/studio-recording.md, R25). `PreviewModeRules`
//  decides what each mode shows; this file draws that board from plain values (so the off-screen render
//  script can draw it with sample pictures), and `PreviewModeFeeds` (its own file) supplies the two live pictures the
//  Meeting board and the other starting shots need: the plain camera (`ChannelCompositor.cameraOnly`,
//  exactly what Zoom gets) and the screen (the share plate). Each exists only while a board needs it, at a
//  low rate and small size, so the preview's existing Stage picture, frame rate and CPU are untouched.
//
import AppKit
import CoreImage
import SwiftUI

// MARK: The header

/// "LIVE PREVIEW" with the red dot, and the Meeting / Recording switch beside it (R25.1). The label is link
/// green, never the lime (DESIGN.md); the switch caps to the width left beside the label.
struct PreviewEyebrow: View {
    @Binding var mode: PreviewMode
    /// R36.3: Record mode offers the Recording only.
    var modes: [PreviewMode] = PreviewMode.allCases

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(.red).frame(width: 6, height: 6)
                Text("LIVE PREVIEW")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .tracking(0.8)
                    .foregroundStyle(Brand.link)
                    .lineLimit(1)
                    .fixedSize()
            }
            .accessibilityElement(children: .combine)
            if modes.count > 1 {
                GreenroomSegmented("Preview shows", selection: $mode, options: modes) {
                    Text($0.title).font(.system(size: 11))
                }
                .help("Meeting: what everyone in the meeting gets. Recording: what the recording starts on.")
            } else {
                Text(modes.first?.title ?? "Recording").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    .help("What the recording starts on.")
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: The board

/// A drawn 16:9 board (Meeting, and the starting shots that are not My stage), fitted in `size`.
struct PreviewBoardView: View {
    let board: PreviewBoard
    let camera: NSImage?
    let screen: NSImage?
    var overlaySource: OverlayPreviewSource = .sample
    var liveOverlay: () -> OverlayFrame? = { nil }
    var sampleAt: TimeInterval? = nil

    /// `--ink`, the compositor's backdrop (`StageFrame.ink`).
    static let ink = Color(red: StageFrame.ink.red, green: StageFrame.ink.green, blue: StageFrame.ink.blue)

    var body: some View {
        GeometryReader { geo in
            let rect = Self.boardRect(in: geo.size)
            ZStack(alignment: .topLeading) {
                Self.ink
                ZStack(alignment: .topLeading) {
                    ForEach(Array(board.tiles.enumerated()), id: \.offset) { _, tile in
                        tileView(tile, board: rect.size)
                    }
                    if let marks = board.overlays { PreviewOverlayView(marks: marks, source: overlaySource, live: liveOverlay, sampleAt: sampleAt) }
                }
                .frame(width: rect.width, height: rect.height, alignment: .topLeading)
                .offset(x: rect.minX, y: rect.minY)
            }
        }
    }

    /// The corner camera's rounding as the recording draws it (`ShotStandard.radius` of half the short side).
    static func frameRadius(_ w: CGFloat, _ h: CGFloat) -> CGFloat { CGFloat(ShotStandard.radius) * min(w, h) / 2 }

    /// The largest 16:9 rectangle in `size`, centred.
    static func boardRect(in size: CGSize) -> CGRect {
        let w = min(size.width, size.height * 16 / 9), h = w * 9 / 16
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    @ViewBuilder private func tileView(_ tile: PreviewTile, board: CGSize) -> some View {
        let w = tile.rect.width * board.width, h = tile.rect.height * board.height
        ZStack(alignment: .bottomLeading) {
            face(tile, size: CGSize(width: w, height: h))
            if let label = tile.label {
                Text(label)
                    .font(.system(size: max(9, min(11.5, h * 0.07)), weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 2.5)
                    .background(.black.opacity(0.6), in: Capsule())
                    .padding(max(4, h * 0.03))
            }
        }
        .frame(width: w, height: h)
        .clipShape(RoundedRectangle(cornerRadius: tile.framed ? Self.frameRadius(w, h) : (tile.rect.width < 0.5 ? 5 : 3), style: .continuous))
        .overlay {
            // R58.6: the recording's corner camera line (`ShotDrawing.framed`: 3 px of 1920, white at 85%).
            if tile.framed {
                RoundedRectangle(cornerRadius: Self.frameRadius(w, h), style: .continuous)
                    .strokeBorder(.white.opacity(0.85), lineWidth: max(1, 3 * board.width / DirectorRules.programSize.width))
            }
        }
        .offset(x: tile.rect.minX * board.width, y: tile.rect.minY * board.height)
    }

    @ViewBuilder private func face(_ tile: PreviewTile, size: CGSize) -> some View {
        switch tile.face {
        case let .card(title, note):
            PreviewCardFace(title: title, note: note, size: size)
        case .picture:
            let image = tile.role == .screen ? screen : (tile.role == .camera ? camera : nil)
            if let image {
                // R55: a picture of about the box's shape fills it; otherwise the whole picture sits over its own blur,
                // never over plain bars (as `ShotDrawing` does for the recording).
                if tile.role == .camera,
                   PictureFitRules.way(source: image.size, box: size, wantsFill: true) != .fit {
                    cameraPicture(image, size: size)
                } else {
                    ZStack {
                        Self.ink
                        Image(nsImage: image).resizable().scaledToFit()
                    }
                }
            } else {
                // Not here yet: the plain plate, never a flash of black.
                PreviewCardFace(title: nil, note: nil, size: size)
            }
        }
    }
}

extension PreviewBoardView {
    @ViewBuilder fileprivate func cameraPicture(_ image: NSImage, size: CGSize) -> some View {
        switch PictureFitRules.way(source: image.size, box: size, wantsFill: true) {
        case .fill:
            Image(nsImage: image).resizable().scaledToFill().frame(width: size.width, height: size.height).clipped()
        default:
            ZStack {
                Image(nsImage: image).resizable().scaledToFill().frame(width: size.width, height: size.height)
                    .blur(radius: 18).clipped()
                Image(nsImage: image).resizable().scaledToFit()
            }
        }
    }
}

/// A dark plate with a name, from the DESIGN.md neutrals (the same look as `ShotDrawing`'s name cards).
struct PreviewCardFace: View {
    let title: String?
    let note: String?
    let size: CGSize

    var body: some View {
        ZStack {
            PreviewBoardView.ink
            RoundedRectangle(cornerRadius: min(size.width, size.height) * 0.04, style: .continuous)
                .fill(.white.opacity(0.08))
                .padding(min(size.width, size.height) * 0.04)
            if let title {
                VStack(spacing: 3) {
                    Text(title)
                        .font(.system(size: min(max(11, size.height * 0.09), 20), weight: .semibold))
                        .foregroundStyle(.white)
                    if let note {
                        Text(note)
                            .font(.system(size: min(max(9.5, size.height * 0.055), 12)))
                            .foregroundStyle(.white.opacity(0.7))
                            .multilineTextAlignment(.center)
                    }
                }
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, min(size.width, size.height) * 0.1)
            }
        }
    }
}

/// R25.4, R25.6: the chat and reactions as the recording will draw them, in the chosen style and corner. The
/// picture is made by the REAL overlay drawing (`OverlayDrawing`, the code the recording uses) on a clear
/// 640x360 canvas, ten times a second, only while this view is on screen. Outside a meeting it plays the
/// looping sample (`OverlayDemoRules`); in a meeting it draws what `live` gives (the real recent chat and
/// reactions after moderation, as the recording would).
struct PreviewOverlayView: View {
    let marks: PreviewOverlayMarks
    var source: OverlayPreviewSource = .sample
    /// In a meeting: the real overlay frame (nil: nothing to draw).
    var live: () -> OverlayFrame? = { nil }
    /// The sample's clock, for a fixed moment (the render script); nil plays from when the view appeared.
    var sampleAt: TimeInterval? = nil

    @State private var started = Date()
    @State private var renderer = OverlayPreviewRenderer()

    var body: some View {
        TimelineView(.periodic(from: started, by: 1 / OverlayDemoRules.framesPerSecond)) { context in
            let settings = OverlaySettings(chatOn: marks.chat, reactionsChosen: marks.reactions)
            let frame: OverlayFrame? = source == .live
                ? live()
                : OverlayDemoRules.frame(settings: settings, secondsSinceStart: sampleAt ?? context.date.timeIntervalSince(started))
            Group {
                if let image = renderer.image(for: frame) {
                    Image(decorative: image, scale: 1).resizable().aspectRatio(16.0 / 9.0, contentMode: .fit)
                } else {
                    Color.clear
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Draws an overlay frame to a transparent picture with `OverlayDrawing`. Main thread only (it keeps the drawing's text cache).
final class OverlayPreviewRenderer {
    static let size = CGSize(width: 640, height: 360)
    private let drawing = OverlayDrawing()
    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    private lazy var context: CIContext = CIContext(options: [.cacheIntermediates: false, .workingColorSpace: sRGB, .outputColorSpace: sRGB])

    /// The frame drawn at 1/3 of the recording's size over nothing; nil when there is nothing to draw.
    func image(for frame: OverlayFrame?) -> CGImage? {
        guard let frame, !frame.settings.isOff else { return nil }
        let bounds = CGRect(origin: .zero, size: Self.size)
        let scale = Self.size.width / DirectorRules.programSize.width
        let clear = CIImage(color: .clear).cropped(to: bounds)
        let out = drawing.apply(to: clear, frame, scale: scale)
        return context.createCGImage(out, from: bounds, format: .RGBA8, colorSpace: sRGB)
    }
}
