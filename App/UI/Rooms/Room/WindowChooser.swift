//
//  WindowChooser.swift
//  Greenroom Rooms
//
//  "Which window?" Rooms' own list: its own windows are never in it.
//

import SwiftUI

struct WindowChooser: View {
    let chooser: RoomWindowChooser
    let actions: RoomActions

    var body: some View {
        RoomsDialog(RoomPrompt(title: "Which window?",
                               text: chooser.windows.isEmpty ? "No other window is open." : "Only this window is shown.",
                               presses: [RoomPress(RoomPrompt.cancel, .wayOut)]),
                    content: chooser.windows.isEmpty ? nil : AnyView(list)) { _ in actions.closeWindowChooser() }
    }

    /// As tall as its rows, up to six. With more, half of the sixth shows: no scroll bar says there is more.
    private var list: some View {
        ScrollView(.vertical) {
            VStack(spacing: 0) {
                ForEach(chooser.windows) { window in
                    Button { actions.chooseWindow(window.id) } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(window.title.isEmpty ? window.app : window.title)
                                .font(.rooms(.body, .semibold)).lineLimit(1).truncationMode(.middle)
                            if !window.title.isEmpty {
                                Text(window.app).font(.rooms(.small)).foregroundStyle(Brand.muted).lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .frame(height: Self.row)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RoomsHoverStyle(corner: 18))
                    .accessibilityLabel(window.title.isEmpty ? window.app : "\(window.title), \(window.app)")
                }
            }
            .padding(6)
        }
        .frame(height: chooser.windows.count > 6 ? 5.5 * Self.row + 6 : CGFloat(chooser.windows.count) * Self.row + 12)
        .background(Brand.quiet, in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
    }

    private static let row: CGFloat = 52
}
