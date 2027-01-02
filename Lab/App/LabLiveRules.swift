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
    /// below the notch, so nothing of theirs is hidden behind it. `safeBottom` is kept for the sections control.
    static func pictureRect(aspect: CGFloat, in size: CGSize, safeTop: CGFloat = 0, safeBottom: CGFloat = 0) -> CGRect {
        LabGeometryRules.fit(aspect: aspect, in: CGSize(width: size.width, height: size.height - safeTop - safeBottom))
            .offsetBy(dx: 0, dy: safeTop)
    }

    /// The sections control floats under the picture: its own height and a gap each side of it.
    static let sectionsRoom: CGFloat = 62

    static func sectionsFrame(size wanted: CGSize, in size: CGSize) -> CGRect {
        let w = min(wanted.width, size.width - 24)
        return CGRect(x: ((size.width - w) / 2).rounded(), y: size.height - wanted.height - 6, width: w, height: wanted.height)
    }
}

// MARK: Viewing or controlling, in full screen

/// What full screen is doing. It stays up through every change between them; only the observer (or the window closing)
/// leaves it.
enum LabFullScreenMode: Equatable {
    /// Watching: the mouse drives only the Pointer and Draw, nothing is input.
    case view
    /// Control was asked for and not yet answered; still watching.
    case asking
    case control
}

/// What a key does in full screen while not in control. Nothing goes to the tester.
enum LabViewKey: Equatable {
    /// Esc: held it leaves, pressed it turns Draw off.
    case escape
    case exit
    case pointer
    case draw
    /// Space held, as in the machine window.
    case talk
    case listen
    /// Another window part's (a ⌘ shortcut, a pen letter while drawing).
    case pass
    /// Nothing, quietly.
    case drop
}

extension LabFullScreenRules {
    static func mode(inControl: Bool, pending: Bool) -> LabFullScreenMode { inControl ? .control : pending ? .asking : .view }

    /// nil when full screen can open: in control, or viewing a machine that has a picture.
    static func openBlockReason(name: String, connected: Bool, hasScreen: Bool, inControl: Bool) -> String? {
        if inControl { return nil }
        if !connected { return "\(name) is not connected." }
        return hasScreen ? nil : "There is no picture to show yet."
    }

    /// Ending control, by any route, and a refusal leave full screen (CR45).
    static func closes(from old: LabFullScreenMode, to new: LabFullScreenMode) -> Bool { new == .view && old != .view }

    /// What the keyboard capture does on a change of mode: true starts it, false ends it, nil leaves it.
    static func captureChange(from old: LabFullScreenMode, to new: LabFullScreenMode) -> Bool? {
        if new == .control, old != .control { return true }
        if old == .control, new != .control { return false }
        return nil
    }

    static func viewKey(escape: Bool, fullScreenChord: Bool, commandOrControl: Bool, letter: String, drawing: Bool) -> LabViewKey {
        if fullScreenChord { return .exit }
        if escape { return .escape }
        if commandOrControl { return .pass }
        // Talk and Listen work with a pen down too: no pen has these keys.
        switch LabShortcuts.machineKey(letter) {
        case .talk: return .talk
        case .listen: return .listen
        case .pointer where !drawing: return .pointer
        default: break
        }
        if drawing { return .pass }
        switch letter.lowercased() {
        case "p": return .pointer
        case "d": return .draw
        case "f": return .exit
        default: return .drop
        }
    }
}

/// Holding Esc leaves full screen (ending control first, if it is on); a shorter press is the tester's. Times are seconds since boot.
struct LabEscapeHold: Equatable {
    static let hintAfter = 0.5
    static let exitAfter = 1.5
    static let hint = "Keep holding Esc to exit full screen"
    static let endingHint = "Keep holding Esc to end control"
    static let viewHint = "Hold Esc to leave full screen."
    /// Under the picture for as long as the keys are theirs, in the website's words.
    static let controlHint = "Hold Esc, or Control and Option, to end control."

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
