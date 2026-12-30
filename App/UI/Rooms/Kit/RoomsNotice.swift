//
//  RoomsNotice.swift
//  Greenroom Rooms
//
//  A short message or question over everything else, as a white rooms card. It takes the island's place.
//

import SwiftUI

/// The menu bar icon's menu in rooms.
struct RoomsStatusCard: View {
    static let width: CGFloat = 260

    let rows: [(title: String, icon: String)]
    let press: (Int) -> Void
    @State private var over: Int?

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                Button { press(index) } label: {
                    HStack(spacing: RoomsSpace.x3) {
                        Image(systemName: row.icon).frame(width: 20).accessibilityHidden(true)
                        Text(row.title).font(.rooms(.body, weight: 600))
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, RoomsSpace.x3).frame(height: 44)
                    .background(over == index ? Brand.quiet : .clear, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { over = $0 ? index : (over == index ? nil : over) }
            }
        }
        .padding(RoomsSpace.x2)
        .frame(width: Self.width)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .shadow(color: Brand.shadow, radius: 16, y: 8)
        .roomsBase()
        .accessibilityElement(children: .contain)
    }
}

struct RoomsNoticeCard: View {
    static let width: CGFloat = 440

    let title: String
    var detail: String? = nil
    let symbol: String
    var warns = false
    /// The first is the main button.
    var buttons: [String] = []
    var press: (Int) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x3) {
            HStack(alignment: .firstTextBaseline, spacing: RoomsSpace.x3) {
                Image(systemName: symbol).foregroundStyle(warns ? Brand.netText : Brand.ink).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.rooms(.body, weight: 600)).lineLimit(2)
                    if let detail, !detail.isEmpty {
                        Text(detail).font(.rooms(.body)).foregroundStyle(Brand.ink2).lineLimit(3)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !buttons.isEmpty {
                HStack(spacing: RoomsSpace.x2) {
                    ForEach(Array(buttons.enumerated()), id: \.offset) { index, words in
                        if index == 0 {
                            MainButton(words, fillsWidth: true) { press(index) }
                        } else {
                            QuietButton(words, fillsWidth: true) { press(index) }
                        }
                    }
                }
            }
        }
        .padding(RoomsSpace.x4)
        .frame(width: Self.width, alignment: .leading)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .shadow(color: Brand.shadow, radius: 16, y: 8)
        .roomsBase()
        .accessibilityElement(children: .contain)
    }
}
