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
import SwiftUI

// MARK: The header

/// "LIVE PREVIEW" with the red dot, and the Meeting / Recording switch beside it (R25.1). The label is link
/// green, never the lime (DESIGN.md); the switch caps to the width left beside the label.
struct PreviewEyebrow: View {
    @Binding var mode: PreviewMode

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
            GreenroomSegmented("Preview shows", selection: $mode, options: PreviewMode.allCases) {
                Text($0.title).font(.system(size: 11))
            }
            .help("Meeting: what everyone in the meeting gets. Recording: what the recording starts on.")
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

    /// `--ink`, the compositor's backdrop (one token, `LayoutEveryonePicture.backdrop`).
    static let ink = LayoutEveryonePicture.backdrop

    var body: some View {
        GeometryReader { geo in
            let rect = Self.boardRect(in: geo.size)
            ZStack(alignment: .topLeading) {
                Self.ink
                ZStack(alignment: .topLeading) {
                    ForEach(Array(board.tiles.enumerated()), id: \.offset) { _, tile in
                        tileView(tile, board: rect.size)
                    }
                    if let marks = board.overlays { PreviewOverlayMarksView(marks: marks) }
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
        .clipShape(RoundedRectangle(cornerRadius: tile.rect.width < 0.5 ? 5 : 3, style: .continuous))
        .offset(x: tile.rect.minX * board.width, y: tile.rect.minY * board.height)
    }

    @ViewBuilder private func face(_ tile: PreviewTile, size: CGSize) -> some View {
        switch tile.face {
        case let .card(title, note):
            PreviewCardFace(title: title, note: note, size: size)
        case .picture:
            let image = tile.role == .screen ? screen : (tile.role == .camera ? camera : nil)
            if let image {
                ZStack {
                    Self.ink
                    Image(nsImage: image).resizable().scaledToFit()
                }
            } else {
                // Not here yet: the plain plate, never a flash of black.
                PreviewCardFace(title: nil, note: nil, size: size)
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

/// R25.4: where the chat and the reactions will sit on the recording. Drawn over the picture it covers
/// (the board, or My stage's Stage picture). Plain placeholders: no real messages.
struct PreviewOverlayMarksView: View {
    let marks: PreviewOverlayMarks

    var body: some View {
        GeometryReader { geo in
            let right = marks.corner == .topRight || marks.corner == .bottomRight
            let bottom = marks.corner == .bottomLeft || marks.corner == .bottomRight
            let pad = max(6, geo.size.height * 0.04)
            ZStack {
                if marks.chat != .off {
                    chat
                        .frame(width: geo.size.width * 0.26)
                        .frame(maxWidth: .infinity, maxHeight: .infinity,
                               alignment: Alignment(horizontal: right ? .trailing : .leading, vertical: bottom ? .bottom : .top))
                        .padding(pad)
                }
                if marks.reactions {
                    // On the side away from the chat, so they never sit on each other.
                    Image(systemName: "hand.thumbsup.fill")
                        .font(.system(size: max(11, geo.size.height * 0.06)))
                        .foregroundStyle(.white)
                        .padding(7)
                        .background(.black.opacity(0.6), in: Circle())
                        .frame(maxWidth: .infinity, maxHeight: .infinity,
                               alignment: Alignment(horizontal: marks.chat != .off && right ? .leading : .trailing, vertical: .bottom))
                        .padding(pad)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var chat: some View {
        if marks.chat == .window {
            VStack(alignment: .leading, spacing: 4) {
                Text("Chat").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                ForEach(0..<3, id: \.self) { i in
                    Capsule().fill(.white.opacity(0.35)).frame(height: 4).padding(.trailing, CGFloat(i) * 10)
                }
            }
            .padding(7)
            .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        } else {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(0..<2, id: \.self) { i in
                    Capsule().fill(.black.opacity(0.55)).frame(height: 14).padding(.trailing, CGFloat(i) * 16)
                        .overlay(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.5)).frame(height: 3.5).padding(.horizontal, 7).padding(.trailing, CGFloat(i) * 18)
                        }
                }
            }
        }
    }
}
