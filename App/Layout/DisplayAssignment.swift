import Foundation
import CoreGraphics

// Pure (Foundation only). Which connected display each extra arrangement of a workspace goes on
// (layouts-builder R56). Stable, so a window never jumps between two displays because the system
// listed them in another order.

enum DisplayAssignment {
    struct Result: Equatable {
        /// Extra-display index (`LayoutSlot.extra(i)`) -> the display it goes on. An arrangement with no
        /// entry has no display right now: its pieces are skipped and its windows stay where they are.
        var screens: [Int: LayoutScreen]
        /// Fallbacks worth a line in the log.
        var notes: [String]
    }

    /// The displays an extra arrangement may take: everything connected but the main display, each
    /// display once (a mirrored set reaches the resolver as one display; the same id twice still counts
    /// as one), left to right, then top to bottom, then by id.
    static func candidates(screens: [LayoutScreen]) -> [LayoutScreen] {
        guard let main = screens.first(where: \.isMain) ?? screens.first else { return [] }
        var seen: Set<String> = [main.id]
        var out: [LayoutScreen] = []
        for s in screens where !seen.contains(s.id) {
            seen.insert(s.id)
            out.append(s)
        }
        return out.sorted { a, b in
            if a.visibleFrame.minX != b.visibleFrame.minX { return a.visibleFrame.minX < b.visibleFrame.minX }
            if a.visibleFrame.maxY != b.visibleFrame.maxY { return a.visibleFrame.maxY > b.visibleFrame.maxY }
            return a.id < b.id
        }
    }

    /// `choices[i]` is arrangement i's saved display ("" = automatic).
    /// 1. A choice that is connected (and not the main display) claims that display; if two ask for the
    ///    same one, the earlier arrangement keeps it.
    /// 2. Every arrangement still without one (automatic, unplugged, or beaten to its display) takes the
    ///    next free display in `candidates` order, with a note when it had asked for another.
    /// 3. With none left, it has no display: skipped.
    static func assign(choices: [String], screens: [LayoutScreen]) -> Result {
        let pool = candidates(screens: screens)
        var taken: [Int: LayoutScreen] = [:]
        var used: Set<String> = []
        for (i, choice) in choices.enumerated() where !choice.isEmpty {
            if let s = pool.first(where: { $0.id == choice }), !used.contains(s.id) {
                taken[i] = s
                used.insert(s.id)
            }
        }
        var notes: [String] = []
        for (i, choice) in choices.enumerated() where taken[i] == nil {
            guard let s = pool.first(where: { !used.contains($0.id) }) else { continue }
            taken[i] = s
            used.insert(s.id)
            if !choice.isEmpty {
                let which = choices.count > 1 ? "display \(i + 2)" : "second display"
                notes.append("The saved \(which) isn\u{2019}t available; using \u{201C}\(s.name)\u{201D}.")
            }
        }
        return Result(screens: taken, notes: notes)
    }
}
