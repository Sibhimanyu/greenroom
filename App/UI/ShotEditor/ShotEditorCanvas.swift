//
//  ShotEditorCanvas.swift
//  Greenroom
//
//  The 16:9 canvas of the shot editor (docs/specs/studio-recording.md, R33.7): the shot's boxes drawn where they
//  sit, to be selected, dragged, resized from corners and edges (snapping to the canvas edges and centre and to the
//  other boxes), nudged with the arrow keys and deleted with Backspace. The interaction follows the workspace editor's
//  canvas (`LayoutCanvas`: the same handles, drag gestures and guides). Outside a meeting each box is a labelled
//  placeholder card; in a live meeting `picture` is the real shot, drawn by `ShotDrawing` at the preview rate, and the
//  boxes are outlines on top of it. The arithmetic is `ShotEditorRules`.
//
import AppKit
import SwiftUI

/// Takes the width it is offered and is 9/16 of it tall, whatever height is offered (a fitting aspect ratio shrank the
/// canvas when the row's height was short).
struct SixteenByNine: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 480
        return CGSize(width: w, height: w * 9 / 16)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for v in subviews { v.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size)) }
    }
}

struct ShotEditorCanvas: View {
    @Binding var draft: ShotDesign
    @Binding var selection: String?
    /// The real shot, drawn by the program's own drawing (nil: sample placeholders).
    var picture: CGImage?
    /// Boxes whose role has nothing right now (nobody shares, nobody else has spoken, no chat yet): drawn dashed, labelled.
    var emptyBoxes: Set<String> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool

    private struct DragState: Equatable {
        enum Mode: Equatable { case move, resize(ShotHandle) }
        var id: String
        var mode: Mode
        var start: UnitRect
        var rect: UnitRect
        var guidesX: [Double] = []
        var guidesY: [Double] = []
        var moved = false
    }
    @State private var drag: DragState?

    private static let space = "ShotEditorCanvas"
    private static let handleSize: CGFloat = 8

    var body: some View {
        // The width decides the size (16:9 of it); the canvas then reads its exact size.
        SixteenByNine { canvas }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onKeyPress(phases: [.down, .repeat]) { handleKey($0) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Scene canvas")
    }

    private var canvas: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack(alignment: .topLeading) {
                background
                ForEach(draft.boxes) { box in
                    boxView(box, canvas: size)
                }
                if let d = drag { guides(d, canvas: size) }
                if let id = selection, let box = draft.boxes.first(where: { $0.id == id }) {
                    selectionOutline(box, canvas: size)
                    ForEach(ShotHandle.allCases, id: \.self) { handle in
                        handleView(handle, box: box, canvas: size)
                    }
                }
            }
            .coordinateSpace(name: Self.space)
            .contentShape(Rectangle())
            .onTapGesture { selection = nil; focused = true }
        }
    }

    // MARK: Drawing

    /// R71: the one backdrop, Ink (`PictureLook.backdrop`), whatever an old saved design says.
    private var colour: Color {
        let c = PictureLook.backdrop
        return Color(.sRGB, red: c.red, green: c.green, blue: c.blue)
    }

    /// R71: the box's look by the one rule: radius from its own size, border from the canvas height, flush and overlay
    /// boxes square without border.
    private func boxLook(_ box: ShotBox, canvas: CGSize) -> PictureLookRules.BoxLook {
        PictureLookRules.boxLook(rect: liveRect(box), canvas: canvas, overlay: box.role == .reactions)
    }

    @ViewBuilder private var background: some View {
        if let picture {
            Image(decorative: picture, scale: 1).resizable()
        } else {
            colour
        }
    }

    private func liveRect(_ box: ShotBox) -> UnitRect {
        if let d = drag, d.id == box.id { return d.rect }
        return box.clamped.rect
    }

    private func frame(of rect: UnitRect, canvas: CGSize) -> CGRect {
        CGRect(x: rect.x * canvas.width, y: rect.y * canvas.height, width: rect.w * canvas.width, height: rect.h * canvas.height)
    }

    @ViewBuilder private func boxView(_ box: ShotBox, canvas: CGSize) -> some View {
        let f = frame(of: liveRect(box), canvas: canvas)
        let selected = selection == box.id
        let empty = emptyBoxes.contains(box.id)
        let look = boxLook(box, canvas: canvas)
        let radius = look.radius
        ZStack {
            if picture == nil { placeholder(box, size: f.size, look: look) }
            // The editor's own outline: over the real picture (which already has the look's border) always; over a
            // placeholder (which draws it) only when selected or empty.
            if picture != nil || selected || empty {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(selected ? Brand.green : Color.white.opacity(0.6),
                                  style: StrokeStyle(lineWidth: selected ? 2 : 1, dash: empty ? [4, 3] : []))
            }
            if picture != nil || empty {
                Text(empty ? ShotEditorRules.emptyBoxLabel(box.role) : box.role.title)
                    .font(.system(size: 10, weight: .medium)).foregroundStyle(.white)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(.black.opacity(0.6), in: Capsule())
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(4)
            }
        }
        .frame(width: f.width, height: f.height)
        .contentShape(Rectangle())
        .gesture(moveGesture(box, canvas: canvas))
        .position(x: f.midX, y: f.midY)
        // Boxes keep their real stacking order when selected, so a big box behind never swallows clicks
        // meant for a small box in front of it. The selection shows through `selectionOutline` instead.
        .zIndex(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(box.role.title) box")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default) { selection = box.id }
    }

    /// A labelled role card in the neutral tokens (the ink plate and white text of the program's own name cards).
    private func placeholder(_ box: ShotBox, size: CGSize, look: PictureLookRules.BoxLook) -> some View {
        let small = min(size.width, size.height)
        return ZStack {
            // Flat Ink to the box's own edges (the card of `PictureLook`): no inset plate, no corners of its own.
            colour
            VStack(spacing: 4) {
                if box.role == .chat {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(0..<3, id: \.self) { i in Capsule().fill(.white.opacity(0.35)).frame(height: 4).padding(.trailing, CGFloat(i) * 8) }
                    }.frame(maxWidth: size.width * 0.6)
                } else if box.role == .reactions {
                    Text("\u{1F44F}").font(.system(size: max(10, min(24, small * 0.3))))
                }
                Text(box.role.title)
                    .font(.system(size: max(8, min(13, small * 0.14)), weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.6)
            }
            .padding(small * 0.1)
        }
        .clipShape(RoundedRectangle(cornerRadius: look.radius, style: .continuous))
        .overlay {
            if look.borderWidth > 0 {
                RoundedRectangle(cornerRadius: look.radius, style: .continuous)
                    .strokeBorder(.white.opacity(PictureLook.borderWhite), lineWidth: look.borderWidth)
            }
        }
    }

    /// The green outline of the selected box, drawn above every box (it may sit behind another) and never taking clicks.
    private func selectionOutline(_ box: ShotBox, canvas: CGSize) -> some View {
        let f = frame(of: liveRect(box), canvas: canvas)
        let radius = boxLook(box, canvas: canvas).radius
        return RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(Brand.green, lineWidth: 2)
            .frame(width: f.width, height: f.height)
            .position(x: f.midX, y: f.midY)
            .allowsHitTesting(false)
            .zIndex(3)
            .accessibilityHidden(true)
    }

    // MARK: Handles and guides

    private func handlePoint(_ handle: ShotHandle, in box: CGRect) -> CGPoint {
        CGPoint(x: handle.movesLeft ? box.minX : (handle.movesRight ? box.maxX : box.midX),
                y: handle.movesTop ? box.minY : (handle.movesBottom ? box.maxY : box.midY))
    }

    private func handleView(_ handle: ShotHandle, box: ShotBox, canvas: CGSize) -> some View {
        let f = frame(of: liveRect(box), canvas: canvas)
        let active = drag?.id == box.id && drag?.mode == .resize(handle)
        return RoundedRectangle(cornerRadius: 2)
            .fill(active ? Brand.green : Color(nsColor: .controlBackgroundColor))
            .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Brand.green, lineWidth: 1.5))
            .frame(width: Self.handleSize, height: Self.handleSize)
            .frame(width: 18, height: 18)
            .contentShape(Rectangle())
            .gesture(resizeGesture(box, handle: handle, canvas: canvas))
            .onHover { inside in (inside ? Self.cursor(for: handle) : NSCursor.arrow).set() }
            .zIndex(4)
            .position(handlePoint(handle, in: f))
            .accessibilityHidden(true)
    }

    private static func cursor(for handle: ShotHandle) -> NSCursor {
        switch handle {
        case .left, .right: return .resizeLeftRight
        case .top, .bottom: return .resizeUpDown
        default: return .crosshair
        }
    }

    private func guides(_ d: DragState, canvas: CGSize) -> some View {
        ZStack {
            ForEach(Array(d.guidesX.enumerated()), id: \.offset) { _, x in
                Rectangle().fill(Brand.green.opacity(0.8)).frame(width: 1, height: canvas.height).position(x: x * canvas.width, y: canvas.height / 2)
            }
            ForEach(Array(d.guidesY.enumerated()), id: \.offset) { _, y in
                Rectangle().fill(Brand.green.opacity(0.8)).frame(width: canvas.width, height: 1).position(x: canvas.width / 2, y: y * canvas.height)
            }
        }
        .allowsHitTesting(false)
        .zIndex(3)
    }

    // MARK: Gestures

    /// 8 points, as a fraction of the canvas.
    private func threshold(_ canvas: CGSize) -> Double { 8 / Double(max(canvas.width, canvas.height, 1)) }

    private func neighbours(of id: String) -> [UnitRect] { draft.boxes.filter { $0.id != id }.map { $0.clamped.rect } }

    private func moveGesture(_ box: ShotBox, canvas: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
            .onChanged { value in
                if drag == nil {
                    selection = box.id
                    focused = true
                    drag = DragState(id: box.id, mode: .move, start: box.clamped.rect, rect: box.clamped.rect)
                }
                guard var d = drag, d.id == box.id, d.mode == .move else { return }
                let t = value.translation
                // A click is not a drag.
                if !d.moved && hypot(t.width, t.height) < 3 { return }
                d.moved = true
                let origin = CGPoint(x: d.start.x + t.width / canvas.width, y: d.start.y + t.height / canvas.height)
                let snap = ShotEditorRules.snapMove(d.start, toOrigin: origin, neighbours: neighbours(of: box.id), threshold: threshold(canvas))
                d.rect = snap.rect; d.guidesX = snap.guidesX; d.guidesY = snap.guidesY
                drag = d
            }
            .onEnded { _ in
                if let d = drag, d.id == box.id, d.moved { commit(d.rect, for: box.id) }
                drag = nil
            }
    }

    private func resizeGesture(_ box: ShotBox, handle: ShotHandle, canvas: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
            .onChanged { value in
                if drag == nil {
                    focused = true
                    drag = DragState(id: box.id, mode: .resize(handle), start: box.clamped.rect, rect: box.clamped.rect)
                }
                guard var d = drag, d.id == box.id, d.mode == .resize(handle) else { return }
                let t = value.translation
                if !d.moved && hypot(t.width, t.height) < 2 { return }
                d.moved = true
                let delta = CGPoint(x: t.width / canvas.width, y: t.height / canvas.height)
                let snap = ShotEditorRules.snapResize(d.start, handle: handle, delta: delta, neighbours: neighbours(of: box.id),
                                                      threshold: threshold(canvas))
                d.rect = snap.rect; d.guidesX = snap.guidesX; d.guidesY = snap.guidesY
                drag = d
            }
            .onEnded { _ in
                if let d = drag, d.id == box.id, d.moved { commit(d.rect, for: box.id) }
                drag = nil
            }
    }

    private func commit(_ rect: UnitRect, for id: String) {
        guard let i = draft.boxes.firstIndex(where: { $0.id == id }) else { return }
        draft.boxes[i].rect = rect
    }

    // MARK: Keyboard

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard let id = selection, let i = draft.boxes.firstIndex(where: { $0.id == id }) else { return .ignored }
        switch press.key {
        case .delete, .deleteForward:
            let next = ShotEditorRules.selectionAfterRemoving(id, from: draft)
            draft = ShotEditorRules.removing(id, from: draft)
            selection = next
            return .handled
        case .escape:
            selection = nil
            return .handled
        case .leftArrow, .rightArrow, .upArrow, .downArrow:
            let dx = press.key == .leftArrow ? -1 : (press.key == .rightArrow ? 1 : 0)
            let dy = press.key == .upArrow ? -1 : (press.key == .downArrow ? 1 : 0)
            draft.boxes[i].rect = ShotEditorRules.nudged(draft.boxes[i].clamped.rect, dx: dx, dy: dy, big: press.modifiers.contains(.shift))
            return .handled
        default:
            return .ignored
        }
    }
}
