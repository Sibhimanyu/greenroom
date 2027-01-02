//
//  LabStage.swift
//
//  The machine window's picture and what lies on it, bottom to top: the screen, the heatmap, the camera inset, the pen
//  canvas, the take-control capture (Control only), the pointer's view (Pointer on) and the draw bar. A view of its own so
//  `Lab/Tests/LabPointerViewTests.swift` can host it off screen and check which view takes the mouse.
//
import SwiftUI

struct LabStage: View {
    @ObservedObject var fleet: LabControlRoomModel
    @ObservedObject var tile: LabTile
    let size: CGSize
    /// Where the AI tester is about to click (`LabNewbieViewState.mark`).
    var aim: LabNewbieAim? = nil
    var showsCamera = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragOffset: CGSize = .zero

    var body: some View {
        let rect = CGRect(origin: .zero, size: size)
        let reference = LabMarkRules.referenceSize(aspect: tile.screenAspect)
        return ZStack(alignment: .topLeading) {
            if tile.hasScreen || tile.stillImage != nil {
                Group {
                    if let image = tile.stillImage { Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill) }
                    else { LabPictureView(port: tile.screenPort) }
                }
                .frame(width: size.width, height: size.height)
                LabLiveHeatLayer(fleet: fleet, tile: tile).frame(width: size.width, height: size.height)
                if showsCamera { camera(in: rect) }
                LabPenLayer(tile: tile, annotation: tile.annotation, reference: reference, done: { fleet.closeDrawing(on: tile) }).frame(width: size.width, height: size.height)
                if tile.inControl { LabControlCapture(tile: tile, model: fleet).frame(width: size.width, height: size.height) }
                if tile.pointing { LabPointerCapture(tile: tile, model: fleet).frame(width: size.width, height: size.height) }
                if let aim { LabNewbieAimLayer(aim: aim, size: size) }
                if tile.drawing { drawBar(width: size.width) }
            }
        }
        .frame(width: size.width, height: size.height)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(tile.label)\u{2019}s screen")
    }

    @ViewBuilder private func camera(in picture: CGRect) -> some View {
        if (tile.hasCamera || tile.stillCamera != nil) && !tile.cameraHidden {
            let r = LabCameraInsetRules.rect(in: picture, cameraAspect: tile.cameraAspect, corner: tile.cameraCorner)
            Group {
                if let image = tile.stillCamera { Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill) }
                else { LabPictureView(port: tile.cameraPort, gravity: .resizeAspectFill) }
            }
            .frame(width: r.width, height: r.height)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(LabColor.onAct.opacity(0.75), lineWidth: 1))
            .offset(x: r.minX + dragOffset.width, y: r.minY + dragOffset.height)
            .gesture(DragGesture()
                .onChanged { dragOffset = $0.translation }
                .onEnded { value in
                    let end = CGPoint(x: r.midX + value.translation.width, y: r.midY + value.translation.height)
                    dragOffset = .zero
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
                        tile.cameraCorner = LabCameraInsetRules.nearestCorner(to: end, in: picture)
                    }
                })
            .onTapGesture(count: 2) { fleet.toggleCameraHidden(on: tile) }
            .help("Drag to a corner. Double-click to hide.")
            .accessibilityLabel("\(tile.label)\u{2019}s camera")
            Button { fleet.toggleCameraHidden(on: tile) } label: { Image(systemName: "xmark").labIcon(10, .semibold) }
                .buttonStyle(.labPill(.white, .mini, round: true))
                .help("Hide the camera").accessibilityLabel("Hide the tester\u{2019}s camera")
                .frame(width: r.width - 12, height: r.height - 12, alignment: .topTrailing)
                .offset(x: r.minX + 6 + dragOffset.width, y: r.minY + 6 + dragOffset.height)
        } else if tile.hasCamera || tile.stillCamera != nil {
            let corner = tile.cameraCorner
            Button("Camera") { fleet.toggleCameraHidden(on: tile) }
                .buttonStyle(.labPill(.white, .small)).accessibilityLabel("Show the tester\u{2019}s camera")
                .frame(width: picture.width - 24, height: picture.height - 24,
                       alignment: Alignment(horizontal: corner.isRight ? .trailing : .leading, vertical: corner.isBottom ? .bottom : .top))
                .offset(x: 12, y: 12)
        }
    }

    private func drawBar(width: CGFloat) -> some View {
        VStack(spacing: 6) {
            LabDrawBar(model: tile.annotation, onDone: { fleet.closeDrawing(on: tile) })
                .scaleEffect(min(1, width / 580), anchor: .top)
            if LabDrawControlRules.paused(inControl: tile.inControl, drawing: tile.drawing) { LabDrawPausedChip().allowsHitTesting(false) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, 6)
    }
}

/// On the picture while Draw is on in Control.
struct LabDrawPausedChip: View {
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "pause.fill").labIcon(11).foregroundStyle(LabColor.muted).accessibilityHidden(true)
            Text(LabDrawControlRules.pausedWords)
        }
        .labPill()
        .fixedSize()
    }
}

/// The pen canvas over the picture, only taking the mouse while a drawing tool is picked.
private struct LabPenLayer: View {
    let tile: LabTile
    @ObservedObject var annotation: ScreenAnnotationModel
    let reference: CGSize
    let done: () -> Void

    var body: some View {
        let live = tile.drawing && annotation.tool != .pointer
        LabAnnotationCanvas(tile: tile, reference: reference, active: live, done: done).allowsHitTesting(live)
    }
}
