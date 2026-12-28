import XCTest

final class LabClickRulesTests: XCTestCase {
    private let page = LabTestPage.grid(1)

    /// A click at 2000 ms at (240, 135) of the grid; a picture every 66 ms to 5000. True when it was called unanswered.
    private func unanswered(moves: [(t: Int, x: Int, y: Int)] = [], until: Int = 5000, _ grid: (Int) -> LabLumaGrid) -> Bool {
        var track = LabPointerTrack()
        for m in moves { track.t.append(m.t); track.x.append(Double(m.x) / 480); track.y.append(Double(m.y) / 270) }
        track.clicks = [LabPointerClick(t: 2000, x: 0.5, y: 0.5, button: "left")]
        var watcher = LabClickWatcher(pointer: track)
        for t in stride(from: 0, to: until, by: 66) { watcher.add(grid(t), atMs: t) }
        return watcher.finish() == [2000]
    }

    private func mark(_ xs: Range<Int>, _ ys: Range<Int>, _ value: UInt8 = 0) -> LabLumaGrid { LabTestPage.fill(page, xs, ys, value) }

    func testNothingChangingIsUnansweredAndAnySmallChangeInTimeAnswers() {
        XCTAssertTrue(unanswered { _ in page })
        XCTAssertFalse(unanswered { t in t > 2400 ? mark(350..<356, 200..<206) : page }, "a checkbox across the screen")
        XCTAssertFalse(unanswered { t in t > 3300 ? mark(100..<400, 30..<260) : page }, "a slow page")
        XCTAssertTrue(unanswered { t in t > 3800 ? mark(100..<400, 30..<260) : page }, "too late")
    }

    func testSprinkledNoiseIsNoAnswer() {
        XCTAssertTrue(unanswered { t in
            guard t > 2200 else { return page }
            var g = page
            for i in 0..<12 { g.pixels[(40 + i * 17) * 480 + 100 + i * 29] = 0 }
            return g
        })
    }

    func testThePointerMovingAwayIsNoAnswer() {
        let moves = [(t: 500, x: 100, y: 50), (t: 1000, x: 240, y: 135), (t: 2100, x: 270, y: 150), (t: 2200, x: 330, y: 180), (t: 2300, x: 390, y: 210)]
        XCTAssertTrue(unanswered(moves: moves) { t in
            // Where the pointer is in the picture, between the logged positions too.
            let x = t < 2040 ? 240 : min(390, 240 + (t - 2040) / 2), y = 135 + (x - 240) / 2
            return mark(x..<(x + 5), y..<(y + 7))
        })
    }

    func testAChangeUnderAPointerThatRestsStillCounts() {
        // The log left out the last step of the approach; the pointer is at the click in both pictures.
        let moves = [(t: 1000, x: 228, y: 128)]
        XCTAssertFalse(unanswered(moves: moves) { t in
            let box = LabTestPage.fill(page, 241..<246, 132..<137, t > 2200 ? 0 : 250)
            return LabTestPage.fill(box, 240..<242, 135..<142, 20)
        })
    }

    func testWhatMovesByItselfIsNoAnswerButAClickOnItCannotBeJudged() {
        func video(_ x: Range<Int>, _ y: Range<Int>) -> (Int) -> LabLumaGrid {
            { t in
                let at = x.lowerBound + (t / 5) % max(1, x.count - 30)
                return LabTestPage.fill(LabTestPage.fill(self.page, x, y, 60), at..<(at + 30), y, 200)
            }
        }
        XCTAssertTrue(unanswered(video(330..<440, 180..<250)), "the video far from the click goes on")
        XCTAssertFalse(unanswered(video(200..<300, 100..<170)), "a click on the video: unsure")
        XCTAssertTrue(unanswered { t in mark(400..<401, 40..<46, (t / 500) % 2 == 0 ? 0 : 250) }, "a caret elsewhere")
    }

    func testAHoverThatChangedOnceBeforeTheClickDoesNotHideADeadButton() {
        XCTAssertTrue(unanswered { t in t > 900 ? mark(220..<260, 128..<142, 190) : page })
    }

    func testWhenItCannotBeToldTheClickCountsAsAnswered() {
        XCTAssertFalse(unanswered(until: 2900) { _ in page }, "the take ended")
        XCTAssertFalse(unanswered { t in t > 500 && t < 2000 ? LabTestPage.grid(1, scroll: t / 20) : page }, "it was scrolling")
        var watcher = LabClickWatcher(pointer: LabPointerTrack(clicks: [LabPointerClick(t: 0, x: 0.5, y: 0.5, button: "left")]))
        for t in stride(from: 0, to: 3000, by: 66) { watcher.add(page, atMs: t) }
        XCTAssertEqual(watcher.finish(), [], "nothing before it to compare with")
    }

    func testPicturesAreWantedOftenOnlyAroundClicks() {
        XCTAssertTrue(LabClickWatcher.isNearClick(8500, clicks: [10_000]))
        XCTAssertTrue(LabClickWatcher.isNearClick(11_500, clicks: [10_000]))
        XCTAssertFalse(LabClickWatcher.isNearClick(7000, clicks: [10_000]))
        XCTAssertFalse(LabClickWatcher.isNearClick(12_000, clicks: [10_000]))
        XCTAssertFalse(LabClickWatcher.isNearClick(100, clicks: []))
    }
}
