//
//  RoomDrawingRules.swift
//  Greenroom Rooms
//
//  Drawing while you share (plans/rooms/briefs/day-2-drawing.md): what the bar's drawing tools show and what a
//  press on a tool does. The canvas and the marks are the engine's (`ScreenAnnotationController`). Pure.
//

import Foundation

enum RoomDrawTool: String, CaseIterable, Equatable {
    case pen, highlighter, arrow, laser, eraser

    var title: String {
        switch self {
        case .pen: return "Pen"
        case .highlighter: return "Highlighter"
        case .arrow: return "Arrow"
        case .laser: return "Laser pointer"
        case .eraser: return "Eraser"
        }
    }

    var symbol: String {
        switch self {
        case .pen: return "pencil"
        case .highlighter: return "highlighter"
        case .arrow: return "arrow.up.right"
        case .laser: return "wand.and.rays"
        case .eraser: return "eraser"
        }
    }
}

/// One of the engine's colours, to draw its swatch.
struct RoomDrawColor: Equatable {
    var name: String
    var red: Double
    var green: Double
    var blue: Double
}

struct RoomDrawing: Equatable {
    /// Nil while drawing is paused: clicks reach the apps and the marks stay.
    var tool: RoomDrawTool?
    var colors: [RoomDrawColor] = []
    var color = 0
    /// There is a mark to undo or clear.
    var hasMarks = false

    /// The tool after a press. Pressing the chosen one again pauses, except on the whiteboard, where a pause would
    /// let no click through: there is a sheet in the way.
    static func press(_ pressed: RoomDrawTool, chosen: RoomDrawTool?, onBoard: Bool) -> RoomDrawTool? {
        pressed == chosen && !onBoard ? nil : pressed
    }
}

/// Clear can be undone: what it took off comes back with the next Undo on an empty board.
struct RoomClearUndo<Mark> {
    private var cleared: [Mark] = []
    var canRestore: Bool { !cleared.isEmpty }

    mutating func clear(_ marks: [Mark]) {
        if !marks.isEmpty { cleared = marks }
    }

    /// nil: undo takes the last mark off as usual.
    mutating func restore(boardIsEmpty: Bool) -> [Mark]? {
        guard boardIsEmpty, !cleared.isEmpty else { return nil }
        defer { cleared = [] }
        return cleared
    }
}

enum RoomBoardPlace {
    /// Where the board sits in a picture of `size`: 16 by 9 in the middle of your screen\u{2019}s place in the layout.
    /// With nobody else, or no such place, it is the whole picture.
    static func frame(box: CGRect?, alone: Bool, in size: CGSize) -> CGRect {
        guard !alone, let box, box.width > 0, box.height > 0 else { return CGRect(origin: .zero, size: size) }
        let area = CGRect(x: box.minX * size.width, y: box.minY * size.height,
                          width: box.width * size.width, height: box.height * size.height)
        let width = min(area.width, area.height * 16 / 9), height = width * 9 / 16
        return CGRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height)
    }
}
