//
//  RoomWatchFeedback.swift
//  Greenroom Rooms
//
//  What happened in a recording, on its Watch page: the points on the line, and the feedback in a list beside
//  the picture. Point at a point to read it, press to go there.
//

import SwiftUI

/// Feedback, questions and marked moments on the line.
struct RoomWatchDots: View {
    let dots: [RoomWatchDot]
    let total: Double
    let seek: (Double) -> Void

    var body: some View {
        GeometryReader { space in
            ForEach(Array(dots.enumerated()), id: \.offset) { _, dot in
                if total > 0 && dot.seconds <= total {
                    Button { seek(dot.from) } label: {
                        shape(dot)
                            .frame(width: 18, height: 30)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .roomsTip(dot.label, above: true)
                    .accessibilityLabel("\(spoken(dot)), at \(RoomsClock.mmss(Int(dot.seconds)))")
                    .position(x: space.size.width * dot.seconds / total, y: space.size.height / 2)
                }
            }
        }
    }

    private func spoken(_ dot: RoomWatchDot) -> String {
        if dot.isMark { return "Marked moment" }
        return dot.isFeedback ? "Feedback: \(dot.label)" : dot.label
    }

    /// A mark is a bar, a question a dot, feedback a diamond: told apart by shape.
    @ViewBuilder private func shape(_ dot: RoomWatchDot) -> some View {
        if dot.isFeedback {
            Rectangle().fill(Brand.surface)
                .frame(width: 9, height: 9)
                .overlay(Rectangle().stroke(Brand.ink, lineWidth: 2))
                .rotationEffect(.degrees(45))
        } else {
            RoundedRectangle(cornerRadius: dot.isMark ? 2 : 6, style: .continuous)
                .fill(Brand.ink)
                .frame(width: dot.isMark ? 8 : 11, height: dot.isMark ? 14 : 11)
                .overlay(RoundedRectangle(cornerRadius: dot.isMark ? 2 : 6, style: .continuous)
                    .stroke(Brand.surface, lineWidth: 2))
        }
    }
}

/// The recording\u{2019}s feedback in time order.
struct RoomWatchFeedbackList: View {
    let dots: [RoomWatchDot]
    let seek: (Double) -> Void
    let close: () -> Void

    var body: some View {
        // Escape goes back from the page, so it does not close this.
        RoomSidePanel(title: "Feedback", escapes: false, onClose: close) {
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(dots.enumerated()), id: \.offset) { index, dot in
                        if index > 0 { Rectangle().fill(Brand.line).frame(height: 1) }
                        row(dot)
                    }
                }
                .padding(.horizontal, 14)
            }
        }
    }

    private func row(_ dot: RoomWatchDot) -> some View {
        let when = RoomsClock.mmss(Int(dot.seconds))
        return Button { seek(dot.from) } label: {
            VStack(alignment: .leading, spacing: 9) {
                Text(dot.words).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: RoomsSpace.x2) {
                    // A recording knows who by name alone, so there is no picture to show.
                    if !dot.by.isEmpty {
                        RoomsFace(face: nil, name: dot.by, fill: RoomPersonColours.shared.tint(for: dot.by).color,
                                  size: 22, font: .system(size: 9, weight: .bold))
                    }
                    Text(dot.by.isEmpty ? "At \(when)" : "\(dot.by), at \(when)")
                        .font(.rooms(.small)).roomsQuietWords()
                }
            }
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Plays from here")
    }
}
