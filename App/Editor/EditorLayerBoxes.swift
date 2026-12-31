//
//  EditorLayerBoxes.swift
//  Greenroom
//
//  Layers are free (docs/specs/editor-layers.md "Layers are free"): in the viewer every layer of the take (the screen, each
//  camera) has a box over its picture. A click selects it; it is dragged anywhere, resized from a corner (the box keeps its
//  shape), nudged with the arrow keys, and pulled onto a line only within a few points of it, with the guide drawn. A small
//  floating bar beside the selected layer chooses its shape, its place in the stack and the crop. A drag moves only this
//  layer's own draft; the change is made once, when the mouse is released (one undo step, `commitCameraMove`). All the
//  deciding is `LayerEditRules`; the picture it ends in is `TakeComposer`'s, the export's too.
//
import AppKit
import SwiftUI

/// Every layer's box, laid over the picture, and the bar of the selected one.
struct ViewerLayerBoxes: View {
    @EnvironmentObject private var vm: EditorViewModel
    let space: ViewerSpace
    @State private var dragging = false

    var body: some View {
        let states = vm.layerStatesAtPlayhead
        let selected = vm.selectedLayer
        ZStack(alignment: .topLeading) {
            ForEach(states, id: \.piece) { state in
                ViewerLayerBox(space: space, state: state,
                               others: states.filter { $0.piece != state.piece }.map { space.viewerRect($0.rect) },
                               title: vm.boxTitle(state.piece),
                               selected: state.piece == selected,
                               // With marks on the picture the unselected screen lets clicks through to them; its chip selects it.
                               hittable: state.piece != .screen || state.piece == selected || vm.annotations.isEmpty,
                               dragging: $dragging)
                    // The selected box is raised to be dragged, unless it would then cover the ones drawn over it.
                    .zIndex(state.piece == selected && !covers(state, states) ? 1 : 0)
            }
            if let selected, !dragging, !vm.isCropping, let state = states.first(where: { $0.piece == selected }) {
                // A meeting's boxes look alike (one person or another), so the bar says which this is.
                LayerBar(space: space, state: state, plan: vm.takeCompose.plan,
                         name: vm.isMeetingTake || state.piece.piece == nil ? vm.boxTitle(state.piece) : nil)
                    .zIndex(2)
            }
        }
    }

    /// Another box lies wholly inside this one.
    private func covers(_ box: LayerEditRules.LayerState, _ all: [LayerEditRules.LayerState]) -> Bool {
        let outer = space.viewerRect(box.rect).insetBy(dx: -1, dy: -1)
        return all.contains { $0.piece != box.piece && outer.contains(space.viewerRect($0.rect)) }
    }
}

// MARK: - One layer

private struct ViewerLayerBox: View {
    @EnvironmentObject private var vm: EditorViewModel
    let space: ViewerSpace
    let state: LayerEditRules.LayerState
    let others: [CGRect]
    let title: String
    let selected: Bool
    let hittable: Bool
    @Binding var dragging: Bool

    @State private var draft: CGRect?
    @State private var start: CGRect?
    @State private var guides: [SnapGuide] = []
    @State private var hovering = false

    private static let coordinates = "ViewerLayerBox.picture"

    var body: some View {
        let current = space.viewerRect(state.rect)
        let rect = draft ?? current
        let canvas = space.canvasInViewer
        let active = hovering || start != nil || selected
        ZStack(alignment: .topLeading) {
            if start != nil {
                ForEach(Array(guides.enumerated()), id: \.offset) { _, guide in
                    Rectangle().fill(Brand.green)
                        .frame(width: guide.vertical ? 1 : space.picture.width, height: guide.vertical ? space.picture.height : 1)
                        .offset(x: guide.vertical ? guide.position : space.picture.minX,
                                y: guide.vertical ? space.picture.minY : guide.position)
                        .allowsHitTesting(false)
                }
            }

            Rectangle()
                .fill(Color.white.opacity(0.001))
                .overlay(Rectangle().stroke(selected || start != nil ? Brand.green : Color.white.opacity(0.7),
                                            lineWidth: selected || start != nil ? 2 : 1).opacity(active ? 1 : 0))
                .frame(width: rect.width, height: rect.height)
                .contentShape(Rectangle())
                .allowsHitTesting(hittable)
                .onHover { inside in
                    hovering = inside
                    if start == nil { (inside ? NSCursor.openHand : NSCursor.arrow).set() }
                }
                .gesture(move(canvas: canvas))
                .simultaneousGesture(TapGesture().onEnded { vm.selectLayer(state.piece) })
                .offset(x: rect.minX, y: rect.minY)
                .help("\(title). Drag to move it; hold Option to skip snapping.")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(title)
                .accessibilityValue(Self.value(state.rect))
                .accessibilityHint("Adjust to change its size. The actions move it.")
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                .accessibilityAdjustableAction { direction in vm.resizeLayer(state.piece, by: direction == .increment ? 0.02 : -0.02) }
                .accessibilityAction(named: "Select") { vm.selectLayer(state.piece) }
                .accessibilityAction(named: "Move left") { vm.moveLayer(state.piece, dx: -1, dy: 0) }
                .accessibilityAction(named: "Move right") { vm.moveLayer(state.piece, dx: 1, dy: 0) }
                .accessibilityAction(named: "Move up") { vm.moveLayer(state.piece, dx: 0, dy: -1) }
                .accessibilityAction(named: "Move down") { vm.moveLayer(state.piece, dx: 0, dy: 1) }

            if selected {
                ForEach(ViewerCorner.allCases, id: \.self) { corner in
                    let p = CameraDrag.point(of: corner, in: rect)
                    handle
                        .gesture(resize(corner, canvas: canvas))
                        .onHover { inside in
                            hovering = inside || hovering
                            (inside ? NSCursor.crosshair : NSCursor.arrow).set()
                        }
                        .offset(x: min(max(p.x, space.picture.minX + 7), space.picture.maxX - 7) - 14,
                                y: min(max(p.y, space.picture.minY + 7), space.picture.maxY - 7) - 14)
                        .accessibilityHidden(true)
                }
            }

            if start != nil { sizeLabel(for: rect) }
        }
        .coordinateSpace(name: Self.coordinates)
    }

    // MARK: drawing

    /// White, 10 pt, with a hairline so it reads over a light picture too.
    private var handle: some View {
        Rectangle().fill(Color.white)
            .overlay(Rectangle().strokeBorder(Color.black.opacity(0.45), lineWidth: 1))
            .frame(width: 10, height: 10)
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
    }

    private func sizeLabel(for rect: CGRect) -> some View {
        let n = space.canvasRect(rect)
        let size = TakeComposeRules.programSize
        let text = "\(Int((n.width * Double(size.width)).rounded())) \u{00D7} \(Int((n.height * Double(size.height)).rounded()))"
        let below = rect.maxY + 34 < space.picture.maxY
        return Text(text)
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(Color.black.opacity(0.72)))
            .fixedSize()
            .position(x: min(max(rect.midX, space.picture.minX + 60), space.picture.maxX - 60),
                      y: below ? rect.maxY + 18 : max(rect.minY - 18, space.picture.minY + 14))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private static func value(_ r: NormRect) -> String {
        let size = TakeComposeRules.programSize
        return "\(Int((r.width * Double(size.width)).rounded())) pixels wide, \(Int((r.x * 100).rounded())) percent from the left, \(Int((r.y * 100).rounded())) percent from the top"
    }

    // MARK: gestures

    private func begin() -> CGRect {
        if let start { return start }
        let s = draft ?? space.viewerRect(state.rect)
        start = s
        dragging = true
        vm.selectLayer(state.piece)
        NSCursor.closedHand.set()
        return s
    }

    private func move(canvas: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.coordinates))
            .onChanged { value in
                let s = begin()
                let result = LayerEditRules.Drag.moved(s, by: value.translation, canvas: canvas, others: others,
                                                       snapping: !NSEvent.modifierFlags.contains(.option))
                draft = result.rect
                guides = result.guides
            }
            .onEnded { _ in finish() }
    }

    private func resize(_ corner: ViewerCorner, canvas: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.coordinates))
            .onChanged { value in
                let s = begin()
                let result = LayerEditRules.Drag.resized(s, corner: corner, by: value.translation, aspect: Double(s.width / max(s.height, 1)),
                                                         canvas: canvas, others: others,
                                                         minWidth: LayerEditRules.Drag.minWidth(canvasWidth: canvas.width),
                                                         snapping: !NSEvent.modifierFlags.contains(.option))
                draft = result.rect
                guides = result.guides
            }
            .onEnded { _ in finish() }
    }

    /// One change, once, on release; a click with no drag only selects.
    private func finish() {
        let last = draft
        start = nil; guides = []; dragging = false
        NSCursor.arrow.set()
        if let last { vm.commitCameraMove(space.canvasRect(last), piece: state.piece) }
        draft = nil
    }
}

// MARK: - The floating bar

/// Shape, stacking and crop of the selected layer, beside it (the app's glass).
private struct LayerBar: View {
    @EnvironmentObject private var vm: EditorViewModel
    let space: ViewerSpace
    let state: LayerEditRules.LayerState
    let plan: TakeComposePlan?
    /// The box's name, first on the bar; nil: the bar as it was (a camera or screen of a take with no meeting).
    let name: String?

    private static let height: CGFloat = 36
    private static let cell: CGFloat = 28
    private static let nameFont = NSFont.systemFont(ofSize: 12, weight: .semibold)

    private func symbol(_ shape: LayerShape) -> String {
        switch shape {
        case .rectangle: "rectangle"
        case .rounded: "app"
        case .circle: "circle"
        case .cutout: "person.fill"
        }
    }

    var body: some View {
        let shapes = LayerEditRules.allowedShapes(state.piece, plan: plan)
        let box = space.viewerRect(state.rect)
        let nameWidth = name.map { ($0 as NSString).size(withAttributes: [.font: Self.nameFont]).width.rounded(.up) + 22 } ?? 0
        let width = Self.cell * CGFloat(shapes.count + 3) + 28 + nameWidth
        let above = box.minY - Self.height - 8
        let y = above >= space.picture.minY + 4 ? above + Self.height / 2 : min(box.minY + 8 + Self.height / 2, space.picture.maxY - Self.height / 2 - 4)
        let x = min(max(box.midX, space.picture.minX + width / 2 + 4), space.picture.maxX - width / 2 - 4)
        HStack(spacing: 2) {
            if let name {
                Text(name).font(Font(Self.nameFont)).lineLimit(1).padding(.horizontal, 8)
                Divider().frame(height: 16).padding(.trailing, 3)
            }
            ForEach(shapes, id: \.self) { shape in
                barButton(symbol(shape), help: shape.title, on: state.shape == shape) { vm.setLayerShape(state.piece, shape) }
            }
            Divider().frame(height: 16).padding(.horizontal, 3)
            barButton("square.3.layers.3d.top.filled", help: "Bring to front", on: false) { vm.stackLayer(state.piece, toFront: true) }
            barButton("square.3.layers.3d.bottom.filled", help: "Send to back", on: false) { vm.stackLayer(state.piece, toFront: false) }
            Divider().frame(height: 16).padding(.horizontal, 3)
            barButton("crop", help: "Crop the picture", on: false) { vm.isCropping = true }
        }
        .padding(4)
        .frame(height: Self.height)
        .greenroomGlass(in: Capsule(), interactive: true)
        .fixedSize()
        .position(x: x, y: y)
    }

    private func barButton(_ symbol: String, help: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(on ? Brand.green : Color.primary)
                .frame(width: Self.cell, height: Self.cell - 4)
                .background(Capsule().fill(on ? Brand.green.opacity(0.18) : .clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - The model's side of the VoiceOver actions

extension EditorViewModel {
    /// A step of 10 pixels of the saved picture in a direction, whether or not the viewer has the keyboard.
    func moveLayer(_ piece: SceneBox, dx: Int, dy: Int) {
        guard let state = layerStatesAtPlayhead.first(where: { $0.piece == piece }) else { return }
        commitCameraMove(LayerEditRules.Nudge.moved(state.rect, dx: dx, dy: dy, big: true), piece: piece, coalesce: true)
    }

    /// VoiceOver's adjustable action: a little bigger or smaller about its centre, keeping its shape.
    func resizeLayer(_ piece: SceneBox, by step: Double) {
        guard let state = layerStatesAtPlayhead.first(where: { $0.piece == piece }) else { return }
        let r = state.rect
        let aspect = (r.width * Double(TakeComposeRules.programSize.width)) / max(r.height * Double(TakeComposeRules.programSize.height), 1)
        let w = min(1, max(TakeComposeRules.minimumFraction, r.width + step))
        let h = w * Double(TakeComposeRules.programSize.width) / max(aspect, 0.05) / Double(TakeComposeRules.programSize.height)
        commitCameraMove(NormRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h), piece: piece, coalesce: true)
    }
}
