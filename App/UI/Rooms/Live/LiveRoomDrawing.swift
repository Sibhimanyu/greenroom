//
//  LiveRoomDrawing.swift
//  Greenroom Rooms
//
//  The bar's drawing tools and the engine's canvas: what the model shows and what a press does.
//

import AppKit
import SwiftUI

@MainActor enum LiveRoomDrawing {
    private static let names = ["Red", "Yellow", "Green", "Blue", "White", "Black"]

    static func write(into m: inout RoomModel, _ coordinator: CoordinatorController) {
        m.canDraw = coordinator.roomCanDraw
        // A turn later: this is asked while the room is being read.
        if coordinator.roomIsOpen && (coordinator.shareTarget.kind == .whiteboard) != (coordinator.drawing.roomBoard != nil) {
            DispatchQueue.main.async { [weak coordinator] in coordinator?.matchRoomBoard() }
        }
        guard coordinator.roomIsOpen, coordinator.isDrawing else { return }
        let engine = coordinator.drawing.model
        let offered = colors(coordinator)
        let shown = offered.map { color -> RoomDrawColor in
            let i = ScreenAnnotationModel.colors.firstIndex(of: color) ?? 0
            let c = color.usingColorSpace(.sRGB) ?? color
            return RoomDrawColor(name: i < names.count ? names[i] : "Colour \(i + 1)", red: Double(c.redComponent),
                                 green: Double(c.greenComponent), blue: Double(c.blueComponent))
        }
        m.drawing = RoomDrawing(tool: RoomDrawTool(rawValue: engine.tool.rawValue), colors: shown,
                                color: offered.firstIndex(of: engine.color) ?? 0,
                                hasMarks: coordinator.drawing.canUndoRoomDrawing)
    }

    /// The colours on offer; a press is an index into these.
    private static func colors(_ coordinator: CoordinatorController) -> [NSColor] {
        coordinator.shareTarget.kind == .whiteboard ? ScreenAnnotationController.roomBoardColors : ScreenAnnotationModel.colors
    }

    static func wire(_ a: inout RoomActions, _ coordinator: CoordinatorController) {
        RoomBoard.live = { [weak coordinator] alone in
            AnyView(RoomBoardLive(canvas: coordinator?.drawing.roomBoard, alone: alone))
        }
        a.toggleDrawing = { [weak coordinator] in coordinator?.toggleRoomDrawing() }
        a.shareWhiteboard = { [weak coordinator] in coordinator?.startRoomWhiteboard() }
        a.pickDrawTool = { [weak coordinator] tool in
            guard let coordinator else { return }
            let engine = coordinator.drawing.model
            let next = RoomDrawing.press(tool, chosen: RoomDrawTool(rawValue: engine.tool.rawValue),
                                         onBoard: coordinator.shareTarget.kind == .whiteboard)
            engine.tool = next.flatMap { ScreenAnnotationModel.Tool(rawValue: $0.rawValue) } ?? .pointer
        }
        a.pickDrawColor = { [weak coordinator] index in
            guard let coordinator, colors(coordinator).indices.contains(index) else { return }
            coordinator.drawing.model.color = colors(coordinator)[index]
        }
        a.undoDrawing = { [weak coordinator] in coordinator?.drawing.undoRoomDrawing() }
        a.clearDrawing = { [weak coordinator] in coordinator?.drawing.clearRoomDrawing() }
    }
}

/// The canvas over its place in the program\u{2019}s picture, following it as the others come and go.
private struct RoomBoardLive: View {
    let canvas: AnnotationCanvasView?
    let alone: Bool
    @ObservedObject private var screen = RoomScreenBox.shared

    var body: some View {
        GeometryReader { area in
            let place = RoomBoardPlace.frame(box: screen.box, alone: alone, in: area.size)
            // Rounded as the program rounds your screen\u{2019}s place; the whole picture is rounded by the room.
            RoomBoardCanvas(canvas: canvas, corner: place.width < area.size.width ? area.size.width * RoomStageLook.corner / DirectorRules.programSize.width : 0)
                .frame(width: place.width, height: place.height)
                .position(x: place.midX, y: place.midY)
        }
    }
}

/// The engine's canvas inside the room's picture. Its bounds stay the board's own size whatever size it is shown.
private struct RoomBoardCanvas: NSViewRepresentable {
    let canvas: AnnotationCanvasView?
    let corner: CGFloat

    final class Frame: NSView {
        var canvas: AnnotationCanvasView?
        override var mouseDownCanMoveWindow: Bool { false }
        override func layout() {
            super.layout()
            fit()
        }
        func fit() {
            guard let canvas, canvas.superview === self else { return }
            canvas.frame = bounds
            canvas.setBoundsSize(ScreenAnnotationController.roomBoardSize)
            canvas.needsDisplay = true
        }
    }

    func makeNSView(context: Context) -> Frame { Frame() }

    func updateNSView(_ view: Frame, context: Context) {
        view.canvas = canvas
        view.wantsLayer = true
        view.layer?.cornerRadius = corner
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        guard let canvas, canvas.superview !== view else { return }
        view.subviews.forEach { $0.removeFromSuperview() }
        view.addSubview(canvas)
        view.fit()
    }
}
