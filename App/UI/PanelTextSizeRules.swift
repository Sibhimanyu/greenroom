//
//  PanelTextSizeRules.swift
//  Greenroom
//
//  The text size of the reading panels (Chat, Participants, Hands up, Notes): Command-plus, Command-minus and Command-0, each
//  panel on its own (side-panels R12). Pure; PanelTextSize.swift does the drawing and hears the keys.
//
import Foundation

enum PanelTextKind: String, CaseIterable {
    case chat, people, handsUp, notes
    var defaultsKey: String { "panelTextScale.\(rawValue)" }
}

enum PanelTextSizeRules {
    static let steps: [Double] = [0.8, 0.9, 1, 1.15, 1.3, 1.5, 1.75, 2]
    static let normal: Double = 1

    enum Change: Equatable { case bigger, smaller, reset }

    /// The next step from `scale`; at either end it stays.
    static func apply(_ change: Change, to scale: Double) -> Double {
        switch change {
        case .reset: return normal
        case .bigger: return steps.first { $0 > scale + 0.001 } ?? steps[steps.count - 1]
        case .smaller: return steps.last { $0 < scale - 0.001 } ?? steps[0]
        }
    }

    /// A saved value, kept inside the range; nothing saved (0) or nonsense is the normal size.
    static func restored(_ saved: Double) -> Double {
        guard saved.isFinite, saved > 0 else { return normal }
        return min(max(saved, steps[0]), steps[steps.count - 1])
    }

    /// What a key means. "=" is the plus key without Shift; both count. Control or Option makes it another shortcut.
    static func change(characters: String?, command: Bool, control: Bool, option: Bool) -> Change? {
        guard command, !control, !option else { return nil }
        switch characters {
        case "+", "=": return .bigger
        case "-", "_": return .smaller
        case "0": return .reset
        default: return nil
        }
    }
}
