import XCTest

final class LabDigitBoxRulesTests: XCTestCase {
    func testTypingMovesAlongOneBoxAtATime() {
        var text = ""
        var previous = ""
        var actives: [Int] = []
        for ch in "48291" {
            previous = text
            text += String(ch)
            let s = LabDigitBoxRules.apply(typed: text, previous: previous)
            XCTAssertFalse(s.submits)
            actives.append(s.active)
        }
        XCTAssertEqual(actives, [1, 2, 3, 4, 5])
    }

    func testTheSixthDigitSubmitsOnce() {
        let s = LabDigitBoxRules.apply(typed: "482913", previous: "48291")
        XCTAssertEqual(s.digits, "482913")
        XCTAssertTrue(s.submits)
        XCTAssertEqual(s.active, 5, "the last box stays active while all six are filled")
        XCTAssertFalse(LabDigitBoxRules.apply(typed: "482913", previous: "482913").submits, "no second submit for the same code")
    }

    func testPasteFillsAllSixAndSubmits() {
        let s = LabDigitBoxRules.apply(typed: "482 913", previous: "")
        XCTAssertEqual(s.digits, "482913")
        XCTAssertTrue(s.submits)
        // Extra digits and letters are dropped.
        XCTAssertEqual(LabDigitBoxRules.apply(typed: "12-34-56-78", previous: "").digits, "123456")
        XCTAssertEqual(LabDigitBoxRules.apply(typed: "a1b2", previous: "").digits, "12")
    }

    func testDeleteGoesBackAndDoesNotSubmit() {
        let s = LabDigitBoxRules.apply(typed: "4829", previous: "48291")
        XCTAssertEqual(s.active, 4)
        XCTAssertFalse(s.submits)
        XCTAssertEqual(LabDigitBoxRules.apply(typed: "", previous: "4").active, 0)
    }

    func testSlotsAndGrouping() {
        XCTAssertEqual(LabDigitBoxRules.slots("48"), ["4", "8", "", "", "", ""])
        XCTAssertEqual(LabDigitBoxRules.slots("").count, 6)
        XCTAssertEqual((0..<6).filter(LabDigitBoxRules.hasGap(before:)), [3])
        XCTAssertEqual(LabDigitBoxRules.spoken("482"), "3 of 6 digits: 4, 8, 2")
        XCTAssertTrue(LabDigitBoxRules.spoken("").contains("6 needed"))
    }

    func testTheLineUnderTheBoxesChanges() {
        XCTAssertEqual(LabPairLineRules.countdown(secondsLeft: 292), "4:52")
        XCTAssertEqual(LabPairLineRules.countdown(secondsLeft: 61), "1:01")
        XCTAssertEqual(LabPairLineRules.countdown(secondsLeft: -3), "0:00")
        let waiting = LabPairLineRules.line(deviceName: "Ana", secondsLeft: 292, message: nil, closed: nil)
        XCTAssertEqual(waiting.tone, .normal)
        XCTAssertTrue(waiting.text.contains("4:52"))
        let wrong = LabPairLineRules.line(deviceName: "Ana", secondsLeft: 200, message: "That code did not match. 2 tries left.", closed: nil)
        XCTAssertEqual(wrong.tone, .amber)
        XCTAssertTrue(wrong.text.contains("2 tries left"))
        let closed = LabPairLineRules.line(deviceName: "Ana", secondsLeft: 200, message: "x", closed: .triesUsedUp)
        XCTAssertEqual(closed.tone, .amber)
        XCTAssertEqual(closed.text, "Pairing closed after 3 tries. Press Pair to start again.")
        XCTAssertTrue(LabPairLineRules.line(deviceName: "Ana", secondsLeft: 200, message: nil, closed: .expired).text.contains("expired"))
        XCTAssertEqual(LabPairLineRules.line(deviceName: "Ana", secondsLeft: 0, message: nil, closed: nil).tone, .amber)
        XCTAssertEqual(LabPairLineRules.line(deviceName: "Ana", secondsLeft: nil, message: nil, closed: nil).tone, .normal)
        XCTAssertEqual(LabPairLineRules.noDisplayCommand, "sudo grlab pair")
        XCTAssertTrue(LabPairLineRules.title(deviceName: "Ana\u{2019}s MacBook", onScreen: true).hasPrefix("Type the code shown on"))
    }
}
