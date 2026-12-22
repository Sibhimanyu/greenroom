//
//  LabLiveRules.swift
//
//  Full screen while controlling (docs/specs/lab.md R48): when the top bar shows and where the picture goes. Pure: Foundation
//  only; tested in Lab/Tests/LabLiveRulesTests.swift.
//
import Foundation

// MARK: Full screen while controlling (R48)

enum LabFullScreenRules {
    static let barHeight: CGFloat = 44
    static let revealDistance: CGFloat = 4

    /// Below a notch the pointer cannot be flung against an edge, so the band that reveals the bar is deeper.
    static let notchRevealDistance: CGFloat = 12

    /// The bar comes down when the pointer reaches the top (of the screen, or of what is below its notch) and stays while the
    /// pointer is over it. `fromTop` in points from the screen's top edge; `safeTop` is `NSScreen.safeAreaInsets.top`.
    static func showsBar(pointerFromTop fromTop: CGFloat, barShown: Bool, safeTop: CGFloat = 0) -> Bool {
        fromTop <= safeTop + (barShown ? barHeight + 8 : safeTop > 0 ? notchRevealDistance : revealDistance)
    }

    /// The bar, centred, below the notch and the menu bar's strip beside it.
    static func barFrame(width: CGFloat, in size: CGSize, safeTop: CGFloat) -> CGRect {
        let w = min(width, size.width)
        return CGRect(x: (size.width - w) / 2, y: safeTop, width: w, height: barHeight)
    }

    /// Where the tester's screen is drawn: as large as fits at its own shape, centred (black bars around it), and wholly
    /// below the notch, so nothing of theirs is hidden behind it.
    static func pictureRect(aspect: CGFloat, in size: CGSize, safeTop: CGFloat = 0) -> CGRect {
        LabGeometryRules.fit(aspect: aspect, in: CGSize(width: size.width, height: size.height - safeTop)).offsetBy(dx: 0, dy: safeTop)
    }
}

/// Holding Esc leaves full screen; a shorter press is the tester's. Times are seconds since boot.
struct LabEscapeHold: Equatable {
    static let hintAfter = 0.5
    static let exitAfter = 1.5
    static let hint = "Keep holding Esc to exit full screen"
    static let firstTimeHint = "Hold Esc or press \u{2303}\u{2318}F to leave full screen. \u{2303}\u{2325} gives you your keyboard back."

    private(set) var since: Double?
    private var exited = false

    enum Stage: Equatable { case none, hint, exit }
    enum Up: Equatable {
        /// Short: send the tester a press and release.
        case tap
        /// It was the exit: the tester hears nothing.
        case swallowed
        /// No held Esc: an ordinary key-up.
        case notOurs
    }

    /// False: already held (a key repeat).
    mutating func down(at now: Double) -> Bool {
        guard since == nil else { return false }
        since = now; exited = false
        return true
    }

    /// `.exit` is answered once.
    mutating func tick(at now: Double) -> Stage {
        guard let since, !exited else { return .none }
        if now - since >= Self.exitAfter { exited = true; return .exit }
        return now - since >= Self.hintAfter ? .hint : .none
    }

    mutating func up(at now: Double) -> Up {
        guard let since else { return .notOurs }
        let was = exited
        reset()
        return was || now - since >= Self.exitAfter ? .swallowed : .tap
    }

    mutating func reset() { since = nil; exited = false }
}
