//
//  RoomsChoices.swift
//  Greenroom Rooms
//
//  The shared pieces for choosing (day-26 short menus): a pick row (the question left, its answer right) and
//  segments (a few fixed choices side by side). Used by the menus, the settings pages and the title bar; no
//  screen draws its own.
//

import SwiftUI

/// Two to four short fixed choices side by side, the chosen one filled. In the title bar it is as wide as its
/// words; `fills` shares the width it is given equally.
struct RoomsSegments: View {
    struct Item: Identifiable {
        let title: String
        let isChosen: Bool
        /// A small line drawing above the words, where the choice is an arrangement.
        var drawing: AnyView? = nil
        let action: () -> Void
        var id: String { title }
    }
    let items: [Item]
    var fills = false

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items) { segment($0) }
        }
        .padding(fills ? 3 : 4)
        .background(Brand.quiet, in: RoundedRectangle(cornerRadius: drawn ? RoomsCorner.control : 30, style: .continuous))
        .fixedSize(horizontal: !fills, vertical: true)
    }

    private var drawn: Bool { items.contains { $0.drawing != nil } }

    private func segment(_ item: Item) -> some View {
        let shape = RoundedRectangle(cornerRadius: item.drawing == nil ? 30 : RoomsCorner.tile - 6, style: .continuous)
        return Button(action: item.action) {
            VStack(spacing: 2) {
                if let drawing = item.drawing { drawing.accessibilityHidden(true) }
                Text(item.title).font(.rooms(fills ? .small : .body, fills ? .semibold : .medium))
                    .lineLimit(1).minimumScaleFactor(0.85)
            }
            .padding(.horizontal, fills ? 4 : 15)
            .padding(.vertical, item.drawing == nil ? 0 : 8)
            .frame(maxWidth: fills ? .infinity : nil)
            .frame(height: item.drawing == nil ? (fills ? 32 : 36) : nil)
            .foregroundStyle(item.isChosen ? Brand.onAct : Brand.ink)
            .background(item.isChosen ? Brand.act : Color.clear, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(item.isChosen ? [.isButton, .isSelected] : .isButton)
    }
}

/// What people on the call see, as a small line drawing: two side by side, one in the other's corner, one alone.
struct RoomsCallDrawing: View {
    let call: RoomCallCameras

    var body: some View {
        Canvas { context, size in
            func box(_ rect: CGRect) {
                context.stroke(Path(roundedRect: rect, cornerRadius: 2), with: .foreground, lineWidth: 1.5)
            }
            let all = CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1)
            switch call {
            case .sideBySide:
                let half = (all.width - 2) / 2
                box(CGRect(x: all.minX, y: all.minY, width: half, height: all.height))
                box(CGRect(x: all.minX + half + 2, y: all.minY, width: half, height: all.height))
            case .corner:
                box(all)
                box(CGRect(x: all.maxX - 11, y: all.maxY - 8, width: 9, height: 6))
            case .firstOnly:
                box(all)
            }
        }
        .frame(width: 30, height: 18)
        .accessibilityHidden(true)
    }
}

/// The question left, its answer right in muted words, on one line.
struct RoomsPickLine: View {
    let question: String
    let answer: String
    /// Before the arrow, such as a microphone's level.
    var accessory: AnyView? = nil

    var body: some View {
        HStack(spacing: 0) {
            Text(question).font(.rooms(.body, .semibold)).lineLimit(1).layoutPriority(1)
            Spacer(minLength: RoomsSpace.x2)
            Text(answer).font(.rooms(.body)).foregroundStyle(Brand.muted).lineLimit(1).truncationMode(.middle)
            if let accessory { accessory.fixedSize().padding(.leading, 6) }
            Image(systemName: "chevron.right").font(.rooms(.small, .semibold)).imageScale(.small)
                .foregroundStyle(Brand.muted).padding(.leading, 6).accessibilityHidden(true)
        }
    }
}

/// A pick row on a page: pressing it hangs its choices from it in the rooms menu.
struct RoomsPickRow: View {
    let question: String
    let answer: String
    var height: CGFloat = 38
    let rows: () -> [RoomsMenuRow]

    var body: some View {
        RoomsMenuButton(name: question, rows: rows) {
            RoomsPickLine(question: question, answer: answer)
                .padding(.horizontal, 14)
                .frame(height: height)
                .contentShape(Rectangle())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(question), \(answer)")
        .accessibilityAddTraits(.isButton)
    }
}
