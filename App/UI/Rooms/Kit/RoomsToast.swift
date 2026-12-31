//
//  RoomsToast.swift
//  Greenroom Rooms
//
//  The short message at the bottom of the rooms page: one line, one button at most, and an X. It leaves by itself,
//  but not while the pointer or VoiceOver is on it, and takes no focus.
//

import SwiftUI

struct RoomsToast: View {
    let toast: RoomListToast
    let press: () -> Void
    let close: () -> Void

    @State private var over = false
    @AccessibilityFocusState private var read: Bool

    var body: some View {
        HStack(spacing: RoomsSpace.x3) {
            Text(toast.text).font(.rooms(.body, .medium)).lineLimit(1).truncationMode(.middle)
                .roomsTip(toast.text, above: true)
            if let button = toast.button {
                Button(action: press) {
                    Text(button).font(.rooms(.body, .semibold)).lineLimit(1).fixedSize()
                        .padding(.horizontal, 14).frame(height: 36)
                        .background(Brand.quiet, in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Brand.muted)
                    .frame(width: 36, height: 36).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .roomsTip("Close", above: true)
            .accessibilityLabel("Close")
        }
        .roomsNote()
        .onHover { over = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(toast.text)
        .accessibilityFocused($read)
        .onAppear { AccessibilityNotification.Announcement(toast.text).post() }
        .task {
            guard !toast.stays else { return }
            var left = RoomListToast.seconds
            while left > 0 {
                try? await Task.sleep(for: .milliseconds(250))
                if Task.isCancelled { return }
                if !over && !read { left -= 0.25 }
            }
            close()
        }
    }
}
