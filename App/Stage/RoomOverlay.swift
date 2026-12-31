//
//  RoomOverlay.swift
//  Greenroom Rooms
//
//  What lies over a finished picture of a room, live (`RoomOverlayRules` decides what). The motion is the everyday
//  room screen\u{2019}s own (`CardsTimeline`, unchanged), the look `RoomOverlayArt`\u{2019}s. `RoomAudienceFeed`
//  holds the audience screen\u{2019}s, laid on by `ProjectorRenderer` after the page is made; `pictures` is the one for what is
//  recorded, sent and shown to you (`ProgramCompositor`, a call\u{2019}s share). Both are told at the same moment, so the
//  motion is the same. At rest the pictures of the cards are kept and only placed: nothing is drawn again.
//
//  Safe from any queue; one picture is made at a time.
//

import CoreImage
import Foundation

final class RoomOverlay: RoomFeedOverlay {
    /// The cards of every finished picture that is not the audience screen. Empty outside a room.
    static let pictures = RoomOverlay()

    private let lock = NSLock()
    private var shown = RoomOverlayRules.Show()
    private var timeline = CardsTimeline()
    /// 0: the join card where the motion has it. 1: to the side, with a question up. It sets off before the question
    /// arrives, and comes back after it has gone, so the two never lie over each other.
    private var side = Chan.hold(0)
    /// 1: a question is being read, so nothing is dimmed. Only the join card alone dims the picture.
    private var bright = Chan.hold(0)
    /// How long the question waits for the join card to get out of its way, and the join card for it to go.
    static let clearMs = 160.0, goneMs = 200.0
    private var generation = 0
    private var undrawn = false
    private var drewMoving = false
    /// Lines are the same at every width: all sizes are shares of it.
    private let measure = RoomOverlayArt(canvas: CGSize(width: 1920, height: 1080))

    /// Told after a change, so the screen is drawn.
    var wake: () -> Void = {}
    /// How often a card has been painted (the tests\u{2019}: none at rest).
    private(set) var paints = 0
    /// Where the last painted frame has the cards (the tests\u{2019}: never one over the other).
    private(set) var placed: (join: CGRect?, question: CGRect?) = (nil, nil)

    /// Under `drawing`: what is kept for each size of picture it is laid on, the newest used last.
    private struct Sized {
        let art: RoomOverlayArt
        var rest: [Int: (generation: Int, cards: [CIImage])] = [:]
    }
    private let drawing = NSLock()
    private var sized: [Sized] = []

    func set(_ new: RoomOverlayRules.Show, reduced: Bool, at now: TimeInterval) {
        lock.lock()
        guard new != shown else { return lock.unlock() }
        let t = now * 1000, was = shown
        let toSide = new.aside || (new.join != nil && new.question != nil) ? 1.0 : 0
        // The join card was up and stays: what is above it comes or goes.
        let stays = was.join != nil && new.join != nil
        let arriving = stays && was.question == nil && new.question != nil && !reduced
        let leaving = stays && was.question != nil && new.question == nil && !new.aside && !reduced
        if !stays {
            if new.join != nil { side = .hold(toSide) }
        } else if side.to != toSide {
            side = Chan(from: side.value(at: t), to: toSide, start: t + (leaving ? Self.goneMs : 0),
                        ms: reduced ? 0 : CardMotion.glideMs, curve: .inOut)
        }
        // A screen going empty keeps what it had, so nothing darkens on the way out.
        if !new.isEmpty {
            let lit = new.question != nil || new.aside ? 1.0 : 0
            if was.isEmpty { bright = .hold(lit) } else if bright.to != lit {
                bright = Chan(from: bright.value(at: t), to: lit, start: t,
                              ms: reduced ? CardMotion.reducedMs : CardMotion.scrimInMs, curve: .out)
            }
        }
        shown = new
        // A question going goes first; otherwise the join card, and the question after it has made way.
        let lines: (StageCards.Question) -> Int = { [measure] in measure.lineCount($0) }
        if new.question == nil {
            timeline.setQuestion(nil, at: now, reduced: reduced, lineCount: lines)
            timeline.setJoin(new.join, at: now, reduced: reduced)
        } else {
            timeline.setJoin(new.join, at: now, reduced: reduced)
            timeline.setQuestion(new.question, at: now + (arriving ? Self.clearMs / 1000 : 0), reduced: reduced, lineCount: lines)
        }
        generation += 1
        undrawn = true
        let wake = wake
        lock.unlock()
        wake()
    }

    /// A number that changes whenever what `over` draws does: for a picture that is drawn only when something changed.
    func sequence(at now: TimeInterval) -> UInt64 {
        lock.lock(); defer { lock.unlock() }
        let moving = timeline.isAnimating(at: now) || now * 1000 < max(side.end, bright.end)
        return moving ? UInt64(now * 1000) | 1 << 62 : UInt64(generation)
    }

    /// The screen closed, or the room: gone at once, and nothing is remembered.
    func clear() {
        lock.lock()
        shown = RoomOverlayRules.Show()
        timeline = CardsTimeline()
        side = .hold(0)
        bright = .hold(0)
        generation += 1
        undrawn = false
        drewMoving = false
        lock.unlock()
    }

    /// It has to be drawn steadily: something is on its way, or its last frame is still to come.
    func moves(at now: TimeInterval) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return undrawn || drewMoving || timeline.isAnimating(at: now) || now * 1000 < max(side.end, bright.end)
    }

    /// `page` with the cards over it; nil while there is nothing, and the page is as it was. `question` false: the page
    /// has a place of its own for it. `join` false: the recording without the join card.
    func over(_ page: CIImage, at now: TimeInterval) -> CIImage? { over(page, at: now, question: true, join: true) }

    func over(_ page: CIImage, at now: TimeInterval, question: Bool, join: Bool = true) -> CIImage? {
        lock.lock()
        let frame = timeline.frame(at: now)
        let aside = side.value(at: now * 1000), lit = bright.value(at: now * 1000)
        let moving = frame.moving || now * 1000 < max(side.end, bright.end)
        let ground = RoomGround.colour(shown.ground) ?? RoomFaces.sand
        let generation = generation
        undrawn = false
        drewMoving = moving
        lock.unlock()
        let joins = join ? frame.joins : []
        guard !frame.isEmpty, !joins.isEmpty || question else { return nil }

        drawing.lock(); defer { drawing.unlock() }
        let bounds = page.extent
        let canvas = RoomOverlayArt.canvas(for: bounds.size)
        if let at = sized.firstIndex(where: { $0.art.canvas == canvas }) {
            if at != sized.count - 1 { sized.append(sized.remove(at: at)) }
        } else {
            if sized.count > 3 { sized.removeFirst() }
            sized.append(Sized(art: RoomOverlayArt(canvas: canvas)))
        }
        let at = sized.count - 1
        let art = sized[at].art

        var out = page
        // The picture eases down into the room below the question.
        if question, frame.room > 0.001, let card = frame.roomCard {
            let pose = QuestionPlacement.slide(cardHeight: Double(art.questionHeight(card)), pictureHeight: Double(bounds.height),
                                               presence: frame.room)
            let place = QuestionPlacement.slideRect(pose, size: bounds.size)
            let scale = CGFloat(pose.scale)
            out = page.transformed(by: CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
                .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                .transformed(by: CGAffineTransform(translationX: bounds.minX + place.minX, y: bounds.minY + place.minY))
                .composited(over: CIImage(color: CIColor(red: ground.red, green: ground.green, blue: ground.blue,
                                                        colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!).cropped(to: bounds))
                .cropped(to: bounds)
        }
        let dim = frame.scrim * (1 - lit)
        if dim > 0.001 {
            out = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: CGFloat(dim))).cropped(to: bounds).composited(over: out)
        }

        // Kept apart for what each picture leaves out.
        let cards: [CIImage]
        let key = (question ? 2 : 0) + (join ? 1 : 0)
        if !moving, let rest = sized[at].rest[key], rest.generation == generation {
            cards = rest.cards
        } else {
            var made: [CIImage] = []
            placed = (nil, nil)
            for var paint in joins {
                paint.w = max(paint.w, aside)
                if let image = art.join(paint) { made.append(image); paints += 1 }
                placed.join = CardMotionRules.joinRect(w: paint.w, size: canvas).offsetBy(dx: 0, dy: -CGFloat(paint.dy))
            }
            for paint in question ? frame.questions : [] {
                if let image = art.question(paint) { made.append(image); paints += 1 }
                if paint.alpha > 0.05 {
                    placed.question = CardMotionRules.questionRect(w: paint.w, size: canvas, height: art.questionHeight(paint.card))
                        .offsetBy(dx: 0, dy: -CGFloat(paint.dy) * canvas.width / CGFloat(CardMotion.referenceWidth))
                }
            }
            cards = made
            sized[at].rest[key] = moving ? nil : (generation, made)
        }
        let shift = CGAffineTransform(translationX: bounds.minX + (bounds.width - canvas.width) / 2, y: bounds.minY)
        for card in cards { out = card.transformed(by: shift).composited(over: out) }
        return out.cropped(to: bounds)
    }
}
