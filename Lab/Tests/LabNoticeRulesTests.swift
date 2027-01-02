import XCTest

/// How long a notice stays, on a clock the test moves.
final class LabNoticeRulesTests: XCTestCase {
    func testNewsGoesAfterSixSecondsAndWaitsUnderThePointer() {
        var b = LabNoticeBoard()
        b.say("Lab-01: screen back", device: "a", now: 100)
        b.tick(now: 104) { _ in true }
        b.hovered = true
        b.tick(now: 200) { _ in true }
        XCTAssertEqual(b.text, "Lab-01: screen back")
        b.hovered = false
        b.tick(now: 201) { _ in true }
        XCTAssertNotNil(b.text, "the time under the pointer does not count")
        b.tick(now: 202.1) { _ in true }
        XCTAssertNil(b.text)
    }

    func testWhatStillHoldsStaysAndComesBackAfterNews() {
        var b = LabNoticeBoard()
        var disk = true
        b.say("Disk is low.", hold: .disk, now: 0)
        b.say("Saved.", now: 1)
        XCTAssertEqual(b.text, "Saved.")
        b.tick(now: 100) { _ in disk }
        XCTAssertEqual(b.text, "Disk is low.")
        disk = false
        b.tick(now: 101) { _ in disk }
        XCTAssertNil(b.text)
    }

    func testCloseTakesWhatIsShownOnly() {
        var b = LabNoticeBoard()
        b.say("held", hold: .silent(device: "a"), now: 0)
        b.say("news", now: 0)
        b.close()
        XCTAssertEqual(b.text, "held")
        b.close()
        XCTAssertNil(b.text)
    }

    func testALaptopsNoticesGoWithItsSession() {
        var b = LabNoticeBoard()
        b.say("resuming a", hold: .resuming(device: "a", source: "screen"), now: 0)
        b.say("silent b", hold: .silent(device: "b"), now: 0)
        b.say("news a", device: "a", now: 0)
        b.sessionEnded("a")
        XCTAssertEqual(b.text, "silent b")
        b.sessionEnded("b")
        XCTAssertNil(b.text)
    }

    func testAnOldNetworkNoticeIsNotShown() {
        XCTAssertTrue(LabLateNotice.shows(age: 60, sinceConnect: 0))
        XCTAssertFalse(LabLateNotice.shows(age: 61, sinceConnect: 500))
        XCTAssertFalse(LabLateNotice.shows(age: nil, sinceConnect: 2))
        XCTAssertTrue(LabLateNotice.shows(age: nil, sinceConnect: 4))
        XCTAssertEqual(LabLateNotice.logMs(age: 90, nowMs: 100_000), 10_000)
        XCTAssertNil(LabLateNotice.logMs(age: 90, nowMs: 30_000))
        XCTAssertEqual(LabLateNotice.logMs(age: nil, nowMs: 30_000), 30_000)
        XCTAssertEqual(LabLateNotice.logMs(age: 5, nowMs: 30_000), 30_000)
    }

    func testALaptopLowOnDiskIsNamedAsOnTheWebsite() {
        XCTAssertEqual(LabLaptopDisk.words("Lab-01", freeBytes: 8_400_000_000), "Lab-01 has 8 GB left.")
        XCTAssertEqual(LabLaptopDisk.words("Lab-01", freeBytes: 500_000_000), "Lab-01 has under 1 GB left.")
        XCTAssertNil(LabLaptopDisk.words("Lab-01", freeBytes: 10_000_000_001))
        XCTAssertNil(LabLaptopDisk.words("Lab-01", freeBytes: nil))
    }

    func testLowDiskSaysWhoseDisk() {
        XCTAssertEqual(LabStorageRules.lowSentence(freeBytes: 7_900_000_000), "This Mac is low on space: 7 GB left. The recording is saved here.")
        XCTAssertEqual(LabStorageRules.lowSentence(freeBytes: nil), "This Mac is low on space. The recording is saved here.")
        XCTAssertTrue(LabStorageRules.noSpaceToRecordSentence.contains("this Mac"))
        XCTAssertTrue(LabStorageRules.stoppedForDiskSentence.contains("this Mac"))
        XCTAssertTrue(LabStorageRules.line(freeBytes: 50_000_000_000, devices: 1).text.hasSuffix("on this Mac"))
    }
}
