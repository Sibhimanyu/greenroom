//
//  PreviewArranger.swift
//  Greenroom
//
//  The arranger laid over a live 16:9 preview (docs/specs/studio-recording.md, R61.5). Invisible until the pointer
//  is on a box: then that box (the topmost one under the pointer) shows a thin outline, its name and its eight
//  handles. A drag inside moves it, a drag on a handle resizes it, with the scene editor's snapping and guides
//  (`ShotEditorRules`, the threshold and handle look of `ShotEditorCanvas`). The overlay takes the pointer only on
//  boxes and their handle zones (a hit-test shape), so the preview underneath keeps every other click. The
//  arithmetic is `PreviewArrangerRules`. Generic: plain values in, closures out, no model.
//
//  Arrow-key nudging is not here on purpose: a key handler needs focus, and taking focus would steal it from the
//  text fields around the preview. The same step is offered as accessibility actions instead.
//
import AppKit
import SwiftUI

struct ArrangeItem: Identifiable, Equatable {
    var id: String
    var title: String
    /// 0...1 of the preview, top-left origin.
    var rect: UnitRect
    /// Kept for the caller's stacking (cameras over the screen); the arranger draws `items` in the order given.
    var isOnTop: Bool
    /// R82: the dock tile whose pop-out changes this box (a double-click opens it); nil opens nothing.
    var tile: HomeDockRules.Tile? = nil
}

struct PreviewArranger: View {
    /// Back to front.
    var items: [ArrangeItem]
    /// Live during a drag.
    var onChange: (String, UnitRect) -> Void
    /// When the drag ends (save).
    var onCommit: (String, UnitRect) -> Void
    /// R82: a double-click on a box, or its "Change" action, with the dock tile that box belongs to.
    var onOpen: ((HomeDockRules.Tile) -> Void)?

    /// A state to draw without a pointer, for `scripts/render/preview-arranger.sh` (nil in the app).
    struct Staged {
        var hovered: String?
        /// A drag in progress on `hovered`: where the box is, the handle (nil: a move) and the guides shown.
        var rect: UnitRect?
        var handle: ShotHandle?
        var guidesX: [Double] = []
        var guidesY: [Double] = []
    }

    init(items: [ArrangeItem], staged: Staged? = nil,
         onChange: @escaping (String, UnitRect) -> Void, onCommit: @escaping (String, UnitRect) -> Void,
         onOpen: ((HomeDockRules.Tile) -> Void)? = nil) {
        self.items = items; self.onChange = onChange; self.onCommit = onCommit; self.onOpen = onOpen
        _hovered = State(initialValue: staged?.hovered)
        if let st = staged, let id = st.hovered, let r = st.rect, let item = items.first(where: { $0.id == id }) {
            _drag = State(initialValue: DragState(hit: st.handle.map { .resize(id, $0) } ?? .move(id), start: item.rect, rect: r,
                                                  guidesX: st.guidesX, guidesY: st.guidesY, moved: true))
        }
    }

    private struct DragState: Equatable {
        var hit: ArrangerHit
        var start: UnitRect
        var rect: UnitRect
        var guidesX: [Double] = []
        var guidesY: [Double] = []
        var moved = false
    }
    @State private var drag: DragState?
    @State private var hovered: String?
    @State private var lastPoint: CGPoint?

    private static let handleSize: CGFloat = 8

    var body: some View {
        #if DEBUG
        let _ = Self._printChanges()   // crash hunt 2026-12-15 (Greenroom-body-changes.log); remove when found
        #endif
        GeometryReader { geo in
            let size = geo.size
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(ArrangerHitShape(regions: PreviewArrangerRules.hitRegions(items: pairs(), size: size)))
                    .onContinuousHover { phase in hover(phase, size: size) }
                    .gesture(dragGesture(size: size))
                    // R82: a double-click opens the box's own pop-out. Simultaneous with the drag, which never saves a click,
                    // so a single click, a drag and a handle behave as before.
                    .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { value in
                        guard let id = PreviewArrangerRules.hit(at: value.location, items: pairs(), size: size)?.id,
                              let tile = items.first(where: { $0.id == id })?.tile else { return }
                        onOpen?(tile)
                    })
                    .help(onOpen != nil && items.contains(where: { $0.tile != nil }) ? PreviewBoxTargetRules.help : "")
                if let id = activeID, let item = items.first(where: { $0.id == id }) {
                    outline(item, size: size)
                    if let d = drag { guides(d, size: size) }
                }
                accessibilityBoxes(size: size)
            }
            .coordinateSpace(name: "PreviewArranger")
        }
    }

    // MARK: State

    private var activeID: String? { drag?.hit.id ?? hovered }

    private func pairs() -> [(id: String, rect: UnitRect)] { items.map { ($0.id, liveRect($0)) } }

    private func liveRect(_ item: ArrangeItem) -> UnitRect {
        if let d = drag, d.hit.id == item.id { return d.rect }
        return item.rect
    }

    // MARK: Drawing

    @ViewBuilder private func outline(_ item: ArrangeItem, size: CGSize) -> some View {
        let f = PreviewArrangerRules.frame(of: liveRect(item), in: size)
        ZStack(alignment: .topLeading) {
            Rectangle().strokeBorder(Brand.green, lineWidth: 1.5)
                .frame(width: f.width, height: f.height)
            Text(item.title)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .greenroomGlass(in: Capsule())
                .padding(6)
        }
        .frame(width: f.width, height: f.height, alignment: .topLeading)
        .position(x: f.midX, y: f.midY)
        .allowsHitTesting(false)
        ForEach(ShotHandle.allCases, id: \.self) { handle in
            let active: Bool = { if case .resize(_, let h) = drag?.hit { return h == handle }; return false }()
            RoundedRectangle(cornerRadius: 2)
                .fill(active ? Brand.green : Color(nsColor: .controlBackgroundColor))
                .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Brand.green, lineWidth: 1.5))
                .frame(width: Self.handleSize, height: Self.handleSize)
                .position(PreviewArrangerRules.point(of: handle, in: f))
                .allowsHitTesting(false)
        }
    }

    private func guides(_ d: DragState, size: CGSize) -> some View {
        ZStack {
            ForEach(Array(d.guidesX.enumerated()), id: \.offset) { _, x in
                Rectangle().fill(Brand.green.opacity(0.8)).frame(width: 1, height: size.height).position(x: x * size.width, y: size.height / 2)
            }
            ForEach(Array(d.guidesY.enumerated()), id: \.offset) { _, y in
                Rectangle().fill(Brand.green.opacity(0.8)).frame(width: size.width, height: 1).position(x: size.width / 2, y: y * size.height)
            }
        }
        .allowsHitTesting(false)
    }

    // MARK: Hover and cursor

    private func hover(_ phase: HoverPhase, size: CGSize) {
        switch phase {
        case .active(let p):
            lastPoint = p
            guard drag == nil else { return }
            let hit = PreviewArrangerRules.hit(at: p, items: pairs(), size: size)
            hovered = hit?.id
            Self.cursor(for: hit, dragging: false).set()
        case .ended:
            lastPoint = nil
            guard drag == nil else { return }
            hovered = nil
            NSCursor.arrow.set()
        }
    }

    private static func cursor(for hit: ArrangerHit?, dragging: Bool) -> NSCursor {
        switch hit {
        case nil: return .arrow
        case .move: return dragging ? .closedHand : .openHand
        case .resize(_, let handle):
            switch handle {
            case .left, .right: return .resizeLeftRight
            case .top, .bottom: return .resizeUpDown
            default: return .crosshair
            }
        }
    }

    // MARK: Drag

    private func dragGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("PreviewArranger"))
            .onChanged { value in
                if drag == nil {
                    guard let hit = PreviewArrangerRules.hit(at: value.startLocation, items: pairs(), size: size),
                          let item = items.first(where: { $0.id == hit.id }) else { return }
                    drag = DragState(hit: hit, start: item.rect, rect: item.rect)
                    Self.cursor(for: hit, dragging: true).set()
                }
                guard var d = drag else { return }
                let t = value.translation
                // A click is not a drag.
                if !d.moved && hypot(t.width, t.height) < 3 { return }
                d.moved = true
                let neighbours = items.filter { $0.id != d.hit.id }.map(liveRect)
                let threshold = PreviewArrangerRules.threshold(for: size)
                let snap: ShotEditorRules.Snap
                switch d.hit {
                case .move:
                    let origin = CGPoint(x: d.start.x + t.width / max(size.width, 1), y: d.start.y + t.height / max(size.height, 1))
                    snap = ShotEditorRules.snapMove(d.start, toOrigin: origin, neighbours: neighbours, threshold: threshold)
                case .resize(_, let handle):
                    let delta = CGPoint(x: t.width / max(size.width, 1), y: t.height / max(size.height, 1))
                    snap = ShotEditorRules.snapResize(d.start, handle: handle, delta: delta, neighbours: neighbours, threshold: threshold)
                }
                d.rect = snap.rect; d.guidesX = snap.guidesX; d.guidesY = snap.guidesY
                drag = d
                onChange(d.hit.id, d.rect)
            }
            .onEnded { _ in
                guard let d = drag else { return }
                drag = nil
                if d.moved { onCommit(d.hit.id, d.rect) }
                // Back to whatever the pointer is on now.
                if let p = lastPoint {
                    let hit = PreviewArrangerRules.hit(at: p, items: pairs(), size: size)
                    hovered = hit?.id
                    Self.cursor(for: hit, dragging: false).set()
                } else {
                    hovered = nil
                    NSCursor.arrow.set()
                }
            }
    }

    // MARK: Accessibility

    /// One element per box, over the box and out of the pointer's way, with the move-by-a-step actions.
    private func accessibilityBoxes(size: CGSize) -> some View {
        ForEach(items) { item in
            let f = PreviewArrangerRules.frame(of: liveRect(item), in: size)
            Color.clear
                .frame(width: f.width, height: f.height)
                .position(x: f.midX, y: f.midY)
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(item.title)
                .accessibilityHint("Arrange this piece of the recording")
                .accessibilityAction(named: "Move left") { step(item, dx: -1, dy: 0) }
                .accessibilityAction(named: "Move right") { step(item, dx: 1, dy: 0) }
                .accessibilityAction(named: "Move up") { step(item, dx: 0, dy: -1) }
                .accessibilityAction(named: "Move down") { step(item, dx: 0, dy: 1) }
                .accessibilityActions {
                    if let tile = item.tile, let onOpen {
                        Button(PreviewBoxTargetRules.actionName) { onOpen(tile) }
                    }
                }
        }
    }

    private func step(_ item: ArrangeItem, dx: Int, dy: Int) {
        let moved = ShotEditorRules.nudged(item.rect, dx: dx, dy: dy, big: false)
        onChange(item.id, moved)
        onCommit(item.id, moved)
    }
}

/// The union of the boxes' grab regions, so the overlay takes the pointer there and nowhere else.
private struct ArrangerHitShape: Shape {
    var regions: [CGRect]
    func path(in rect: CGRect) -> Path {
        var p = Path()
        for r in regions { p.addRect(r) }
        return p
    }
}
