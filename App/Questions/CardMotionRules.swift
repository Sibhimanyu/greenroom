//
//  CardMotionRules.swift
//  Greenroom
//
//  The motion of the room-screen cards, the Mac's copy of `server/short-link/site/present/rules.js` ("Motion of the room-screen
//  cards") and of how `overlay.js` plays it. Same numbers, same curves, same seeded hash, so the projector and the recording
//  show what the presenter's page shows, frame for frame. Times are milliseconds here (as in rules.js); the public entry points
//  that take a clock take seconds (`systemUptime`) like the rest of the Mac.
//
//  Pure: no drawing, no clock of its own. `CardsTimeline` is a value type that is told what changed (and when) and answers
//  "what is on the picture at `now`" as a `CardsFrame`; `StageCardDrawing` / `StageCardPainter` paint it. A card at rest is the
//  plain static card (`CardsFrame.moving == false`), so a recording after the motion is unchanged. Foundation and CoreGraphics only.
//
import CoreGraphics
import Foundation

// MARK: - Curves

/// rules.js `Rules.EASE` (polynomial) and `Rules.EASE_CSS` (the cubic-beziers overlay.js hands the Web Animations API).
enum CardEase {
    static func clamp01(_ p: Double) -> Double { min(1, max(0, p)) }
    /// `Rules.EASE.out`
    static func out(_ p: Double) -> Double { 1 - pow(1 - clamp01(p), 3) }
    /// `Rules.EASE.inOut`
    static func inOut(_ p: Double) -> Double {
        let p = clamp01(p)
        return p < 0.5 ? 4 * p * p * p : 1 - pow(-2 * p + 2, 3) / 2
    }
}

/// A CSS `cubic-bezier(x1, y1, x2, y2)`: progress in, eased value out. Bisection on x, so it is exact to about 1e-14.
struct CubicBezier: Equatable {
    var x1, y1, x2, y2: Double

    func value(_ x: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        var lo = 0.0, hi = 1.0, t = x
        for _ in 0..<52 {
            t = (lo + hi) / 2
            if coordinate(t, x1, x2) < x { lo = t } else { hi = t }
        }
        return coordinate(t, y1, y2)
    }

    private func coordinate(_ t: Double, _ a: Double, _ b: Double) -> Double {
        let u = 1 - t
        return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t
    }
}

/// `Rules.EASE_CSS`: the easing each Web Animation on the page names.
enum CardCurve: Equatable {
    case soft, out, easeIn, inOut, linear

    static let softBezier = CubicBezier(x1: 0.22, y1: 1, x2: 0.36, y2: 1)
    static let outBezier = CubicBezier(x1: 0.215, y1: 0.61, x2: 0.355, y2: 1)
    static let inBezier = CubicBezier(x1: 0.55, y1: 0.055, x2: 0.675, y2: 0.19)
    static let inOutBezier = CubicBezier(x1: 0.645, y1: 0.045, x2: 0.355, y2: 1)

    func apply(_ p: Double) -> Double {
        switch self {
        case .soft: return Self.softBezier.value(p)
        case .out: return Self.outBezier.value(p)
        case .easeIn: return Self.inBezier.value(p)
        case .inOut: return Self.inOutBezier.value(p)
        case .linear: return CardEase.clamp01(p)
        }
    }
}

/// One number moving from `from` to `to` over `ms`, starting at `start` (all ms). Before `start` it holds `from` and after the
/// end `to`, like a Web Animation with `fill: both` and a delay.
struct Chan: Equatable {
    var from = 0.0
    var to = 0.0
    var start = 0.0
    var ms = 0.0
    var curve: CardCurve = .out

    static func hold(_ v: Double) -> Chan { Chan(from: v, to: v) }

    func value(at t: Double) -> Double {
        if ms <= 0 || t >= start + ms { return to }
        let p = (t - start) / ms
        return p <= 0 ? from : from + (to - from) * curve.apply(p)
    }

    var end: Double { start + max(0, ms) }
}

// MARK: - The numbers (rules.js CARD_MOTION, CARD_HOP, CARD_LAYOUT)

enum CardMotion {
    static let reducedMs = 150.0

    // question
    static let questionInMs = 560.0, questionInRise = 24.0
    static let barDelay = 280.0, barMs = 380.0
    static let lineBase = 340.0, lineStagger = 90.0, lineMs = 380.0, lineRise = 4.0
    static let nameGap = 220.0, nameMs = 200.0
    static let maxLines = 6
    static let switchOutMs = 220.0, switchOutRise = 6.0
    static let heightMs = 340.0, barRetractMs = 220.0, barRewipeMs = 280.0, switchBase = 160.0
    static let questionOutMs = 260.0, questionOutDrop = 8.0
    /// The feathered edge of a line's reveal, in line widths (`Rules.REVEAL.feather`).
    static let feather = 0.25

    // join card
    static let joinCardMs = 480.0, joinCardRise = 12.0
    static let qrStart = 80.0
    static let joinOutMs = 250.0, joinOutDrop = 8.0
    /// The side-panel play speed (a question is already up): everything in this fraction of the time.
    static let quick = 0.65
    /// The QR's own timing (the "Flip board"), ms from `qrStart`, and its unitless shape numbers.
    static let board = FlapTiming(boardIn: 160, flipStart: 120, flipSpan: 760, jitter: 80, flipMs: 340, total: 1300, gap: 0.88, shade: 0.3)
    static let digitStart = 800.0, digitEach = 80.0, digitMs = 300.0, digitRolls = 2
    static let addrStart = 1000.0, addrMs = 320.0

    static let scrimInMs = 250.0
    static let glideMs = 320.0, glideQuestionDelay = 80.0, glideTextFadeOut = 160.0, glideTextFadeIn = 220.0, glideTextFadeInDelay = 90.0

    /// A card that sits on the room picture is a number of `px` at this picture width (the page's px are screen px; the Mac
    /// scales them with its picture).
    static let referenceWidth = 1920.0

    // layout, percent of the picture (rules.js CARD_LAYOUT)
    static let questionLoneX = 18.0, questionBothX = 3.0, questionW = 64.0, questionTop = 3.0
    static let joinLoneX = 34.0, joinBothX = 71.0, joinW = 32.0, joinBothScale = 26.0 / 32.0, joinBottom = 5.0
    static let scrimOne = 0.55, scrimBoth = 0.32

    // the hop (rules.js CARD_HOP): [progress, value, ease to the next key]
    static let hopMs = 560.0
    static let hopY: [(Double, Double, String)] = [(0, -24, "out"), (0.6, 6, "inOut"), (1, 0, "")]
    static let hopSy: [(Double, Double, String)] = [(0, 1, "inOut"), (0.85, 1, "inOut"), (0.93, 0.995, "inOut"), (1, 1, "")]
    static let hopA: [(Double, Double, String)] = [(0, 0, "out"), (0.4, 1, ""), (1, 1, "")]
    /// How many segments the page samples the hop into (overlay.js `hopFrames`, N = 14).
    static let hopSamples = 14
}

struct FlapTiming: Equatable {
    var boardIn, flipStart, flipSpan, jitter, flipMs, total, gap, shade: Double
    /// A copy played in `factor` of the time (the shape numbers `gap` and `shade` never scale).
    func scaled(_ factor: Double) -> FlapTiming {
        FlapTiming(boardIn: boardIn * factor, flipStart: flipStart * factor, flipSpan: flipSpan * factor, jitter: jitter * factor,
                   flipMs: flipMs * factor, total: total * factor, gap: gap, shade: shade)
    }
}

struct DigitTiming: Equatable {
    var start, each, ms: Double
    var rolls: Int
    var total: Double
}

// MARK: - Plans

struct Step: Equatable { var delay: Double; var ms: Double }
struct LineStep: Equatable { var delay: Double; var ms: Double; var rise: Double }

enum CardMotionRules {

    // MARK: Question plans (rules.js `questionPlan`)

    struct QuestionIn: Equatable {
        var cardDelay: Double, cardMs: Double, cardRise: Double
        var bar: Step?
        var lines: [LineStep]
        var name: Step?
        var total: Double
    }

    struct QuestionSwitchOut: Equatable {
        var textMs: Double, textRise: Double
        var barMs: Double?
        var total: Double
    }

    struct QuestionSwitchIn: Equatable {
        var heightMs: Double?
        var bar: Step?
        var lines: [LineStep]
        var name: Step?
        var fadeMs: Double?
        var total: Double
    }

    struct Out: Equatable { var ms: Double; var drop: Double }

    private static func lineList(_ n: Int, base: Double) -> [LineStep] {
        (0..<n).map { LineStep(delay: base + Double($0) * CardMotion.lineStagger, ms: CardMotion.lineMs, rise: CardMotion.lineRise) }
    }

    private static func nameAt(_ base: Double, lines n: Int) -> Double {
        base + Double(max(n, 1) - 1) * CardMotion.lineStagger + CardMotion.nameGap
    }

    static func questionIn(lines: Int, reduced: Bool, extra: Double = 0) -> QuestionIn {
        let R = CardMotion.reducedMs
        if reduced { return QuestionIn(cardDelay: extra, cardMs: R, cardRise: 0, bar: nil, lines: [], name: nil, total: extra + R) }
        let n = min(max(0, lines), CardMotion.maxLines)
        let lines2 = lineList(n, base: extra + CardMotion.lineBase)
        let name = Step(delay: nameAt(extra + CardMotion.lineBase, lines: n), ms: CardMotion.nameMs)
        return QuestionIn(cardDelay: extra, cardMs: CardMotion.questionInMs, cardRise: CardMotion.questionInRise,
                          bar: Step(delay: extra + CardMotion.barDelay, ms: CardMotion.barMs), lines: lines2, name: name,
                          total: max(name.delay + name.ms, extra + CardMotion.questionInMs))
    }

    static func questionSwitchOut(reduced: Bool) -> QuestionSwitchOut {
        reduced ? QuestionSwitchOut(textMs: CardMotion.reducedMs, textRise: 0, barMs: nil, total: CardMotion.reducedMs)
            : QuestionSwitchOut(textMs: CardMotion.switchOutMs, textRise: CardMotion.switchOutRise, barMs: CardMotion.barRetractMs, total: CardMotion.switchOutMs)
    }

    static func questionSwitchIn(lines: Int, reduced: Bool) -> QuestionSwitchIn {
        if reduced { return QuestionSwitchIn(heightMs: nil, bar: nil, lines: [], name: nil, fadeMs: CardMotion.reducedMs, total: CardMotion.reducedMs) }
        let n = min(max(0, lines), CardMotion.maxLines)
        let name = Step(delay: nameAt(CardMotion.switchBase, lines: n), ms: CardMotion.nameMs)
        return QuestionSwitchIn(heightMs: CardMotion.heightMs, bar: Step(delay: 0, ms: CardMotion.barRewipeMs),
                                lines: lineList(n, base: CardMotion.switchBase), name: name, fadeMs: nil, total: name.delay + name.ms)
    }

    static func questionOut(reduced: Bool) -> Out {
        reduced ? Out(ms: CardMotion.reducedMs, drop: 0) : Out(ms: CardMotion.questionOutMs, drop: CardMotion.questionOutDrop)
    }

    // MARK: Line reveal, hop (rules.js `lineReveal`, `cardHop`)

    struct LineReveal: Equatable {
        /// Where the soft edge is, in line widths, 0 ... 1 + feather. A pixel at x (line widths) has opacity clamp((edge - x) / feather).
        var edge: Double
        var rise: Double
    }

    /// `Rules.lineReveal(p)`: the polynomial curve of rules.js.
    static func lineReveal(_ p: Double, rise: Double = CardMotion.lineRise) -> LineReveal {
        lineReveal(eased: CardEase.out(p), rise: rise)
    }

    /// The same for an already eased value (the page eases the reveal with the CSS `out` curve).
    static func lineReveal(eased e: Double, rise: Double = CardMotion.lineRise) -> LineReveal {
        LineReveal(edge: e * (1 + CardMotion.feather), rise: rise * (1 - e))
    }

    struct Hop: Equatable { var y: Double; var sy: Double; var a: Double }

    private static func keyed(_ keys: [(Double, Double, String)], _ p: Double) -> Double {
        for i in 0..<(keys.count - 1) {
            let a = keys[i], b = keys[i + 1]
            if p <= b.0 {
                let u = b.0 == a.0 ? 1 : (p - a.0) / (b.0 - a.0)
                let e = a.2 == "inOut" ? CardEase.inOut(u) : CardEase.out(u)
                return a.1 + (b.1 - a.1) * e
            }
        }
        return keys[keys.count - 1].1
    }

    /// `Rules.cardHop(p)`: y in px (down is +), sy about the card's bottom edge, opacity.
    static func cardHop(_ p: Double) -> Hop {
        let p = CardEase.clamp01(p)
        return Hop(y: keyed(CardMotion.hopY, p), sy: keyed(CardMotion.hopSy, p), a: keyed(CardMotion.hopA, p))
    }

    /// What the page really draws: the hop sampled at 15 points and played linearly between them (overlay.js `hopFrames`).
    static func hopPlayed(_ p: Double) -> Hop {
        let n = Double(CardMotion.hopSamples), p = CardEase.clamp01(p)
        let i = min(Double(CardMotion.hopSamples - 1), (p * n).rounded(.down)), f = p * n - i
        let a = cardHop(i / n), b = cardHop((i + 1) / n)
        return Hop(y: a.y + (b.y - a.y) * f, sy: a.sy + (b.sy - a.sy) * f, a: a.a + (b.a - a.a) * f)
    }

    // MARK: Join plan (rules.js `joinPlan`)

    struct JoinPlan: Equatable {
        var cardMs: Double, cardRise: Double
        var qrStart: Double
        var qr: FlapTiming?
        var digits: DigitTiming?
        var addr: Step?
        var out: Out
        var total: Double
    }

    static func joinPlan(reduced: Bool, quick: Bool) -> JoinPlan {
        let R = CardMotion.reducedMs
        if reduced {
            return JoinPlan(cardMs: R, cardRise: 0, qrStart: 0, qr: nil, digits: nil, addr: nil, out: Out(ms: R, drop: 0), total: R)
        }
        let q = quick ? CardMotion.quick : 1
        let qr = CardMotion.board.scaled(q)
        let digits = DigitTiming(start: CardMotion.digitStart * q, each: CardMotion.digitEach * q, ms: CardMotion.digitMs * q, rolls: CardMotion.digitRolls,
                                 total: CardMotion.digitStart * q + 5 * CardMotion.digitEach * q + CardMotion.digitMs * q + 1)
        let addr = Step(delay: CardMotion.addrStart * q, ms: CardMotion.addrMs * q)
        let qrStart = CardMotion.qrStart * q, cardMs = CardMotion.joinCardMs * q
        return JoinPlan(cardMs: cardMs, cardRise: CardMotion.joinCardRise, qrStart: qrStart, qr: qr, digits: digits, addr: addr,
                        out: Out(ms: CardMotion.joinOutMs, drop: CardMotion.joinOutDrop),
                        total: max(cardMs, qrStart + max(qr.total, digits.total, addr.delay + addr.ms)))
    }

    // MARK: Seeded hash (rules.js `hash32`, `rand01`, `seedOf`)

    /// Integer hash, no randomness: the same inputs give the same flap cascade and digit rolls as the page.
    static func hash32(_ a: UInt32, _ b: Int, _ c: Int, _ d: Int) -> UInt32 {
        var h = a ^ (UInt32(truncatingIfNeeded: b) &* 0x9E37_79B1) ^ (UInt32(truncatingIfNeeded: c) &* 0x85EB_CA77) ^ (UInt32(truncatingIfNeeded: d) &* 0xC2B2_AE3D)
        h ^= h >> 16; h = h &* 0x7feb_352d; h ^= h >> 15; h = h &* 0x846c_a68b; h ^= h >> 16
        return h
    }

    static func rand01(_ a: UInt32, _ b: Int, _ c: Int, _ d: Int) -> Double { Double(hash32(a, b, c, d)) / 4294967296.0 }

    /// FNV-1a over the UTF-16 units of the code, like the page.
    static func seedOf(_ text: String) -> UInt32 {
        var h: UInt32 = 0x811c_9dc5
        for u in text.utf16 { h ^= UInt32(u); h = h &* 0x0100_0193 }
        return h
    }

    // MARK: The QR's grid

    /// Modules per side from the dark area's width and the first finder's width (7 modules); 0 = not a code we can take apart.
    static func qrGridSize(totalPx: Double, finderPx: Double) -> Int {
        guard totalPx > 0, finderPx > 0 else { return 0 }
        let n = Int((totalPx / (finderPx / 7)).rounded())
        return n >= 21 && n <= 177 && (n - 17) % 4 == 0 ? n : 0
    }

    /// The code's modules read back from its own picture (overlay.js `readGrid`): `pixels` is RGBA, row 0 on top.
    struct QRGrid: Equatable {
        var n: Int
        /// Left and top of the dark area and its width, in picture pixels; `module` is one module's size in pixels.
        var x0: Double, y0: Double, total: Double, module: Double
        var pixelsWide: Int
        var dark: [UInt8]
    }

    static func readQR(width w: Int, height h: Int, rgba: [UInt8]) -> QRGrid? {
        guard w > 0, w == h, rgba.count >= w * h * 4 else { return nil }
        func isDark(_ x: Int, _ y: Int) -> Bool { let i = (y * w + x) * 4; return rgba[i + 3] > 128 && rgba[i] < 128 }
        var x0 = w, y0 = h, x1 = -1
        for y in 0..<h { for x in 0..<w where isDark(x, y) { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y) } }
        guard x1 >= 0 else { return nil }
        var run = 0
        while x0 + run < w, isDark(x0 + run, y0) { run += 1 }
        let total = x1 - x0 + 1, n = qrGridSize(totalPx: Double(total), finderPx: Double(run))
        guard n > 0 else { return nil }
        let m = Double(total) / Double(n)
        var dark = [UInt8](repeating: 0, count: n * n)
        for y in 0..<n { for x in 0..<n {
            let px = min(w - 1, Int((Double(x0) + (Double(x) + 0.5) * m).rounded(.down))), py = min(h - 1, Int((Double(y0) + (Double(y) + 0.5) * m).rounded(.down)))
            dark[y * n + x] = isDark(px, py) ? 1 : 0
        } }
        return QRGrid(n: n, x0: Double(x0), y0: Double(y0), total: Double(total), module: m, pixelsWide: w, dark: dark)
    }

    // MARK: The QR entrance, a flip board (rules.js `qrFrame`)

    /// Per module, row by row: `a` opacity, `sx` / `sy` size as a fraction of a module about its centre, `face` 0 the pale back of
    /// a tile or 1 its true colour (`on`: dark, else white), `shade` black laid over a tile as it turns.
    struct QRFrame {
        var n: Int
        var on: [UInt8], face: [UInt8]
        var a: [Float], sx: [Float], sy: [Float], shade: [Float]
        var done = false

        init(n: Int) {
            self.n = n
            let k = n * n
            on = [UInt8](repeating: 0, count: k); face = on
            a = [Float](repeating: 0, count: k); sx = a; sy = a; shade = a
        }

        mutating func put(_ i: Int, on o: UInt8, a: Double, sx: Double, sy: Double, face f: UInt8, shade s: Double) {
            on[i] = o; self.a[i] = Float(a); self.sx[i] = Float(sx); self.sy[i] = Float(sy); face[i] = f; shade[i] = Float(s)
        }
    }

    /// One frame, written into `out` (reuse it from frame to frame: no allocation). Before 0 nothing; from `total` exactly the true code.
    static func qrFrame(dark: [UInt8], n: Int, seed: UInt32, t: Double, timing T: FlapTiming, into o: inout QRFrame) {
        o.done = false
        let k = n * n
        if !(t >= 0) {
            for i in 0..<k { o.put(i, on: 0, a: 0, sx: 1, sy: 1, face: 1, shade: 0) }
            return
        }
        if t >= T.total {
            for i in 0..<k { o.put(i, on: dark[i], a: dark[i] != 0 ? 1 : 0, sx: 1, sy: 1, face: 1, shade: 0) }
            o.done = true
            return
        }
        let ga = CardEase.out(t / T.boardIn)
        for y in 0..<n { for x in 0..<n {
            let i = y * n + x, on = dark[i]
            let p = (t - (T.flipStart + Double(x + y) / Double(2 * (n - 1)) * T.flipSpan + rand01(seed, x, y, 13) * T.jitter)) / T.flipMs
            if !(p > 0) { o.put(i, on: on, a: ga, sx: T.gap, sy: T.gap, face: 0, shade: 0); continue }
            if p >= 1 { o.put(i, on: on, a: 1, sx: 1, sy: 1, face: 1, shade: 0); continue }
            let c = cos(CardEase.inOut(p) * Double.pi), w = T.gap + (1 - T.gap) * p
            o.put(i, on: on, a: 1, sx: w, sy: max(0.02, abs(c)) * w, face: c > 0 ? 0 : 1, shade: (1 - abs(c)) * T.shade)
        } }
    }

    // MARK: The code's digits, a split-flap (rules.js `digitFrame`)

    struct DigitFrame: Equatable {
        var ch: Character
        var a: Double
        var sy: Double
    }

    /// One entry per digit (spaces skipped), left to right: each rolls through `rolls` seeded digits, then lands.
    static func digitFrame(_ text: String, seed: UInt32, t: Double, timing D: DigitTiming) -> [DigitFrame] {
        var out: [DigitFrame] = []
        var k = 0
        for ch in text where ch != " " {
            let u = (t - D.start - Double(k) * D.each) / D.ms
            var e = DigitFrame(ch: ch, a: 1, sy: 1)
            if !(u > 0) { e.a = 0 }
            else if u < 1 {
                let ph = u * Double(D.rolls), idx = min(D.rolls - 1, Int(ph.rounded(.down))), f = ph - Double(idx)
                let c = cos(CardEase.inOut(f) * Double.pi)
                func face(_ j: Int) -> Character { j >= D.rolls ? ch : Character(String(hash32(seed, 1000 + k, j, 41) % 10)) }
                e = DigitFrame(ch: face(c > 0 ? idx : idx + 1), a: (1 - 0.35 * (1 - abs(c))) * min(1, u * 8), sy: max(0.02, abs(c)))
            }
            out.append(e)
            k += 1
        }
        return out
    }

    // MARK: Layout (rules.js `cardLayout`)

    /// 0 = a lone card, 1 = side by side. The rects are in the picture's points, y up (CoreGraphics), `size` the picture.
    static func questionLeft(_ w: Double) -> Double { CardMotion.questionLoneX + (CardMotion.questionBothX - CardMotion.questionLoneX) * w }

    static func questionRect(w: Double, size: CGSize, height: CGFloat) -> CGRect {
        QuestionPlacement.cardRect(x: questionLeft(w), w: CardMotion.questionW, size: size, height: height)
    }

    /// The join card between its lone place (centred, full size) and its side-by-side place (bottom right, 26/32 the size): every
    /// edge moves in a straight line, the way the page's glide does.
    static func joinRect(w: Double, size: CGSize) -> CGRect {
        let W = size.width, H = size.height, full = StageCardLayout.joinHeight(width: W)
        let lone = CGRect(x: CGFloat(CardMotion.joinLoneX / 100) * W, y: (H - full) / 2, width: CGFloat(CardMotion.joinW / 100) * W, height: full)
        let s = CGFloat(CardMotion.joinBothScale)
        let both = CGRect(x: CGFloat(CardMotion.joinBothX / 100) * W, y: CGFloat(CardMotion.joinBottom / 100) * H,
                          width: lone.width * s, height: full * s)
        let k = CGFloat(w)
        return CGRect(x: lone.minX + (both.minX - lone.minX) * k, y: lone.minY + (both.minY - lone.minY) * k,
                      width: lone.width + (both.width - lone.width) * k, height: full + (both.height - full) * k)
    }

    static func scrim(questionUp: Bool, joinUp: Bool) -> Double {
        questionUp && joinUp ? CardMotion.scrimBoth : (questionUp || joinUp ? CardMotion.scrimOne : 0)
    }

    // MARK: What a change needs (rules.js `cardTransition`)

    enum Transition: Equatable { case none, enter, `switch`, leave }

    static func transition<Card: Equatable>(_ prev: Card?, _ next: Card?) -> Transition {
        switch (prev, next) {
        case (nil, nil): return .none
        case (nil, _): return .enter
        case (_, nil): return .leave
        case let (a?, b?): return a == b ? .none : .switch
        }
    }
}

// MARK: - A card as the motion and the drawing both name it

enum StageCardItem: Equatable {
    case question(StageCards.Question)
    case join(StageCards.Join)
}

// MARK: - What is on the picture at an instant

struct QuestionPaint {
    struct TextLayer {
        var card: StageCards.Question
        var alpha: Double
        /// px at `CardMotion.referenceWidth`, down is +
        var dy: Double
        /// One per line that is still being revealed or waiting to be; a line past the end of the list is whole.
        var lines: [CardMotionRules.LineReveal]
        var nameAlpha: Double
    }

    var card: StageCards.Question
    /// 0 lone ... 1 side by side
    var w: Double
    var alpha: Double
    var dy: Double
    var sy: Double
    var barScale: Double
    var barFromTop: Bool
    /// While the card's height follows the new text: the old question and how far (0 ... 1) it has moved to `card`'s height.
    var heightFrom: StageCards.Question?
    var heightProgress: Double
    var texts: [TextLayer]
}

struct JoinPaint {
    var card: StageCards.Join
    var w: Double
    var alpha: Double
    var dy: Double
    /// ms since `qrStart` while the QR and the digits are still playing, else nil (the card is plain).
    var entranceMs: Double?
    var plan: CardMotionRules.JoinPlan?
    var seed: UInt32
    var addressAlpha: Double
}

struct CardsFrame {
    /// Black laid over the whole picture, 0 ... 0.55.
    var scrim: Double
    /// Back to front (a card fading out under its replacement is first).
    var questions: [QuestionPaint]
    var joins: [JoinPaint]
    /// False when everything is at rest: draw the plain static cards.
    var moving: Bool
    /// How far the slide has made room for the question card at the top (0 none ... 1 fully), and the card whose height sets the band.
    var room: Double = 0
    var roomCard: StageCards.Question?

    var isEmpty: Bool { questions.isEmpty && joins.isEmpty && scrim < 0.001 && room < 0.001 }
}

// MARK: - The timeline

/// What the room's cards do over time. Tell it what changed (`setJoin`, `setQuestion`, `snap`) with the clock reading of that
/// moment; ask `frame(at:)` for any later moment. Every interruption (a new question mid-entrance, a card hidden mid-entrance, a
/// layout change mid-glide) starts from the value the picture had at that moment, as the page does, so it lands on the right end state.
struct CardsTimeline {

    private struct Pose: Equatable {
        enum Kind: Equatable { case hop, tween }
        var kind: Kind = .tween
        var hopStart = 0.0
        var a = Chan.hold(0)
        var dy = Chan.hold(0)

        static func tween(a: Chan, dy: Chan) -> Pose { Pose(kind: .tween, a: a, dy: dy) }
        static func hop(start: Double) -> Pose { Pose(kind: .hop, hopStart: start) }
        static let hidden = Pose.tween(a: .hold(0), dy: .hold(0))
        static let shown = Pose.tween(a: .hold(1), dy: .hold(0))

        func eval(at t: Double) -> (a: Double, dy: Double, sy: Double) {
            switch kind {
            case .tween: return (a.value(at: t), dy.value(at: t), 1)
            case .hop:
                let h = CardMotionRules.hopPlayed((t - hopStart) / CardMotion.hopMs)
                return (h.a, h.y, h.sy)
            }
        }

        var end: Double { kind == .hop ? hopStart + CardMotion.hopMs : max(a.end, dy.end) }
    }

    private struct Pending: Equatable {
        var at: Double
        var card: StageCards.Question
        var lines: Int
        var reduced: Bool
        var end: Double
    }

    private struct QState {
        var logical: StageCards.Question?
        var drawn: StageCards.Question?
        var w = Chan.hold(0)
        var pose = Pose.hidden
        var ghost: (w: Double, a: Chan)?
        var bar: (scale: Chan, fromTop: Bool)?
        var lines: [Chan] = []
        var name: Chan?
        var textA: Chan?
        var textDy: Chan?
        var ghostText: (card: StageCards.Question, a: Chan)?
        var heightFrom: (card: StageCards.Question, c: Chan)?
        var pending: Pending?
        /// 0 ... 1: how far the slide has made room for the card (`QuestionPlacement`). Moves with the card, jumps under Reduce Motion.
        var room = Chan.hold(0)
        var end = 0.0

        func alpha(at t: Double) -> Double { drawn == nil ? 0 : pose.eval(at: t).a }

        mutating func clearContent() {
            bar = nil; lines = []; name = nil; textA = nil; textDy = nil; ghostText = nil; heightFrom = nil; pending = nil; ghost = nil
        }

        /// The second half of a switch, once the old words have gone.
        mutating func settle(at t: Double) {
            guard let p = pending, t >= p.at else { return }
            let plan = CardMotionRules.questionSwitchIn(lines: p.lines, reduced: p.reduced)
            let old = drawn
            drawn = p.card
            clearContent()
            if let ms = plan.heightMs, let old { heightFrom = (old, Chan(from: 0, to: 1, start: p.at, ms: ms, curve: .inOut)) }
            if let b = plan.bar { bar = (Chan(from: 0, to: 1, start: p.at + b.delay, ms: b.ms, curve: .out), true) }
            lines = plan.lines.map { Chan(from: 0, to: 1, start: p.at + $0.delay, ms: $0.ms, curve: .out) }
            if let n = plan.name, !p.card.name.isEmpty { name = Chan(from: 0, to: 1, start: p.at + n.delay, ms: n.ms, curve: .out) }
            if let f = plan.fadeMs { textA = Chan(from: 0, to: 1, start: p.at, ms: f, curve: .out) }
            end = max(end, p.end)
        }
    }

    private struct Entrance: Equatable {
        var start: Double
        var plan: CardMotionRules.JoinPlan
        var seed: UInt32
        var finishedAt: Double { start + plan.qrStart + max(plan.qr?.total ?? 0, plan.digits?.total ?? 0) }
    }

    private struct JState {
        var logical: StageCards.Join?
        var drawn: StageCards.Join?
        var w = Chan.hold(0)
        var pose = Pose.hidden
        var ghost: (w: Double, a: Chan)?
        var entrance: Entrance?
        var addr: Chan?
        var end = 0.0

        func alpha(at t: Double) -> Double { drawn == nil ? 0 : pose.eval(at: t).a }
    }

    private var q = QState()
    private var j = JState()
    private var scrim = Chan.hold(0)

    // MARK: Telling it what changed

    /// A question (or none). `lineCount` is how many lines the card will show it on (at most six).
    mutating func setQuestion(_ card: StageCards.Question?, at now: TimeInterval, reduced: Bool, lineCount: (StageCards.Question) -> Int) {
        let t = now * 1000
        q.settle(at: t)
        let tr = CardMotionRules.transition(q.logical, card)
        if tr == .none { return }
        let joinUp = j.logical != nil
        let wasUp = q.logical != nil, willBeUp = card != nil
        if joinUp, wasUp != willBeUp { glideJoin(toW: willBeUp ? 1 : 0, at: t, reduced: reduced) }
        q.logical = card
        scrimTo(CardMotionRules.scrim(questionUp: willBeUp, joinUp: joinUp), at: t, reduced: reduced)
        switch tr {
        case .enter: questionIn(card!, w: joinUp ? 1 : 0, extra: joinUp ? CardMotion.glideQuestionDelay : 0, at: t, reduced: reduced, lines: lineCount(card!))
        case .switch: questionSwitch(card!, at: t, reduced: reduced, lines: lineCount(card!))
        case .leave: questionOut(at: t, reduced: reduced)
        case .none: break
        }
    }

    /// The join card (or none).
    mutating func setJoin(_ card: StageCards.Join?, at now: TimeInterval, reduced: Bool) {
        let t = now * 1000
        q.settle(at: t)
        let tr = CardMotionRules.transition(j.logical, card)
        if tr == .none { return }
        let questionUp = q.logical != nil
        let wasUp = j.logical != nil, willBeUp = card != nil
        if questionUp, wasUp != willBeUp { glideQuestion(toW: willBeUp ? 1 : 0, at: t, reduced: reduced) }
        j.logical = card
        scrimTo(CardMotionRules.scrim(questionUp: questionUp, joinUp: willBeUp), at: t, reduced: reduced)
        switch tr {
        case .enter: joinIn(card!, w: questionUp ? 1 : 0, quick: questionUp, at: t, reduced: reduced)
        case .switch:   // a new code while one is up: swapped in place, no ceremony
            j.drawn = card; j.entrance = nil; j.addr = nil
        case .leave: joinOut(at: t, reduced: reduced)
        case .none: break
        }
    }

    /// The cards simply are there, at rest, no motion (the Mac starts drawing cards the room already has).
    mutating func snap(question: StageCards.Question?, join: StageCards.Join?) {
        q = QState(); j = JState(); scrim = .hold(CardMotionRules.scrim(questionUp: question != nil, joinUp: join != nil))
        if let question { q.logical = question; q.drawn = question; q.pose = .shown; q.room = .hold(1); q.w = .hold(join != nil ? 1 : 0) }
        if let join { j.logical = join; j.drawn = join; j.pose = .shown; j.w = .hold(question != nil ? 1 : 0) }
    }

    // MARK: Asking

    func isAnimating(at now: TimeInterval) -> Bool {
        let t = now * 1000
        return t < max(q.end, j.end, scrim.end, q.pose.end, j.pose.end, q.w.end, j.w.end, q.room.end)
    }

    /// True when something is up or on its way in or out.
    func isVisible(at now: TimeInterval) -> Bool {
        let t = now * 1000
        var s = q; s.settle(at: t)
        return s.alpha(at: t) > 0.001 || j.alpha(at: t) > 0.001
    }

    func frame(at now: TimeInterval) -> CardsFrame {
        let t = now * 1000
        var s = q
        s.settle(at: t)
        var questions: [QuestionPaint] = []
        var joins: [JoinPaint] = []
        let moving = isAnimating(at: now)

        if let card = s.drawn {
            let pose = s.pose.eval(at: t)
            if let g = s.ghost {
                let a = g.a.value(at: t)
                if a > 0.001 { questions.append(QuestionPaint(card: card, w: g.w, alpha: a, dy: 0, sy: 1, barScale: 1, barFromTop: true, heightFrom: nil, heightProgress: 1,
                                                              texts: [.init(card: card, alpha: 1, dy: 0, lines: [], nameAlpha: 1)])) }
            }
            if pose.a > 0.001 {
                var texts: [QuestionPaint.TextLayer] = []
                if let gt = s.ghostText {
                    let a = gt.a.value(at: t)
                    if a > 0.001 { texts.append(.init(card: gt.card, alpha: a, dy: 0, lines: [], nameAlpha: 1)) }
                }
                let reveals = s.lines.map { CardMotionRules.lineReveal(eased: $0.value(at: t)) }
                texts.append(.init(card: card, alpha: s.textA?.value(at: t) ?? 1, dy: s.textDy?.value(at: t) ?? 0, lines: reveals,
                                   nameAlpha: s.name?.value(at: t) ?? 1))
                let bar = s.bar.map { ($0.scale.value(at: t), $0.fromTop) } ?? (1, true)
                let heightLeft = (s.heightFrom?.c.value(at: t) ?? 1) < 1
                questions.append(QuestionPaint(card: card, w: s.w.value(at: t), alpha: pose.a, dy: pose.dy, sy: pose.sy, barScale: bar.0, barFromTop: bar.1,
                                               heightFrom: heightLeft ? s.heightFrom?.card : nil, heightProgress: heightLeft ? s.heightFrom?.c.value(at: t) ?? 1 : 1, texts: texts))
            }
        }
        if let card = j.drawn {
            let pose = j.pose.eval(at: t)
            if let g = j.ghost {
                let a = g.a.value(at: t)
                if a > 0.001 { joins.append(JoinPaint(card: card, w: g.w, alpha: a, dy: 0, entranceMs: nil, plan: nil, seed: 0, addressAlpha: 1)) }
            }
            if pose.a > 0.001 {
                var ms: Double?
                var plan: CardMotionRules.JoinPlan?
                var seed: UInt32 = 0
                if let e = j.entrance, t < e.finishedAt { ms = t - e.start - e.plan.qrStart; plan = e.plan; seed = e.seed }
                joins.append(JoinPaint(card: card, w: j.w.value(at: t), alpha: pose.a, dy: pose.dy, entranceMs: ms, plan: plan, seed: seed,
                                       addressAlpha: j.addr?.value(at: t) ?? 1))
            }
        }
        return CardsFrame(scrim: scrim.value(at: t), questions: questions, joins: joins, moving: moving, room: s.room.value(at: t), roomCard: s.drawn)
    }

    // MARK: The steps (overlay.js, one function each)

    private mutating func scrimTo(_ target: Double, at t: Double, reduced: Bool) {
        let cur = scrim.value(at: t)
        scrim = cur == target ? .hold(target) : Chan(from: cur, to: target, start: t, ms: reduced ? CardMotion.reducedMs : CardMotion.scrimInMs, curve: .out)
    }

    private mutating func questionIn(_ card: StageCards.Question, w: Double, extra: Double, at t: Double, reduced: Bool, lines: Int) {
        let op = q.alpha(at: t)
        let plan = CardMotionRules.questionIn(lines: lines, reduced: reduced, extra: extra)
        q.clearContent()
        q.drawn = card
        q.w = .hold(w)
        if !reduced, op < 0.05 {
            q.pose = .hop(start: t + plan.cardDelay)
        } else {
            let start = t + plan.cardDelay
            q.pose = .tween(a: Chan(from: op, to: 1, start: start, ms: plan.cardMs, curve: .soft),
                            dy: Chan(from: -plan.cardRise * (1 - op), to: 0, start: start, ms: plan.cardMs, curve: .soft))
        }
        q.room = Chan(from: q.room.value(at: t), to: 1, start: t + plan.cardDelay, ms: reduced ? 0 : CardMotion.questionInMs, curve: .soft)
        if let b = plan.bar { q.bar = (Chan(from: 0, to: 1, start: t + b.delay, ms: b.ms, curve: .out), true) }
        q.lines = plan.lines.map { Chan(from: 0, to: 1, start: t + $0.delay, ms: $0.ms, curve: .out) }
        if let n = plan.name, !card.name.isEmpty { q.name = Chan(from: 0, to: 1, start: t + n.delay, ms: n.ms, curve: .out) }
        q.end = t + plan.total
    }

    private mutating func questionOut(at t: Double, reduced: Bool) {
        let op = q.alpha(at: t), plan = CardMotionRules.questionOut(reduced: reduced)
        q.clearContent()
        q.pose = .tween(a: Chan(from: op, to: 0, start: t, ms: plan.ms, curve: .easeIn), dy: Chan(from: 0, to: -plan.drop, start: t, ms: plan.ms, curve: .easeIn))   // it leaves upward
        q.room = Chan(from: q.room.value(at: t), to: 0, start: t, ms: reduced ? 0 : plan.ms, curve: .easeIn)
        q.end = t + plan.ms
    }

    /// Another question while one is up: the card stays; the old words fade up and out, the card's height follows to the new text,
    /// the new lines reveal and the bar wipes again.
    private mutating func questionSwitch(_ card: StageCards.Question, at t: Double, reduced: Bool, lines: Int) {
        let out = CardMotionRules.questionSwitchOut(reduced: reduced)
        let op = q.textA?.value(at: t) ?? 1
        let pending = Pending(at: t + out.textMs, card: card, lines: lines, reduced: reduced,
                              end: t + out.textMs + CardMotionRules.questionSwitchIn(lines: lines, reduced: reduced).total)
        q.clearContent()
        q.textA = Chan(from: op, to: 0, start: t, ms: out.textMs, curve: .easeIn)
        q.textDy = Chan(from: 0, to: -out.textRise, start: t, ms: out.textMs, curve: .easeIn)
        if let ms = out.barMs { q.bar = (Chan(from: 1, to: 0, start: t, ms: ms, curve: .easeIn), false) }
        q.pending = pending
        q.end = max(q.end, pending.end)
    }

    /// The question card glides to its place in the other layout (the join card came or went).
    private mutating func glideQuestion(toW: Double, at t: Double, reduced: Bool) {
        if let p = q.pending { q.drawn = p.card; q.pending = nil }   // a half-done switch lands on its new words
        let w0 = q.w.value(at: t)
        let keep = q.pose
        q.bar = nil; q.lines = []; q.name = nil; q.heightFrom = nil; q.textA = nil; q.textDy = nil; q.ghost = nil; q.ghostText = nil
        if reduced {
            q.ghost = (w0, Chan(from: 1, to: 0, start: t, ms: CardMotion.reducedMs, curve: .out))
            q.pose = .tween(a: Chan(from: 0, to: 1, start: t, ms: CardMotion.reducedMs, curve: .out), dy: .hold(0))
            q.w = .hold(toW)
            q.end = max(q.end, t + CardMotion.reducedMs)
        } else {
            q.pose = keep
            q.w = Chan(from: w0, to: toW, start: t, ms: CardMotion.glideMs, curve: .inOut)
            if let drawn = q.drawn { q.ghostText = (drawn, Chan(from: 1, to: 0, start: t, ms: CardMotion.glideTextFadeOut, curve: .out)) }
            q.textA = Chan(from: 0, to: 1, start: t + CardMotion.glideTextFadeInDelay, ms: CardMotion.glideTextFadeIn, curve: .out)
            q.end = max(q.end, t + CardMotion.glideMs, t + CardMotion.glideTextFadeInDelay + CardMotion.glideTextFadeIn)
        }
    }

    private mutating func glideJoin(toW: Double, at t: Double, reduced: Bool) {
        let w0 = j.w.value(at: t)
        j.ghost = nil
        if reduced {
            j.ghost = (w0, Chan(from: 1, to: 0, start: t, ms: CardMotion.reducedMs, curve: .out))
            j.pose = .tween(a: Chan(from: 0, to: 1, start: t, ms: CardMotion.reducedMs, curve: .out), dy: .hold(0))
            j.w = .hold(toW)
            j.end = max(j.end, t + CardMotion.reducedMs)
        } else {
            j.w = Chan(from: w0, to: toW, start: t, ms: CardMotion.glideMs, curve: .inOut)
            j.end = max(j.end, t + CardMotion.glideMs)
        }
    }

    private mutating func joinIn(_ card: StageCards.Join, w: Double, quick: Bool, at t: Double, reduced: Bool) {
        let op = j.alpha(at: t), plan = CardMotionRules.joinPlan(reduced: reduced, quick: quick)
        j.ghost = nil
        j.drawn = card
        j.w = .hold(w)
        j.pose = .tween(a: Chan(from: op, to: 1, start: t, ms: plan.cardMs, curve: .out), dy: Chan(from: plan.cardRise * (1 - op), to: 0, start: t, ms: plan.cardMs, curve: .out))
        j.entrance = nil; j.addr = nil
        var end = t + plan.cardMs
        if !reduced, plan.qr != nil, let addr = plan.addr {
            j.entrance = Entrance(start: t, plan: plan, seed: CardMotionRules.seedOf(card.code))
            j.addr = Chan(from: 0, to: 1, start: t + plan.qrStart + addr.delay, ms: addr.ms, curve: .out)
            end = t + plan.total
        }
        j.end = end
    }

    private mutating func joinOut(at t: Double, reduced: Bool) {
        let op = j.alpha(at: t), out = CardMotionRules.joinPlan(reduced: reduced, quick: false).out
        j.entrance = nil; j.addr = nil
        j.pose = .tween(a: Chan(from: op, to: 0, start: t, ms: out.ms, curve: .easeIn), dy: Chan(from: 0, to: out.drop, start: t, ms: out.ms, curve: .easeIn))
        j.end = t + out.ms
    }
}
