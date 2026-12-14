//
//  PreviewModeViews.swift
//  Greenroom
//
//  Drawing for Home's two preview modes (docs/specs/studio-recording.md, R25). `PreviewModeRules`
//  decides the Meeting board; this file draws it from plain values (so the off-screen render script can draw it with
//  sample pictures), and `PreviewModeFeeds` (its own file) supplies the two live pictures it needs: the plain camera
//  (`ChannelCompositor.cameraOnly`, exactly what Zoom gets) and the screen (the share plate). The Recording tab is not
//  drawn here: it is the program's own picture (`ProgramPreviewView`, R62.1).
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
    /// R69.3: In my video: the meeting and the recording are one picture, so one line replaces the switch.
    var label: String?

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
            // The switch sits at the frame's right edge (owner, 2026-12-14).
            Spacer(minLength: 0)
            if let label {
                Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help("Your screen is in your video, so everyone in the meeting and the recording get this one picture.")
            } else if modes.count > 1 {
                GreenroomSegmented("Preview shows", selection: $mode, options: modes) {
                    Text($0.title).font(.system(size: 11))
                }
                .help("Meeting: what everyone in the meeting gets. Recording: what the recording starts on.")
            } else {
                Text(modes.first?.title ?? "Recording").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    .help("What the recording starts on.")
            }
        }
    }
}

// MARK: The board

/// The drawn 16:9 Meeting board, fitted in `size`.
struct PreviewBoardView: View {
    let board: PreviewBoard
    let camera: NSImage?
    let screen: NSImage?
    /// R82: a double-click on a tile (or its "Change" action) with the dock tile that source belongs to.
    var onOpen: ((HomeDockRules.Tile) -> Void)? = nil

    /// `--ink`, the compositor's backdrop (`StageFrame.ink`).
    static let ink = Color(red: StageFrame.ink.red, green: StageFrame.ink.green, blue: StageFrame.ink.blue)

    var body: some View {
        GeometryReader { geo in
            let rect = Self.boardRect(in: geo.size)
            ZStack(alignment: .topLeading) {
                Self.ink
                ZStack(alignment: .topLeading) {
                    // R79: the video's own strip, a quiet panel apart from the share's picture.
                    if let strip = board.strip {
                        RoundedRectangle(cornerRadius: PictureLook.cornerRadius(box: CGSize(width: strip.width * rect.width, height: strip.height * rect.height)), style: .continuous)
                            .fill(.white.opacity(0.07))
                            .frame(width: strip.width * rect.width, height: strip.height * rect.height)
                            .offset(x: strip.minX * rect.width, y: strip.minY * rect.height)
                    }
                    ForEach(Array(board.tiles.enumerated()), id: \.offset) { _, tile in
                        tileView(tile, board: rect.size)
                        captionView(tile, board: rect.size)
                    }
                }
                .frame(width: rect.width, height: rect.height, alignment: .topLeading)
                .offset(x: rect.minX, y: rect.minY)
            }
        }
    }

    /// The largest 16:9 rectangle in `size`, centred.
    static func boardRect(in size: CGSize) -> CGRect {
        let w = min(size.width, size.height * 16 / 9), h = w * 9 / 16
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    /// R79: the words under a tile, outside its picture.
    @ViewBuilder private func captionView(_ tile: PreviewTile, board: CGSize) -> some View {
        if let text = tile.caption, let c = tile.captionRect {
            let h = c.height * board.height
            Text(text)
                .font(.system(size: max(9, min(12, h * 0.62)), weight: .medium))
                .foregroundStyle(.white.opacity(0.78))
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: c.width * board.width, height: h)
                .offset(x: c.minX * board.width, y: c.minY * board.height)
        }
    }

    @ViewBuilder private func tileView(_ tile: PreviewTile, board: CGSize) -> some View {
        let w = tile.rect.width * board.width, h = tile.rect.height * board.height
        let look = PictureLookRules.boxLook(rect: UnitRect(x: tile.rect.minX, y: tile.rect.minY, w: tile.rect.width, h: tile.rect.height),
                                            canvas: board)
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
        .clipShape(RoundedRectangle(cornerRadius: look.radius, style: .continuous))
        .overlay {
            // R71: the border of a box inside the canvas; none on a flush box.
            if look.borderWidth > 0 {
                RoundedRectangle(cornerRadius: look.radius, style: .continuous)
                    .strokeBorder(.white.opacity(PictureLook.borderWhite), lineWidth: look.borderWidth)
            }
        }
        .modifier(OpensTile(tile: PreviewBoxTargetRules.tile(boardRole: tile.role), onOpen: onOpen))
        .offset(x: tile.rect.minX * board.width, y: tile.rect.minY * board.height)
    }

    @ViewBuilder private func face(_ tile: PreviewTile, size: CGSize) -> some View {
        switch tile.face {
        case let .card(title, note):
            PreviewCardFace(title: title, note: note, size: size)
        case .picture:
            let image = tile.role == .screen ? screen : (tile.role == .camera ? camera : nil)
            if let image {
                // R71: the one look. A picture of about the box's shape fills it; otherwise the whole picture sits over a
                // blurred, darkened copy of itself (camera and screen alike), never over plain bars.
                LookPicturePreview(image: image, size: size,
                                   way: PictureLookRules.way(tile.role == .screen ? .screen : .camera, source: image.size, box: size))
            } else {
                // Not here yet: the flat Ink card, never a flash of black.
                PreviewCardFace(title: nil, note: nil, size: size)
            }
        }
    }
}

/// R82: double-click (and an accessibility action) on a board tile opens the dock pop-out of its source.
private struct OpensTile: ViewModifier {
    let tile: HomeDockRules.Tile?
    let onOpen: ((HomeDockRules.Tile) -> Void)?

    func body(content: Content) -> some View {
        if let tile, let onOpen {
            content
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { onOpen(tile) }
                .help(PreviewBoxTargetRules.help)
                .accessibilityAction(named: PreviewBoxTargetRules.actionName) { onOpen(tile) }
        } else {
            content
        }
    }
}

/// A picture in a box by the one look (`PictureLook`): fill, or fit over its own blurred, darkened, desaturated copy.
struct LookPicturePreview: View {
    let image: NSImage
    let size: CGSize
    let way: PictureFitRules.Way

    var body: some View {
        switch way {
        case .fill:
            Image(nsImage: image).resizable().scaledToFill().frame(width: size.width, height: size.height).clipped()
        default:
            ZStack {
                PreviewBoardView.ink
                Image(nsImage: image).resizable().scaledToFill().frame(width: size.width, height: size.height)
                    .blur(radius: PictureLook.blurRadius(box: size))
                    .brightness(PictureLook.blurBrightness)
                    .saturation(PictureLook.blurSaturation)
                    .clipped()
                Image(nsImage: image).resizable().scaledToFit().frame(width: size.width, height: size.height)
            }
            .frame(width: size.width, height: size.height).clipped()
        }
    }
}

/// The card for a box with no picture (R71): flat Ink to the box's own edges, the name in white semibold, no inset plate.
struct PreviewCardFace: View {
    let title: String?
    let note: String?
    let size: CGSize

    var body: some View {
        let font = PictureLook.cardFontSize(box: size)
        ZStack {
            PreviewBoardView.ink
            if let title {
                VStack(spacing: 3) {
                    Text(title)
                        .font(.system(size: font, weight: .semibold))
                        .foregroundStyle(.white)
                    if let note {
                        Text(note)
                            .font(.system(size: max(8, font * 0.6)))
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
