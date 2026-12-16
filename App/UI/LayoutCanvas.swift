//
//  LayoutCanvas.swift
//  Greenroom
//
//  The layout editor's picture: one display, drawn at its real shape, with the
//  pieces on it as things you can drag, resize and key around.
//
//  How it is built (DESIGN.md, Affordances; the BubbleDragLayer pattern in
//  WebcamShapePreview):
//    - Every gesture is measured in the canvas's own named space, a layer that
//      never moves, so a tile moving under the pointer cannot feed back into
//      the number the drag reads.
//    - The resize handles are siblings of the tiles, not children, so they keep
//      their identity (and the gesture in flight) while the tile resizes.
//    - Keyboard focus lives on a layer UNDER everything. Clicking bare canvas
//      arms the keys; clicking a tile works the tile, and its gesture sets
//      focus itself so the arrows are live straight afterwards.
//    - Gestures go on before `.position`, with an explicit contentShape.
//    - Nothing animates mid-drag. Drops, removals and spring-backs do.
//
//  The arithmetic (snapping, overlap, free space, minimums) is
//  LayoutGeometry's, so this file only draws and routes input.
//
import SwiftUI
import AppKit

// MARK: - What the canvas is told

/// One display as the editor needs it: a name and the usable area in points,
/// which sets the aspect, the real-size readout and the per-display minimums.
struct LayoutDisplaySpace: Equatable {
    var name: String
    var size: CGSize
    var connected = true

    var aspect: CGFloat { min(max(size.width / max(size.height, 1), 1.2), 3.0) }
}

/// How a piece is drawn and named, decided by the page (which knows what is
/// installed and whether Accessibility is granted).
struct LayoutPieceLook {
    var name: String
    var icon: NSImage?
    var symbol: String
    /// An app that is not on this Mac: drawn dashed, "Not on this Mac".
    var missing = false
    /// A reason this piece will not be moved at Start (Accessibility).
    var warning: String?
    /// A meeting view, which gets a small diagram of itself on the canvas.
    var meetingView: MeetingView?
    /// A view piece while custom UI is off: drawn dashed, skipped at Start.
    /// A view piece while the views are switched off: drawn dashed, skipped at Start.
    var comingLater = false
}

extension LayoutPieceLook {
    /// Thumbnails draw only the app icon; this is the look for a card that has no
    /// page state (onboarding).
    static func thumbnail(_ piece: LayoutPiece) -> LayoutPieceLook {
        LayoutPieceLook(name: "", icon: piece.kind.app.flatMap { LayoutIcons.icon($0.bundleID) }, symbol: "")
    }
}

/// What travels from a palette chip to a canvas when dragged.
enum LayoutPalettePayload {
    private static let prefix = "greenroom-layout-piece:"

    static func string(for kind: LayoutPiece.Kind) -> String {
        switch kind {
        case .meeting: return prefix + "meeting"
        case .chat: return prefix + "chat"
        case let .app(app): return prefix + "app:" + app.bundleID
        case let .view(view, _): return prefix + "view:" + view.rawValue
        case .roomScreen: return prefix + "roomScreen"
        case .recordingPanel: return prefix + "recordingPanel"
        }
    }

    static func kind(from string: String) -> LayoutPiece.Kind? {
        guard string.hasPrefix(prefix) else { return nil }
        let rest = String(string.dropFirst(prefix.count))
        if rest == "meeting" { return .meeting(fillsDisplay: false, startsHidden: false) }
        if rest == "chat" { return .chat }
        if rest == "roomScreen" { return .roomScreen }
        if rest == "recordingPanel" { return .recordingPanel }
        if rest.hasPrefix("view:") {
            return MeetingView(rawValue: String(rest.dropFirst(5))).map { .view($0, startsHidden: false) }
        }
        if rest.hasPrefix("app:") { return .app(AppPiece(bundleID: String(rest.dropFirst(4)))) }
        return nil
    }
}

// MARK: - Crossing to another display

/// What the canvases of a layout with extra displays share so a piece can be dragged from one to
/// any other (R51). The page owns the rules (`LayoutTemplate.movingPiece`); a canvas only reports
/// where the pointer is, in the coordinates of the pair.
struct LayoutCrossing {
    static let space = "LayoutCanvasPair"
    /// This canvas's surface in the pair's space (nil until it has been laid out).
    var ownFrame: CGRect?
    /// The pointer is at `point` (pair space) with piece `id`. True while it is over another
    /// canvas; the page then shows where the piece would land, or why it cannot.
    var hover: (_ id: UUID, _ point: CGPoint) -> Bool
    /// The pointer was let go over another canvas. True when the piece moved.
    var drop: (_ id: UUID, _ point: CGPoint) -> Bool
    /// Send the selected piece to another display, at the same place: a named one (the right-click
    /// menu) or the neighbour `step` canvases along (Option-arrow).
    var send: (_ id: UUID, _ to: Target) -> Void
    /// The other displays' canvases, in order, for the right-click menu.
    var otherSlots: [LayoutSlot] = []
    /// How many canvases the workspace has, for the menu's words ("Move to display 3").
    var displayCount = 2

    enum Target { case slot(LayoutSlot), step(Int), nextOrPrevious }
}

/// A piece being dragged over this canvas from the other one: where it would land, or why not.
struct LayoutCrossPreview: Equatable {
    var rect: UnitRect?
    var reason: String?
}

/// Each canvas reports its surface frame in the pair's space.
struct LayoutCanvasFrames: PreferenceKey {
    static var defaultValue: [LayoutSlot: CGRect] = [:]
    static func reduce(value: inout [LayoutSlot: CGRect], nextValue: () -> [LayoutSlot: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

/// Asks a canvas to take the keyboard (after a piece moved onto it).
struct LayoutFocusRequest: Equatable {
    var slot: LayoutSlot
    var tick: Int
}

// MARK: - The canvas

struct LayoutCanvas: View {
    @Binding var pieces: [LayoutPiece]
    @Binding var selection: UUID?
    let display: LayoutDisplaySpace
    let look: (LayoutPiece) -> LayoutPieceLook
    /// Whether the template may take one more of this (limits live on the model).
    let accepts: (LayoutPiece.Kind) -> Bool
    /// Told when the person touches this canvas, so the palette knows where to add.
    let onActivate: () -> Void
    /// A short reason something was not done ("No room for Chat").
    let onNotice: (String) -> Void
    /// Draws the title row above the canvas. Off when the page supplies its own.
    var showsHeader = true
    /// Which display this is.
    var slot: LayoutSlot = .main
    /// The second display's "Second" menu, in place of its name (Direction A).
    var titleMenu: AnyView?
    /// The labelled "Add a window" button the page supplies, drawn under this canvas (R50.7).
    var addWindow: AnyView?
    /// The dashed strip beside the main canvas that adds a second display (R29.3): as tall as the
    /// canvas, at its right edge. Only the main canvas has one, and only without a second display.
    var trailingStrip: AnyView?
    /// The strip's width; the header keeps this much (and the 6pt gap) clear at its right edge.
    var trailingStripWidth: CGFloat = 0
    private var trailingStripReserve: CGFloat { trailingStrip == nil ? 0 : trailingStripWidth + 6 }
    /// This layout has a second display: the editor's canvases are two (`crossing` is its drag between them).
    private var hasSecondDisplay: Bool { crossing != nil }
    /// Drag between the two displays; nil on a one-display layout.
    var crossing: LayoutCrossing?
    /// A piece from the other display is over this canvas right now.
    var incoming: LayoutCrossPreview?
    /// Why the last drop here was refused, shown briefly.
    var refusal: String?
    var focusRequest: LayoutFocusRequest?
    /// What an empty canvas says (Leave my windows alone says where its windows are).
    var emptyText = LayoutEditorRules.emptyCanvasText

    @State private var drag: DragState?
    /// Esc cancelled the drag in flight: the gesture keeps reporting until the button
    /// comes up, and must not start it again.
    @State private var dragCancelled = false
    @State private var hoverID: UUID?
    @State private var dropTargeted = false
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let space = "LayoutCanvas.space"
    /// The padding around the drawn display (`LayoutEditorRules.canvasWidths` needs it).
    static let bezelInset: CGFloat = 8
    private static let handleSize: CGFloat = 8
    private static let tileInset: CGFloat = 1

    private struct DragState: Equatable {
        enum Mode: Equatable { case move, resize(LayoutGeometry.Handle) }
        var id: UUID
        var mode: Mode
        var start: UnitRect
        var rect: UnitRect
        var guidesX: [Double] = []
        var guidesY: [Double] = []
        var invalid = false
        var moved = false
        /// The pointer is over the other display's canvas: the tile waits where it was.
        var crossing = false
    }

    // MARK: Body

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // The header sits over the canvas, not over the strip: its right edge is the canvas's.
            if showsHeader { header.padding(.trailing, trailingStripReserve) }
            if let trailingStrip {
                HStack(alignment: .top, spacing: 6) {
                    bezel
                    trailingStrip.frame(width: trailingStripWidth)
                }
            } else {
                bezel
            }
            // R50.7: the way to put a window on THIS display, in words, under its canvas.
            if let addWindow { addWindow.padding(.trailing, trailingStripReserve) }
        }
    }

    /// One line: the display's name (or, for the second display, its "Second" menu). Show on screen
    /// sits on the workspace's title row. The resolution is not drawn: it is in the piece's inspector.
    private var header: some View {
        HStack(spacing: 8) {
            headerLeading
            Spacer(minLength: 4)
        }
    }

    private var headerLeading: some View {
        HStack(spacing: 8) {
            if let titleMenu {
                titleMenu
            } else {
                Text(display.name.uppercased())
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .tracking(0.8)
                    .foregroundStyle(Brand.link)
            }
            if !display.connected {
                Text("not connected")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// The display's own shape, in a thin bezel so handles at the edges are not
    /// clipped and the canvas reads as a screen rather than a box.
    private var bezel: some View {
        surface.aspectRatio(display.aspect, contentMode: .fit)
            .padding(Self.bezelInset)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.secondary.opacity(0.25)))
    }

    private var surface: some View {
        surfaceBody
            .background(GeometryReader { geo in
                Color.clear.preference(key: LayoutCanvasFrames.self,
                                       value: [slot: geo.frame(in: .named(LayoutCrossing.space))])
            })
            .onChange(of: focusRequest) { _, request in
                if let request, request.slot == slot { focused = true }
            }
    }

    private var surfaceBody: some View {
        GeometryReader { geo in
            let canvas = geo.size
            ZStack(alignment: .topLeading) {
                // Focus layer: under the controls (see the file note).
                Color.clear
                    .contentShape(Rectangle())
                    .focusable()
                    .focusEffectDisabled()
                    .focused($focused)
                    .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow,
                                       .delete, .deleteForward, .tab, .escape], action: handleKey)
                    // The system's own Delete command, in case the key press is not delivered.
                    .onDeleteCommand { removeSelection() }
                    .onTapGesture {
                        selection = nil
                        takeKeyboard()
                        onActivate()
                    }

                RoundedRectangle(cornerRadius: 6)
                    .fill(Color(nsColor: .windowBackgroundColor).opacity(0.5))
                    .allowsHitTesting(false)

                if drag != nil || dropTargeted { gridDots(canvas) }
                if pieces.isEmpty { emptyHint }

                ForEach(pieces) { piece in tile(piece, canvas: canvas) }

                guides(canvas)

                if let selected = pieces.first(where: { $0.id == selection }) {
                    ForEach(LayoutGeometry.Handle.allCases, id: \.self) { handle in
                        handleView(handle, piece: selected, canvas: canvas)
                    }
                }

                if let d = drag, d.moved { readout(d, canvas: canvas) }

                if let incoming { incomingOverlay(incoming, canvas: canvas) }

                if let refusal {
                    Text(refusal)
                        .font(.system(size: 11, weight: .medium))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .greenroomGlass(in: Capsule())
                        .frame(maxWidth: max(canvas.width - 16, 40))
                        .position(x: canvas.width / 2, y: min(30, canvas.height / 2))
                        .transition(.opacity)
                        .zIndex(6)
                        .allowsHitTesting(false)
                        .accessibilityAddTraits(.isStaticText)
                }

                // The canvas's own ring: armed for the keyboard, a drop is coming, or a piece
                // from the other display is over it.
                if focused || dropTargeted || incoming != nil {
                    let active = dropTargeted || incoming != nil
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Brand.green.opacity(active ? 0.9 : 0.35),
                                      style: StrokeStyle(lineWidth: 2, dash: active ? [5, 3] : []))
                        .allowsHitTesting(false)
                }
            }
            .coordinateSpace(name: Self.space)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(LayoutEditorRules.spokenCanvas(name: display.name))
            .dropDestination(for: String.self) { items, location in
                drop(items, at: location, canvas: canvas)
            } isTargeted: { dropTargeted = $0 }
        }
    }

    // MARK: Pieces

    private func liveRect(_ piece: LayoutPiece) -> UnitRect {
        if let d = drag, d.id == piece.id { return d.rect }
        return piece.rect
    }

    private func frame(of rect: UnitRect, canvas: CGSize) -> CGRect {
        CGRect(x: rect.x * canvas.width, y: rect.y * canvas.height,
               width: rect.w * canvas.width, height: rect.h * canvas.height)
    }

    private func tile(_ piece: LayoutPiece, canvas: CGSize) -> some View {
        let rect = liveRect(piece)
        let box = frame(of: rect, canvas: canvas).insetBy(dx: Self.tileInset, dy: Self.tileInset)
        let isSelected = selection == piece.id
        let isDragging = drag?.id == piece.id
        let readout = LayoutGeometry.pointSize(of: rect, display: display.size)
        let span = LayoutGeometry.cellSpan(of: rect)
        let appearance = look(piece)
        let drawn = LayoutPieceTile(piece: piece, look: appearance, size: box.size,
                               pointSize: readout, columns: span.cols.count,
                               selected: isSelected, invalid: isDragging && (drag?.invalid ?? false),
                               startsHidden: VisibilitySymbol.startsHidden.dashed && !Visibility.onMyScreen(piece: piece).isOn)
            .frame(width: box.width, height: box.height)
        // The gesture goes before .position: that modifier fills its parent, so a
        // gesture added after it would answer across the whole canvas.
        return drawn
            .contentShape(Rectangle())
            .overlay(RoundedRectangle(cornerRadius: 5)
                .strokeBorder(Brand.green.opacity(0.7), lineWidth: 1)
                .opacity(hoverID == piece.id && !isSelected && drag == nil ? 1 : 0)
                .allowsHitTesting(false))
            .gesture(moveGesture(piece, canvas: canvas))
            .contextMenu { pieceMenu(piece) }
            .onHover { inside in
                if inside { hoverID = piece.id } else if hoverID == piece.id { hoverID = nil }
                (inside ? (NSCursor.openHand) : NSCursor.arrow).set()
            }
            .opacity(isDragging && (drag?.crossing ?? false) ? 0.35 : 1)
            .zIndex(isDragging ? 2 : (isSelected ? 1 : 0))
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
            .position(x: box.midX, y: box.midY)
            .modifier(TileAccessibility(
                name: LayoutEditorRules.spokenPiece(
                    name: appearance.name, columns: span.cols.count,
                    onMyScreen: Visibility.onMyScreen(piece: piece).isOn),
                value: spokenSpan(span), selected: isSelected,
                select: { select(piece.id) },
                nudge: { nudge(piece.id, cols: $0, rows: $1) },
                grow: { grow(piece.id, cols: $0, rows: $1) },
                remove: { remove(piece.id) },
                flipMine: LayoutEditorRules.offersMyScreenAction(piece: piece) ? { flipEye(piece) } : nil,
                sendAcross: crossing == nil ? nil : { crossing?.send(piece.id, .nextOrPrevious) }))
    }

    /// The piece's right-click menu: the rows are `LayoutEditorRules.pieceMenu`'s.
    @ViewBuilder
    private func pieceMenu(_ piece: LayoutPiece) -> some View {
        let isApp = piece.kind.app != nil
        ForEach(LayoutEditorRules.pieceMenu(piece: piece, slot: slot, otherSlots: crossing?.otherSlots ?? []),
                id: \.self) { action in
            if action == .remove { Divider() }
            Button(role: action == .remove ? .destructive : nil) {
                switch action {
                case let .moveToDisplay(target): crossing?.send(piece.id, .slot(target))
                case .showOnMyScreen, .hideOnMyScreen: flipEye(piece)
                case .remove: remove(piece.id)
                }
            } label: {
                Text(LayoutEditorRules.title(for: action, isApp: isApp, displayCount: crossing?.displayCount ?? 2))
            }
        }
    }

    private func spokenSpan(_ span: (cols: ClosedRange<Int>, rows: ClosedRange<Int>)) -> String {
        "columns \(span.cols.lowerBound) to \(span.cols.upperBound), rows \(span.rows.lowerBound) to \(span.rows.upperBound)"
    }

    private var emptyHint: some View {
        VStack(spacing: 6) {
            Image(systemName: VisibilitySymbol.noPieces.name)
                .font(.system(size: 22, weight: .light))
            Text(emptyText)
                .font(.callout)
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }

    /// Where a piece from the other display would land (a soft green box) or, when it cannot
    /// land, the reason.
    @ViewBuilder
    private func incomingOverlay(_ preview: LayoutCrossPreview, canvas: CGSize) -> some View {
        if let rect = preview.rect {
            let box = frame(of: rect, canvas: canvas).insetBy(dx: Self.tileInset, dy: Self.tileInset)
            RoundedRectangle(cornerRadius: 5)
                .fill(Brand.green.opacity(0.16))
                .overlay(RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(Brand.green.opacity(0.9), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
                .frame(width: box.width, height: box.height)
                .position(x: box.midX, y: box.midY)
                .allowsHitTesting(false)
                .zIndex(3)
        } else if let reason = preview.reason {
            Text(reason)
                .font(.system(size: 11, weight: .medium))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .greenroomGlass(in: Capsule())
                .frame(maxWidth: max(canvas.width - 16, 40))
                .position(x: canvas.width / 2, y: canvas.height / 2)
                .allowsHitTesting(false)
                .zIndex(6)
        }
    }

    // MARK: Grid, guides, readout

    private func gridDots(_ canvas: CGSize) -> some View {
        Canvas { context, size in
            let n = LayoutGeometry.divisions
            for i in 0...n {
                for j in 0...n {
                    let p = CGPoint(x: size.width * CGFloat(i) / CGFloat(n), y: size.height * CGFloat(j) / CGFloat(n))
                    context.fill(Path(ellipseIn: CGRect(x: p.x - 1.2, y: p.y - 1.2, width: 2.4, height: 2.4)),
                                 with: .color(.secondary.opacity(0.45)))
                }
            }
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func guides(_ canvas: CGSize) -> some View {
        if let d = drag {
            ForEach(Array(d.guidesX.enumerated()), id: \.offset) { _, x in
                Rectangle().fill(Brand.green).frame(width: 1, height: canvas.height)
                    .position(x: x * canvas.width, y: canvas.height / 2)
                    .allowsHitTesting(false)
            }
            ForEach(Array(d.guidesY.enumerated()), id: \.offset) { _, y in
                Rectangle().fill(Brand.green).frame(width: canvas.width, height: 1)
                    .position(x: canvas.width / 2, y: y * canvas.height)
                    .allowsHitTesting(false)
            }
        }
    }

    /// The real size in points while a piece is being moved or resized, in mono
    /// because it is a machine fact.
    private func readout(_ d: DragState, canvas: CGSize) -> some View {
        let size = LayoutGeometry.pointSize(of: d.rect, display: display.size)
        let box = frame(of: d.rect, canvas: canvas)
        return Text("\(size.w) \u{00D7} \(size.h)")
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.black.opacity(0.78)))
            .position(x: min(max(box.midX, 44), canvas.width - 44),
                      y: min(max(box.minY + 16, 12), canvas.height - 12))
            .zIndex(5)
            .allowsHitTesting(false)
    }

    // MARK: Starts hidden

    /// Flips "starts hidden on my screen" (opens minimised for another app). The rule is `Visibility.flippedEye`; this
    /// only writes the result, so the undo recorder still sees one change. A workspace has no "everyone sees"
    /// mark or switch: it only tiles windows (layouts-builder R50).
    private func flipEye(_ piece: LayoutPiece) {
        guard let i = pieces.firstIndex(where: { $0.id == piece.id }) else { return }
        let next = Visibility.flippedEye(pieces[i])
        if next != pieces[i] { pieces[i] = next }
    }

    // MARK: Handles

    private func handlePoint(_ handle: LayoutGeometry.Handle, in box: CGRect) -> CGPoint {
        let x = handle.movesLeft ? box.minX : (handle.movesRight ? box.maxX : box.midX)
        let y = handle.movesTop ? box.minY : (handle.movesBottom ? box.maxY : box.midY)
        return CGPoint(x: x, y: y)
    }

    private func handleView(_ handle: LayoutGeometry.Handle, piece: LayoutPiece, canvas: CGSize) -> some View {
        let box = frame(of: liveRect(piece), canvas: canvas)
        let isActive = drag?.id == piece.id && drag?.mode == .resize(handle)
        return RoundedRectangle(cornerRadius: 2)
            .fill(isActive ? Brand.green : Color(nsColor: .controlBackgroundColor))
            .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Brand.green, lineWidth: 1.5))
            .frame(width: Self.handleSize, height: Self.handleSize)
            .frame(width: 18, height: 18)
            .contentShape(Rectangle())
            .gesture(resizeGesture(piece, handle: handle, canvas: canvas))
            .onHover { inside in (inside ? Self.cursor(for: handle) : NSCursor.arrow).set() }
            .zIndex(4)
            .position(handlePoint(handle, in: box))
            .accessibilityHidden(true)   // the tile itself carries the actions
    }

    private static func cursor(for handle: LayoutGeometry.Handle) -> NSCursor {
        switch handle {
        case .left, .right: return .resizeLeftRight
        case .top, .bottom: return .resizeUpDown
        default:
            if #available(macOS 15.0, *) {
                let diagonal: NSCursor.FrameResizePosition = (handle == .topLeft || handle == .bottomRight)
                    ? (handle == .topLeft ? .topLeft : .bottomRight)
                    : (handle == .topRight ? .topRight : .bottomLeft)
                return NSCursor.frameResize(position: diagonal, directions: [.inward, .outward])
            }
            return .crosshair
        }
    }

    // MARK: Gestures

    private func threshold(_ canvas: CGSize) -> Double { 8 / Double(max(canvas.width, canvas.height, 1)) }

    private func neighbours(of id: UUID) -> [UnitRect] { pieces.filter { $0.id != id }.map(\.rect) }

    private func unit(_ point: CGPoint, canvas: CGSize) -> CGPoint {
        CGPoint(x: point.x / max(canvas.width, 1), y: point.y / max(canvas.height, 1))
    }

    /// A click on a piece gives this canvas the keys. A text field elsewhere on the page (the
    /// layout name) may still hold the window's first responder and would eat Delete, so let it go first.
    private func takeKeyboard() {
        NSApp.keyWindow?.makeFirstResponder(nil)
        focused = true
    }

    /// A point of this canvas in the pair's space, for the other canvas to be found by.
    private func pairPoint(_ point: CGPoint) -> CGPoint {
        let origin = crossing?.ownFrame?.origin ?? .zero
        return CGPoint(x: origin.x + point.x, y: origin.y + point.y)
    }

    private func select(_ id: UUID) {
        selection = id
        takeKeyboard()
        onActivate()
    }

    private func moveGesture(_ piece: LayoutPiece, canvas: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
            .onChanged { value in
                if dragCancelled { return }
                if drag == nil {
                    select(piece.id)
                    drag = DragState(id: piece.id, mode: .move, start: piece.rect, rect: piece.rect)
                }
                guard var d = drag, d.id == piece.id, d.mode == .move else { return }
                let t = value.translation
                // A click is not a drag: a layout migrated off the grid keeps
                // its numbers until somebody actually moves it.
                if !d.moved && hypot(t.width, t.height) < 3 { return }
                d.moved = true
                // Over the other display's canvas the tile waits where it was; that canvas
                // shows where it would land.
                d.crossing = crossing?.hover(piece.id, pairPoint(value.location)) ?? false
                if d.crossing {
                    d.rect = d.start
                    d.guidesX = []
                    d.guidesY = []
                    d.invalid = false
                    drag = d
                    return
                }
                let origin = CGPoint(x: d.start.x + t.width / canvas.width, y: d.start.y + t.height / canvas.height)
                let others = neighbours(of: piece.id)
                let snap = LayoutGeometry.snapMove(d.start, toOrigin: origin, neighbours: others,
                                                   threshold: threshold(canvas))
                d.rect = snap.rect
                d.guidesX = snap.guidesX
                d.guidesY = snap.guidesY
                d.invalid = LayoutGeometry.hasOverlap(snap.rect, with: others)
                drag = d
            }
            .onEnded { value in
                if dragCancelled { dragCancelled = false; drag = nil; return }
                finishMove(piece, pointer: value.location, canvas: canvas)
            }
    }

    private func finishMove(_ piece: LayoutPiece, pointer: CGPoint, canvas: CGSize) {
        guard let d = drag, d.id == piece.id, d.mode == .move, d.moved else { drag = nil; return }
        if d.crossing, let crossing {
            // Over the other display: it moves there, or springs back and that canvas says why.
            let moved = crossing.drop(piece.id, pairPoint(pointer))
            withAnimation(animation(moved ? .snappy(duration: 0.25) : .easeInOut(duration: 0.25))) { drag = nil }
            return
        }
        guard d.invalid else {
            commit(d.rect, for: piece.id)
            drag = nil
            return
        }
        let minimum = LayoutGeometry.minimumUnitSize(for: piece.kind, display: display.size)
        if let landed = LayoutGeometry.resolveDrop(d.rect, pointer: unit(pointer, canvas: canvas),
                                                   others: neighbours(of: piece.id), minimum: minimum) {
            withAnimation(animation(.snappy(duration: 0.25))) {
                commit(landed, for: piece.id)
                drag = nil
            }
        } else {
            // Nowhere to land: back to where it was.
            withAnimation(animation(.easeInOut(duration: 0.25))) { drag = nil }
        }
    }

    private func resizeGesture(_ piece: LayoutPiece, handle: LayoutGeometry.Handle, canvas: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
            .onChanged { value in
                if dragCancelled { return }
                if drag == nil {
                    takeKeyboard()
                    onActivate()
                    drag = DragState(id: piece.id, mode: .resize(handle), start: piece.rect, rect: piece.rect)
                }
                guard var d = drag, d.id == piece.id, d.mode == .resize(handle) else { return }
                let t = value.translation
                if !d.moved && hypot(t.width, t.height) < 2 { return }
                d.moved = true
                let delta = CGPoint(x: t.width / canvas.width, y: t.height / canvas.height)
                let result = LayoutGeometry.snapResize(
                    d.start, handle: handle, delta: delta, neighbours: neighbours(of: piece.id),
                    minimum: LayoutGeometry.minimumUnitSize(for: piece.kind, display: display.size),
                    threshold: threshold(canvas))
                d.rect = result.rect
                d.guidesX = result.guidesX
                d.guidesY = result.guidesY
                drag = d
            }
            .onEnded { _ in
                if dragCancelled { dragCancelled = false; drag = nil; return }
                if let d = drag, d.id == piece.id, d.moved { commit(d.rect, for: piece.id) }
                drag = nil
            }
    }

    private func animation(_ a: Animation) -> Animation? { reduceMotion ? nil : a }

    private func commit(_ rect: UnitRect, for id: UUID) {
        guard let i = pieces.firstIndex(where: { $0.id == id }) else { return }
        pieces[i] = LayoutEditorRules.adjusting(pieces[i], to: rect)
    }

    // MARK: Keyboard and VoiceOver

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        let keys: [KeyEquivalent: LayoutKey] = [.delete: .delete, .deleteForward: .deleteForward, .leftArrow: .left,
                                                .rightArrow: .right, .upArrow: .up, .downArrow: .down,
                                                .tab: .tab, .escape: .escape]
        guard let key = keys[press.key] else { return .ignored }
        let action = LayoutKeyRules.action(for: key, shift: press.modifiers.contains(.shift),
                                           option: press.modifiers.contains(.option),
                                           hasSelection: selection != nil, hasOtherDisplay: crossing != nil,
                                           isDragging: drag != nil)
        let id = selection
        switch action {
        case .ignore: return .ignored
        case let .cycle(backwards): return cycle(backwards: backwards)
        case .deselect: selection = nil
        case .remove: removeSelection()
        case .cancelDrag:
            dragCancelled = true
            withAnimation(animation(.easeInOut(duration: 0.2))) { drag = nil }
        case let .nudge(cols, rows): if let id { nudge(id, cols: cols, rows: rows) }
        case let .grow(cols, rows): if let id { grow(id, cols: cols, rows: rows) }
        case let .sendToDisplay(step):
            if let id { crossing?.send(id, .step(step)) }
        }
        return .handled
    }

    /// Reading order, so Tab walks the canvas the way the eye does.
    /// Past the last one it lets go, so the next canvas takes the keys and the
    /// keyboard is never trapped here.
    private func cycle(backwards: Bool) -> KeyPress.Result {
        let order = LayoutKeyRules.readingOrder(pieces)
        guard let next = LayoutKeyRules.cycleTarget(order: order, current: selection, backwards: backwards) else {
            return .ignored
        }
        selection = next
        return .handled
    }

    /// Delete: the selected piece goes.
    private func removeSelection() {
        if case let .piece(id) = LayoutKeyRules.removal(selection: selection) { remove(id) }
    }

    private func nudge(_ id: UUID, cols: Int, rows: Int) {
        guard let piece = pieces.first(where: { $0.id == id }),
              let moved = LayoutGeometry.moved(piece.rect, cols: cols, rows: rows, neighbours: neighbours(of: id))
        else { return }
        withAnimation(animation(.snappy(duration: 0.25))) { commit(moved, for: id) }
    }

    private func grow(_ id: UUID, cols: Int, rows: Int) {
        guard let piece = pieces.first(where: { $0.id == id }),
              let resized = LayoutGeometry.resized(
                piece.rect, cols: cols, rows: rows, neighbours: neighbours(of: id),
                minimum: LayoutGeometry.minimumUnitSize(for: piece.kind, display: display.size))
        else { return }
        withAnimation(animation(.snappy(duration: 0.25))) { commit(resized, for: id) }
    }

    private func remove(_ id: UUID) {
        withAnimation(animation(.snappy(duration: 0.25))) {
            pieces.removeAll { $0.id == id }
            if selection == id { selection = nil }
        }
    }

    // MARK: Drop from the palette

    private func drop(_ items: [String], at location: CGPoint, canvas: CGSize) -> Bool {
        guard let kind = items.lazy.compactMap(LayoutPalettePayload.kind(from:)).first else { return false }
        onActivate()
        guard accepts(kind) else {
            onNotice("That is already in this workspace.")
            return false
        }
        let pointer = unit(location, canvas: canvas)
        let minimum = LayoutGeometry.minimumCells(for: kind, display: display.size)
        let wanted = LayoutGeometry.defaultCells(for: kind)
        let w = Double(max(wanted.cols, minimum.cols)) * LayoutGeometry.cell
        let h = Double(max(wanted.rows, minimum.rows)) * LayoutGeometry.cell
        let origin = CGPoint(x: min(max(Double(pointer.x) - w / 2, 0), 1 - w),
                             y: min(max(Double(pointer.y) - h / 2, 0), 1 - h))
        let others = pieces.map(\.rect)
        let snapped = LayoutGeometry.snapMove(UnitRect(x: 0, y: 0, w: w, h: h), toOrigin: origin,
                                              neighbours: others, threshold: threshold(canvas)).rect
        let minimumUnit = LayoutGeometry.minimumUnitSize(for: kind, display: display.size)
        guard let rect = LayoutGeometry.resolveDrop(snapped, pointer: pointer, others: others, minimum: minimumUnit) else {
            onNotice("There is no room for that here. Make some space first.")
            return false
        }
        let piece = LayoutPiece(kind: kind, rect: rect)
        withAnimation(animation(.snappy(duration: 0.25))) {
            pieces.append(piece)
            selection = piece.id
        }
        focused = true
        return true
    }
}

// MARK: - VoiceOver

/// A tile as one adjustable element: "Chat, columns 9 to 12, rows 6 to 12".
/// Adjust moves it a column; the rest are named actions.
private struct TileAccessibility: ViewModifier {
    let name: String
    let value: String
    let selected: Bool
    let select: () -> Void
    let nudge: (Int, Int) -> Void
    let grow: (Int, Int) -> Void
    let remove: () -> Void
    var flipMine: (() -> Void)?
    var sendAcross: (() -> Void)?

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(name)
            .accessibilityValue(value)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(.default, select)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: nudge(1, 0)
                case .decrement: nudge(-1, 0)
                @unknown default: break
                }
            }
            .modifier(TileMoveActions(nudge: nudge))
            .modifier(TileSizeActions(grow: grow, remove: remove))
            .modifier(TileBadgeActions(flipMine: flipMine, sendAcross: sendAcross))
    }
}

private struct TileMoveActions: ViewModifier {
    let nudge: (Int, Int) -> Void
    func body(content: Content) -> some View {
        content
            .accessibilityAction(named: "Move left") { nudge(-1, 0) }
            .accessibilityAction(named: "Move right") { nudge(1, 0) }
            .accessibilityAction(named: "Move up") { nudge(0, -1) }
            .accessibilityAction(named: "Move down") { nudge(0, 1) }
    }
}

/// Starts hidden and the other display, which are clicks and a drag for everyone else.
private struct TileBadgeActions: ViewModifier {
    let flipMine: (() -> Void)?
    let sendAcross: (() -> Void)?
    func body(content: Content) -> some View {
        content
            .accessibilityAction(named: "Show or hide on my screen") { flipMine?() }
            .accessibilityAction(named: "Move to the next display") { sendAcross?() }
    }
}

private struct TileSizeActions: ViewModifier {
    let grow: (Int, Int) -> Void
    let remove: () -> Void
    func body(content: Content) -> some View {
        content
            .accessibilityAction(named: "Wider") { grow(1, 0) }
            .accessibilityAction(named: "Narrower") { grow(-1, 0) }
            .accessibilityAction(named: "Taller") { grow(0, 1) }
            .accessibilityAction(named: "Shorter") { grow(0, -1) }
            .accessibilityAction(named: "Remove", remove)
    }
}

// MARK: - A piece, drawn

/// A piece's schematic: Meeting window and views dark tiles like a video tile, Chat a light
/// pane like a chat window, an app showing its own icon. What it says adapts
/// to the room it has.
struct LayoutPieceTile: View {
    let piece: LayoutPiece
    let look: LayoutPieceLook
    let size: CGSize
    let pointSize: (w: Int, h: Int)
    let columns: Int
    let selected: Bool
    var invalid = false
    /// Starts hidden on the owner's screen (opens minimised): a dashed outline (R17.2).
    var startsHidden = false

    private var free: CGRect { CGRect(origin: .zero, size: size) }

    /// The Meeting window and the views are dark tiles, like a video tile.
    /// One fill and border for every tile; only a window that opens hidden from everyone is translucent.
    private var style: ShareOpening.TileStyle { ShareOpening.tileStyle(piece) }
    private var primary: Color { .primary }
    private var secondary: Color { .secondary }

    /// How much a piece says, by the room it has. Each step gives up one thing and
    /// never cuts a word: the size line goes first, then the icon shrinks and the
    /// name takes two lines, then only the icon is left (the name moves to the
    /// tooltip and stays in the VoiceOver label).
    enum Detail: Int { case full, noSize, twoLines, tiny, iconOnly }

    private static let inset: CGFloat = 4
    private static let nameFont = NSFont.systemFont(ofSize: 12, weight: .medium)
    private static let smallNameFont = NSFont.systemFont(ofSize: 11, weight: .medium)
    /// The last step before the name goes to the tooltip: 9pt is still a legible label, and a narrow column
    /// (the Recording panel on a third of a display) keeps its name instead of showing a bare icon.
    private static let tinyNameFont = NSFont.systemFont(ofSize: 9, weight: .medium)
    private static let captionFont = NSFont.monospacedSystemFont(ofSize: 10, weight: .regular)

    private var room: CGSize { CGSize(width: max(free.width - 2 * Self.inset, 0), height: max(free.height - 2 * Self.inset, 0)) }

    /// The icon's side at full detail: grows with the tile, 24 to 44.
    private var fullGlyph: CGFloat { min(max(min(free.width, free.height) * 0.34, 24), 44) }

    var detail: Detail {
        let w = room.width - 2, h = room.height   // a little slack on the width
        let name = look.name
        if Self.lines(name, font: Self.nameFont, width: w) == 1 {
            // Icon, name (15) and size (12) with the 3pt gaps between.
            if Self.textWidth(caption, font: Self.captionFont) <= w, fullGlyph + 3 + 15 + 3 + 12 <= h { return .full }
            if 24 + 3 + 15 <= h { return .noSize }
        }
        if let n = Self.lines(name, font: Self.smallNameFont, width: w), n <= 2,
           18 + 2 + CGFloat(n) * 14 <= h { return .twoLines }
        if let n = Self.lines(name, font: Self.tinyNameFont, width: w), n <= 2,
           14 + 2 + CGFloat(n) * 12 <= h { return .tiny }
        return .iconOnly
    }

    /// Lines the name takes when wrapped at spaces and hyphens, or nil if one word
    /// is wider than the room (it would have to be cut).
    static func lines(_ text: String, font: NSFont, width: CGFloat) -> Int? {
        var tokens: [String] = []
        for word in text.split(separator: " ", omittingEmptySubsequences: true) {
            var piece = ""
            for ch in word {
                piece.append(ch)
                if ch == "-" { tokens.append(piece); piece = "" }
            }
            if !piece.isEmpty { tokens.append(piece) }
        }
        guard !tokens.isEmpty else { return 1 }
        var lineCount = 1
        var current = ""
        for token in tokens {
            guard textWidth(token, font: font) <= width else { return nil }
            let joiner = (current.isEmpty || current.hasSuffix("-")) ? "" : " "
            let trial = current + joiner + token
            if textWidth(trial, font: font) <= width { current = trial } else { lineCount += 1; current = token }
        }
        return lineCount
    }

    static func textWidth(_ text: String, font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    @ViewBuilder
    private var content: some View {
        switch detail {
        case .full:
            VStack(spacing: 3) {
                glyph(fullGlyph)
                nameText(12)
                Text(caption)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(secondary)
                    .fixedSize()
            }
        case .noSize:
            VStack(spacing: 3) {
                glyph(min(max(min(free.width, free.height) * 0.34, 24), 44, room.height - 18))
                nameText(12)
            }
        case .twoLines:
            VStack(spacing: 2) {
                glyph(18)
                nameText(11)
                    .multilineTextAlignment(.center)
                    .frame(width: room.width - 2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .tiny:
            VStack(spacing: 2) {
                glyph(14)
                nameText(9)
                    .multilineTextAlignment(.center)
                    .frame(width: room.width - 2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .iconOnly:
            glyph(max(min(18, room.width, room.height), 8))
        }
    }

    private func nameText(_ points: CGFloat) -> some View {
        Text(look.name)
            .font(.system(size: points, weight: .medium))
            .foregroundStyle(primary)
            // Never clipped mid-word: if the measured fit is a hair off, the name shrinks to the room.
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .frame(maxWidth: max(room.width, 1))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var caption: String {
        if look.missing { return "Not on this Mac" }
        if look.comingLater { return "Views are turned off" }
        if case .meeting(true, _) = piece.kind { return "Fills this display" }
        return "\(columns) of 12 \u{00B7} \(pointSize.w)\u{00D7}\(pointSize.h)"
    }

    @ViewBuilder
    private func glyph(_ side: CGFloat) -> some View {
        if let view = look.meetingView, side >= 24 {
            MeetingViewDiagram(view: view)
                .stroke(secondary, style: StrokeStyle(lineWidth: 1.2, lineJoin: .round))
                .frame(width: side * 1.5, height: side)
        } else if let icon = look.icon, !look.missing {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: side, height: side)
        } else {
            Image(systemName: look.symbol)
                .font(.system(size: side * 0.8, weight: .regular))
                .foregroundStyle(secondary)
                .frame(width: side, height: side)
        }
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(ShareOpening.tileFillOpacity(style)))
            content
                .padding(Self.inset)
                .frame(width: free.width, height: free.height)
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .offset(x: free.minX, y: free.minY)
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(border, style: StrokeStyle(lineWidth: selected ? 2 : 1,
                                                         dash: (look.missing || look.comingLater || invalid) ? [4, 3] : []))
        }
        .overlay {
            if startsHidden {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Brand.net, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if style == .translucent {
                HStack(spacing: 3) {
                    Image(systemName: VisibilitySymbol.everyoneSees(false).name)
                    if size.width >= 96 { Text(ShareOpening.hiddenCaption) }
                }
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(4)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .topLeading) {
            // Zoom-only pieces never open in a recording (layouts-builder R55): said quietly, only where it fits.
            if LayoutPieceModeRules.isMeetingsOnly(piece.kind), size.width >= 110, size.height >= 56 {
                Text(LayoutPieceModeRules.meetingsOnlyCaption)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(5)
                    .allowsHitTesting(false)
                    .help(LayoutPieceModeRules.meetingsOnlyHelp)
            }
        }
        .overlay(alignment: .topTrailing) {
            if look.warning != nil {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .padding(5)
                    .help(look.warning ?? "")
            }
        }
        .opacity(invalid ? 0.55 : 1)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .help(detail == .full || detail == .noSize ? "" : look.name)
    }

    private var border: Color {
        if selected { return Brand.green }
        return Color.secondary.opacity(0.35)
    }
}

// MARK: - Thumbnail

/// A layout as a small picture, for the card strip: schematic only, never a
/// screen capture.
struct LayoutThumbnail: View {
    let pieces: [LayoutPiece]
    var aspect: CGFloat = 1.6
    var look: (LayoutPiece) -> LayoutPieceLook

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.10))
                ForEach(pieces) { piece in
                    let r = piece.rect
                    let box = CGRect(x: r.x * geo.size.width, y: r.y * geo.size.height,
                                     width: r.w * geo.size.width, height: r.h * geo.size.height)
                        .insetBy(dx: 1, dy: 1)
                    ZStack {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color(nsColor: .controlBackgroundColor)
                                .opacity(ShareOpening.tileFillOpacity(ShareOpening.tileStyle(piece))))
                        RoundedRectangle(cornerRadius: 2)
                            .strokeBorder(Color.secondary.opacity(0.35),
                                          style: StrokeStyle(lineWidth: 0.5))
                        if let icon = look(piece).icon, piece.kind.app != nil,
                           min(box.width, box.height) > 16 {
                            Image(nsImage: icon).resizable()
                                .frame(width: min(box.width, box.height) * 0.5, height: min(box.width, box.height) * 0.5)
                        }
                    }
                    .frame(width: max(box.width, 0), height: max(box.height, 0))
                    .position(x: box.midX, y: box.midY)
                }
            }
        }
        .aspectRatio(aspect, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// R51: a workspace's card picture: the main display, and beside it one small display for each extra
/// arrangement, all at one height, so a workspace for three displays draws three. One display draws just
/// the main picture at the card's own shape.
struct LayoutSetThumbnail: View {
    let template: LayoutTemplate
    /// The card's width over height; a single display fills it.
    var aspect: CGFloat = 1.6
    /// Draw only extra displays that hold pieces (the Home pop-out); the editor's cards draw every canvas.
    var onlyUsed = false
    /// The card picture's height, so a row of small displays does not make its card shorter than the others.
    var height: CGFloat?
    var look: (LayoutPiece) -> LayoutPieceLook

    private var drawn: [[LayoutPiece]] {
        template.slots.enumerated().compactMap { index, slot in
            let pieces = template.pieces(for: slot)
            return index == 0 || !onlyUsed || !pieces.isEmpty ? pieces : nil
        }
    }

    var body: some View {
        let all = drawn
        if all.count > 1 {
            HStack(spacing: 3) {
                ForEach(Array(all.enumerated()), id: \.offset) { _, pieces in
                    LayoutThumbnail(pieces: pieces, aspect: 1.6, look: look)
                }
            }
            .frame(height: height)
        } else {
            LayoutThumbnail(pieces: template.oneDisplay, aspect: aspect, look: look)
        }
    }
}

// MARK: - Diagrams of the views

/// A few lines of each view, drawn in the tile's own colour: one big picture, a
/// grid, three in a row, a stage over a strip, a self picture, a list.
struct MeetingViewDiagram: Shape {
    let view: MeetingView

    func path(in r: CGRect) -> Path {
        var p = Path()
        func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
            p.addRoundedRect(in: CGRect(x: r.minX + x * r.width, y: r.minY + y * r.height,
                                        width: w * r.width, height: h * r.height),
                             cornerSize: CGSize(width: 2, height: 2))
        }
        switch view {
        case .activeSpeaker:
            box(0, 0, 1, 1)
            p.addEllipse(in: CGRect(x: r.midX - r.height * 0.16, y: r.minY + r.height * 0.2,
                                    width: r.height * 0.32, height: r.height * 0.32))
            p.move(to: CGPoint(x: r.midX - r.height * 0.3, y: r.maxY - r.height * 0.14))
            p.addQuadCurve(to: CGPoint(x: r.midX + r.height * 0.3, y: r.maxY - r.height * 0.14),
                           control: CGPoint(x: r.midX, y: r.midY - r.height * 0.02))
        case .gallery:
            for row in 0..<2 { for col in 0..<3 {
                box(CGFloat(col) * 0.35, CGFloat(row) * 0.55, 0.3, 0.45)
            } }
        case .multiSpeaker:
            for col in 0..<3 { box(CGFloat(col) * 0.35, 0.15, 0.3, 0.7) }
        case .speakerStrip:
            box(0, 0, 1, 0.64)
            for col in 0..<4 { box(CGFloat(col) * 0.26, 0.76, 0.22, 0.24) }
        case .selfView:
            box(0.1, 0, 0.8, 1)
            p.addEllipse(in: CGRect(x: r.midX - r.height * 0.14, y: r.minY + r.height * 0.22,
                                    width: r.height * 0.28, height: r.height * 0.28))
            p.move(to: CGPoint(x: r.midX - r.height * 0.26, y: r.maxY - r.height * 0.16))
            p.addQuadCurve(to: CGPoint(x: r.midX + r.height * 0.26, y: r.maxY - r.height * 0.16),
                           control: CGPoint(x: r.midX, y: r.midY + r.height * 0.02))
        case .people:
            for row in 0..<3 {
                let y = r.minY + (CGFloat(row) * 0.36 + 0.1) * r.height
                p.addEllipse(in: CGRect(x: r.minX + r.width * 0.2, y: y, width: r.height * 0.2, height: r.height * 0.2))
                p.move(to: CGPoint(x: r.minX + r.width * 0.2 + r.height * 0.3, y: y + r.height * 0.1))
                p.addLine(to: CGPoint(x: r.minX + r.width * 0.85, y: y + r.height * 0.1))
            }
        case .sharedScreen:
            // A screen on a stand, with a few lines of content.
            box(0, 0, 1, 0.78)
            for line in 0..<2 {
                let y = r.minY + (0.22 + CGFloat(line) * 0.2) * r.height
                p.move(to: CGPoint(x: r.minX + r.width * 0.14, y: y))
                p.addLine(to: CGPoint(x: r.minX + r.width * (line == 0 ? 0.62 : 0.44), y: y))
            }
            p.move(to: CGPoint(x: r.midX, y: r.minY + r.height * 0.78))
            p.addLine(to: CGPoint(x: r.midX, y: r.maxY - r.height * 0.06))
            p.move(to: CGPoint(x: r.midX - r.width * 0.16, y: r.maxY - r.height * 0.04))
            p.addLine(to: CGPoint(x: r.midX + r.width * 0.16, y: r.maxY - r.height * 0.04))
        case .spotlight:
            // One person, with a ring round the head: the student you picked.
            box(0.1, 0, 0.8, 1)
            p.addEllipse(in: CGRect(x: r.midX - r.height * 0.2, y: r.minY + r.height * 0.12,
                                    width: r.height * 0.4, height: r.height * 0.4))
            p.addEllipse(in: CGRect(x: r.midX - r.height * 0.1, y: r.minY + r.height * 0.22,
                                    width: r.height * 0.2, height: r.height * 0.2))
            p.move(to: CGPoint(x: r.midX - r.height * 0.28, y: r.maxY - r.height * 0.1))
            p.addQuadCurve(to: CGPoint(x: r.midX + r.height * 0.28, y: r.maxY - r.height * 0.1),
                           control: CGPoint(x: r.midX, y: r.midY + r.height * 0.1))
        case .handsUp:
            // A queue: a dot, a line and a raised mark for each.
            for row in 0..<3 {
                let y = r.minY + (CGFloat(row) * 0.36 + 0.1) * r.height
                p.addEllipse(in: CGRect(x: r.minX + r.width * 0.1, y: y, width: r.height * 0.2, height: r.height * 0.2))
                p.move(to: CGPoint(x: r.minX + r.width * 0.1 + r.height * 0.3, y: y + r.height * 0.1))
                p.addLine(to: CGPoint(x: r.minX + r.width * 0.62, y: y + r.height * 0.1))
                p.move(to: CGPoint(x: r.minX + r.width * 0.84, y: y + r.height * 0.2))
                p.addLine(to: CGPoint(x: r.minX + r.width * 0.84, y: y))
            }
        }
        return p
    }
}


// MARK: - Adding a second display

/// The panel's width, so two canvases can share it (`LayoutEditorRules.canvasWidths`).
struct LayoutPanelWidth: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// R29.3, R51: a tall dashed strip at the last canvas's right edge. Centred and stacked: a display symbol (never a plus: that
/// belongs to "Add a window"), "Add a display" and a line of what it is for. Clicking adds an empty arrangement for one more
/// display. Dimmed and inert when the workspace already has a canvas for every display plus one to plan ahead.
struct AddSecondStrip: View {
    var enabled = true
    var help = LayoutEditorRules.addSecondTooltip
    /// The strip's width; the detail line shows only when it fits (`LayoutEditorRules.stripShowsDetail`).
    var width: CGFloat = 140
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.secondary.opacity(hovering ? 0.10 : 0))
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.secondary.opacity(hovering ? 0.8 : 0.5), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                VStack(spacing: 6) {
                    Image(systemName: "display")
                        .font(.system(size: 16, weight: .light))
                    Text(LayoutEditorRules.addDisplayTitle)
                        .font(.callout)
                        .multilineTextAlignment(.center)
                    if LayoutEditorRules.stripShowsDetail(width: width) {
                        Text(LayoutEditorRules.stripDetail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .foregroundStyle(hovering ? Brand.link : Color.secondary)
                .padding(.horizontal, 10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 && enabled }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .help(help)
        .accessibilityLabel(LayoutEditorRules.addDisplayTitle)
    }
}
