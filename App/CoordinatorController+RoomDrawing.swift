//
//  CoordinatorController+RoomDrawing.swift
//  Greenroom
//
//  Drawing while a room shares, and the room's whiteboard. The room's bar has the tools: it reads and sets
//  `drawing.model` (tool, color, undo, clear) and these start and stop it. The canvas is
//  `ScreenAnnotationController`; its old toolbar and the old whiteboard window never open in a room. A room's
//  whiteboard is a view inside the room's window (`drawing.roomBoard`).
//
import AppKit

extension CoordinatorController {
    /// The pen button is offered: a live room that shares a screen, a window or its whiteboard.
    var roomCanDraw: Bool {
        guard roomIsLive, stage != nil else { return false }
        switch shareTarget.kind {
        case .display, .app, .window, .whiteboard: return true
        case .nothing, .presentation: return false
        }
    }

    /// Opens the canvas over what is shared, or the board inside the room. False when there is nothing to draw on.
    @discardableResult
    func startRoomDrawing() -> Bool {
        guard roomCanDraw else { return false }
        if shareTarget.kind == .whiteboard {
            drawing.beginRoomBoard()
        } else {
            guard let screen = recordedScreen ?? NSScreen.main ?? NSScreen.screens.first else { return false }
            drawing.beginRoom(on: screen, followsWindow: stage?.followsWindow() ?? false)
        }
        noteDrawingUp()
        return true
    }

    /// The canvas goes. A screen's marks are cleared; the board's are kept for this visit.
    func stopRoomDrawing() {
        guard isDrawing else { return }
        stopDrawing()
    }

    /// The pen button. The board has its tools for as long as it is shared.
    func toggleRoomDrawing() {
        guard shareTarget.kind != .whiteboard else { return }
        if isDrawing { stopRoomDrawing() } else { startRoomDrawing() }
    }

    /// The board is shared exactly while its view is up: whatever else changed the share or ended the tools.
    func matchRoomBoard() {
        let wanted = roomIsOpen && shareTarget.kind == .whiteboard && roomCanDraw
        if wanted, drawing.roomBoard == nil { startRoomDrawing() }
        if !wanted, drawing.roomBoard != nil { stopRoomDrawing() }
    }

    /// The Share menu's whiteboard: the board takes the picture's place, and guests see what is on it.
    @discardableResult
    func startRoomWhiteboard() -> Bool {
        guard roomIsLive else { return false }
        stopRoomDrawing()
        var target = shareTarget
        target.kind = .whiteboard
        if target != shareTarget { shareTarget = target }
        if !roomIsCall {
            setStageScreenOn(true)
            RoomSettingsSnapshot.mark(["stageLayoutState"], in: defaults)
        }
        syncShareSurface()
        startRoomDrawing()
        return true
    }

    /// The sheet the pictures show: what is on the board, or blank.
    var roomWhiteboardPage: CGImage? { drawing.boardPage ?? AnnotationMarksRenderer.page() }
}
