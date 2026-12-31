//
//  HandCountBadge.swift
//  Greenroom
//
import SwiftUI

/// Raised hands on a People button: Zoom's yellow hand and the count, until they are down.
/// The button itself speaks it.
struct HandCountBadge: View {
    let count: Int

    var body: some View {
        if let text = HandNoticeWords.badge(count) {
            HStack(spacing: 1) {
                Image(systemName: "hand.raised.fill").font(.system(size: 8, weight: .bold))
                Text(text).font(.system(size: 9, weight: .bold).monospacedDigit())
            }
            .foregroundStyle(Color.black)
            .padding(.horizontal, 4)
            .frame(minHeight: 14)
            .background(MeetingTheme.hand, in: Capsule())
            .fixedSize()
            .accessibilityHidden(true)
        }
    }
}
