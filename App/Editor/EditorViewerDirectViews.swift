//
//  EditorViewerDirectViews.swift
//  Greenroom
//
//  The viewer's direct manipulation (P5, docs/specs/editor-redesign.md R68 to R76): the camera bubble with its ring,
//  corner handles, dashed spots and guides while it is dragged, and a selected blur box with its eight handles. A
//  sibling layer over the picture (`EditStage`), never inside what refreshes, as DESIGN.md "Affordances" says. A drag
//  moves only this layer's own draft; the edit is made once, when the mouse is released (one undo step). The
//  geometry and the snapping are in ViewerDirectRules.swift (the ported idea of `PreviewCameraDragLayer`, which is
//  Home's live version of the same drag).
//
import AppKit
import SwiftUI

/// Off-screen renders only: shows the camera mid-drag at this box (fractions of the canvas), snapped as a real drag
/// would be. The app never sets it.
struct ViewerStagedDragKey: EnvironmentKey {
    static let defaultValue: NormRect? = nil
}

extension EnvironmentValues {
    var viewerStagedDrag: NormRect? {
        get { self[ViewerStagedDragKey.self] }
        set { self[ViewerStagedDragKey.self] = newValue }
    }
}

/// Both boxes, laid over the picture. Claims only the boxes and their handles; every other click goes through to the
/// annotation layers below.
struct ViewerDirectLayer: View {
    @EnvironmentObject private var vm: EditorViewModel
    let containerSize: CGSize

    var body: some View {
        let space = vm.viewerSpace(container: containerSize)
        let live = vm.hasVideo && !vm.isCropping && vm.pendingAnnotationKind == nil && vm.layerAccess.lanesShown && !space.isEmpty
        ZStack(alignment: .topLeading) {
            if live {
                if vm.cameraBoxSelected, let info = vm.cameraInfo, info.movable {
                    ViewerCameraBox(space: space, info: info,
                                    selected: vm.cameraBoxSelected)
                }
                if let edit = vm.selectedLayerEdit, edit.kind == .blurRegion, let region = edit.region {
                    ViewerBlurBox(space: space, id: edit.id, region: region,
                                  insideRange: edit.start <= LayerEditTimes.recording(vm.playhead, videoStart: vm.takeCompose.videoStart)
                                      && LayerEditTimes.recording(vm.playhead, videoStart: vm.takeCompose.videoStart) < edit.end)
                }
            }
        }
        .frame(width: containerSize.width, height: containerSize.height, alignment: .topLeading)
        .onAppear { vm.viewerContainerSize = containerSize }
        .onChange(of: containerSize) { _, size in vm.viewerContainerSize = size }
    }
}

// MARK: - The camera

private struct ViewerCameraBox: View {
    @EnvironmentObject private var vm: EditorViewModel
    let space: ViewerSpace
    let info: CameraViewerInfo
    let selected: Bool

    @State private var draft: CGRect?
    @State private var start: CGRect?
    @State private var snap: SnapResult?
    @State private var resizing = false
    @State private var hovering = false
    @Environment(\.viewerStagedDrag) private var staged

    private static let coordinates = "ViewerCameraBox.picture"

    var body: some View {
        let current = space.viewerRect(info.rect)
        let bounds = space.viewerRect(info.bounds)
        let margin = CGSize(width: info.marginX * space.pointsPerCanvasWidth, height: info.marginY * space.pointsPerCanvasHeight)
        let stagedSnap = staged.map { CameraDrag.snap(space.viewerRect($0), bounds: bounds, margin: margin, cutout: info.cutout) }
        let rect = draft ?? stagedSnap?.rect ?? current
        let snapNow = snap ?? stagedSnap
        let dragging = start != nil || stagedSnap != nil
        let active = hovering || dragging || selected
        ZStack(alignment: .topLeading) {
            if dragging, !resizing {
                // The layout's spots, as dashed outlines of the camera's own shape.
                ForEach(CameraDrag.spots(size: rect.size, bounds: bounds, margin: margin, cutout: info.cutout), id: \.name) { spot in
                    outlineShape(spot.rect.size)
                        .stroke(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .shadow(color: .black.opacity(0.5), radius: 0.5)
                        .frame(width: spot.rect.width, height: spot.rect.height)
                        .offset(x: spot.rect.minX, y: spot.rect.minY)
                        .allowsHitTesting(false)
                }
                ForEach(Array((snapNow?.guides ?? []).enumerated()), id: \.offset) { _, guide in
                    Rectangle().fill(Brand.green)
                        .frame(width: guide.vertical ? 1 : space.picture.width, height: guide.vertical ? space.picture.height : 1)
                        .offset(x: guide.vertical ? guide.position : space.picture.minX,
                                y: guide.vertical ? space.picture.minY : guide.position)
                        .allowsHitTesting(false)
                }
            }

            // Hover tracking over the camera and a little beyond, so the handles keep it alive.
            Color.clear
                .frame(width: rect.width + 28, height: rect.height + 28)
                .offset(x: rect.minX - 14, y: rect.minY - 14)
                .allowsHitTesting(false)

            outlineShape(rect.size)
                .stroke(selected || dragging ? Brand.green : Color.white.opacity(0.7), lineWidth: selected || dragging ? 2 : 1)
                .opacity(active ? 1 : 0)
                .background(outlineShape(rect.size).fill(Color.white.opacity(0.001)))
                .frame(width: rect.width, height: rect.height)
                .contentShape(Rectangle())
                .onHover { inside in
                    hovering = inside
                    if !dragging { (inside ? NSCursor.openHand : NSCursor.arrow).set() }
                }
                .gesture(move(bounds: bounds, margin: margin))
                .simultaneousGesture(TapGesture().onEnded { vm.selectCameraBox() })
                .offset(x: rect.minX, y: rect.minY)
                .help("Drag to move the camera from here on. Hold Option to skip snapping.")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Camera")
                .accessibilityValue(CameraWords.cameraValue(liveInfo(rect)))
                .accessibilityHint("Adjust to change its size. The actions move it.")
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                .accessibilityAdjustableAction { direction in
                    vm.resizeCamera(by: direction == .increment ? 0.02 : -0.02)
                }
                .accessibilityAction(named: "Select") { vm.selectCameraBox() }
                .accessibilityAction(named: "Move left") { vm.moveCamera(dx: -1, dy: 0) }
                .accessibilityAction(named: "Move right") { vm.moveCamera(dx: 1, dy: 0) }
                .accessibilityAction(named: "Move up") { vm.moveCamera(dx: 0, dy: -1) }
                .accessibilityAction(named: "Move down") { vm.moveCamera(dx: 0, dy: 1) }

            if selected || dragging {
                ForEach(CameraDrag.handles(cutout: info.cutout), id: \.self) { corner in
                    let p = CameraDrag.point(of: corner, in: rect)
                    handle
                        .gesture(resize(corner, bounds: bounds))
                        .onHover { inside in
                            hovering = inside || hovering
                            (inside ? NSCursor.crosshair : NSCursor.arrow).set()
                        }
                        .offset(x: min(max(p.x, 7), space.picture.maxX - 7) - 14, y: min(max(p.y, 7), space.picture.maxY - 7) - 14)
                        .accessibilityHidden(true)
                }
            }

            if active, selected || dragging {
                label(for: rect, snapped: snapNow?.spot, bounds: bounds)
            }
        }
        .coordinateSpace(name: Self.coordinates)
    }

    // MARK: drawing

    private func outlineShape(_ size: CGSize) -> AnyShape {
        switch info.shape {
        case .circle: AnyShape(Circle())
        case .roundedRectangle: AnyShape(RoundedRectangle(cornerRadius: min(size.width, size.height) * 0.18, style: .continuous))
        default: AnyShape(Rectangle())
        }
    }

    /// White, 10 pt, with a hairline so it reads over a light picture too.
    private var handle: some View {
        Rectangle().fill(Color.white)
            .overlay(Rectangle().strokeBorder(Color.black.opacity(0.45), lineWidth: 1))
            .frame(width: 10, height: 10)
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
    }

    @ViewBuilder private func label(for rect: CGRect, snapped: String?, bounds: CGRect) -> some View {
        let position = snapped ?? CameraWords.position(rect, in: bounds)
        let text = CameraWords.dragLabel(position: position, widthFraction: space.canvasRect(rect).width, canvas: info.canvas)
        let below = rect.maxY + 34 < space.picture.maxY
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(Color.black.opacity(0.72)))
            .fixedSize()
            .position(x: min(max(rect.midX, space.picture.minX + 60), space.picture.maxX - 60),
                      y: below ? rect.maxY + 18 : rect.minY - 18)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func liveInfo(_ rect: CGRect) -> CameraViewerInfo {
        var i = info
        i.rect = space.canvasRect(rect)
        return i
    }

    // MARK: gestures

    private func begin() -> CGRect {
        if let start { return start }
        let s = draft ?? space.viewerRect(info.rect)
        start = s
        vm.viewerHasFocus = true
        vm.cameraBoxSelected = true
        NSCursor.closedHand.set()
        return s
    }

    private func move(bounds: CGRect, margin: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.coordinates))
            .onChanged { value in
                let s = begin()
                resizing = false
                let moved = CameraDrag.moved(s, by: value.translation, cutout: info.cutout, within: bounds)
                let result = CameraDrag.snap(moved, bounds: bounds, margin: margin, cutout: info.cutout,
                                             disabled: NSEvent.modifierFlags.contains(.option))
                snap = result
                draft = CameraDrag.clamped(result.rect, to: bounds)
            }
            .onEnded { _ in finish() }
    }

    private func resize(_ corner: ViewerCorner, bounds: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.coordinates))
            .onChanged { value in
                let s = begin()
                resizing = true
                snap = nil
                let range = CameraDrag.widthRange(space: space, aspect: info.aspect, cutout: info.cutout, bounds: bounds)
                draft = CameraDrag.resized(s, corner: corner, by: value.translation, aspect: info.aspect, cutout: info.cutout,
                                           widthRange: range, within: bounds)
            }
            .onEnded { _ in finish() }
    }

    /// One edit, once, on release; a click with no drag only selects.
    private func finish() {
        let last = draft
        start = nil; snap = nil; resizing = false
        NSCursor.arrow.set()
        if let last {
            vm.commitCameraMove(space.canvasRect(last))
        }
        draft = nil
    }
}

// MARK: - The blur box

private struct ViewerBlurBox: View {
    @EnvironmentObject private var vm: EditorViewModel
    let space: ViewerSpace
    let id: UUID
    let region: NormRect
    /// The playhead is inside the edit's time: the box is solid; outside it is dashed (it blurs nothing right now).
    let insideRange: Bool

    @State private var draft: CGRect?
    @State private var start: CGRect?

    private static let coordinates = "ViewerBlurBox.picture"

    var body: some View {
        let rect = draft ?? space.viewerRect(region)
        let area = space.canvasInViewer
        ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(Color.white.opacity(0.001))
                .overlay(Rectangle().stroke(Brand.green, style: StrokeStyle(lineWidth: 2, dash: insideRange ? [] : [6, 4])))
                .frame(width: rect.width, height: rect.height)
                .contentShape(Rectangle())
                .onHover { inside in (inside ? NSCursor.openHand : NSCursor.arrow).set() }
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.coordinates))
                    .onChanged { value in
                        let s = begin()
                        draft = BlurBoxDrag.moved(s, by: value.translation, within: area)
                    }
                    .onEnded { _ in finish() })
                .simultaneousGesture(TapGesture().onEnded { vm.viewerHasFocus = true })
                .offset(x: rect.minX, y: rect.minY)
                .help("Drag to move the blur. Drag a handle to resize it.")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Blur box")
                .accessibilityValue(CameraWords.blurValue(space.canvasRect(rect)))
                .accessibilityAddTraits(.isButton)
                .accessibilityAdjustableAction { direction in
                    // Bigger or smaller by 2 percent of the canvas, about its centre.
                    let r = space.canvasRect(rect)
                    let d = direction == .increment ? 0.01 : -0.01
                    let grown = NormRect(x: max(0, r.x - d), y: max(0, r.y - d), width: min(1, max(0.02, r.width + 2 * d)),
                                         height: min(1, max(0.02, r.height + 2 * d)))
                    vm.commitBlurRegion(id: id, region: grown, coalesce: true)
                }

            ForEach(BlurHandle.allCases, id: \.self) { handle in
                let p = BlurBoxDrag.position(of: handle, in: rect)
                square
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.coordinates))
                        .onChanged { value in
                            let s = begin()
                            draft = BlurBoxDrag.resized(s, handle: handle, by: value.translation, within: area)
                        }
                        .onEnded { _ in finish() })
                    .onHover { inside in (inside ? NSCursor.crosshair : NSCursor.arrow).set() }
                    .offset(x: min(max(p.x, 7), space.picture.maxX - 7) - 14, y: min(max(p.y, 7), space.picture.maxY - 7) - 14)
                    .accessibilityHidden(true)
            }

            Text("Blur on the screen")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().fill(Color.black.opacity(0.72)))
                .fixedSize()
                .position(x: min(max(rect.midX, space.picture.minX + 60), space.picture.maxX - 60),
                          y: rect.maxY + 34 < space.picture.maxY ? rect.maxY + 18 : rect.minY - 18)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .coordinateSpace(name: Self.coordinates)
    }

    private var square: some View {
        Rectangle().fill(Color.white)
            .overlay(Rectangle().strokeBorder(Color.black.opacity(0.45), lineWidth: 1))
            .frame(width: 10, height: 10)
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
    }

    private func begin() -> CGRect {
        if let start { return start }
        let s = draft ?? space.viewerRect(region)
        start = s
        vm.viewerHasFocus = true
        return s
    }

    private func finish() {
        let last = draft
        start = nil
        if let last { vm.commitBlurRegion(id: id, region: space.canvasRect(last)) }
        draft = nil
    }
}
