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
    /// Where the usable area sits in the whole display (the camera is placed on
    /// the whole display). Nil: no menu bar or Dock to account for.
    var cameraSpace: LayoutCameraSpace?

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

/// The camera as the builder shows it: the one presence placement (the same
/// numbers the floating bubble and Home's preview edit), drawn over the shared
/// display. Not part of any template.
struct LayoutCameraModel {
    var box: PresenceBox
    var shape: WebcamShape
    /// Hidden on the owner's own screen (local only): drawn dimmed, still placeable.
    var cameraOff = false
    /// The meeting sees the camera (CameraState.everyoneSees). With `cameraOff` this
    /// is "Only everyone": drawn with a dashed outline.
    var everyoneSees = true
    /// This layout's saved share is off (just me): the shape only makes sense over a screen, so the
    /// inspector folds its shape tiles away (R18.6); the saved shape is kept.
    var sharesNothing = false
    /// A drag step: the compositor only (no @Published write, no defaults).
    var onStep: (PresenceBox) -> Void
    /// The drag ended: persist once.
    var onCommit: (PresenceBox) -> Void
    /// The saved camera state, the default at each Start (GLOSSARY.md, "Camera
    /// state"). One setting for every layout, not a per-layout flag.
    var state = CameraState.everyoneAndMe
    var setState: (CameraState) -> Void = { _ in }
    /// The camera look (background, removal, mirror), the same in every layout. Nil: not shown.
    var look: CameraLookModel?
    /// The live picture in the inspector. Nil: not shown (the off-screen render).
    var preview: CameraPreviewModel?
    /// Asks for the camera preview to run or stop (R11.3).
    var previewRuns: (Bool) -> Void = { _ in }

    /// The camera is selected in the editor by this id, in the same `selection`
    /// the pieces use, so selecting one deselects the other. Never a piece's id.
    static let selectionID = UUID(uuidString: "00000000-0000-0000-0000-00000000CA3E")!
}

extension LayoutCameraRules {
    /// The camera picture's width over height after the shape's crop.
    static func aspect(for shape: WebcamShape) -> Double { shape.cropsToSquare ? 1 : 16.0 / 9.0 }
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
        }
    }

    static func kind(from string: String) -> LayoutPiece.Kind? {
        guard string.hasPrefix(prefix) else { return nil }
        let rest = String(string.dropFirst(prefix.count))
        if rest == "meeting" { return .meeting(fillsDisplay: false, startsHidden: false) }
        if rest == "chat" { return .chat }
        if rest == "roomScreen" { return .roomScreen }
        if rest.hasPrefix("view:") {
            return MeetingView(rawValue: String(rest.dropFirst(5))).map { .view($0, startsHidden: false) }
        }
        if rest.hasPrefix("app:") { return .app(AppPiece(bundleID: String(rest.dropFirst(4)))) }
        return nil
    }
}

// MARK: - Crossing to the other display

/// What the two canvases of a two-display layout share so a piece can be dragged from one to
/// the other. The page owns the rules (`LayoutTemplate.movingPiece`); a canvas only reports
/// where the pointer is, in the coordinates of the pair.
struct LayoutCrossing {
    static let space = "LayoutCanvasPair"
    /// This canvas's surface in the pair's space (nil until it has been laid out).
    var ownFrame: CGRect?
    /// The pointer is at `point` (pair space) with piece `id`. True while it is over the
    /// other canvas; the page then shows where the piece would land, or why it cannot.
    var hover: (_ id: UUID, _ point: CGPoint) -> Bool
    /// The pointer was let go over the other canvas. True when the piece moved.
    var drop: (_ id: UUID, _ point: CGPoint) -> Bool
    /// Send the selected piece to the other display, at the same place (Option-arrow).
    var send: (_ id: UUID) -> Void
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
    /// The camera overlay for this display (the shared one); nil on others.
    /// Drawn above every piece, never saved with the template.
    var camera: LayoutCameraModel?
    /// Which display this is.
    var slot: LayoutSlot = .main
    /// This is the display everyone sees (a two-display layout's "Everyone sees"): the header says so.
    var isShared = false
    /// Header pieces the page supplies (Direction A): the second display's "Second" menu
    /// in place of its name, the "Everyone sees this" tag on the shared canvas, and the +.
    var titleMenu: AnyView?
    var sharedTag: AnyView?
    /// "For this meeting: ..." with Keep and Reset, under the header of the display that carries the share (R4.4).
    var sharedNote: AnyView?
    var headerAdd: AnyView?
    /// The dashed strip beside the main canvas that adds a second display (R29.3): as tall as the
    /// canvas, at its right edge. Only the main canvas has one, and only without a second display.
    var trailingStrip: AnyView?
    /// The strip's width; the header keeps this much (and the 6pt gap) clear at its right edge.
    var trailingStripWidth: CGFloat = 0
    private var trailingStripReserve: CGFloat { trailingStrip == nil ? 0 : trailingStripWidth + 6 }
    /// This layout has a second display: the editor's canvases are two (`crossing` is its drag between them).
    private var hasSecondDisplay: Bool { crossing != nil }
    /// A lone canvas is the display everyone sees; with two, only the one marked shared.
    private var showsSharedPicture: Bool { isShared || !hasSecondDisplay }
    /// Drag between the two displays; nil on a one-display layout.
    var crossing: LayoutCrossing?
    /// A piece from the other display is over this canvas right now.
    var incoming: LayoutCrossPreview?
    /// Why the last drop here was refused, shown briefly.
    var refusal: String?
    var focusRequest: LayoutFocusRequest?
    /// What is shared, for the badges (Visibility, the one rule).
    var share: Visibility.Target = .wholeScreen
    /// Preview: Recording, the Stage picture the recording takes (R29), instead of My screen.
    var previewEveryone = false
    /// What an empty canvas says (Leave my windows alone says where its windows are).
    var emptyText = "Drag a piece here, or use + above"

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
            if showsHeader, let sharedNote { sharedNote.padding(.trailing, trailingStripReserve) }
            if let trailingStrip {
                HStack(alignment: .top, spacing: 6) {
                    bezel
                    trailingStrip.frame(width: trailingStripWidth)
                }
            } else {
                bezel
            }
        }
    }

    /// One line: the name (or, for the second display, its "Second" menu), the shared tag where
    /// this canvas carries it ("Everyone sees this" is what marks the shared display), then the
    /// canvas's own +. Preview and Show on screen sit on the layout's title row. The resolution
    /// is not drawn: it is in the piece's inspector.
    private var header: some View {
        HStack(spacing: 8) {
            headerLeading
            Spacer(minLength: 4)
            if let headerAdd { headerAdd }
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
                    .foregroundStyle(Brand.text)
            }
            if let sharedTag { sharedTag }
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
        // Preview: Everyone on the shared canvas is the meeting's own 16:9 picture (R37).
        Group {
            if previewEveryone && showsSharedPicture {
                LayoutEveryonePicture(
                    picture: EveryonePicture.make(
                        share: share, pieces: pieces, displaySize: display.size,
                        camera: camera.map { EveryonePicture.Camera(box: $0.box, shape: $0.shape, everyoneSees: $0.everyoneSees) }),
                    pieces: pieces, displaySize: display.size, look: look, camera: camera)
                    #if DEBUG
                    // The surface's own cross-check (below) is not drawn in this picture.
                    .onChange(of: previewEveryone) { _, on in
                        if on { ShareVisibleWindows.crossCheck(pieces: pieces) }
                    }
                    #endif
            } else {
                surface.aspectRatio(display.aspect, contentMode: .fit)
            }
        }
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

                ForEach(drawnPieces) { piece in tile(piece, canvas: canvas) }

                guides(canvas)

                if !previewEveryone {
                    ForEach(pieces) { piece in badges(piece, canvas: canvas) }
                    ForEach(pieces) { piece in shareMark(piece, canvas: canvas) }
                }

                if previewLook.showsNote {
                    Text(CanvasShareRules.notSharedDisplayNote)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: max(canvas.width - 16, 40))
                        .position(x: canvas.width / 2, y: max(canvas.height - 12, 8))
                        .zIndex(4)
                        .allowsHitTesting(false)
                }

                if let selected = pieces.first(where: { $0.id == selection }), interactive(selected) {
                    ForEach(LayoutGeometry.Handle.allCases, id: \.self) { handle in
                        handleView(handle, piece: selected, canvas: canvas)
                    }
                }

                if let d = drag, d.moved { readout(d, canvas: canvas) }

                if let camera, !previewEveryone || camera.everyoneSees { cameraOverlay(camera, canvas: canvas) }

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
            .accessibilityLabel(LayoutEditorRules.spokenCanvas(name: display.name, isShared: showsSharedPicture))
            #if DEBUG
            .onChange(of: previewEveryone) { _, on in
                if on { ShareVisibleWindows.crossCheck(pieces: pieces) }
            }
            #endif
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
        let isSelected = selection == piece.id && previewLook.showsSelection
        let isDragging = drag?.id == piece.id
        let readout = LayoutGeometry.pointSize(of: rect, display: display.size)
        let span = LayoutGeometry.cellSpan(of: rect)
        let appearance = look(piece)
        // Where the camera covers this tile, in the tile's own points: the caption keeps clear of it.
        let covered = cameraRect(canvas: canvas).map { $0.offsetBy(dx: -box.minX, dy: -box.minY) }
        let drawn = LayoutPieceTile(piece: piece, look: appearance, size: box.size,
                               pointSize: readout, columns: span.cols.count,
                               selected: isSelected, invalid: isDragging && (drag?.invalid ?? false),
                               covered: covered, startsHidden: VisibilitySymbol.startsHidden.dashed && !Visibility.onMyScreen(piece: piece).isOn)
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
            .opacity(isDragging && (drag?.crossing ?? false) ? 0.35 : (hiddenFromEveryone(piece) || previewLook.fadesPieces ? 0.5 : 1))
            .allowsHitTesting(interactive(piece))
            .zIndex(isDragging ? 2 : (isSelected ? 1 : 0))
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
            .position(x: box.midX, y: box.midY)
            .modifier(TileAccessibility(
                name: LayoutEditorRules.spokenPiece(
                    name: appearance.name, columns: span.cols.count,
                    everyone: Visibility.everyoneSees(piece: piece, target: share).isOn,
                    onMyScreen: Visibility.onMyScreen(piece: piece).isOn),
                value: spokenSpan(span), selected: isSelected,
                select: { select(piece.id) },
                nudge: { nudge(piece.id, cols: $0, rows: $1) },
                grow: { grow(piece.id, cols: $0, rows: $1) },
                remove: { remove(piece.id) },
                flipEveryone: LayoutEditorRules.offersEveryoneAction(piece: piece, target: share) ? { flip(.everyone, piece) } : nil,
                flipMine: LayoutEditorRules.offersMyScreenAction(piece: piece) ? { flip(.me, piece) } : nil,
                sendAcross: crossing == nil ? nil : { crossing?.send(piece.id) }))
    }

    /// The piece's right-click menu: the rows are `LayoutEditorRules.pieceMenu`'s.
    @ViewBuilder
    private func pieceMenu(_ piece: LayoutPiece) -> some View {
        let isApp = piece.kind.app != nil
        ForEach(LayoutEditorRules.pieceMenu(piece: piece, target: share, slot: slot, hasOtherDisplay: crossing != nil),
                id: \.self) { action in
            if action == .remove { Divider() }
            Button(role: action == .remove ? .destructive : nil) {
                switch action {
                case .moveToOtherDisplay: crossing?.send(piece.id)
                case .showToEveryone, .hideFromEveryone: flip(.everyone, piece)
                case .showOnMyScreen, .hideOnMyScreen: flip(.me, piece)
                case .remove: remove(piece.id)
                }
            } label: {
                let title = LayoutEditorRules.title(for: action, isApp: isApp)
                switch action {
                case .showToEveryone: Label(title, systemImage: VisibilitySymbol.everyoneSees(true).name)
                case .hideFromEveryone: Label(title, systemImage: VisibilitySymbol.everyoneSees(false).name)
                default: Text(title)
                }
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

    // MARK: Who sees what

    /// Preview: Everyone draws the meeting's picture: only what the rule turns on.
    private var drawnPieces: [LayoutPiece] {
        guard previewEveryone, !previewLook.drawsEveryPiece else { return pieces }
        return pieces.filter { Visibility.everyoneSees(piece: $0, target: share).isOn }
    }

    /// Preview: Everyone on a display that is not shared (R37.9): faded, no selection, one quiet line.
    private var previewLook: CanvasShareRules.EveryonePreview {
        CanvasShareRules.everyonePreview(previewEveryone: previewEveryone, showsSharedPicture: showsSharedPicture)
    }

    /// The rule for the pointer and the keyboard; the fade below never takes part in it.
    private func interactive(_ piece: LayoutPiece) -> Bool {
        LayoutEditorRules.piecesAreInteractive(previewEveryone: previewEveryone)
    }

    /// A piece the meeting does not see looks faded on My screen. A look only.
    private func hiddenFromEveryone(_ piece: LayoutPiece) -> Bool {
        !previewEveryone && CanvasShareRules.fades(piece: piece, target: share)
    }

    /// The smallest piece (points) that has room for the "Shared" / "Not shared" tag.
    private static let shareTagMinWidth: CGFloat = 100
    private static let shareTagMinHeight: CGFloat = 40

    /// R34: with a share that is not the whole screen, the shared window says "Shared" and the others say
    /// "Not shared" while the pointer is on them. My screen only; the icons are VisibilitySymbol's.
    @ViewBuilder
    private func shareMark(_ piece: LayoutPiece, canvas: CGSize) -> some View {
        let mark = CanvasShareRules.mark(piece: piece, target: share)
        let box = frame(of: liveRect(piece), canvas: canvas)
        if let meaning = CanvasShareRules.icon(mark),
           box.width >= Self.shareTagMinWidth, box.height >= Self.shareTagMinHeight,
           mark == .shared || (hoverID == piece.id && drag == nil) {
            let words = mark == .shared ? CanvasShareRules.sharedWords : CanvasShareRules.notSharedWords
            HStack(spacing: 4) {
                Image(systemName: meaning.name).font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(meaning.tint.color)
                Text(words).font(.system(size: 10, weight: .medium)).foregroundStyle(.primary)
            }
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Capsule().fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(Capsule().strokeBorder(Color.secondary.opacity(0.3)))
            .padding(8)
            .frame(width: box.width, height: box.height, alignment: .topLeading)
            .position(x: box.midX, y: box.midY)
            .allowsHitTesting(false)
            .zIndex(3)
            .accessibilityLabel(words)
            .transition(.opacity)
        }
    }

    private enum BadgeKind { case me, everyone }

    /// One small badge in the tile's top-right corner: the eye (open and amber: everyone sees it;
    /// struck: only you). Where a piece starts hidden on your screen the tile is dashed instead,
    /// never a second icon (R17.2). A sibling of the tile, so it
    /// answers its own click and not a tile drag. A fixed answer is drawn as a fact
    /// (no button, no hover highlight) with its reason as help.
    @ViewBuilder
    private func badges(_ piece: LayoutPiece, canvas: CGSize) -> some View {
        let box = frame(of: liveRect(piece), canvas: canvas)
        if box.width >= 64, box.height >= 40 {
            badge(.everyone, Visibility.everyoneSees(piece: piece, target: share), piece: piece)
                .position(x: box.maxX - 15, y: box.minY + 15)
            .zIndex(3)
        }
    }

    @ViewBuilder
    private func badge(_ which: BadgeKind, _ state: Visibility.Badge, piece: LayoutPiece) -> some View {
        let on = state.isOn
        let meaning = VisibilitySymbol.everyoneSees(on)
        let isApp = piece.kind.app != nil
        let words = meaning.words
        let tint: Color = on ? meaning.tint.color : meaning.tint.color.opacity(0.6)
        let glyph = Image(systemName: meaning.name)
            .font(.system(size: 11))
            .foregroundStyle(tint)
            .frame(width: 22, height: 22)
        if let reason = state.reason {
            glyph
                .opacity(0.75)
                .help(reason)
                .accessibilityLabel(words)
                .accessibilityValue("\(on ? "On" : "Off"), fixed. \(reason)")
        } else {
            Button { flip(which, piece) } label: { glyph.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .help(appHelp(which, on: on, isApp: isApp) ?? (on ? "\(words): on. Click to turn off" : "\(words): off. Click to turn on"))
                .accessibilityLabel(words)
                .accessibilityValue(on ? "On" : "Off")
        }
    }

    /// Help for another app's two badges (nil for everything else).
    private func appHelp(_ which: BadgeKind, on: Bool, isApp: Bool) -> String? {
        guard isApp else { return nil }
        switch (which, on) {
        case (.me, true): return "Opens on your screen. Click to open it minimised."
        case (.me, false): return "Opens minimised. Click to open it on your screen."
        case (.everyone, true): return "Everyone sees this app when you share your whole screen. Click to keep it out of everyone\u{2019}s picture and recordings."
        case (.everyone, false): return "Only you: kept out of everyone\u{2019}s picture and recordings. Click to let everyone see it."
        }
    }

    /// Flips a badge the rule leaves open. The rule is `Visibility.flipped` (👁 off takes an own window
    /// out of the picture; 📡 on brings 👁 on); this only writes the result, so the undo recorder
    /// still sees one change.
    private func flip(_ which: BadgeKind, _ piece: LayoutPiece) {
        guard let i = pieces.firstIndex(where: { $0.id == piece.id }) else { return }
        let next = Visibility.flipped(pieces[i], side: which == .me ? .me : .everyone)
        if next != pieces[i] { pieces[i] = next }
    }

    // MARK: Camera

    /// The camera's rect on this canvas while it is drawn (nil: not on this canvas, or hidden in Preview: Everyone).
    private func cameraRect(canvas: CGSize) -> CGRect? {
        guard let camera, !previewEveryone || camera.everyoneSees else { return nil }
        if camera.shape == .presenterLarge {
            let h = canvas.height, w = min(h * 0.62, canvas.width * 0.3)
            return CGRect(x: canvas.width * 0.24 - w / 2, y: 0, width: w, height: h)
        }
        let aspect = LayoutCameraRules.aspect(for: camera.shape)
        let raw = display.cameraSpace.map { LayoutCameraRules.rect(box: camera.box, aspect: aspect, frame: canvas, space: $0) }
            ?? PreviewFrameRules.cameraRect(box: camera.box, aspect: aspect, frame: canvas,
                                            content: LayoutCameraRules.content(displayAspect: display.aspect))
        return LayoutCameraRules.clamped(raw, to: LayoutCameraRules.drawable(frame: canvas, space: display.cameraSpace))
    }

    /// My screen: the state's own caption. Preview: Everyone draws what the meeting gets, plainly.
    private func standInCaption(_ camera: LayoutCameraModel) -> CameraCanvasCaption {
        CameraCaptionRules.caption(for: previewEveryone ? .everyoneAndMe : camera.state)
    }

    @ViewBuilder
    private func cameraOverlay(_ camera: LayoutCameraModel, canvas: CGSize) -> some View {
        if camera.shape == .presenterLarge {
            presenterStandIn(camera, canvas: canvas)
        } else {
            PreviewCameraDragLayer(
                box: camera.box, shape: camera.shape, aspect: LayoutCameraRules.aspect(for: camera.shape),
                content: LayoutCameraRules.content(displayAspect: display.aspect),
                space: display.cameraSpace,
                onStep: camera.onStep, onCommit: camera.onCommit,
                everyoneSees: camera.everyoneSees, onMyScreen: !camera.cameraOff,
                selected: selection == LayoutCameraModel.selectionID,
                onSelect: { selection = LayoutCameraModel.selectionID; takeKeyboard(); onActivate() },
                fill: { size in AnyView(CameraStandIn(shape: camera.shape, caption: standInCaption(camera), size: size)) })
                .frame(width: canvas.width, height: canvas.height)
                .zIndex(6)
        }
    }

    /// Presenter is the big, fixed placement (you stand left, the screen sits
    /// right): shown, not draggable, and click-through so the tiles stay usable.
    private func presenterStandIn(_ camera: LayoutCameraModel, canvas: CGSize) -> some View {
        let h = canvas.height, w = min(h * 0.62, canvas.width * 0.3)
        return CameraStandIn(shape: .presenterLarge, caption: standInCaption(camera), size: CGSize(width: w, height: h))
            .frame(width: w, height: h)
            .position(x: canvas.width * 0.24, y: canvas.height / 2)
            .allowsHitTesting(false)
            .zIndex(6)
            .accessibilityLabel("Your camera, Presenter look, fixed")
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
        if previewEveryone, !(action == .ignore) { return .ignored }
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
        case .sendToOtherDisplay:
            if let id, id != LayoutCameraModel.selectionID { crossing?.send(id) }
        }
        return .handled
    }

    /// Reading order (the camera last), so Tab walks the canvas the way the eye does.
    /// Past the last one it lets go, so the next canvas takes the keys and the
    /// keyboard is never trapped here.
    private func cycle(backwards: Bool) -> KeyPress.Result {
        let order = LayoutKeyRules.readingOrder(pieces) + (camera == nil ? [] : [LayoutCameraModel.selectionID])
        guard let next = LayoutKeyRules.cycleTarget(order: order, current: selection, backwards: backwards) else {
            return .ignored
        }
        selection = next
        return .handled
    }

    /// Delete: the piece goes; the camera says why it stays.
    private func removeSelection() {
        switch LayoutKeyRules.removal(selection: selection, cameraID: LayoutCameraModel.selectionID) {
        case let .piece(id): remove(id)
        case let .notice(text): onNotice(text)
        case .nothing: break
        }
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
    var flipEveryone: (() -> Void)?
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
            .modifier(TileBadgeActions(flipEveryone: flipEveryone, flipMine: flipMine, sendAcross: sendAcross))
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

/// The badges and the other display, which are clicks and a drag for everyone else.
private struct TileBadgeActions: ViewModifier {
    let flipEveryone: (() -> Void)?
    let flipMine: (() -> Void)?
    let sendAcross: (() -> Void)?
    func body(content: Content) -> some View {
        content
            .accessibilityAction(named: "Show or hide for everyone") { flipEveryone?() }
            .accessibilityAction(named: "Show or hide on my screen") { flipMine?() }
            .accessibilityAction(named: "Move to the other display") { sendAcross?() }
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
    /// The part of the tile the camera covers (tile points), or nil. The content is laid out in
    /// the largest part left free, so the caption and the camera's own label never draw over each other.
    var covered: CGRect?
    /// Starts hidden on the owner's screen (opens minimised): a dashed outline, the same look as the
    /// camera's "Only everyone" (R17.2).
    var startsHidden = false

    private var free: CGRect {
        LayoutCaptionRules.freeRegion(tile: CGRect(origin: .zero, size: size), covered: covered)
    }

    /// The Meeting window and the views are dark tiles, like a video tile.
    private var isMeeting: Bool { piece.kind.isMeetingSurface }
    private var primary: Color { isMeeting ? .white.opacity(0.92) : .primary }
    private var secondary: Color { isMeeting ? .white.opacity(0.62) : .secondary }

    /// How much a piece says, by the room it has. Each step gives up one thing and
    /// never cuts a word: the size line goes first, then the icon shrinks and the
    /// name takes two lines, then only the icon is left (the name moves to the
    /// tooltip and stays in the VoiceOver label).
    enum Detail: Int { case full, noSize, twoLines, iconOnly }

    private static let inset: CGFloat = 4
    private static let nameFont = NSFont.systemFont(ofSize: 12, weight: .medium)
    private static let smallNameFont = NSFont.systemFont(ofSize: 11, weight: .medium)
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
                .fill(isMeeting ? Color.black.opacity(0.78) : Color(nsColor: .controlBackgroundColor))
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
        return isMeeting ? .white.opacity(0.15) : Color.secondary.opacity(0.35)
    }
}

// MARK: - Thumbnail

/// A layout as a small picture, for the card strip: schematic only, never a
/// screen capture.
struct LayoutThumbnail: View {
    let pieces: [LayoutPiece]
    var aspect: CGFloat = 1.6
    /// The camera drawn at its saved spot and shape (`LayoutStripRules.thumbnailCamera`): Leave my windows
    /// alone has no pieces, so its card is the empty display with just this.
    var camera: LayoutCamera?
    var look: (LayoutPiece) -> LayoutPieceLook

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.10))
                if let camera {
                    let r = LayoutStripRules.cameraRect(camera, in: geo.size)
                    cameraShape(camera.shape, r)
                        .fill(Brand.green.opacity(0.55))
                        .overlay { cameraShape(camera.shape, r).stroke(Brand.green, lineWidth: 0.75) }
                        .frame(width: r.width, height: r.height)
                        .position(x: r.midX, y: r.midY)
                }
                ForEach(pieces) { piece in
                    let r = piece.rect
                    let box = CGRect(x: r.x * geo.size.width, y: r.y * geo.size.height,
                                     width: r.w * geo.size.width, height: r.h * geo.size.height)
                        .insetBy(dx: 1, dy: 1)
                    ZStack {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(piece.kind.isMeetingSurface ? Color.black.opacity(0.78)
                                                       : Color(nsColor: .controlBackgroundColor))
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

    private func cameraShape(_ shape: WebcamShape, _ r: CGRect) -> AnyShape {
        switch shape {
        case .circle: return AnyShape(Circle())
        case .roundedRectangle: return AnyShape(RoundedRectangle(cornerRadius: min(r.width, r.height) * 0.22, style: .continuous))
        default: return AnyShape(RoundedRectangle(cornerRadius: 1.5))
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


// MARK: - The camera's stand-in

/// What the camera looks like on the builder: the shape's own outline filled
/// with a translucent plate so the tiles under it stay readable, a camera icon
/// and "Your camera". A Cutout is a person standing on the bottom edge.
struct CameraStandIn: View {
    let shape: WebcamShape
    /// Which camera state this stands for: its words, Zoom's icon (never the eye, R17.3), the dashed
    /// outline of Only the meeting and the dimming of Off (`CameraCaptionRules`).
    let caption: CameraCanvasCaption
    let size: CGSize
    private var meaning: VisibilitySymbol { caption.symbol }
    private var off: Bool { caption.dimmed }
    private var dashed: Bool { caption.dashed }

    var body: some View {
        ZStack {
            switch shape {
            case .cutout, .presenterLarge:
                RoundedRectangle(cornerRadius: 6).fill(Brand.green.opacity(0.10))
                Image(systemName: "person.fill")
                    .resizable().scaledToFit()
                    .foregroundStyle(Brand.green.opacity(0.55))
                    .padding(.top, size.height * 0.12)
                    .padding(.horizontal, size.width * 0.12)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .frame(maxWidth: .infinity)
                label.padding(.top, 4).frame(maxHeight: .infinity, alignment: .top)
            default:
                plate
                label
            }
        }
        .opacity(off ? 0.5 : 1)
        .overlay {
            if dashed {
                clip.stroke(Brand.net, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }
        }
        .overlay {
            if shape == .cutout || shape == .presenterLarge {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Brand.green.opacity(0.7), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .accessibilityHidden(true)
    }

    private var clip: AnyShape {
        switch shape {
        case .circle: return AnyShape(Circle())
        case .roundedRectangle:
            return AnyShape(RoundedRectangle(cornerRadius: min(size.width, size.height) * 0.18, style: .continuous))
        default: return AnyShape(Rectangle())
        }
    }

    private var plate: some View {
        ZStack {
            clip.fill(Color(nsColor: .windowBackgroundColor).opacity(0.7))
            clip.fill(Color.black.opacity(0.10))
            clip.stroke(Brand.green, lineWidth: 1.5)
        }
    }

    private var label: some View {
        let small = min(size.width, size.height) < 64
        return VStack(spacing: 2) {
            Image(systemName: meaning.name)
                .font(.system(size: small ? 11 : 15, weight: .medium))
                .symbolBadge(meaning.badge, size: small ? 7 : 9)
            if !small && size.width > 84 {
                Text(caption.text)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
            }
        }
        .foregroundStyle(.primary)
        // Its own small background, so the label reads over whatever piece sits under the camera.
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .windowBackgroundColor).opacity(0.85)))
    }
}

// MARK: - Adding a second display

/// The panel's width, so two canvases can share it (`LayoutEditorRules.canvasWidths`).
struct LayoutPanelWidth: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// R29.3: a tall dashed strip at the main canvas's right edge. Centred and stacked: a symbol, "Second
/// display" and a line of what it is for. Clicking adds an empty second-display arrangement.
struct AddSecondStrip: View {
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
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .light))
                    Text(LayoutEditorRules.stripTitle)
                        .font(.callout)
                    Text(LayoutEditorRules.stripDetail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(hovering ? Brand.text : Color.secondary)
                .padding(.horizontal, 10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(LayoutEditorRules.addSecondTooltip)
        .accessibilityLabel(LayoutEditorRules.addSecondTooltip)
    }
}
