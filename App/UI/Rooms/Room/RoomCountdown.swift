//
//  RoomCountdown.swift
//  Greenroom Rooms
//
//  The countdown, large on the picture. A press anywhere or Escape cancels it. It is over the window, not in the
//  recorded picture.
//

import SwiftUI

struct RoomCountdown: View {
    let seconds: Int
    let cancel: () -> Void
    /// The picture under it is what will be recorded, and is to be seen.
    var willBeRecorded = false

    static let willWords = "This will be recorded"

    var body: some View {
        ZStack {
            Brand.sheetScrim.opacity(willBeRecorded ? 0.3 : 1)
                .contentShape(Rectangle())
                .onTapGesture(perform: cancel)
                .accessibilityHidden(true)
            GeometryReader { space in
                VStack(spacing: RoomsSpace.x4) {
                    number(in: space.size.height)
                    QuietButton("Cancel", spoken: "Cancel the count down", action: cancel)
                }
                .frame(width: space.size.width, height: space.size.height)
            }
            if willBeRecorded {
                Text(Self.willWords).font(.rooms(.heading, weight: 640)).foregroundStyle(Brand.onAct)
                    .padding(.horizontal, RoomsSpace.x4)
                    .frame(height: 36)
                    .background(Brand.tagScrim, in: Capsule())
                    .padding(.top, RoomsSpace.x4)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .allowsHitTesting(false)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous))
        .background {
            Button("Cancel", action: cancel).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
        }
    }

    /// Large over the whole picture as before; on a picture that is to be seen, on a disc of its own, so it reads
    /// on a white slide as on dark video, and no more than two fifths of the picture's height.
    @ViewBuilder private func number(in height: CGFloat) -> some View {
        let count = Text("\(seconds)")
            .roomsHeading(.count)
            .foregroundStyle(Brand.onAct)
            .accessibilityLabel("Recording starts in \(seconds)")
        if willBeRecorded {
            let side = min(220, max(height * 0.4, 96))
            count.fixedSize()
                .frame(width: 220, height: 220)
                .background(Brand.tagScrim, in: Circle())
                .scaleEffect(side / 220)
                .frame(width: side, height: side)
                .allowsHitTesting(false)
        } else {
            count.allowsHitTesting(false)
        }
    }
}

/// The count on a small picture (the sharing bar\u{2019}s card).
struct RoomCountdownMark: View {
    let seconds: Int

    var body: some View {
        Text("\(seconds)").font(.rooms(.display, weight: 640)).foregroundStyle(Brand.onAct)
            .frame(width: 76, height: 76)
            .background(Brand.tagScrim, in: Circle())
            .accessibilityLabel("Recording starts in \(seconds)")
    }
}
