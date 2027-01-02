//
//  RoomsLayoutButtons.swift
//  Greenroom Rooms
//
//  The layouts as small buttons, wherever one is chosen (2 Jan): a drawing the size of an icon beside the name, two
//  in a row, more in a wide window. Where each stands is `RoomLayoutButtonRules`.
//

import SwiftUI

private struct RoomsSmallDrawingKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// A layout's drawing at a button's size: no names, no symbols.
    var roomsSmallDrawing: Bool {
        get { self[RoomsSmallDrawingKey.self] }
        set { self[RoomsSmallDrawingKey.self] = newValue }
    }
}

struct RoomsLayoutButtons: View {
    let tiles: [RoomsTile]

    /// The room each needs; 0 for a name that may be cut.
    static func needs(_ tiles: [RoomsTile]) -> [CGFloat] {
        let font = RoomsFont.named(RoomsTextSize.small.rawValue, weight: 600)
        return tiles.map { tile in
            if tile.own { return 0 }
            let name = ((tile.opens ?? tile.title) as NSString).size(withAttributes: [.font: font]).width
            return RoomLayoutButtonRules.need(name: name, sign: tile.follows || tile.opens != nil)
        }
    }

    var body: some View {
        RoomsLayoutRows(needs: Self.needs(tiles)) {
            ForEach(tiles) { RoomsLayoutButton(tile: $0) }
        }
    }
}

private struct RoomsLayoutRows: Layout {
    let needs: [CGFloat]

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 0)).width
        return CGSize(width: width, height: RoomLayoutButtonRules.height(needs, width: width))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, place) in zip(subviews, RoomLayoutButtonRules.places(needs, width: bounds.width)) {
            subview.place(at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY),
                          proposal: .init(width: place.width, height: place.height))
        }
    }
}

private struct RoomsLayoutButton: View {
    let tile: RoomsTile
    @State private var hovering = false
    @Environment(\.roomsOnCard) private var onCard

    /// The pencil: on the chosen one that can be edited, and under the pointer on the room's own. It does what the
    /// right click's does.
    private var edit: (() -> Void)? {
        guard tile.chosen || tile.own && hovering else { return nil }
        return tile.context?().first { RoomLayoutEditRow.edits($0.title) }?.action
    }

    var body: some View {
        let edit = edit
        let shape = RoundedRectangle(cornerRadius: RoomsCorner.smallTile, style: .continuous)
        Button(action: tile.press) { face(pencil: edit != nil, shape: shape) }
            .buttonStyle(.plain)
            .roomsFrameProbe(tile.id)
            .accessibilityLabel(tile.spoken ?? tile.title)
            .accessibilityValue(tile.state ?? "")
            .accessibilityAddTraits(tile.chosen ? [.isButton, .isSelected] : .isButton)
            .modifier(RoomsTileContext(name: tile.title, rows: tile.context))
            .overlay(alignment: .trailing) {
                if let edit {
                    Button(action: edit) {
                        Image(systemName: "pencil").font(.system(size: 12, weight: .bold))
                            .foregroundStyle(tile.chosen ? Brand.onAct : Brand.ink)
                            .frame(width: 26, height: RoomLayoutButtonRules.height).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(RoomDisplaysRules.editLayout), \(tile.title)")
                }
            }
            .onHover { hovering = $0 }
            .roomsTip(tile.title)
    }

    private func face(pencil: Bool, shape: RoundedRectangle) -> some View {
        let fill = tile.chosen ? Brand.act : hovering ? Brand.quietDeep : tile.make ? Color.clear
            : onCard ? Brand.surface : Brand.quiet
        return HStack(spacing: 0) {
            tile.drawing
                .environment(\.roomsSmallDrawing, true)
                .frame(width: RoomLayoutButtonRules.drawing.width, height: RoomLayoutButtonRules.drawing.height)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .padding(.leading, RoomLayoutButtonRules.lead)
                .padding(.trailing, RoomLayoutButtonRules.gap)
            // Beside the pencil a long name is a little smaller, never moved: a press moves nothing.
            Text(tile.title).font(.rooms(.small, .semibold)).lineLimit(1).truncationMode(.tail)
                .minimumScaleFactor(pencil ? 0.75 : 1)
            Spacer(minLength: 0)
            if tile.follows { sign("link") }
            if tile.opens != nil { sign(RoomsSymbol.chevronRight) }
        }
        .padding(.trailing, pencil ? 22 : RoomLayoutButtonRules.tail)
        .frame(maxWidth: .infinity)
        .frame(height: RoomLayoutButtonRules.height)
        .foregroundStyle(tile.chosen ? Brand.onAct : Brand.ink)
        .background(fill, in: shape)
        .overlay { if tile.next { shape.strokeBorder(Brand.honey, lineWidth: 3) } }
        .overlay {
            if tile.make { shape.strokeBorder(Brand.muted.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 3])) }
        }
        .contentShape(shape)
    }

    private func sign(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 11, weight: .semibold)).opacity(0.75)
            .frame(width: RoomLayoutButtonRules.sign - RoomLayoutButtonRules.tail, alignment: .leading)
            .accessibilityHidden(true)
    }
}

/// A head and shoulders: "Pick a person".
struct RoomsPersonDrawing: View {
    var body: some View {
        GeometryReader { space in
            let h = space.size.height
            ZStack(alignment: .bottom) {
                Brand.stageDark
                VStack(spacing: h * 0.08) {
                    Circle().fill(RoomTint.terracotta.color).frame(width: h * 0.38, height: h * 0.38)
                    UnevenRoundedRectangle(topLeadingRadius: h * 0.3, topTrailingRadius: h * 0.3)
                        .fill(RoomTint.terracotta.color).frame(width: h * 0.74, height: h * 0.36)
                }
            }
        }
        .accessibilityHidden(true)
    }
}
