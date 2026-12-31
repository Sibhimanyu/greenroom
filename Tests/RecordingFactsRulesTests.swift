import XCTest

/// What the Mac tells the library about a recording (docs/specs/session-timeline.md T3).
final class RecordingFactsRulesTests: XCTestCase {
    private let R = RecordingFactsRules.self

    private func ev(_ kind: QuestionLogEvent.Kind, _ id: String, t: Double, at: String = "", before: Bool? = nil) -> QuestionLogEvent {
        QuestionLogEvent(t: t, at: at, event: kind, id: id, text: nil, name: nil, by: nil, end: nil, before: before)
    }

    func testQuestionsFromTheLog() {
        let qs = R.questions(from: [
            ev(.asked, "1", t: 10), ev(.shown, "1", t: 20), ev(.offScreen, "1", t: 35), ev(.answered, "1", t: 36),
            ev(.shown, "1", t: 50),                                   // on again, still up when the take ended
            ev(.asked, "2", t: 0, before: true),                       // there before the recording began
            ev(.asked, "3", t: 12), ev(.answered, "3", t: 14), ev(.reopened, "3", t: 15),
            ev(.asked, "4", t: 5), ev(.deleted, "4", t: 6),
        ])
        XCTAssertEqual(qs.map(\.id), ["1", "3"], "a question that left no fact (asked before, never shown, or deleted) is not sent")
        XCTAssertEqual(qs[0].asked, 10)
        XCTAssertEqual(qs[0].shows, [[20, 35], [50, nil]])
        XCTAssertEqual(qs[0].answered, 36)
        XCTAssertNil(qs[1].answered, "reopened takes the answer back")
    }

    func testAQuestionShownBeforeTheRecordingBeganHasNoAskingTime() {
        let qs = R.questions(from: [ev(.asked, "9", t: 0, before: true), ev(.shown, "9", t: 0, before: true), ev(.offScreen, "9", t: 8)])
        XCTAssertNil(qs[0].asked)
        XCTAssertEqual(qs[0].shows, [[0, 8]])
    }

    func testStartOfTheRecordingIsATimeOfDayMinusItsSeconds() {
        let at = "2026-12-16T10:30:12+00:00"
        let start = R.startOfRecording(from: [ev(.asked, "1", t: 0, at: "2026-12-16T10:00:00+00:00", before: true), ev(.asked, "2", t: 72, at: at)])
        XCTAssertEqual(start, ISO8601DateFormatter().date(from: "2026-12-16T10:29:00+00:00"), "events from before the take are skipped")
        XCTAssertNil(R.startOfRecording(from: []))
    }

    func testFactsBody() throws {
        XCTAssertNil(R.facts(startedAt: nil, lengthSeconds: nil, clips: [], events: []))
        let when = Date(timeIntervalSince1970: 1_700_000_000)
        let o = try XCTUnwrap(R.facts(startedAt: when, lengthSeconds: 600.4567, clips: [
            .init(id: "A", startMs: 60_000, endMs: 120_500, markedAt: when), .init(id: "B", startMs: 5, endMs: 5, markedAt: when)],
            events: [ev(.asked, "1", t: 10), ev(.shown, "1", t: 20)]))
        XCTAssertEqual(o["startedAt"] as? Int, 1_700_000_000_000)
        XCTAssertEqual(o["length"] as? Double, 600.457)
        let clips = try XCTUnwrap(o["clips"] as? [[String: Any]])
        XCTAssertEqual(clips.count, 1, "an empty span is not a clip")
        XCTAssertEqual(clips[0]["start"] as? Double, 60)
        XCTAssertEqual(clips[0]["end"] as? Double, 120.5)
        let data = try JSONSerialization.data(withJSONObject: o)
        let back = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let q = try XCTUnwrap((back["questions"] as? [[String: Any]])?.first)
        XCTAssertEqual(q["shows"] as? [[Double?]] == nil, false)   // the open end travels as null
        XCTAssertEqual((q["shows"] as? [[Any]])?.first?.last is NSNull, true)
        XCTAssertTrue(q["answered"] is NSNull)
    }

    func testTheSaveBodyCarriesTheRecording() throws {
        let now = Date()
        let body = try XCTUnwrap(AccountRules.saveBody(code: "123456", title: "T", started: now, ended: now.addingTimeInterval(60), youtubeID: nil, crew: [], recording: ["startedAt": 5]))
        let o = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual((o["recording"] as? [String: Any])?["startedAt"] as? Int, 5)
        let plain = try XCTUnwrap(AccountRules.saveBody(code: "123456", title: "T", started: now, ended: now, youtubeID: nil, crew: []))
        XCTAssertNil((try XCTUnwrap(JSONSerialization.jsonObject(with: plain) as? [String: Any]))["recording"])
    }
}
