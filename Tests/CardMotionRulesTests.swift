import XCTest

// Spec: docs/specs/stage-mode.md S9.10 (the room-screen cards' motion). `CardMotionRules` is the Mac's copy of the presenter
// page's `server/short-link/site/present/rules.js` ("Motion of the room-screen cards"); every pinned number below was computed
// by running rules.js under node, so the two stay frame for frame the same. Change them together.
final class CardMotionRulesTests: XCTestCase {
    private typealias R = CardMotionRules
    private let qA = StageCards.Question(text: "How does the grading work for the group project?", name: "Priya")
    private let qB = StageCards.Question(text: "Could you walk us through how the final grade is worked out?", name: "Daniel")
    private let join = StageCards.Join(address: "greenroom.onslate.in/ask", code: "483920", qrPNG: nil)
    private func close(_ a: [Double], _ b: [Double], _ accuracy: Double, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.count, b.count, message, file: file, line: line)
        for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: accuracy, message, file: file, line: line) }
    }
    private let lines3: (StageCards.Question) -> Int = { _ in 3 }

    // MARK: Pinned against rules.js

    func testSeedAndHashMatchTheirJavaScriptTwins() {
        XCTAssertEqual(R.hash32(0, 0, 0, 0), 0)
        XCTAssertEqual(R.hash32(12345, 3, 4, 13), 3287127660)
        XCTAssertEqual(R.hash32(3900897783, 1002, 1, 41), 1076527418)
        XCTAssertEqual(R.hash32(4294967295, 7, 8, 9), 1085471932)
        XCTAssertEqual(R.seedOf("483920"), 3900897783)
        XCTAssertEqual(R.seedOf(""), 2166136261)
        XCTAssertEqual(R.seedOf("greenroom"), 2675777575)
        XCTAssertEqual(R.seedOf("000000"), 1758877277)
        XCTAssertEqual(R.rand01(3900897783, 5, 6, 13), 0.4602797601837665, accuracy: 1e-15)
    }

    func testCurvesMatchTheCSSAndPolynomialEases() {
        for (p, want) in zip([0.1, 0.25, 0.5, 0.75, 0.9], [0.4010968955188087, 0.7648647190588683, 0.9613825478043176, 0.9968942173251462, 0.9998395258792805] as [Double]) { XCTAssertEqual(CardCurve.soft.apply(p), want, accuracy: 1e-9, "soft at \(p)") }
        for (p, want) in zip([0.1, 0.25, 0.5, 0.75, 0.9], [0.275686872205688, 0.6003000532022033, 0.8750941162570912, 0.9760240238042921, 0.9966265375686609] as [Double]) { XCTAssertEqual(CardCurve.out.apply(p), want, accuracy: 1e-9, "out at \(p)") }
        for (p, want) in zip([0.1, 0.25, 0.5, 0.75, 0.9], [0.011625525821066464, 0.03868333851884924, 0.14526836147514016, 0.44668603141170515, 0.7583159490871647] as [Double]) { XCTAssertEqual(CardCurve.easeIn.apply(p), want, accuracy: 1e-9, "in at \(p)") }
        for (p, want) in zip([0.1, 0.25, 0.5, 0.75, 0.9], [0.01582168649694791, 0.08723013674989066, 0.5168749999999998, 0.9312676058824475, 0.9913228615086881] as [Double]) { XCTAssertEqual(CardCurve.inOut.apply(p), want, accuracy: 1e-9, "inOut at \(p)") }
        for (p, want) in zip([0.25, 0.5], [0.578125, 0.875] as [Double]) { XCTAssertEqual(CardEase.out(p), want, accuracy: 1e-12) }
        for (p, want) in zip([0.25, 0.5, 0.75], [0.0625, 0.5, 0.9375] as [Double]) { XCTAssertEqual(CardEase.inOut(p), want, accuracy: 1e-12) }
        XCTAssertEqual(CardCurve.out.apply(0), 0); XCTAssertEqual(CardCurve.out.apply(1), 1); XCTAssertEqual(CardCurve.inOut.apply(-1), 0)
    }
   // the card comes from ABOVE: y is mirrored (owner, 2026-12-17)
    func testTheHopMatchesTheCurveAndWhatThePageSamples() {
        do { let h = R.cardHop(0); XCTAssertEqual(h.y, -24.0, accuracy: 1e-9); XCTAssertEqual(h.sy, 1.0, accuracy: 1e-9); XCTAssertEqual(h.a, 0.0, accuracy: 1e-9) }
        do { let h = R.cardHop(0.3); XCTAssertEqual(h.y, 2.25, accuracy: 1e-9); XCTAssertEqual(h.sy, 1.0, accuracy: 1e-9); XCTAssertEqual(h.a, 0.984375, accuracy: 1e-9) }
        do { let h = R.cardHop(0.6); XCTAssertEqual(h.y, 6.0, accuracy: 1e-9); XCTAssertEqual(h.sy, 1.0, accuracy: 1e-9); XCTAssertEqual(h.a, 1.0, accuracy: 1e-9) }
        do { let h = R.cardHop(0.9); XCTAssertEqual(h.y, 0.3749999999999991, accuracy: 1e-9); XCTAssertEqual(h.sy, 0.9960546875, accuracy: 1e-9); XCTAssertEqual(h.a, 1.0, accuracy: 1e-9) }
        do { let h = R.cardHop(1); XCTAssertEqual(h.y, -0.0, accuracy: 1e-9); XCTAssertEqual(h.sy, 1.0, accuracy: 1e-9); XCTAssertEqual(h.a, 1.0, accuracy: 1e-9) }
        do { let h = R.hopPlayed(0.05); XCTAssertEqual(h.y, -17.357426303854872, accuracy: 1e-9); XCTAssertEqual(h.sy, 1.0, accuracy: 1e-9); XCTAssertEqual(h.a, 0.31202168367346944, accuracy: 1e-9) }
        do { let h = R.hopPlayed(0.3); XCTAssertEqual(h.y, 2.1528182701652074, accuracy: 1e-9); XCTAssertEqual(h.sy, 1.0, accuracy: 1e-9); XCTAssertEqual(h.a, 0.9810951166180758, accuracy: 1e-9) }
        do { let h = R.hopPlayed(0.77); XCTAssertEqual(h.y, 4.00331632653061, accuracy: 1e-9); XCTAssertEqual(h.sy, 1.0, accuracy: 1e-9); XCTAssertEqual(h.a, 1.0, accuracy: 1e-9) }
        do { let h = R.hopPlayed(0.9); XCTAssertEqual(h.y, 0.5193148688046658, accuracy: 1e-9); XCTAssertEqual(h.sy, 0.9969943740889213, accuracy: 1e-9); XCTAssertEqual(h.a, 1.0, accuracy: 1e-9) }
        XCTAssertEqual(R.cardHop(0), .init(y: -24, sy: 1, a: 0)); XCTAssertEqual(R.cardHop(1), .init(y: 0, sy: 1, a: 1))
        XCTAssertEqual(CardMotion.hopMs, CardMotion.questionInMs)
    }

    func testLineRevealUnveilsLeftToRightRising4px() {
        XCTAssertEqual(R.lineReveal(0).edge, 0.0, accuracy: 1e-12); XCTAssertEqual(R.lineReveal(0).rise, 4.0, accuracy: 1e-12)
        XCTAssertEqual(R.lineReveal(0.5).edge, 1.09375, accuracy: 1e-12); XCTAssertEqual(R.lineReveal(0.5).rise, 0.5, accuracy: 1e-12)
        XCTAssertEqual(R.lineReveal(1).edge, 1.25, accuracy: 1e-12); XCTAssertEqual(R.lineReveal(1).rise, 0.0, accuracy: 1e-12)
    }

    func testQuestionPlansAreTheJavaScriptOnes() {
        let inn = R.questionIn(lines: 3, reduced: false)
        XCTAssertEqual([inn.cardDelay, inn.cardMs, inn.cardRise, inn.bar!.delay, inn.bar!.ms, inn.name!.delay, inn.name!.ms, inn.total], [0, 560, 24, 280, 380, 740, 200, 940])
        XCTAssertEqual(inn.lines, [LineStep(delay: 340, ms: 380, rise: 4), LineStep(delay: 430, ms: 380, rise: 4), LineStep(delay: 520, ms: 380, rise: 4)])
        let late = R.questionIn(lines: 2, reduced: false, extra: 80)
        XCTAssertEqual([late.cardDelay, late.bar!.delay, late.name!.delay, late.total], [80, 360, 730, 930]); XCTAssertEqual(late.lines.map(\.delay), [420, 510])
        XCTAssertEqual(R.questionIn(lines: 20, reduced: false).lines.count, 6, "at most six lines")
        let out = R.questionSwitchOut(reduced: false), back = R.questionSwitchIn(lines: 3, reduced: false)
        XCTAssertEqual([out.textMs, out.textRise, out.barMs!, out.total], [220, 6, 220, 220])
        XCTAssertEqual([back.heightMs!, back.bar!.delay, back.bar!.ms, back.name!.delay, back.name!.ms, back.total], [340, 0, 280, 560, 200, 760])
        XCTAssertEqual(back.lines.map(\.delay), [160, 250, 340])
        XCTAssertEqual(R.questionOut(reduced: false), .init(ms: 260, drop: 8)); XCTAssertEqual(R.questionOut(reduced: true), .init(ms: 150, drop: 0))
        let red = R.questionIn(lines: 3, reduced: true)
        XCTAssertNil(red.bar); XCTAssertTrue(red.lines.isEmpty); XCTAssertEqual(red.cardRise, 0); XCTAssertNil(R.questionSwitchIn(lines: 3, reduced: true).heightMs)
    }

    func testJoinPlansAreTheJavaScriptOnes() {
        let lone = R.joinPlan(reduced: false, quick: false)
        XCTAssertEqual([lone.cardMs, lone.cardRise, lone.qrStart, lone.qr!.total, lone.qr!.flipStart, lone.qr!.flipSpan, lone.qr!.flipMs, lone.qr!.jitter, lone.qr!.boardIn, lone.digits!.start, lone.digits!.each, lone.digits!.ms, lone.digits!.total, lone.addr!.delay, lone.addr!.ms, lone.total], [480, 12, 80, 1300, 120, 760, 340, 80, 160, 800, 80, 300, 1501, 1000, 320, 1581])
        XCTAssertEqual([lone.qr!.gap, lone.qr!.shade], [0.88, 0.3], "the shape numbers never scale"); XCTAssertEqual(lone.digits!.rolls, 2)
        let quick = R.joinPlan(reduced: false, quick: true)
        XCTAssertEqual([quick.cardMs, quick.cardRise, quick.qrStart, quick.qr!.total, quick.qr!.flipStart, quick.qr!.flipSpan, quick.qr!.flipMs, quick.qr!.jitter, quick.qr!.boardIn, quick.digits!.start, quick.digits!.each, quick.digits!.ms, quick.digits!.total, quick.addr!.delay, quick.addr!.ms, quick.total], [312, 12, 52, 845, 78, 494, 221, 52, 104, 520, 52, 195, 976, 650, 208, 1028])
        XCTAssertEqual([quick.qr!.gap, quick.qr!.shade], [0.88, 0.3], "the shape numbers never scale"); XCTAssertEqual(quick.digits!.rolls, 2)
        XCTAssertEqual(lone.out, .init(ms: 250, drop: 8))
        let reduced = R.joinPlan(reduced: true, quick: false)
        XCTAssertNil(reduced.qr); XCTAssertNil(reduced.digits); XCTAssertNil(reduced.addr); XCTAssertEqual(reduced.cardMs, 150); XCTAssertEqual(reduced.out, .init(ms: 150, drop: 0))
    }

    // MARK: The flip board

    private func matrix() -> (n: Int, dark: [UInt8]) {
        let n = 29
        var dark = [UInt8](repeating: 0, count: n * n)
        for y in 0..<n { for x in 0..<n { dark[y * n + x] = UInt8(R.hash32(1, x, y, 2) & 1) } }
        return (n, dark)
    }

    func testTheFlipBoardFramesMatchRulesJS() {
        let m = matrix(), seed = R.seedOf("483920"), T = R.joinPlan(reduced: false, quick: false).qr!
        XCTAssertEqual(m.dark.reduce(0) { $0 + Int($1) }, 408)
        var frame = R.QRFrame(n: m.n)
        let cells = [(0, 0), (28, 28), (14, 14), (5, 20), (20, 5)]
        R.qrFrame(dark: m.dark, n: m.n, seed: seed, t: 100, timing: T, into: &frame)
        for (c, want) in zip(cells, [[1, 0.947265625, 0.8799999952316284, 0.8799999952316284, 0, 0], [1, 0.947265625, 0.8799999952316284, 0.8799999952316284, 0, 0], [0, 0.947265625, 0.8799999952316284, 0.8799999952316284, 0, 0], [0, 0.947265625, 0.8799999952316284, 0.8799999952316284, 0, 0], [0, 0.947265625, 0.8799999952316284, 0.8799999952316284, 0, 0]] as [[Double]]) { let i = c.1 * m.n + c.0
            close([Double(frame.on[i]), Double(frame.a[i]), Double(frame.sx[i]), Double(frame.sy[i]), Double(frame.face[i]), Double(frame.shade[i])], want, 1e-5, "t 100 cell \(c)") }
        R.qrFrame(dark: m.dark, n: m.n, seed: seed, t: 300, timing: T, into: &frame)
        for (c, want) in zip(cells, [[1, 1, 0.934981107711792, 0.33123135566711426, 0, 0.19372041523456573], [1, 1, 0.8799999952316284, 0.8799999952316284, 0, 0], [0, 1, 0.8799999952316284, 0.8799999952316284, 0, 0], [0, 1, 0.8799999952316284, 0.8799999952316284, 0, 0], [0, 1, 0.8799999952316284, 0.8799999952316284, 0, 0]] as [[Double]]) { let i = c.1 * m.n + c.0
            close([Double(frame.on[i]), Double(frame.a[i]), Double(frame.sx[i]), Double(frame.sy[i]), Double(frame.face[i]), Double(frame.shade[i])], want, 1e-5, "t 300 cell \(c)") }
        R.qrFrame(dark: m.dark, n: m.n, seed: seed, t: 520, timing: T, into: &frame)
        for (c, want) in zip(cells, [[1, 1, 1, 1, 1, 0], [1, 1, 0.8799999952316284, 0.8799999952316284, 0, 0], [0, 1, 0.8819596171379089, 0.8819596171379089, 0, 4.4920139830040284e-10], [0, 1, 0.8986955285072327, 0.8976809978485107, 0, 0.0003386627940926701], [0, 1, 0.8877941370010376, 0.8877888321876526, 0, 1.77838671788777e-06]] as [[Double]]) { let i = c.1 * m.n + c.0
            close([Double(frame.on[i]), Double(frame.a[i]), Double(frame.sx[i]), Double(frame.sy[i]), Double(frame.face[i]), Double(frame.shade[i])], want, 1e-5, "t 520 cell \(c)") }
        R.qrFrame(dark: m.dark, n: m.n, seed: seed, t: 700, timing: T, into: &frame)
        for (c, want) in zip(cells, [[1, 1, 1, 1, 1, 0], [1, 1, 0.8799999952316284, 0.8799999952316284, 0, 0], [0, 1, 0.9454890489578247, 0.361972451210022, 1, 0.18514755368232727], [0, 1, 0.9622249603271484, 0.8892385363578796, 1, 0.022755509242415428], [0, 1, 0.9513235092163086, 0.6358707547187805, 1, 0.09947807341814041]] as [[Double]]) { let i = c.1 * m.n + c.0
            close([Double(frame.on[i]), Double(frame.a[i]), Double(frame.sx[i]), Double(frame.sy[i]), Double(frame.face[i]), Double(frame.shade[i])], want, 1e-5, "t 700 cell \(c)") }
        R.qrFrame(dark: m.dark, n: m.n, seed: seed, t: 1000, timing: T, into: &frame)
        for (c, want) in zip(cells, [[1, 1, 1, 1, 1, 0], [1, 1, 0.905663251876831, 0.8988305330276489, 0, 0.0022633164189755917], [0, 1, 1, 1, 1, 0], [0, 1, 1, 1, 1, 0], [0, 1, 1, 1, 1, 0]] as [[Double]]) { let i = c.1 * m.n + c.0
            close([Double(frame.on[i]), Double(frame.a[i]), Double(frame.sx[i]), Double(frame.sy[i]), Double(frame.face[i]), Double(frame.shade[i])], want, 1e-5, "t 1000 cell \(c)") }
        R.qrFrame(dark: m.dark, n: m.n, seed: seed, t: 1299, timing: T, into: &frame)
        for (c, want) in zip(cells, [[1, 1, 1, 1, 1, 0], [1, 1, 1, 1, 1, 0], [0, 1, 1, 1, 1, 0], [0, 1, 1, 1, 1, 0], [0, 1, 1, 1, 1, 0]] as [[Double]]) { let i = c.1 * m.n + c.0
            close([Double(frame.on[i]), Double(frame.a[i]), Double(frame.sx[i]), Double(frame.sy[i]), Double(frame.face[i]), Double(frame.shade[i])], want, 1e-5, "t 1299 cell \(c)") }
        R.qrFrame(dark: m.dark, n: m.n, seed: seed, t: 1300, timing: T, into: &frame)
        for (c, want) in zip(cells, [[1, 1, 1, 1, 1, 0], [1, 1, 1, 1, 1, 0], [0, 0, 1, 1, 1, 0], [0, 0, 1, 1, 1, 0], [0, 0, 1, 1, 1, 0]] as [[Double]]) { let i = c.1 * m.n + c.0
            close([Double(frame.on[i]), Double(frame.a[i]), Double(frame.sx[i]), Double(frame.sy[i]), Double(frame.face[i]), Double(frame.shade[i])], want, 1e-5, "t 1300 cell \(c)") }
    }

    func testTheFlipBoardIsDeterministicStartsEmptyAndEndsOnTheTrueCode() {
        let m = matrix(), seed = R.seedOf("483920"), T = R.joinPlan(reduced: false, quick: false).qr!
        var a = R.QRFrame(n: m.n), b = R.QRFrame(n: m.n)
        R.qrFrame(dark: m.dark, n: m.n, seed: seed, t: -1, timing: T, into: &a)
        XCTAssertTrue(a.a.allSatisfy { $0 == 0 }, "before 0 nothing is drawn")
        // the same inputs give the same picture, also through a buffer left dirty by another time
        R.qrFrame(dark: m.dark, n: m.n, seed: seed, t: 900, timing: T, into: &b); R.qrFrame(dark: m.dark, n: m.n, seed: seed, t: 50, timing: T, into: &b)
        R.qrFrame(dark: m.dark, n: m.n, seed: seed, t: 700, timing: T, into: &b); R.qrFrame(dark: m.dark, n: m.n, seed: seed, t: 700, timing: T, into: &a)
        XCTAssertEqual(a.a, b.a); XCTAssertEqual(a.sy, b.sy); XCTAssertEqual(a.face, b.face); XCTAssertEqual(a.shade, b.shade)
        // another code, another cascade
        R.qrFrame(dark: m.dark, n: m.n, seed: R.seedOf("111111"), t: 700, timing: T, into: &b)
        XCTAssertNotEqual(a.sy, b.sy)
        // the end is exactly the real code, whole, and nothing where it is light
        R.qrFrame(dark: m.dark, n: m.n, seed: seed, t: T.total, timing: T, into: &a)
        XCTAssertTrue(a.done); XCTAssertEqual(a.on, m.dark)
        for i in 0..<(m.n * m.n) {
            if m.dark[i] == 1 { XCTAssertEqual([a.a[i], a.sx[i], a.sy[i], Float(a.face[i]), a.shade[i]], [1, 1, 1, 1, 0]) } else { XCTAssertEqual(a.a[i], 0) }
        }
        R.qrFrame(dark: m.dark, n: m.n, seed: seed, t: T.total - 1, timing: T, into: &b); XCTAssertFalse(b.done)
        // always sane
        var t = 0.0
        while t <= T.total {
            R.qrFrame(dark: m.dark, n: m.n, seed: seed, t: t, timing: T, into: &a)
            for i in 0..<(m.n * m.n) { XCTAssertTrue(a.a[i] >= 0 && a.a[i] <= 1 && a.sx[i] >= 0 && a.sy[i] >= 0 && a.shade[i] >= 0 && a.shade[i] <= 1) }
            t += 37
        }
        // the cascade runs from the top left to the bottom right, and the quick one is the same shape sooner
        func flipped(_ x: Int, _ y: Int) -> Double {
            var f = R.QRFrame(n: m.n), t = 0.0
            while t < T.total { R.qrFrame(dark: m.dark, n: m.n, seed: seed, t: t, timing: T, into: &f); if f.face[y * m.n + x] == 1 { return t }; t += 4 }
            return .infinity
        }
        XCTAssertLessThan(flipped(0, 0) + 400, flipped(m.n - 1, m.n - 1))
        let Q = R.joinPlan(reduced: false, quick: true).qr!
        R.qrFrame(dark: m.dark, n: m.n, seed: seed, t: Q.total * 0.6, timing: Q, into: &a); R.qrFrame(dark: m.dark, n: m.n, seed: seed, t: T.total * 0.6, timing: T, into: &b)
        for i in 0..<(m.n * m.n) { XCTAssertEqual(a.a[i], b.a[i], accuracy: 1e-3); XCTAssertEqual(a.sy[i], b.sy[i], accuracy: 1e-3) }
    }

    func testTheDigitsFlipLikeASplitFlapAsRulesJSDoes() {
        let seed = R.seedOf("483920"), D = R.joinPlan(reduced: false, quick: false).digits!
        do { let f = R.digitFrame("483 920", seed: seed, t: 0, timing: D)
            XCTAssertEqual(f.map { String($0.ch) }, ["4", "8", "3", "9", "2", "0"])
            close(f.map(\.a), [0, 0, 0, 0, 0, 0] as [Double], 1e-9)
            close(f.map(\.sy), [1, 1, 1, 1, 1, 1] as [Double], 1e-9) }
        do { let f = R.digitFrame("483 920", seed: seed, t: 820, timing: D)
            XCTAssertEqual(f.map { String($0.ch) }, ["4", "8", "3", "9", "2", "0"])
            close(f.map(\.a), [0.5332505282853863, 0, 0, 0, 0, 0] as [Double], 1e-9)
            close(f.map(\.sy), [0.9995564015288554, 1, 1, 1, 1, 1] as [Double], 1e-9) }
        do { let f = R.digitFrame("483 920", seed: seed, t: 900, timing: D)
            XCTAssertEqual(f.map { String($0.ch) }, ["3", "2", "3", "9", "2", "0"])
            close(f.map(\.a), [0.9627714241131943, 0.5332505282853863, 0, 0, 0, 0] as [Double], 1e-9)
            close(f.map(\.sy), [0.8936326403234122, 0.9995564015288554, 1, 1, 1, 1] as [Double], 1e-9) }
        do { let f = R.digitFrame("483 920", seed: seed, t: 1000, timing: D)
            XCTAssertEqual(f.map { String($0.ch) }, ["3", "6", "2", "9", "2", "0"])
            close(f.map(\.a), [0.9627714241131944, 0.998232855943455, 0.9901095947571563, 0, 0, 0] as [Double], 1e-9)
            close(f.map(\.sy), [0.8936326403234124, 0.9949510169813002, 0.9717416993061608, 1, 1, 1] as [Double], 1e-9) }
        do { let f = R.digitFrame("483 920", seed: seed, t: 1100, timing: D)
            XCTAssertEqual(f.map { String($0.ch) }, ["4", "6", "8", "3", "2", "0"])
            close(f.map(\.a), [1, 0.7513170628224384, 0.9999975738942861, 0.8927786570344817, 0, 0] as [Double], 1e-9)
            close(f.map(\.sy), [1, 0.2894773223498238, 0.999993068269389, 0.6936533058128048, 1, 1] as [Double], 1e-9) }
        do { let f = R.digitFrame("483 920", seed: seed, t: 1501, timing: D)
            XCTAssertEqual(f.map { String($0.ch) }, ["4", "8", "3", "9", "2", "0"])
            close(f.map(\.a), [1, 1, 1, 1, 1, 1] as [Double], 1e-9)
            close(f.map(\.sy), [1, 1, 1, 1, 1, 1] as [Double], 1e-9) }
        XCTAssertEqual(R.digitFrame("483920", seed: seed, t: 900, timing: D).map { String($0.ch) }, R.digitFrame("483 920", seed: seed, t: 900, timing: D).map { String($0.ch) }, "a space changes nothing")
    }

    // MARK: The code's grid

    func testReadingTheGridBackFromAPicture() {
        let m = matrix(), n = m.n, side = (n + 8) * 12
        var rgba = [UInt8](repeating: 255, count: side * side * 4)
        func ink(_ x: Int, _ y: Int) {
            for py in 0..<12 { for px in 0..<12 { let i = (((y + 4) * 12 + py) * side + (x + 4) * 12 + px) * 4; rgba[i] = 0; rgba[i + 1] = 0; rgba[i + 2] = 0 } }
        }
        for y in 0..<n { for x in 0..<n where m.dark[y * n + x] == 1 { ink(x, y) } }
        // a real code's first finder is dark all along its top row: draw it as a finder (the top left 7 x 7)
        var truth = m.dark
        for y in 0..<7 { for x in 0..<7 {
            let on = y == 0 || y == 6 || x == 0 || x == 6 || ((2...4).contains(x) && (2...4).contains(y))
            truth[y * n + x] = on ? 1 : 0
            for py in 0..<12 { for px in 0..<12 { let i = (((y + 4) * 12 + py) * side + (x + 4) * 12 + px) * 4; let v: UInt8 = on ? 0 : 255; rgba[i] = v; rgba[i + 1] = v; rgba[i + 2] = v } }
        } }
        guard let grid = R.readQR(width: side, height: side, rgba: rgba) else { return XCTFail("the grid should be read") }
        XCTAssertEqual(grid.n, 29); XCTAssertEqual(grid.x0, 48); XCTAssertEqual(grid.y0, 48); XCTAssertEqual(grid.module, 12, accuracy: 1e-9)
        XCTAssertEqual(grid.dark, truth)
        XCTAssertNil(R.readQR(width: side, height: side - 1, rgba: rgba), "not square")
        XCTAssertNil(R.readQR(width: 4, height: 4, rgba: [UInt8](repeating: 255, count: 64)), "no code")
        XCTAssertEqual(R.qrGridSize(totalPx: 29 * 12, finderPx: 7 * 12), 29); XCTAssertEqual(R.qrGridSize(totalPx: 23, finderPx: 7), 0); XCTAssertEqual(R.qrGridSize(totalPx: 100, finderPx: 0), 0)
    }

    // MARK: Layout

    func testLayoutsAreTheRulesJSOnes() {
        let size = CGSize(width: 1920, height: 1080)
        XCTAssertEqual(R.questionLeft(0), 18); XCTAssertEqual(R.questionLeft(1), 3)
        let lone = R.joinRect(w: 0, size: size), both = R.joinRect(w: 1, size: size), full = StageCardLayout.joinHeight(width: 1920)
        XCTAssertEqual(lone.midX, 960, accuracy: 1e-6); XCTAssertEqual(lone.midY, 540, accuracy: 1e-6); XCTAssertEqual(lone.width, 0.32 * 1920, accuracy: 1e-6); XCTAssertEqual(lone.height, full, accuracy: 1e-6)
        XCTAssertEqual(both.minX, 0.71 * 1920, accuracy: 1e-6); XCTAssertEqual(both.minY, 0.05 * 1080, accuracy: 1e-6)
        XCTAssertEqual(both.width, 0.26 * 1920, accuracy: 1e-6); XCTAssertEqual(both.height, full * 26 / 32, accuracy: 1e-6)
        let q = R.questionRect(w: 1, size: size, height: 200), side = R.joinRect(w: 1, size: size)
        XCTAssertLessThan(q.maxX, side.minX, "no overlap"); XCTAssertEqual(q.maxY, 1080 * 0.97, accuracy: 1e-6, "the question is at the top"); XCTAssertLessThan(side.maxY, q.minY + 200 + 1e-6 + 1080, "the panel sits at the bottom right"); XCTAssertEqual(1920 - side.maxX, q.minX, accuracy: 1e-6, "equal margins")
        XCTAssertEqual(R.questionRect(w: 0, size: size, height: 200).minX, StageCardLayout.questionRect(in: size, contentHeight: 0).minX, accuracy: 1e-9, "a lone question is where it always was")
        let was = StageCardLayout.joinRect(in: size), now = R.joinRect(w: 0, size: size)
        close([now.minX, now.minY, now.width, now.height].map(Double.init), [was.minX, was.minY, was.width, was.height].map(Double.init), 1e-6, "a lone join card is where it always was")
        XCTAssertEqual([R.scrim(questionUp: false, joinUp: false), R.scrim(questionUp: true, joinUp: false), R.scrim(questionUp: false, joinUp: true), R.scrim(questionUp: true, joinUp: true)], [0, 0.55, 0.55, 0.32])
        XCTAssertEqual(R.transition(nil as String?, nil), .none); XCTAssertEqual(R.transition(nil, "a"), .enter); XCTAssertEqual(R.transition("a", nil), .leave)
        XCTAssertEqual(R.transition("a", "a"), .none); XCTAssertEqual(R.transition("a", "b"), .switch)
    }

    // MARK: The timeline (how overlay.js plays it)

    func testAQuestionComesInWithAHopAndLandsOnTheStaticCard() throws {
        var tl = CardsTimeline()
        XCTAssertFalse(tl.isAnimating(at: 100)); XCTAssertTrue(tl.frame(at: 100).isEmpty); XCTAssertFalse(tl.isVisible(at: 100))
        tl.setQuestion(qA, at: 100, reduced: false, lineCount: lines3)
        let first = tl.frame(at: 100)
        XCTAssertTrue(first.moving); XCTAssertTrue(first.questions.isEmpty, "the hop starts invisible")
        // 60% of the hop: it is a few px below its place (it overshoots, coming from above) and fully there
        let up = try XCTUnwrap(tl.frame(at: 100.336).questions.first)
        XCTAssertEqual(up.dy, 6, accuracy: 0.6); XCTAssertEqual(up.alpha, 1, accuracy: 1e-9); XCTAssertEqual(up.sy, 1, accuracy: 1e-9)
        // early on it is still high up
        XCTAssertLessThan(try XCTUnwrap(tl.frame(at: 100.03).questions.first).dy, -12)
        // the bar wipes down from 280 ms; the lines unveil 90 ms apart from 340 ms; the name comes after the last
        let wipe = try XCTUnwrap(tl.frame(at: 100.45).questions.first)
        XCTAssertGreaterThan(wipe.barScale, 0); XCTAssertLessThan(wipe.barScale, 1); XCTAssertTrue(wipe.barFromTop)
        let lines = try XCTUnwrap(tl.frame(at: 100.5).questions.first).texts[0].lines
        XCTAssertEqual(lines.count, 3); XCTAssertGreaterThan(lines[0].edge, lines[1].edge); XCTAssertGreaterThan(lines[1].edge, 0); XCTAssertEqual(lines[2].edge, 0)
        XCTAssertEqual(tl.frame(at: 100.5).questions[0].texts[0].nameAlpha, 0)
        XCTAssertEqual(tl.frame(at: 100.2).scrim, 0.55 * CardCurve.out.apply(0.2 / 0.25), accuracy: 1e-9, "the picture dims over 250 ms")
        // the end: the plain static card
        XCTAssertTrue(tl.isAnimating(at: 100.939)); XCTAssertFalse(tl.isAnimating(at: 100.941))
        let end = tl.frame(at: 100.941)
        let q = try XCTUnwrap(end.questions.first)
        XCTAssertFalse(end.moving); XCTAssertEqual(end.questions.count, 1); XCTAssertEqual(end.scrim, 0.55)
        XCTAssertEqual([q.alpha, q.dy, q.sy, q.barScale, q.w, q.heightProgress], [1, 0, 1, 1, 0, 1])
        XCTAssertEqual(q.texts.count, 1); XCTAssertEqual(q.texts[0].nameAlpha, 1); XCTAssertTrue(q.texts[0].lines.allSatisfy { $0.edge == 1.25 && $0.rise == 0 })
        XCTAssertEqual(q.card, qA); XCTAssertNil(q.heightFrom)
    }

    func testAnotherQuestionSwapsTheWordsInPlaceAndTheCardFollowsTheirHeight() throws {
        var tl = CardsTimeline()
        tl.setQuestion(qA, at: 100, reduced: false, lineCount: lines3)
        tl.setQuestion(qB, at: 101, reduced: false, lineCount: lines3)
        // the old words fade up and out while the bar draws back up
        let out = try XCTUnwrap(tl.frame(at: 101.11).questions.first)
        XCTAssertEqual(out.card, qA); XCTAssertLessThan(out.texts[0].alpha, 1); XCTAssertGreaterThan(out.texts[0].alpha, 0); XCTAssertLessThan(out.texts[0].dy, 0)
        XCTAssertLessThan(out.barScale, 1); XCTAssertFalse(out.barFromTop)
        XCTAssertEqual(out.alpha, 1, "the card itself stays")
        // then the new words: the height tween from the old question, the bar wipes down again, the lines wait 160 ms
        let back = try XCTUnwrap(tl.frame(at: 101.221).questions.first)
        XCTAssertEqual(back.card, qB); XCTAssertEqual(back.heightFrom, qA); XCTAssertTrue(back.barFromTop); XCTAssertEqual(back.texts[0].lines.map(\.edge), [0, 0, 0])
        XCTAssertEqual(try XCTUnwrap(tl.frame(at: 101.22 + 0.17).questions.first).texts[0].lines[0].edge, CardMotionRules.lineReveal(eased: CardCurve.out.apply(10 / 380)).edge, accuracy: 1e-9)
        // the end
        XCTAssertTrue(tl.isAnimating(at: 101.979)); XCTAssertFalse(tl.isAnimating(at: 101.981))
        let end = tl.frame(at: 101.981)
        XCTAssertEqual(end.questions.count, 1); XCTAssertEqual(end.questions[0].card, qB); XCTAssertNil(end.questions[0].heightFrom); XCTAssertEqual(end.questions[0].barScale, 1)
        // a third question while the old words are still leaving: the second never shows, the third lands
        var again = CardsTimeline()
        let qC = StageCards.Question(text: "And the third?", name: "Sam")
        again.setQuestion(qA, at: 100, reduced: false, lineCount: lines3)
        again.setQuestion(qB, at: 101, reduced: false, lineCount: lines3)
        again.setQuestion(qC, at: 101.1, reduced: false, lineCount: lines3)
        XCTAssertEqual(again.frame(at: 101.2).questions[0].card, qA, "still the old words, fading from where they were")
        XCTAssertEqual(again.frame(at: 101.1 + 0.221).questions[0].card, qC)
        XCTAssertFalse(again.isAnimating(at: 101.1 + 0.221 + 0.761))
        XCTAssertEqual(again.frame(at: 103).questions.map(\.card), [qC])
        // the same question again is nothing at all
        var same = CardsTimeline()
        same.setQuestion(qA, at: 100, reduced: false, lineCount: lines3)
        same.setQuestion(qA, at: 100.2, reduced: false, lineCount: lines3)
        XCTAssertFalse(same.isAnimating(at: 100.941))
    }

    func testAQuestionLeavesWithAFadeAndADropWhateverItWasDoing() throws {
        var tl = CardsTimeline()
        tl.setQuestion(qA, at: 100, reduced: false, lineCount: lines3)
        tl.setQuestion(nil, at: 101, reduced: false, lineCount: lines3)
        let mid = try XCTUnwrap(tl.frame(at: 101.13).questions.first)
        XCTAssertLessThan(mid.alpha, 1); XCTAssertLessThan(mid.dy, 0); XCTAssertGreaterThan(mid.dy, -8, "it leaves upward")
        XCTAssertTrue(tl.frame(at: 101.261).questions.isEmpty); XCTAssertFalse(tl.isAnimating(at: 101.261)); XCTAssertFalse(tl.isVisible(at: 101.261))
        XCTAssertEqual(tl.frame(at: 101.261).scrim, 0, accuracy: 1e-9)
        // hidden in the middle of its entrance: it fades from where it is and ends hidden
        var early = CardsTimeline()
        early.setQuestion(qA, at: 100, reduced: false, lineCount: lines3)
        early.setQuestion(nil, at: 100.2, reduced: false, lineCount: lines3)
        XCTAssertTrue(early.frame(at: 100.2 + 0.261).questions.isEmpty); XCTAssertFalse(early.isAnimating(at: 100.2 + 0.261))
        XCTAssertEqual(early.frame(at: 100.2 + 0.261).scrim, 0, accuracy: 1e-9)
        // hidden in the middle of a switch: the old words are back and leave with the card
        var swap = CardsTimeline()
        swap.setQuestion(qA, at: 100, reduced: false, lineCount: lines3)
        swap.setQuestion(qB, at: 101, reduced: false, lineCount: lines3)
        swap.setQuestion(nil, at: 101.1, reduced: false, lineCount: lines3)
        let leaving = try XCTUnwrap(swap.frame(at: 101.2).questions.first)
        XCTAssertEqual(leaving.card, qA); XCTAssertEqual(leaving.texts[0].alpha, 1); XCTAssertEqual(leaving.barScale, 1)
        XCTAssertTrue(swap.frame(at: 101.1 + 0.261).questions.isEmpty)
        // asked for again while it is still leaving: it comes back from where it is (no hop from nothing), and lands
        var back = CardsTimeline()
        back.setQuestion(qA, at: 100, reduced: false, lineCount: lines3)
        back.setQuestion(nil, at: 101, reduced: false, lineCount: lines3)
        back.setQuestion(qB, at: 101.1, reduced: false, lineCount: lines3)
        for t in stride(from: 101.1, through: 101.6, by: 0.05) { for q in back.frame(at: t).questions { XCTAssertEqual(q.sy, 1); XCTAssertGreaterThan(q.alpha, 0.5) } }
        XCTAssertFalse(back.isAnimating(at: 102.1))
        XCTAssertEqual(back.frame(at: 102.1).questions.map(\.card), [qB]); XCTAssertEqual(back.frame(at: 102.1).questions[0].alpha, 1)
    }

    func testTheJoinCardEntersWithTheFlipBoardAndEndsPlain() throws {
        var tl = CardsTimeline()
        tl.setJoin(join, at: 10, reduced: false)
        XCTAssertTrue(tl.frame(at: 10).joins.isEmpty, "it starts invisible")
        let mid = try XCTUnwrap(tl.frame(at: 10.5).joins.first)
        XCTAssertEqual(try XCTUnwrap(mid.entranceMs), 500 - 80, accuracy: 1e-6); XCTAssertEqual(mid.plan?.qr?.total, 1300); XCTAssertEqual(mid.seed, CardMotionRules.seedOf("483920"))
        XCTAssertEqual(mid.w, 0); XCTAssertGreaterThan(mid.dy, -1e-9); XCTAssertEqual(mid.alpha, 1)
        XCTAssertEqual(tl.frame(at: 10.2).joins[0].dy, 12 * (1 - CardCurve.out.apply(0.2 / 0.48)), accuracy: 1e-9, "it rises 12 px as it comes in")
        XCTAssertEqual(tl.frame(at: 10.3).scrim, 0.55)
        // the address comes at qrStart + 1000 ms, over 320 ms
        XCTAssertEqual(tl.frame(at: 11.0).joins[0].addressAlpha, 0)
        XCTAssertGreaterThan(tl.frame(at: 11.2).joins[0].addressAlpha, 0); XCTAssertLessThan(tl.frame(at: 11.2).joins[0].addressAlpha, 1)
        XCTAssertTrue(tl.isAnimating(at: 11.579)); XCTAssertFalse(tl.isAnimating(at: 11.582))
        let end = tl.frame(at: 11.582), j = try XCTUnwrap(end.joins.first)
        XCTAssertFalse(end.moving); XCTAssertNil(j.entranceMs); XCTAssertNil(j.plan)
        XCTAssertEqual([j.alpha, j.dy, j.w, j.addressAlpha], [1, 0, 0, 1])
        // it leaves with a fade and a drop; a new code while it is up is just swapped in
        let other = StageCards.Join(address: join.address, code: "111111", qrPNG: nil)
        tl.setJoin(other, at: 12, reduced: false)
        XCTAssertEqual(tl.frame(at: 12.001).joins[0].card, other); XCTAssertNil(tl.frame(at: 12.001).joins[0].entranceMs); XCTAssertFalse(tl.isAnimating(at: 12.001))
        tl.setJoin(nil, at: 13, reduced: false)
        XCTAssertLessThan(tl.frame(at: 13.1).joins[0].alpha, 1); XCTAssertGreaterThan(tl.frame(at: 13.1).joins[0].dy, 0)
        XCTAssertTrue(tl.frame(at: 13.251).joins.isEmpty); XCTAssertFalse(tl.isAnimating(at: 13.251)); XCTAssertEqual(tl.frame(at: 13.251).scrim, 0, accuracy: 1e-9)
    }

    func testAQuestionAndTheJoinCardGlideToSideBySideAndBack() throws {
        var tl = CardsTimeline()
        tl.setQuestion(qA, at: 20, reduced: false, lineCount: lines3)
        // the join card comes in beside the question: it plays quick; the question glides left, its words dipping
        tl.setJoin(join, at: 21, reduced: false)
        let half = try XCTUnwrap(tl.frame(at: 21.16).questions.first)
        XCTAssertEqual(half.w, 0.5168749999999998, accuracy: 1e-9, "320 ms glide, ease in-out, halfway")
        XCTAssertEqual(CardMotionRules.questionLeft(half.w), 18 + (3 - 18) * 0.5168749999999998, accuracy: 1e-9)
        let early = try XCTUnwrap(tl.frame(at: 21.1).questions.first)
        XCTAssertEqual(early.texts.count, 2, "the old words fade out while the new fade in"); XCTAssertLessThan(early.texts[0].alpha, 1); XCTAssertLessThan(early.texts[1].alpha, 0.5)
        let j = try XCTUnwrap(tl.frame(at: 21.5).joins.first)
        XCTAssertEqual(j.w, 1); XCTAssertEqual(j.plan?.qr?.total, 845); XCTAssertEqual(try XCTUnwrap(j.entranceMs), 500 - 52, accuracy: 1e-6)
        XCTAssertTrue(tl.isAnimating(at: 21.027)); XCTAssertFalse(tl.isAnimating(at: 22.03))
        let side = tl.frame(at: 22.03)
        XCTAssertEqual(side.scrim, 0.32); XCTAssertEqual(side.questions[0].w, 1); XCTAssertEqual(side.joins[0].w, 1); XCTAssertEqual(side.questions[0].texts.count, 1); XCTAssertEqual(side.questions[0].texts[0].alpha, 1)
        // the join card goes: the question glides back to the middle, the picture dims a little more
        tl.setJoin(nil, at: 23, reduced: false)
        XCTAssertEqual(tl.frame(at: 23.16).questions[0].w, 1 - 0.5168749999999998, accuracy: 1e-9)
        XCTAssertTrue(tl.frame(at: 23.26).joins.isEmpty)
        XCTAssertFalse(tl.isAnimating(at: 23.4))
        XCTAssertEqual(tl.frame(at: 23.4).questions[0].w, 0); XCTAssertEqual(tl.frame(at: 23.4).scrim, 0.55)
        // a glide interrupted halfway turns round from where it is
        tl.setJoin(join, at: 30, reduced: false)
        tl.setJoin(nil, at: 30.16, reduced: false)
        XCTAssertEqual(tl.frame(at: 30.1601).questions[0].w, 0.5168749999999998, accuracy: 1e-3)
        XCTAssertEqual(tl.frame(at: 30.16 + 0.321).questions[0].w, 0, accuracy: 1e-9)
        XCTAssertTrue(tl.frame(at: 30.16 + 0.321).joins.isEmpty)
        XCTAssertFalse(tl.isAnimating(at: 30.16 + 0.321))
    }

    func testTheJoinCardGlidesWhenAQuestionComesAndGoes() throws {
        var tl = CardsTimeline()
        tl.setJoin(join, at: 40, reduced: false)
        tl.setQuestion(qA, at: 42, reduced: false, lineCount: lines3)
        let half = try XCTUnwrap(tl.frame(at: 42.16).joins.first)
        XCTAssertEqual(half.w, 0.5168749999999998, accuracy: 1e-9)
        let r = CardMotionRules.joinRect(w: half.w, size: CGSize(width: 1920, height: 1080))
        XCTAssertGreaterThan(r.minX, CardMotionRules.joinRect(w: 0, size: CGSize(width: 1920, height: 1080)).minX)
        // the question waits 80 ms for the card to start moving
        XCTAssertTrue(tl.frame(at: 42.05).questions.isEmpty)
        XCTAssertFalse(tl.frame(at: 42.15).questions.isEmpty)
        XCTAssertFalse(tl.isAnimating(at: 43.1))
        XCTAssertEqual(tl.frame(at: 43.1).joins[0].w, 1); XCTAssertEqual(tl.frame(at: 43.1).questions[0].w, 1)
        // the question goes: the join card goes back to the middle
        tl.setQuestion(nil, at: 44, reduced: false, lineCount: lines3)
        XCTAssertFalse(tl.isAnimating(at: 44.4)); XCTAssertEqual(tl.frame(at: 44.4).joins[0].w, 0); XCTAssertEqual(tl.frame(at: 44.4).scrim, 0.55)
    }

    func testBothAtOnceSettleSideBySideAndBothGoTogether() {
        var tl = CardsTimeline()
        tl.setJoin(join, at: 50, reduced: false); tl.setQuestion(qA, at: 50, reduced: false, lineCount: lines3)
        XCTAssertFalse(tl.isAnimating(at: 53))
        let both = tl.frame(at: 53)
        XCTAssertEqual([both.questions[0].w, both.joins[0].w, both.scrim], [1, 1, 0.32])
        tl.setQuestion(nil, at: 54, reduced: false, lineCount: lines3); tl.setJoin(nil, at: 54, reduced: false)
        XCTAssertFalse(tl.isAnimating(at: 56)); XCTAssertTrue(tl.frame(at: 56).isEmpty); XCTAssertFalse(tl.isVisible(at: 56))
    }

    func testReducedMotionIsAPlainShortCrossfadeEverywhere() throws {
        var tl = CardsTimeline()
        tl.setQuestion(qA, at: 60, reduced: true, lineCount: lines3)
        let mid = try XCTUnwrap(tl.frame(at: 60.075).questions.first)
        XCTAssertGreaterThan(mid.alpha, 0); XCTAssertLessThan(mid.alpha, 1); XCTAssertEqual([mid.dy, mid.sy, mid.barScale], [0, 1, 1]); XCTAssertTrue(mid.texts[0].lines.isEmpty); XCTAssertEqual(mid.texts[0].nameAlpha, 1)
        XCTAssertFalse(tl.isAnimating(at: 60.151)); XCTAssertEqual(tl.frame(at: 60.151).scrim, 0.55)
        // a switch: the words crossfade (150 ms out, 150 ms in), no height tween, no bar
        tl.setQuestion(qB, at: 61, reduced: true, lineCount: lines3)
        XCTAssertEqual(try XCTUnwrap(tl.frame(at: 61.075).questions.first).barScale, 1)
        let inn = try XCTUnwrap(tl.frame(at: 61.225).questions.first)
        XCTAssertEqual(inn.card, qB); XCTAssertNil(inn.heightFrom); XCTAssertGreaterThan(inn.texts[0].alpha, 0); XCTAssertLessThan(inn.texts[0].alpha, 1)
        XCTAssertFalse(tl.isAnimating(at: 61.301)); XCTAssertEqual(tl.frame(at: 61.301).questions[0].texts[0].alpha, 1)
        // the join card: no flip board, no digits, QR whole
        tl.setJoin(join, at: 62, reduced: true)
        let j = try XCTUnwrap(tl.frame(at: 62.075).joins.first)
        XCTAssertNil(j.entranceMs); XCTAssertNil(j.plan); XCTAssertEqual(j.dy, 0); XCTAssertGreaterThan(j.alpha, 0); XCTAssertLessThan(j.alpha, 1)
        // the layout change: the old card fades out where it was while the new one fades in where it goes
        let both = tl.frame(at: 62.075)
        XCTAssertEqual(both.questions.count, 2); XCTAssertEqual(both.questions.map(\.w), [0, 1])
        XCTAssertFalse(tl.isAnimating(at: 62.2)); XCTAssertEqual(tl.frame(at: 62.2).questions.map(\.w), [1]); XCTAssertEqual(tl.frame(at: 62.2).scrim, 0.32)
        tl.setJoin(nil, at: 63, reduced: true)
        XCTAssertEqual(tl.frame(at: 63.075).questions.map(\.w), [1, 0])
        XCTAssertFalse(tl.isAnimating(at: 63.2)); XCTAssertEqual(tl.frame(at: 63.2).questions.map(\.w), [0])
        tl.setQuestion(nil, at: 64, reduced: true, lineCount: lines3)
        XCTAssertEqual(tl.frame(at: 64.2).questions.count, 0); XCTAssertFalse(tl.isAnimating(at: 64.2))
    }

    func testStartingToDrawCardsTheRoomAlreadyHasShowsThemAtRest() {
        var tl = CardsTimeline()
        tl.snap(question: qA, join: join)
        let f = tl.frame(at: 5)
        XCTAssertFalse(f.moving); XCTAssertFalse(tl.isAnimating(at: 5)); XCTAssertEqual(f.questions.count, 1); XCTAssertEqual(f.joins.count, 1)
        XCTAssertEqual([f.questions[0].w, f.joins[0].w, f.scrim, f.questions[0].alpha, f.joins[0].alpha], [1, 1, 0.32, 1, 1])
        tl.snap(question: nil, join: nil); XCTAssertTrue(tl.frame(at: 6).isEmpty)
        tl.snap(question: qA, join: nil); XCTAssertEqual(tl.frame(at: 6).scrim, 0.55)
    }
}
