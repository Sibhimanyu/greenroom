//
//  LabEndingNotice.swift
//
//  The booking is ending: over the session window, and in full screen.
//
import SwiftUI

/// Drawing 17: five minutes left.
struct LabEndingNotice: View {
    let laptop: String
    let minutes: Int
    let bookMore: (() -> Void)?
    let close: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "clock")
            Text(LabWords.endsSoon(laptop, minutes: minutes))
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            if let bookMore { Button("Book more time", action: bookMore).buttonStyle(.labPill(.quiet, .small)) }
            Button(action: close) { Image(systemName: "xmark").labIcon(11, .semibold) }
                .buttonStyle(.labPill(.plain, .small, round: true))
                .accessibilityLabel("Close")
        }
        .font(.lab(.small, .semibold))
        .padding(.leading, 18).padding(.trailing, 6).padding(.vertical, 6)
        .labFloating()
    }
}
