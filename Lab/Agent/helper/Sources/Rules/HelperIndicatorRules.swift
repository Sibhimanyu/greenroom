//
//  HelperIndicatorRules.swift
//
//  What the tester's menu bar item says (CR35), and where a click counts as being on it. Never a name, a task or a label.
//  The Windows helper has the same words (win-helper/src/ui/indicator.rs).
//
import CoreGraphics
import Foundation

struct TesterIndicator: Equatable {
    var recording: Bool
    var streams: [String] = []
    var unrecorded: [String] = []
}

enum IndicatorRules {
    static func indicator(_ state: HelperIndicatorState, streams: [String], unrecorded: [String]) -> TesterIndicator? {
        state == .none ? nil : TesterIndicator(recording: state == .recording, streams: streams, unrecorded: unrecorded)
    }

    /// The words beside the symbol.
    static func title(_ i: TesterIndicator) -> String { i.recording ? "Recording" : "Watched" }

    /// The one line of its menu: only what is captured now.
    static func line(_ i: TesterIndicator) -> String {
        let seen = i.recording ? i.unrecorded : i.streams
        let recorded = i.recording ? i.streams.filter { !i.unrecorded.contains($0) } : []
        // Pictures are seen, sound is heard.
        let senses = [("see", ["screen", "camera"]), ("hear", ["mic", "sound"])].compactMap { verb, kinds in list(seen.filter { kinds.contains($0) }).map { "\(verb) your \($0)" } }
        let watching = senses.isEmpty ? nil : "The test team can " + senses.joined(separator: ", and ")
        if let what = list(recorded) {
            let verb = recorded.count == 1 ? "is" : "are"
            return "Your \(what) \(verb) being recorded" + (watching.map { ". \($0)" } ?? "")
        }
        return watching ?? "A test session is on"
    }

    static func accessibilityLabel(_ i: TesterIndicator) -> String { "\(title(i)). \(line(i))" }

    private static func list(_ streams: [String]) -> String? {
        let names = ["screen": "screen", "camera": "camera", "mic": "microphone", "sound": "computer sound"]
        let words = streams.compactMap { names[$0] }
        guard let last = words.last else { return nil }
        return words.count == 1 ? last : words.dropLast().joined(separator: ", ") + " and " + last
    }

    /// Whether a click is on the item. Global points from the top left. With several displays macOS draws the item on
    /// each menu bar, the same distance from the right edge, so that place counts on every display.
    static func isOnItem(_ point: CGPoint, item: CGRect, screens: [CGRect]) -> Bool {
        if item.contains(point) { return true }
        guard let own = screens.first(where: { $0.contains(CGPoint(x: item.midX, y: item.midY)) }) else { return false }
        return screens.contains { screen in
            screen.contains(point) && CGRect(x: screen.maxX - (own.maxX - item.minX), y: screen.minY + (item.minY - own.minY),
                                             width: item.width, height: item.height).contains(point)
        }
    }
}
