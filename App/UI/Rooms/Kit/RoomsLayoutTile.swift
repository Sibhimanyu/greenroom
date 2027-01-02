//
//  RoomsLayoutTile.swift
//  Greenroom Rooms
//
//  The one tile of a choice that is a picture of something: a drawing over its name, the chosen one marked. What a
//  display shows and the backgrounds use it; the layouts are small buttons (`RoomsLayoutButtons`), with the same
//  drawings.
//

import SwiftUI

/// The tile as drawn. `width` fixes the drawing; nil fills what is offered, with two lines for the name.
struct RoomsTileFace<Drawing: View>: View {
    let title: String
    let chosen: Bool
    var width: CGFloat? = nil
    @ViewBuilder var drawing: () -> Drawing

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous)
        VStack(spacing: RoomsSpace.x1) {
            Color.clear
                .aspectRatio(16.0 / 9, contentMode: .fit)
                .frame(width: width, height: width.map { $0 * 9 / 16 })
                .overlay { drawing() }
                .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.tag, style: .continuous))
            Text(title).font(.rooms(.small, .semibold))
                .multilineTextAlignment(.center)
                // A third line only for a name that needs it ("Same as audience screen"): cut off, it said nothing.
                // One long word ("Bookshelves") is drawn smaller, never broken across two lines.
                .lineLimit(width == nil && title.contains(" ") ? 3 : 1)
                .minimumScaleFactor(0.7)
                .fixedSize(horizontal: false, vertical: width == nil)
                // Clear of the chosen ring, for every label alike.
                .padding(.horizontal, RoomsSpace.x1)
                .frame(width: width, height: width == nil ? nil : 16)
                .frame(minHeight: width == nil ? 34 : nil)
                .frame(maxWidth: width == nil ? .infinity : nil)
        }
        .padding(RoomsSpace.x1)
        .foregroundStyle(Brand.ink)
        .background(chosen ? Brand.liveSoft : Color.clear, in: shape)
        .overlay { if chosen { shape.strokeBorder(Brand.act, lineWidth: 2) } }
        .contentShape(shape)
    }
}

extension RoomGround {
    /// Its colour in the app's own drawings; nil for sand.
    var color: Color? {
        hex.map { Color(.sRGB, red: Double(($0 >> 16) & 0xFF) / 255, green: Double(($0 >> 8) & 0xFF) / 255, blue: Double($0 & 0xFF) / 255) }
    }
}

/// A recording layout's small drawing.
struct RoomsLayoutDrawing: View {
    let tiles: [RoomRecordingViewRules.Tile]
    /// At a button\u{2019}s size: gaps of a point at least, no symbol but Auto\u{2019}s mark.
    @Environment(\.roomsSmallDrawing) private var small

    /// The layout\u{2019}s own colour behind it; nil draws the schematic\u{2019}s dark one.
    private var ground: Color? { RoomGround(word: tiles.first?.ground).color }

    var body: some View {
        GeometryReader { space in
            ZStack(alignment: .topLeading) {
                if tiles.first?.isAuto == true {
                    Brand.honey
                    Image(systemName: "a.circle").font(.system(size: space.size.height * (small ? 0.72 : 0.46), weight: .medium))
                        .foregroundStyle(Brand.act)
                        .frame(width: space.size.width, height: space.size.height)
                } else {
                    ground ?? Brand.stageDark
                }
                ForEach(Array(tiles.filter { !$0.isAuto }.enumerated()), id: \.offset) { _, tile in
                    Group {
                        if tile.isPanel { RoomPanelMark().clipShape(shape(tile)) }
                        else if let key = tile.picture {
                            RoomsPartPicture(url: RoomPictureStore.listedURL(forKey: key), whole: tile.whole).clipShape(shape(tile))
                        }
                        else { shape(tile).fill(tile.isScreen ? Brand.paper : tile.tint.color) }
                    }
                        // A screen is as white as a white ground: its edge is drawn.
                        .overlay { if ground != nil && tile.isScreen { shape(tile).stroke(Brand.ink.opacity(0.25), lineWidth: 1) } }
                        .frame(width: max(1, tile.rect.width * space.size.width - (small ? 1 : 0)),
                               height: max(1, tile.rect.height * space.size.height - (small ? 1 : 0)))
                        .offset(x: tile.rect.minX * space.size.width + (small ? 0.5 : 0),
                                y: tile.rect.minY * space.size.height + (small ? 0.5 : 0))
                }
            }
        }
        // And a white drawing has an edge on a white card.
        .overlay {
            if ground != nil {
                RoundedRectangle(cornerRadius: small ? 4 : RoomsCorner.tag, style: .continuous)
                    .strokeBorder(Brand.ink.opacity(0.2), lineWidth: 1)
            }
        }
        .accessibilityHidden(true)
    }

    private func shape(_ tile: RoomRecordingViewRules.Tile) -> AnyShape {
        switch tile.shape {
        case .circle: return AnyShape(Circle())
        // A head and shoulders.
        case .cutout: return AnyShape(UnevenRoundedRectangle(topLeadingRadius: 40, topTrailingRadius: 40))
        case .rectangle: return AnyShape(Rectangle())
        case .rounded: return AnyShape(RoundedRectangle(cornerRadius: small ? 1.5 : 3, style: .continuous))
        }
    }
}

/// A symbol where there is nothing truer to draw.
struct RoomsSymbolDrawing: View {
    let icon: String

    var body: some View {
        ZStack {
            Brand.quietDeep
            Image(systemName: icon).font(.system(size: 17))
        }
        .accessibilityHidden(true)
    }
}

/// A picture part in small: its picture, or where that is not on this Mac a quiet grey box with a photo mark.
struct RoomsPartPicture: View {
    let url: URL?
    var whole = false
    @Environment(\.roomsSmallDrawing) private var small

    var body: some View {
        if let url, let image = RoomPictureThumbnails.image(url) {
            if whole {
                Color.clear.overlay { Image(decorative: image, scale: 1).resizable().scaledToFit() }
            } else {
                RoomsFilledPicture(Image(decorative: image, scale: 1))
            }
        } else {
            ZStack {
                Brand.quietDeep
                if !small { Image(systemName: "photo").font(.system(size: 13)).foregroundStyle(Brand.muted) }
            }
        }
    }
}

/// A picture file in small.
struct RoomsPictureDrawing: View {
    let url: URL?

    var body: some View {
        ZStack {
            Brand.quiet
            if let url, let image = RoomPictureThumbnails.image(url) {
                RoomsFilledPicture(Image(decorative: image, scale: 1))
            }
        }
        .accessibilityHidden(true)
    }
}

/// A background by its name in Room settings and Settings: a built-in picture as it looks, else a symbol.
struct RoomsBackgroundDrawing: View {
    let id: String

    var body: some View {
        if let preset = CameraBackgroundPreset(rawValue: id) {
            // A render has no bundle: the file in the repo.
            RoomsPictureDrawing(url: preset.url ?? RoomsResource.url(preset.fileName, "jpg", in: "App/Stage/Backgrounds"))
        } else {
            RoomsSymbolDrawing(icon: id == "normal" ? RoomsSymbol.person : id == "blur" ? "drop.halffull" : "photo")
        }
    }
}

/// One tile of a grid.
struct RoomsTile: Identifiable {
    var id: String
    var title: String
    var chosen = false
    /// What VoiceOver says, where the title is not enough.
    var spoken: String? = nil
    var drawing: AnyView
    var press: () -> Void
    /// A picture of the room's own has its remove button.
    var remove: (() -> Void)? = nil
    /// The press opens these choices instead.
    var menu: (() -> [RoomsMenuRow])? = nil
    /// What a right click offers.
    var context: (() -> [RoomsMenuRow])? = nil
    // What only a layout\u{2019}s button reads (`RoomsLayoutButtons`).
    /// The room\u{2019}s own: its name may be cut, and a pencil edits it.
    var own = false
    /// "Make your own": a dashed edge, and a plus where the drawing is.
    var make = false
    /// It is the other side\u{2019}s layout: a link says so.
    var follows = false
    /// It opens a page of its own; this is the name its room is measured by, whatever it is called now.
    var opens: String? = nil
    /// The yellow edge: got ready, not yet on.
    var next = false
    /// What VoiceOver says it is now, such as "Next": never by its colour alone.
    var state: String? = nil
}

/// For the render that checks a press moves nothing: told where each thing that can be pressed stands.
struct RoomsFrameProbe: EnvironmentKey { static let defaultValue: ((String, CGRect) -> Void)? = nil }

extension EnvironmentValues {
    var roomsFrameProbe: ((String, CGRect) -> Void)? {
        get { self[RoomsFrameProbe.self] }
        set { self[RoomsFrameProbe.self] = newValue }
    }
}

private struct RoomsProbed: ViewModifier {
    let id: String
    @Environment(\.roomsFrameProbe) private var probe

    @ViewBuilder func body(content: Content) -> some View {
        if let probe {
            content.onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { probe(id, $0) }
        } else {
            content
        }
    }
}

extension View {
    func roomsFrameProbe(_ id: String) -> some View { modifier(RoomsProbed(id: id)) }
}

/// Tiles in rows of three or four, all one size, a short last row centred.
struct RoomsTileGrid: View {
    let tiles: [RoomsTile]
    var columns: Int? = nil

    var body: some View {
        RoomsTileRows(columns: columns ?? RoomsTileRules.columns(tiles.count)) {
            ForEach(tiles) { tile in
                pressed(tile)
                .roomsFrameProbe(tile.id)
                .accessibilityLabel(tile.spoken ?? tile.title)
                .accessibilityValue(tile.state ?? "")
                .accessibilityAddTraits(tile.chosen ? [.isButton, .isSelected] : .isButton)
                .modifier(RoomsTileContext(name: tile.title, rows: tile.context))
                .overlay(alignment: .topTrailing) {
                    if let remove = tile.remove {
                        Button(action: remove) {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(Brand.ink, Brand.surface)
                                .padding(RoomsSpace.x2).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .roomsTip("Remove")
                        .accessibilityLabel("Remove \(tile.spoken ?? tile.title)")
                    }
                }
            }
        }
    }

    @ViewBuilder private func pressed(_ tile: RoomsTile) -> some View {
        if let menu = tile.menu {
            RoomsMenuButton(name: tile.spoken ?? tile.title, header: [tile.title], rows: menu) {
                RoomsTileFace(title: tile.title, chosen: tile.chosen) { tile.drawing }
            }
        } else {
            Button(action: tile.press) {
                RoomsTileFace(title: tile.title, chosen: tile.chosen) { tile.drawing }
            }
            .buttonStyle(.plain)
        }
    }
}

struct RoomsTileContext: ViewModifier {
    let name: String
    let rows: (() -> [RoomsMenuRow])?

    @ViewBuilder func body(content: Content) -> some View {
        if let rows { content.roomsContextMenu(name: name, rows: rows) } else { content }
    }
}

struct RoomsTileRows: Layout {
    var columns: Int
    var gap: CGFloat = RoomsSpace.x1

    private func cell(_ width: CGFloat) -> CGFloat { max(0, (width - gap * CGFloat(columns - 1)) / CGFloat(max(columns, 1))) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 0)).width
        let rows = RoomsTileRules.rows(subviews.count, columns: columns)
        let cell = cell(width)
        let heights = rows.map { row in row.map { subviews[$0].sizeThatFits(.init(width: cell, height: nil)).height }.max() ?? 0 }
        return CGSize(width: width, height: heights.reduce(0, +) + gap * CGFloat(max(rows.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let cell = cell(bounds.width)
        var y = bounds.minY
        for row in RoomsTileRules.rows(subviews.count, columns: columns) {
            let used = cell * CGFloat(row.count) + gap * CGFloat(row.count - 1)
            var x = bounds.minX + (bounds.width - used) / 2
            var tallest: CGFloat = 0
            for index in row {
                let size = subviews[index].sizeThatFits(.init(width: cell, height: nil))
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: .init(width: cell, height: size.height))
                tallest = max(tallest, size.height)
                x += cell + gap
            }
            y += tallest + gap
        }
    }
}
