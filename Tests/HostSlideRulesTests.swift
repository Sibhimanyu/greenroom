import XCTest

final class HostSlideRulesTests: XCTestCase {
    typealias R = HostSlideRules

    func testSizeNeverUpscalesAndKeepsTheShapeAtTheLongSide() {
        XCTAssertTrue(R.scaledSize(width: 1280, height: 720) == (1280, 720))
        XCTAssertTrue(R.scaledSize(width: 1920, height: 1080) == (1920, 1080))
        XCTAssertTrue(R.scaledSize(width: 3840, height: 2160) == (1920, 1080))
        XCTAssertTrue(R.scaledSize(width: 1080, height: 4000) == (518, 1920))   // portrait: the long side is the height
        XCTAssertTrue(R.scaledSize(width: 0, height: 0) == (1, 1))
        XCTAssertTrue(R.scaledSize(width: 100_000, height: 1) == (1920, 1))
    }

    func testChunksCoverEveryByteOnceInOrder() {
        XCTAssertEqual(R.chunkRanges(count: 0), [])
        XCTAssertEqual(R.chunkRanges(count: 10), [0..<10])
        XCTAssertEqual(R.chunkRanges(count: R.chunkSize), [0..<R.chunkSize])
        XCTAssertEqual(R.chunkRanges(count: R.chunkSize + 1), [0..<R.chunkSize, R.chunkSize..<(R.chunkSize + 1)])
        let big = 1_000_003, ranges = R.chunkRanges(count: big)
        XCTAssertEqual(ranges.reduce(0) { $0 + $1.count }, big)
        XCTAssertEqual(ranges.first?.lowerBound, 0); XCTAssertEqual(ranges.last?.upperBound, big)
        for (a, b) in zip(ranges, ranges.dropFirst()) { XCTAssertEqual(a.upperBound, b.lowerBound) }
    }

    func testIDsAreOnlyWhatThePageAccepts() {
        XCTAssertTrue(R.isWireID("3F2A9C1E-0B7D-4E55-9A41-6D2F8B1C7E90"))
        XCTAssertTrue(R.isWireID("a_b-1"))
        for bad in ["", "a b", "a\"b", "<x>", String(repeating: "a", count: 65), "é"] { XCTAssertFalse(R.isWireID(bad), bad) }
    }

    func testTheWordsAreJSONThePageReads() throws {
        let show = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(R.showMessage(id: "abc-1").utf8)) as? [String: Any])
        XCTAssertEqual(show["type"] as? String, "hostslide"); XCTAssertEqual(show["id"] as? String, "abc-1")
        let off = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(R.showMessage(id: nil).utf8)) as? [String: Any])
        XCTAssertEqual(off["type"] as? String, "hostslide"); XCTAssertTrue(off["id"] is NSNull)
        let data = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(R.dataMessage(id: "abc-1", mime: "image/jpeg", size: 42).utf8)) as? [String: Any])
        XCTAssertEqual(data["type"] as? String, "hostslideData"); XCTAssertEqual(data["mime"] as? String, "image/jpeg"); XCTAssertEqual(data["size"] as? Int, 42)
    }

    func testWhatThePageSaysIsReadStrictlyAndTheRestIgnored() {
        XCTAssertEqual(R.parse(#"{"type":"features","hostSlide":true}"#), .features)
        XCTAssertEqual(R.parse(#"{"type":"features","hostSlide":false}"#), .other)
        XCTAssertEqual(R.parse(#"{"type":"features"}"#), .other)
        XCTAssertEqual(R.parse(#"{"type":"hostslideNeed","id":"abc"}"#), .need("abc"))
        XCTAssertEqual(R.parse(#"{"type":"hostslideNeed","id":"a b"}"#), .other)
        XCTAssertEqual(R.parse(#"{"type":"hostslideNeed","id":7}"#), .other)
        XCTAssertEqual(R.parse(#"{"type":"goto","slide":2}"#), .other)
        XCTAssertEqual(R.parse("nonsense"), .other)
    }

    func testAnOldPageIsNeverSentASlide() {
        var link = R.Link()
        XCTAssertNil(link.slideChanged(to: "a"))
        XCTAssertNil(link.slideChanged(to: nil))
        XCTAssertFalse(link.shouldSendPicture(for: "a", current: "a"))
    }

    func testANewConnectionIsToldTheCurrentSlideAndOnlyChangesAfter() {
        var link = R.Link()
        XCTAssertEqual(link.pageCanShow(current: "a"), .show("a"))
        XCTAssertNil(link.slideChanged(to: "a"))                 // the same slide: nothing again
        XCTAssertEqual(link.slideChanged(to: "b"), .show("b"))   // rapid clicks: each change is one word, the last one wins
        XCTAssertEqual(link.slideChanged(to: "c"), .show("c"))
        XCTAssertEqual(link.slideChanged(to: nil), .clear)
        XCTAssertNil(link.slideChanged(to: nil))
        // a reconnect or a reload is a new Link: the state is said again
        var again = R.Link()
        XCTAssertEqual(again.pageCanShow(current: "c"), .show("c"))
        var quiet = R.Link()
        XCTAssertNil(quiet.pageCanShow(current: nil))            // nothing on air: nothing to say
    }

    func testAPictureIsSentOnlyIfItIsStillTheOneOnAir() {
        var link = R.Link(); _ = link.pageCanShow(current: "a")
        XCTAssertTrue(link.shouldSendPicture(for: "a", current: "a"))
        XCTAssertFalse(link.shouldSendPicture(for: "a", current: "b"))   // clicked on since: the old one is not sent
        XCTAssertFalse(link.shouldSendPicture(for: "a", current: nil))
    }

    func testThePresentersVideoIsNotTrustedWhileTheSlideIsUpAndForAMomentAfter() {
        XCTAssertTrue(R.ignoresPresenterVideo(ownSlideOnAir: true, pageShowsSlide: true, clearedAgo: nil))
        XCTAssertTrue(R.ignoresPresenterVideo(ownSlideOnAir: false, pageShowsSlide: true, clearedAgo: 0.1))
        XCTAssertFalse(R.ignoresPresenterVideo(ownSlideOnAir: false, pageShowsSlide: true, clearedAgo: R.settle))
        XCTAssertFalse(R.ignoresPresenterVideo(ownSlideOnAir: false, pageShowsSlide: true, clearedAgo: nil))
        // an older page never has the slide in its capture: its frames are as always
        XCTAssertFalse(R.ignoresPresenterVideo(ownSlideOnAir: true, pageShowsSlide: false, clearedAgo: nil))
        XCTAssertFalse(R.ignoresPresenterVideo(ownSlideOnAir: false, pageShowsSlide: false, clearedAgo: 0.1))
    }
}
