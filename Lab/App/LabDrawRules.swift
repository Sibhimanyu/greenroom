//
//  LabDrawRules.swift
//
//  What Lab's draw bar offers. Greenroom's own bar also opens a whiteboard, which means nothing over a tester's screen,
//  so Lab has its own list and its own bar (`LabDrawBar`).
//
import Foundation

enum LabDrawRules {
    static let tools: [ScreenAnnotationModel.Tool] = [.pen, .highlighter, .arrow, .eraser]

    enum Action: String, CaseIterable { case undo, clear, done }

    /// The names of `ScreenAnnotationModel.colors`, in order, for the tooltip and VoiceOver.
    static let colorNames = ["Red", "Yellow", "Green", "Blue", "White", "Black"]
    static func colorName(_ index: Int) -> String { (colorNames.indices.contains(index) ? colorNames[index] + " ink" : "Ink colour") }
}
