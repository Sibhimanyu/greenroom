import XCTest

/// docs/specs/time-maps.md TM1 to TM8. The owner's example: a question at 5 s; the first 2 s cut puts it at 3 s, a 3 s cut at 2 s.
final class TimeMapRulesTests: XCTestCase {
    private func segment(_ name: String, _ file: Double, _ lo: Double? = nil, _ hi: Double? = nil) -> EditSegment {
        EditSegment(id: UUID(), url: URL(fileURLWithPath: "/tmp/\(name)"), fileDuration: file, srcStart: lo ?? 0, srcEnd: hi ?? file)
    }

    private func map(_ segments: [EditSegment], cuts: [(start: Double, end: Double)] = [], speed: [EditSpeedSpan] = [],
                     sources: [TimeMapSource]) -> TimeMap {
        TimeMapRules.make(timeline: EditSequence(segments: segments).timeline(cuts: cuts, speed: speed), sources: sources)
    }

    private let take1 = [TimeMapSource.take(1, name: "Take 1.mp4")]

    func testCutStartMovesAQuestionAtFiveSecondsToThree() {
        let m = map([segment("Take 1.mp4", 90)], cuts: [(0, 2)], sources: take1)
        XCTAssertEqual(TimeMapRules.outSeconds(m, takeNo: 1, ms: 5000)!, 3, accuracy: 1e-9)
        XCTAssertEqual(m.length, 88, accuracy: 1e-9)
        XCTAssertNil(TimeMapRules.outSeconds(m, takeNo: 1, ms: 1000), "a moment in the cut part has no place")
    }

    func testThreeSecondCutMovesItToTwo() {
        let m = map([segment("Take 1.mp4", 90)], cuts: [(0, 3)], sources: take1)
        XCTAssertEqual(TimeMapRules.outSeconds(m, takeNo: 1, ms: 5000)!, 2, accuracy: 1e-9)
        XCTAssertEqual(TimeMapRules.outSeconds(m, takeNo: 1, ms: 3000)!, 0, accuracy: 1e-9)
    }

    func testCutInTheMiddle() {
        let m = map([segment("Take 1.mp4", 90)], cuts: [(20, 30)], sources: take1)
        XCTAssertEqual(m.segs.count, 2)
        XCTAssertEqual(TimeMapRules.outSeconds(m, takeNo: 1, ms: 10_000)!, 10, accuracy: 1e-9)
        XCTAssertNil(TimeMapRules.outSeconds(m, takeNo: 1, ms: 25_000), "the cut-out moment")
        XCTAssertEqual(TimeMapRules.outSeconds(m, takeNo: 1, ms: 40_000)!, 30, accuracy: 1e-9)
        let back = TimeMapRules.takeMoment(m, atOut: 30)
        XCTAssertEqual(back?.takeNo, 1); XCTAssertEqual(back?.ms, 40_000)
    }

    func testSpeedSplitsSegmentsAndShortensThem() {
        // 10 to 50 s of the take plays twice as fast.
        let m = map([segment("Take 1.mp4", 90)], speed: [EditSpeedSpan(start: 10, end: 50, factor: 2)], sources: take1)
        XCTAssertEqual(m.segs.count, 3)
        XCTAssertEqual(m.segs[1].rate, 2)
        XCTAssertEqual(m.length, 70, accuracy: 1e-9)
        XCTAssertEqual(TimeMapRules.outSeconds(m, takeNo: 1, ms: 30_000)!, 20, accuracy: 1e-9)
        XCTAssertEqual(TimeMapRules.outSeconds(m, takeNo: 1, ms: 60_000)!, 40, accuracy: 1e-9)
        XCTAssertEqual(TimeMapRules.takeMoment(m, atOut: 20)?.ms, 30_000)
    }

    func testCutPlusSpeedTogether() {
        // 0 to 4 cut, then 10 to 20 at half speed (slower): the map follows both.
        let m = map([segment("Take 1.mp4", 40)], cuts: [(0, 4)], speed: [EditSpeedSpan(start: 10, end: 20, factor: 0.5)], sources: take1)
        XCTAssertEqual(TimeMapRules.outSeconds(m, takeNo: 1, ms: 8000)!, 4, accuracy: 1e-9)
        XCTAssertEqual(TimeMapRules.outSeconds(m, takeNo: 1, ms: 15_000)!, 6 + 10, accuracy: 1e-9, "half speed doubles the time")
        XCTAssertEqual(TimeMapRules.outSeconds(m, takeNo: 1, ms: 25_000)!, 6 + 20 + 5, accuracy: 1e-9)
    }

    func testInsertedMediaHoldsNoItems() {
        // The take, then a 6 s clip of other media joined after it.
        let m = map([segment("Take 1.mp4", 30), segment("intro.mp4", 6)], sources: [.take(1, name: "Take 1.mp4"), .media("intro.mp4")])
        XCTAssertEqual(m.segs.count, 2)
        XCTAssertTrue(m.segs[1].isMedia)
        XCTAssertEqual(m.segs[1].out, 30, accuracy: 1e-9)
        XCTAssertEqual(m.segs[1].len!, 6, accuracy: 1e-9)
        XCTAssertNil(TimeMapRules.takeMoment(m, atOut: 32), "inside the inserted media")
        XCTAssertEqual(m.length, 36, accuracy: 1e-9)
    }

    func testMultipleTakesKeepTheirNumbers() {
        let m = map([segment("Take 1.mp4", 60), segment("Take 2.mp4", 40)], sources: [.take(1, name: "Take 1.mp4"), .take(2, name: "Take 2.mp4")])
        XCTAssertEqual(TimeMapRules.outSeconds(m, takeNo: 2, ms: 10_000)!, 70, accuracy: 1e-9)
        XCTAssertEqual(TimeMapRules.outSeconds(m, takeNo: 1, ms: 10_000)!, 10, accuracy: 1e-9)
        XCTAssertNil(TimeMapRules.outSeconds(m, takeNo: 3, ms: 1000))
        XCTAssertEqual(TimeMapRules.takeMoment(m, atOut: 70)?.takeNo, 2)
    }

    func testFirstPictureLaterThanTheFileStartShiftsTheClock() {
        // The MP4's first picture is at 0.5 s: take clock 0 is file time 0.5.
        let m = map([segment("Take 1.mp4", 30)], sources: [.take(1, name: "Take 1.mp4", videoStart: 0.5)])
        XCTAssertEqual(m.segs.first?.src, [0, 29_500], "the empty half second is not on the clock")
        XCTAssertEqual(TimeMapRules.outSeconds(m, takeNo: 1, ms: 0)!, 0.5, accuracy: 1e-9, "it is still 0.5 s into the file")
        XCTAssertEqual(TimeMapRules.outSeconds(m, takeNo: 1, ms: 5000)!, 5.5, accuracy: 1e-9)
    }

    func testSectionClipIsOneSegment() {
        let m = TimeMapRules.section(clipStartMs: 18_800, endMs: 52_000, takeNo: 2)!
        XCTAssertEqual(m.length, 33.2, accuracy: 1e-9)
        XCTAssertEqual(TimeMapRules.outSeconds(m, takeNo: 2, ms: 20_000)!, 1.2, accuracy: 1e-9, "the section starts 1.2 s into its clip")
        XCTAssertNil(TimeMapRules.outSeconds(m, takeNo: 2, ms: 10_000))
        XCTAssertNil(TimeMapRules.outSeconds(m, takeNo: 1, ms: 20_000))
        XCTAssertNil(TimeMapRules.section(clipStartMs: 5, endMs: 5))
    }

    func testIdentityAndTheWireShape() throws {
        let id = TimeMapRules.identity(length: 60)!
        XCTAssertEqual(TimeMapRules.outSeconds(id, takeNo: 1, ms: 12_345)!, 12.345, accuracy: 1e-9)
        XCTAssertNil(TimeMapRules.identity(length: 0))
        let data = try XCTUnwrap(TimeMapRules.encode(id))
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["v"] as? Int, 1)
        let seg = try XCTUnwrap((json["segs"] as? [[String: Any]])?.first)
        XCTAssertEqual(seg["takeNo"] as? Int, 1); XCTAssertEqual(seg["src"] as? [Int], [0, 60_000]); XCTAssertNil(seg["media"])
        XCTAssertEqual(TimeMapRules.decode(data), id)
        XCTAssertNil(TimeMapRules.decode(Data("{\"v\":2,\"length\":1,\"segs\":[]}".utf8)))
    }

    func testSidecarNameAndSourcesFromFiles() {
        XCTAssertEqual(TimeMapRules.sidecarURL(forVideo: URL(fileURLWithPath: "/x/Launch cut.mp4")).lastPathComponent, "Launch cut.timemap.json")
        let takes = [URL(fileURLWithPath: "/s/A.mov"), URL(fileURLWithPath: "/s/B.mov")]
        let s = TimeMapRules.sources(files: [takes[1], URL(fileURLWithPath: "/s/Clip 1.mp4")], takes: takes, videoStarts: [0.25])
        XCTAssertEqual(s[0], .take(2, name: "B.mov", videoStart: 0.25))
        XCTAssertNil(s[1].takeNo)
    }

    func testMergingKeepsContiguousStretchesAsOne() {
        // Two takes' worth of pieces split at a segment boundary of the same file would merge; different takes never do.
        let a = TimeMap.Segment(takeNo: 1, take: "T", src: [0, 10_000], media: nil, len: nil, out: 0, rate: 1)
        let b = TimeMap.Segment(takeNo: 1, take: "T", src: [10_000, 20_000], media: nil, len: nil, out: 10, rate: 1)
        let c = TimeMap.Segment(takeNo: 2, take: "U", src: [20_000, 30_000], media: nil, len: nil, out: 20, rate: 1)
        XCTAssertEqual(TimeMapRules.merged([a, b, c]).count, 2)
    }
}
