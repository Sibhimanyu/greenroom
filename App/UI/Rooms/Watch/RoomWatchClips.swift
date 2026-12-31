//
//  RoomWatchClips.swift
//  Greenroom Rooms
//
//  The clips of a recording, in a panel beside its picture: where each was taken and how long it is, Play, and More.
//

import SwiftUI

struct RoomWatchClips: View {
    let clips: [RoomClipRow]
    /// The one in the picture now.
    var playing: String? = nil
    let recording: String
    let actions: RoomActions
    let play: (String) -> Void
    let close: () -> Void

    var body: some View {
        // Escape goes back from the page, so it does not close this.
        RoomSidePanel(title: "Clips", escapes: false, onClose: close) {
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(clips.enumerated()), id: \.element.id) { index, clip in
                        if index > 0 { Rectangle().fill(Brand.line).frame(height: 1) }
                        row(clip)
                    }
                }
                .padding(.horizontal, 14)
            }
        }
    }

    private func row(_ clip: RoomClipRow) -> some View {
        let spoken = clip.spoken
        return HStack(spacing: RoomsSpace.x2) {
            VStack(alignment: .leading, spacing: 3) {
                Text(clip.heading).lineLimit(2)
                let line = playing != clip.id ? clip.line : clip.line.isEmpty ? "Playing" : "Playing, \(clip.line)"
                if !line.isEmpty {
                    Text(line).font(.rooms(.small)).roomsQuietWords().fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if clip.state == .ready {
                QuietButton("Play", size: .small, spoken: "Play the \(spoken)") { play(clip.id) }
            }
            RoomsMenuButton(name: "More for the \(spoken)", rows: { rows(clip) }) {
                RoomsIcon(RoomsSymbol.more).frame(width: 36, height: 36).contentShape(Rectangle())
            }
            .accessibilityLabel("More for the \(spoken)")
        }
        .padding(.vertical, RoomsSpace.x3)
    }

    func rows(_ clip: RoomClipRow) -> [RoomsMenuRow] {
        let made = clip.state == .ready
        let file = made ? [
            RoomsMenuRow(title: "Show in Finder", icon: "folder") { actions.showClip(recording, clip.id) },
            RoomsMenuRow(title: "Save a copy", icon: RoomsSymbol.duplicate) { actions.saveClipCopy(recording, clip.id) },
        ] : []
        return file + [RoomsMenuRow(title: "Delete", icon: RoomsSymbol.trash, destructive: true) {
            actions.deleteClip(recording, clip.id)
        }]
    }
}
