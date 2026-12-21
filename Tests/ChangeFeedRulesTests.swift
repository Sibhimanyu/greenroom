import XCTest

final class ChangeFeedRulesTests: XCTestCase {
    typealias R = ChangeFeedRules
    private let snap = #"{"epoch":"e1","topics":{"sessions":100,"trash":100,"plans":100,"connections":100,"devices":100,"future":5}}"#

    func testDecodesTheSnapshotAndIgnoresUnknownTopics() {
        let s = R.decodeSnapshot(Data(snap.utf8))
        XCTAssertEqual(s?.epoch, "e1")
        XCTAssertEqual(s?.versions.count, 5)
        XCTAssertEqual(s?.versions[.plans], 100)
        XCTAssertNil(R.decodeSnapshot(Data("{}".utf8)))
        XCTAssertNil(R.decodeSnapshot(Data(#"{"epoch":"","topics":{}}"#.utf8)))
    }

    func testDecodesSSEEvents() {
        XCTAssertEqual(R.decode(name: "change", data: #"{"topic":"sessions","v":105,"ids":["a","b"]}"#), .change(.init(topic: .sessions, v: 105, ids: ["a", "b"])))
        XCTAssertEqual(R.decode(name: "change", data: #"{"topic":"plans","v":7}"#), .change(.init(topic: .plans, v: 7, ids: nil)))
        XCTAssertNotNil(R.decode(name: "v", data: snap))
        XCTAssertNil(R.decode(name: "change", data: #"{"topic":"nope","v":1}"#))
        XCTAssertNil(R.decode(name: "message", data: "hi"))
    }

    func testTheFirstSnapshotReadsEverything() {
        var seen = R.Seen()
        XCTAssertEqual(R.apply(R.decodeSnapshot(Data(snap.utf8))!, to: &seen), Set(R.Topic.allCases))
    }

    func testANewEpochReadsEverythingAgain() {
        var seen = R.Seen()
        _ = R.apply(R.decodeSnapshot(Data(snap.utf8))!, to: &seen)
        let restarted = R.decodeSnapshot(Data(snap.replacingOccurrences(of: "e1", with: "e2").utf8))!
        XCTAssertEqual(R.apply(restarted, to: &seen), Set(R.Topic.allCases))
    }

    func testTheSameEpochReadsOnlyWhatMoved() {
        var seen = R.Seen()
        _ = R.apply(R.decodeSnapshot(Data(snap.utf8))!, to: &seen)
        XCTAssertEqual(R.apply(R.decodeSnapshot(Data(snap.utf8))!, to: &seen), [])
        let moved = R.decodeSnapshot(Data(snap.replacingOccurrences(of: #""plans":100"#, with: #""plans":101"#).utf8))!
        XCTAssertEqual(R.apply(moved, to: &seen), [.plans])
    }

    func testAChangeWithTheVersionAlreadySeenIsNothing() {
        var seen = R.Seen()
        _ = R.apply(R.decodeSnapshot(Data(snap.utf8))!, to: &seen)
        XCTAssertEqual(R.apply(.init(topic: .trash, v: 100, ids: nil), to: &seen), [])
        XCTAssertEqual(R.apply(.init(topic: .trash, v: 101, ids: nil), to: &seen), [.trash])
        XCTAssertEqual(R.apply(.init(topic: .trash, v: 101, ids: nil), to: &seen), [])
    }

    func testWhichTopicRunsWhichRefetchers() {
        XCTAssertEqual(R.refetchers(for: .sessions), [.library, .sharedWithMe])
        XCTAssertEqual(R.refetchers(for: .trash), [.trash])
        XCTAssertEqual(R.refetchers(for: .plans), [.plans])
        XCTAssertEqual(R.refetchers(for: .connections), [.connections, .shareConnection, .youtube])
        XCTAssertEqual(R.refetchers(for: .devices), [.devices])
        XCTAssertEqual(R.refetchers(for: [.trash, .sessions, .sessions as R.Topic]), [.library, .sharedWithMe, .trash])
        XCTAssertEqual(Set(R.refetchers(for: Set(R.Topic.allCases))), Set(R.Refetcher.allCases))
    }

    func testBackoffDoublesToAMinuteAndAHealthyCloseReconnectsAtOnce() {
        XCTAssertEqual(R.backoff(attempt: 0), 1)
        XCTAssertEqual(R.backoff(attempt: 3), 8)
        XCTAssertEqual(R.backoff(attempt: 20), 60)
        XCTAssertEqual(R.backoff(attempt: 5, openFor: 900), 0)
    }
}
