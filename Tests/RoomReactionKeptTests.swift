import XCTest

/// Day 28: every reaction of a take kept, what of it is shown, the totals made to agree, and what leaves this Mac.
final class RoomReactionKeptTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func entry(_ glyph: String, at seconds: Double = 0, sender: String = "", source: String? = "page",
                       count: Int? = nil, hand: String? = nil, paused: Bool? = nil) -> ReactionLogEntry {
        ReactionLogEntry(id: UUID().uuidString, sender: sender, glyph: glyph, time: start.addingTimeInterval(seconds),
                         positionMs: Int(seconds * 1000), count: count, source: source, hand: hand, paused: paused)
    }

    private func total(_ second: Int64, _ counts: [String: Int]) -> ReactionLogRules.Total {
        .init(t: 1_000_000_000 + second * 1000, counts: counts)
    }

    func testAnOldFileReadsAsBeforeAndAnEverydayEntryGainsNothing() throws {
        let old = #"[{"glyph":"👏","id":"a","positionMs":5,"sender":"Maya","time":"2026-12-01T10:00:00Z"}]"#
        let list = try XCTUnwrap(ReactionLogStore.decodeList(Data(old.utf8)))
        XCTAssertEqual(list[0].number, 1)
        XCTAssertNil(list[0].source)
        let written = try XCTUnwrap(ReactionLogStore.jsonLine(list[0]))
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: written) as? [String: Any]).keys.sorted()
        XCTAssertEqual(keys, ["glyph", "id", "positionMs", "sender", "time"])
        XCTAssertNil(ReactionLogRules.forSharing(list), "an everyday file goes as it is")
    }

    func testHandsAndPausesAreKeptButNotDrawnAndBatchesAreNotTimelineRows() {
        let all = [entry("👏", sender: "Maya", source: "call"), entry("👏", count: 30),
                   entry("✋", sender: "Omar", source: "call", hand: "up"), entry("🎉", paused: true)]
        XCTAssertEqual(ReactionLogRules.drawn(all).map(\.number), [1, 30])
        XCTAssertEqual(ReactionLogRules.listed(all).map(\.sender), ["Maya"])
        let rows = SessionTimelineRules.merge(reactions: all)
        XCTAssertEqual(rows.filter { $0.kind == .reaction }.count, 1)
    }

    func testCountsPerStepForAGraph() {
        let all = [entry("👏", at: 1), entry("👏", at: 4, count: 3), entry("✋", at: 5, hand: "up"),
                   entry("🎉", at: 25), entry("❤️", at: 26, paused: true)]
        XCTAssertEqual(ReactionLogRules.counts(all, stepMs: 10_000),
                       [.init(startMs: 0, counts: ["👏": 4]), .init(startMs: 10_000, counts: [:]),
                        .init(startMs: 20_000, counts: ["🎉": 1])])
        XCTAssertEqual(ReactionLogRules.counts([], stepMs: 10_000), [])
    }

    func testWhatTheLiveWayMissedIsAddedOnceAndTheTotalsAgree() {
        var entries = [entry("👏", at: 2, count: 2), entry("👏", at: 12)]
        let buckets = [total(0, ["👏": 2]), total(10, ["👏": 9, "🎉": 1])]
        let missing = ReactionLogRules.missing(entries, buckets: buckets)
        XCTAssertEqual(missing.map(\.count), [1, 8])
        XCTAssertEqual(missing.map(\.glyph), ["🎉", "👏"])
        entries += missing.map { entry($0.glyph, at: 11, count: $0.count) }
        XCTAssertTrue(ReactionLogRules.missing(entries, buckets: buckets).isEmpty, "never twice")
    }

    func testATapThatArrivedJustIntoTheNextBucketIsNotAddedAgain() {
        XCTAssertTrue(ReactionLogRules.missing([entry("👏", at: 10.5)], buckets: [total(0, ["👏": 1])]).isEmpty)
    }

    func testACallReactionDoesNotStandInForATap() {
        let call = [entry("👏", at: 1, sender: "Maya", source: "call")]
        XCTAssertEqual(ReactionLogRules.missing(call, buckets: [total(0, ["👏": 1])]).map(\.count), [1])
    }

    func testABucketBelongsToOneTake() {
        let buckets = [total(-30, ["👏": 1]), total(0, ["👏": 1]), total(10, ["👏": 1]), total(60, ["👏": 1])]
        let first = ReactionLogRules.buckets(buckets, from: start.addingTimeInterval(3), to: start.addingTimeInterval(14), used: [])
        XCTAssertEqual(first.map(\.t), [1_000_000_000, 1_000_010_000])
        let second = ReactionLogRules.buckets(buckets, from: start.addingTimeInterval(15), to: start.addingTimeInterval(30),
                                              used: Set(first.map(\.t)))
        XCTAssertTrue(second.isEmpty)
    }

    func testNoNameAndNoHandLeavesThisMac() throws {
        let all = [entry("👏", sender: "Maya", source: "call"), entry("✋", sender: "Omar", source: "call", hand: "up"),
                   entry("🎉", count: 4)]
        let shared = try XCTUnwrap(ReactionLogRules.forSharing(all))
        XCTAssertEqual(shared.map(\.sender), ["", ""])
        XCTAssertEqual(shared.map(\.number), [1, 4])
    }

    func testWhatGoesWithAnUploadIsCountsOnlyInPartsOfAHundred() throws {
        let all = [entry("👏", at: 3, sender: "Maya", source: "call"), entry("✋", at: 4, sender: "Omar", hand: "up")]
            + (1...120).map { entry("🎉", at: Double($0 * 10)) }
        let bodies = ReactionLogRules.graphBodies(all, takeNo: 2, rev: 7)
        XCTAssertEqual(bodies.count, 2)
        let first = try XCTUnwrap(JSONSerialization.jsonObject(with: bodies[0]) as? [String: Any])
        XCTAssertEqual(first["kind"] as? String, "reactsum")
        XCTAssertEqual(first["take_no"] as? Int, 2)
        XCTAssertEqual(first["at"] as? Int64, 1_000_000_000)
        let text = bodies.map { String(decoding: $0, as: UTF8.self) }.joined()
        XCTAssertFalse(text.contains("Maya") || text.contains("Omar") || text.contains("✋"))
        XCTAssertTrue(ReactionLogRules.graphBodies([], takeNo: 1, rev: 7).isEmpty)
    }
}
