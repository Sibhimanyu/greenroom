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
                ViewerLayerBoxes(space: space)
                ViewerFollowPick(follow: vm.follow, space: space)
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
