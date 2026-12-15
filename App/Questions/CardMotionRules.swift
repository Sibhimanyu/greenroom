//
//  CardMotionRules.swift
//  Greenroom
//
//  docs/specs/stage-mode.md S9.10: the question and join cards the Mac draws come in and go out with a short motion.
//  The cards are frame-drawn pictures, so the motion is a pure function of the clock the drawing already has: a
//  `CardTrack` holds which card is up, which are leaving and when each started, and answers "what is drawn at `now`".
//  DESIGN.md Motion: ease-out entering, ease-in leaving, 250 ms or so; Reduce Motion is a plain, shorter fade.
//  Foundation only.
//
import Foundation

enum CardMotion {
    /// DESIGN.md gives 150-250 ms for state changes; a card entering the room's picture is a little slower and leaves quicker.
    static let enterDuration: TimeInterval = 0.35
    static let exitDuration: TimeInterval = 0.25
    /// One question replaced by the next: both cross-fade over this.
    static let swapDuration: TimeInterval = 0.3
    /// Reduce Motion: a plain fade, no movement.
    static let reducedDuration: TimeInterval = 0.2
    /// How far a card rises on entering and falls on leaving, as a fraction of its own height.
    static let slide: Double = 0.06
    /// Overshoot of the entering slide (a slight settle).
    static let settle: Double = 1.7

    static func easeOut(_ p: Double) -> Double { 1 - pow(1 - p, 3) }
    static func easeIn(_ p: Double) -> Double { p * p * p }
    static func easeInOut(_ p: Double) -> Double { p < 0.5 ? 4 * p * p * p : 1 - pow(-2 * p + 2, 3) / 2 }
    /// Ease-out that goes a little past 1 and comes back.
    static func easeOutBack(_ p: Double) -> Double {
        let c3 = settle + 1
        return 1 + c3 * pow(p - 1, 3) + settle * pow(p - 1, 2)
    }
}

/// One card as it is drawn at an instant: `alpha` 0...1, `drop` how far below its place, in card heights (negative: a
/// hair above, in the settle).
struct CardSprite<Card: Equatable>: Equatable {
    var card: Card
    var alpha: Double
    var drop: Double
}

/// The card up (or coming in) and the ones going out, for ONE place on the picture. Value type, no clock of its own.
struct CardTrack<Card: Equatable> {
    private enum Style { case enter, exit, fade }

    private struct Item {
        var card: Card
        var from: Double
        var to: Double
        var start: TimeInterval
        var duration: TimeInterval
        var style: Style
        /// False for the card that is only fading under a newcomer, and for Reduce Motion.
        var moves: Bool

        func progress(at now: TimeInterval) -> Double {
            duration <= 0 ? 1 : min(1, max(0, (now - start) / duration))
        }

        /// 0 hidden ... 1 in place; for an entering card it may pass 1 a little (the settle).
        func raw(at now: TimeInterval) -> Double {
            let p = progress(at: now)
            let e: Double
            switch style {
            case .enter: e = moves ? CardMotion.easeOutBack(p) : CardMotion.easeOut(p)
            case .exit: e = CardMotion.easeIn(p)
            case .fade: e = CardMotion.easeInOut(p)
            }
            return from + (to - from) * e
        }

        func level(at now: TimeInterval) -> Double { min(1, max(0, raw(at: now))) }

        func finished(at now: TimeInterval) -> Bool { progress(at: now) >= 1 }

        func sprite(at now: TimeInterval) -> CardSprite<Card> {
            let x = raw(at: now)
            return CardSprite(card: card, alpha: level(at: now), drop: moves ? CardMotion.slide * (1 - x) : 0)
        }
    }

    private var current: Item?
    private var leaving: [Item] = []

    /// The card to show now, or nil for none. Does nothing when it is the card already up.
    mutating func set(_ card: Card?, at now: TimeInterval, reduceMotion: Bool) {
        if let current, let card, current.card == card { return }
        if current == nil, card == nil { return }
        prune(at: now)
        // Bring back a card still on its way out, from where it is.
        var startLevel = 0.0
        if let card, let i = leaving.lastIndex(where: { $0.card == card }) {
            startLevel = leaving[i].level(at: now)
            leaving.remove(at: i)
        }
        var swapping = false
        if let old = current {
            let level = old.level(at: now)
            swapping = card != nil
            let duration = reduceMotion ? CardMotion.reducedDuration : (swapping ? CardMotion.swapDuration : CardMotion.exitDuration)
            leaving.append(Item(card: old.card, from: level, to: 0, start: now, duration: duration * max(level, 0.15),
                                style: swapping ? .fade : .exit, moves: !reduceMotion && !swapping))
        }
        guard let card else { current = nil; return }
        let full = reduceMotion ? CardMotion.reducedDuration : (swapping ? CardMotion.swapDuration : CardMotion.enterDuration)
        current = Item(card: card, from: startLevel, to: 1, start: now, duration: full * max(1 - startLevel, 0.15),
                       style: .enter, moves: !reduceMotion)
    }

    /// The card up, at rest, with no motion (the Mac starts drawing a card the room already has).
    mutating func snap(to card: Card?) {
        leaving = []
        current = card.map { Item(card: $0, from: 1, to: 1, start: 0, duration: 0, style: .enter, moves: false) }
    }

    /// What to draw at `now`, back to front (the cards going out first, the newest on top).
    func sprites(at now: TimeInterval) -> [CardSprite<Card>] {
        var out = leaving.filter { !$0.finished(at: now) }.map { $0.sprite(at: now) }
        if let current { out.append(current.sprite(at: now)) }
        return out
    }

    /// True while anything is still moving: the frame clock keeps ticking until this is false.
    func isAnimating(at now: TimeInterval) -> Bool {
        leaving.contains { !$0.finished(at: now) } || (current.map { !$0.finished(at: now) } ?? false)
    }

    mutating func prune(at now: TimeInterval) { leaving.removeAll { $0.finished(at: now) } }
}

/// A card of the Stage as the motion and the drawing both name it.
enum StageCardItem: Equatable {
    case question(StageCards.Question)
    case join(StageCards.Join)
}
