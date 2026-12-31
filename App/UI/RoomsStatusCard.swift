//
//  RoomsStatusCard.swift
//  Greenroom Rooms
//
//  The card under the menu bar icon, drawn from `RoomsStatusRules.Card`. One row is chosen at a time, by the pointer
//  or the keys.
//

import SwiftUI

struct RoomsStatusCard: View {
    static let width: CGFloat = 288

    let card: RoomsStatusRules.Card
    let chosen: RoomsStatusRules.Row?
    var choose: (RoomsStatusRules.Row?) -> Void = { _ in }
    var press: (RoomsStatusRules.Row) -> Void = { _ in }
    /// The row that is asking (End, Stop), with its words; while it asks nothing else is pressed.
    var asked: (confirm: RoomConfirm, words: RoomConfirmWords)? = nil
    var confirm: () -> Void = {}
    var keepGoing: () -> Void = {}

    var body: some View {
        VStack(spacing: RoomsSpace.x1) {
            if let head = card.head { headRow(head).modifier(RoomsStatusAside(isAside: asked != nil)) }
            if !card.rounds.isEmpty {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(card.rounds) { round($0) }
                }
                .padding(.vertical, RoomsSpace.x1)
                .modifier(RoomsStatusAside(isAside: asked != nil))
            }
            ForEach(Array(card.sections.enumerated()), id: \.offset) { index, section in
                if index > 0 || card.head != nil { line }
                VStack(spacing: 0) {
                    ForEach(section) { item in
                        if let asked, item.row == Self.asking(asked.confirm.kind) {
                            question(asked)
                        } else {
                            row(item).modifier(RoomsStatusAside(isAside: asked != nil))
                        }
                    }
                }
            }
            if !card.foot.isEmpty {
                line
                HStack(spacing: RoomsSpace.x2) {
                    ForEach(card.foot) { quiet($0) }
                }
                .modifier(RoomsStatusAside(isAside: asked != nil))
            }
        }
        .padding(RoomsSpace.x2)
        .frame(width: Self.width)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .compositingGroup()
        .shadow(color: Brand.shadow, radius: 16, y: 8)
        .roomsBase()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Rooms menu")
    }

    static func asking(_ kind: RoomConfirmKind) -> RoomsStatusRules.Row { kind == .endRoom ? .end : .stop }

    /// The red press lies over the left of the row, where its icon and word were.
    private func question(_ asked: (confirm: RoomConfirm, words: RoomConfirmWords)) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            RoomConfirmRow(asked: asked.confirm, words: asked.words, pressed: 0...104, tall: 40,
                           onConfirm: confirm, onKeep: keepGoing)
                .frame(height: 40)
                .background { RoomConfirmWatch(keep: keepGoing) }
            Text(([asked.words.title] + asked.words.details.prefix(1)).joined(separator: " "))
                .font(.rooms(.small)).foregroundStyle(Brand.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, RoomsSpace.x3)
        }
    }

    private var line: some View {
        Rectangle().fill(Brand.line).frame(height: 1).padding(.horizontal, RoomsSpace.x3)
    }

    private func button(_ row: RoomsStatusRules.Row, spoken: String, @ViewBuilder label: () -> some View) -> some View {
        Button { press(row) } label: { label() }
            .buttonStyle(RoomsAsDrawnStyle())
            .onHover { choose($0 ? row : (chosen == row ? nil : chosen)) }
            .accessibilityLabel(spoken)
            .accessibilityAddTraits(chosen == row ? .isSelected : [])
    }

    private func lit(_ row: RoomsStatusRules.Row, corner: CGFloat = RoomsCorner.control) -> some View {
        RoundedRectangle(cornerRadius: corner, style: .continuous).fill(chosen == row ? Brand.quiet : .clear)
    }

    private func headRow(_ head: RoomsStatusRules.Head) -> some View {
        button(.head, spoken: head.spoken) {
            HStack(spacing: RoomsSpace.x3) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(head.name).font(.rooms(.heading, .semibold)).lineLimit(1).truncationMode(.tail)
                    HStack(spacing: RoomsSpace.x2) {
                        if head.dot { Circle().fill(Brand.recordRed).frame(width: 8, height: 8) }
                        Text(head.state).font(.rooms(.small)).monospacedDigit().foregroundStyle(Brand.muted)
                    }
                }
                Spacer(minLength: 0)
                RoomsIcon(RoomsSymbol.open, small: true).foregroundStyle(Brand.muted)
            }
            .padding(.horizontal, RoomsSpace.x3).frame(height: 56)
            .background(lit(.head))
            .contentShape(Rectangle())
        }
    }

    private func round(_ item: RoomsStatusRules.Item) -> some View {
        button(item.row, spoken: item.spoken) {
            VStack(spacing: 6) {
                RoomsIcon(item.icon)
                    .foregroundStyle(item.red ? Brand.red : Brand.ink)
                    .frame(width: 52, height: 52)
                    .background(item.on ? Brand.liveSoft : (chosen == item.row ? Brand.quietDeep : Brand.quiet), in: Circle())
                    .overlay(Circle().strokeBorder(chosen == item.row ? Brand.ink : .clear, lineWidth: 2))
                Text(item.title).font(.rooms(.small, .medium)).lineLimit(1).fixedSize()
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
    }

    private func row(_ item: RoomsStatusRules.Item) -> some View {
        button(item.row, spoken: item.spoken) {
            HStack(spacing: RoomsSpace.x3) {
                Group {
                    if item.indented { Color.clear } else { RoomsIcon(item.icon) }
                }
                .frame(width: 20, height: 20)
                Text(item.title).font(.rooms(.body, .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                if let detail = item.detail {
                    Text(detail).font(.rooms(.small, .semibold)).foregroundStyle(Brand.amber)
                }
                if item.count > 0 { RoomsCount(count: item.count) }
                if item.row == .clips {
                    RoomsIcon(item.opened ? RoomsSymbol.chevronDown : RoomsSymbol.chevronRight, small: true)
                        .foregroundStyle(Brand.muted)
                }
            }
            .foregroundStyle(item.red ? Brand.red : Brand.ink)
            .padding(.horizontal, RoomsSpace.x3).frame(height: item.indented ? 34 : 40)
            .background(lit(item.row, corner: 16))
            .contentShape(Rectangle())
        }
    }

    private func quiet(_ item: RoomsStatusRules.Item) -> some View {
        button(item.row, spoken: item.spoken) {
            Text(item.title).font(.rooms(.small, .medium)).foregroundStyle(Brand.muted)
                .frame(maxWidth: .infinity).frame(height: 32)
                .background(lit(item.row, corner: 16))
                .contentShape(Rectangle())
        }
    }
}

/// Another row is asking: this one waits, faint.
private struct RoomsStatusAside: ViewModifier {
    let isAside: Bool
    func body(content: Content) -> some View {
        content.opacity(isAside ? 0.35 : 1).disabled(isAside).allowsHitTesting(!isAside).accessibilityHidden(isAside)
    }
}
