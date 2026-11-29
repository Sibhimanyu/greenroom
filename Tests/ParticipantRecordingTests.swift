import XCTest

/// Other people recording the meeting (docs/specs/participant-recording.md):
/// the request queue, the set of local recorders and the words.
final class ParticipantRecordingTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_000)

    private func request(_ id: String, user: UInt32, name: String = "Ana", at: TimeInterval = 0) -> RecordRequest {
        RecordRequest(id: id, userID: user, name: name, arrivedAt: t0.addingTimeInterval(at))
    }

    // MARK: Queue

    func testOldestFirstWithAndMore() {
        // Spec: participant-recording R3.1, R3.2
        var q = RecordRequestQueue()
        XCTAssertNil(q.head)
        q.add(request("a", user: 1, name: "Ana"))
        XCTAssertEqual(q.head?.name, "Ana")
        XCTAssertEqual(q.moreCount, 0)
        q.add(request("b", user: 2, name: "Ben"))
        q.add(request("c", user: 3, name: "Cy"))
        XCTAssertEqual(q.head?.name, "Ana")
        XCTAssertEqual(q.moreCount, 2)
        XCTAssertEqual(RecordRequestWords.detail(moreCount: q.moreCount), "and 2 more")
        XCTAssertEqual(RecordRequestWords.detail(moreCount: 1), "and 1 more")
        XCTAssertEqual(RecordRequestWords.detail(moreCount: 0), "They record on their own computer.")
    }

    func testAnsweringShowsTheNext() {
        // Spec: participant-recording R3.3
        var q = RecordRequestQueue()
        q.add(request("a", user: 1, name: "Ana"))
        q.add(request("b", user: 2, name: "Ben"))
        XCTAssertEqual(q.answer("a")?.name, "Ana")
        XCTAssertEqual(q.head?.name, "Ben")
        XCTAssertEqual(q.moreCount, 0)
        XCTAssertNil(q.answer("a"), "answering twice is harmless")
        XCTAssertNotNil(q.answer("b"))
        XCTAssertTrue(q.isEmpty)
    }

    func testAskingAgainReplacesInPlaceAndKeepsTheClock() {
        // Spec: participant-recording R3.4
        var q = RecordRequestQueue()
        q.add(request("a", user: 1, name: "Ana", at: 0))
        q.add(request("b", user: 2, name: "Ben", at: 5))
        let replaced = q.add(request("a2", user: 1, name: "Ana", at: 30))
        XCTAssertEqual(replaced?.id, "a")
        XCTAssertEqual(q.pending.map(\.id), ["a2", "b"])
        XCTAssertEqual(q.pending.first?.arrivedAt, t0, "asking again buys no time")
        XCTAssertEqual(q.moreCount, 1)
    }

    func testSixtySecondsMeansNo() {
        // Spec: participant-recording R4.1, R4.2
        var q = RecordRequestQueue()
        q.add(request("a", user: 1, at: 0))
        q.add(request("b", user: 2, at: 20))
        XCTAssertTrue(q.expire(now: t0.addingTimeInterval(59.9)).isEmpty)
        XCTAssertEqual(q.expire(now: t0.addingTimeInterval(60)).map(\.id), ["a"])
        XCTAssertEqual(q.head?.id, "b")
        // The clock runs from arrival, so one waiting behind the first has 20 s less than a full minute at the front.
        XCTAssertEqual(q.secondsLeft(q.head!, now: t0.addingTimeInterval(60)), 20, accuracy: 0.001)
        XCTAssertEqual(q.expire(now: t0.addingTimeInterval(500)).map(\.id), ["b"])
        XCTAssertTrue(q.isEmpty)
        XCTAssertEqual(q.secondsLeft(request("z", user: 9, at: 0), now: t0.addingTimeInterval(500)), 0)
    }

    func testLeavingAndEndingRemoveRequests() {
        // Spec: participant-recording R4.4, R4.5
        var q = RecordRequestQueue()
        q.add(request("a", user: 1))
        q.add(request("b", user: 2))
        q.add(request("c", user: 3))
        XCTAssertEqual(q.drop(users: [2, 99]).map(\.id), ["b"])
        XCTAssertEqual(q.pending.map(\.id), ["a", "c"])
        XCTAssertEqual(q.clear().map(\.id), ["a", "c"])
        XCTAssertTrue(q.isEmpty)
        XCTAssertTrue(q.clear().isEmpty)
    }

    func testWords() {
        // Spec: participant-recording R2.1, R2.3
        XCTAssertEqual(RecordRequestWords.title(name: "Ana Ruiz"), "Ana Ruiz asks to record the meeting on their computer.")
        XCTAssertEqual(RecordRequestWords.title(name: "  "), "Someone asks to record the meeting on their computer.")
        XCTAssertEqual(RecordRequestWords.allowed(name: "Ana"), "Allowed Ana to record")
        XCTAssertEqual(RecordRequestWords.denied(name: "Ana"), "Said no to Ana\u{2019}s request to record")
        XCTAssertEqual(RecordRequestWords.denied(name: ""), "Said no to someone\u{2019}s request to record")
        XCTAssertFalse(RecordRequestWords.timedOut(name: "Ana").contains("\u{2014}"))
    }

    // MARK: Who is recording

    func testStartAndPauseMarkStopsAndFailuresUnmark() {
        // Spec: participant-recording R5.1
        var r = LocalRecorders()
        XCTAssertTrue(r.report(.start, user: 7))
        XCTAssertTrue(r.isRecording(7))
        XCTAssertFalse(r.report(.start, user: 7), "no change, no redraw")
        XCTAssertFalse(r.report(.pause, user: 7))
        XCTAssertTrue(r.isRecording(7), "paused is still their recording")
        for gone: LocalRecordingState in [.stop, .fail, .diskFull, .none, .connecting] {
            r.report(.start, user: 7)
            XCTAssertTrue(r.report(gone, user: 7), "\(gone)")
            XCTAssertFalse(r.isRecording(7), "\(gone)")
        }
        XCTAssertFalse(r.report(.stop, user: 7))
    }

    func testPerUserLeavingAndReset() {
        // Spec: participant-recording R5.2, R5.3, R5.4
        var r = LocalRecorders()
        XCTAssertFalse(r.isRecording(1), "nobody is marked until Zoom says so, ours included")
        r.report(.start, user: 1)
        r.report(.start, user: 2)
        XCTAssertFalse(r.isRecording(3))
        XCTAssertTrue(r.left([2, 5]))
        XCTAssertFalse(r.left([2]))
        XCTAssertEqual(r.ids, [1])
        r.reset()
        XCTAssertTrue(r.ids.isEmpty)
    }
}
