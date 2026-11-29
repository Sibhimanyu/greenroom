import XCTest
@testable import GreenroomTests

/// Replays every meeting's real "Meeting video:" callbacks (Tests/Fixtures/meeting-video/sequences.json,
/// extracted from the session log by scripts/extract-video-size-fixtures.py) through the state machine.
final class MeetingVideoSizeReplayTests: XCTestCase {
    typealias N = MeetingVideoSizeNegotiation

    struct Meeting {
        var id: String, at: String
        var events: [(t: TimeInterval, event: N.Event)]
    }

    static func fixtures() throws -> [Meeting] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/meeting-video/sequences.json")
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let list = try XCTUnwrap(root["meetings"] as? [[String: Any]])
        func size(_ a: Any?) -> N.Size? {
            guard let a = a as? [Int], a.count == 3 else { return nil }
            return N.Size(width: a[0], height: a[1], fps: a[2])
        }
        return list.map { m in
            Meeting(id: m["id"] as! String, at: m["at"] as! String, events: (m["events"] as! [[String: Any]]).map { e in
                let t = (e["t"] as! Double) / 1000
                let offer = N.Offer(sizes: (e["sizes"] as? [Any] ?? []).compactMap(size), suggested: size(e["suggested"]))
                switch e["kind"] as! String {
                case "setup": return (t, .setup(offer))
                case "change": return (t, .propertyChange(offer))
                case "start": return (t, .startSend)
                case "stop": return (t, .stopSend)
                default: return (t, .uninitialize)
                }
            })
        }
    }

    /// Replays one meeting; returns the driver (clock past the last event by `tail` seconds) and the size in force at each event.
    static func replay(_ m: Meeting, remembered: N.Offer? = nil, tail: TimeInterval = 30) -> NegotiationDriver {
        var d = NegotiationDriver(remembered: remembered)
        for (t, e) in m.events { d.send(e, at: t) }
        d.advance(to: (m.events.last?.t ?? 0) + tail)
        return d
    }

    /// The size Zoom's latest offer allows, per the same letterbox rule.
    static func limit(of offer: N.Offer?) -> Int {
        guard let offer else { return .max }
        return StageVideoSizing.choose(supported: offer.sizes, suggested: offer.suggested).choice.area
    }

    // Spec: meeting-video-size R4
    func testTheFixturesAreTheWholeLog() throws {
        let all = try Self.fixtures()
        XCTAssertGreaterThanOrEqual(all.count, 177)
        XCTAssertTrue(all.allSatisfy { m in if case .setup = m.events.first?.event { return true } else { return false } })
    }

    // Spec: meeting-video-size R4
    func testNoMeetingEverEndsLargerThanZoomsLastOffer() throws {
        for m in try Self.fixtures() {
            let d = Self.replay(m)
            XCTAssertLessThanOrEqual(d.size.area, Self.limit(of: d.machine.zoomOffer ?? lastOffer(m)), "\(m.id) \(m.at)")
        }
    }

    // Spec: meeting-video-size R4
    func testTheSameHoldsWhenEachMeetingStartsFromTheLastOnesMemory() throws {
        var memory: N.Offer?
        for m in try Self.fixtures() {
            let d = Self.replay(m, remembered: memory)
            XCTAssertLessThanOrEqual(d.size.area, Self.limit(of: d.machine.zoomOffer ?? lastOffer(m)), "\(m.id) \(m.at)")
            memory = d.machine.remembered
        }
    }

    // Spec: meeting-video-size R4
    func testNoWarningFiresOnAnyRealMeeting() throws {
        for m in try Self.fixtures() {
            XCTAssertTrue(Self.replay(m).warnings.isEmpty, "\(m.id) \(m.at)")
        }
    }

    // Spec: meeting-video-size R2, R4
    func testTheTwoBadMeetingsOf2026_11_29EndAt640x480WithinTheQuietWindow() throws {
        let all = try Self.fixtures()
        for stamp in ["2026-11-29T12:08Z", "2026-11-29T12:28Z"] {
            let m = try XCTUnwrap(all.first { $0.at == stamp }, stamp)
            XCTAssertFalse(m.events.contains { if case .propertyChange = $0.event { return true } else { return false } }, "\(stamp) had no size change")
            let startT = try XCTUnwrap(m.events.first { if case .startSend = $0.event { return true } else { return false } }?.t)
            // Right after sending starts it is still the full size Zoom first offered...
            var d = NegotiationDriver()
            for (t, e) in m.events where t <= startT { d.send(e, at: t) }
            XCTAssertEqual(d.size, N.Size(width: 1920, height: 1080, fps: 25), stamp)
            // ...and by the end of the quiet window it is 640x480.
            d.advance(to: startT + N.quietWait)
            XCTAssertEqual(d.size, N.Size(width: 640, height: 480, fps: 25), stamp)
            XCTAssertEqual(Self.replay(m).size, N.Size(width: 640, height: 480, fps: 25), stamp)
        }
    }

    // Spec: meeting-video-size R4
    func testMeetingsWhereZoomChangedItsOfferEndAtThatOffer() throws {
        let usual = N.Size(width: 640, height: 480, fps: 25)
        var seen = 0
        for m in try Self.fixtures() {
            let changes = m.events.compactMap { e -> N.Offer? in if case .propertyChange(let o) = e.event { return o } else { return nil } }
            guard let last = changes.last else { continue }
            seen += 1
            XCTAssertEqual(Self.replay(m).size, StageVideoSizing.choose(supported: last.sizes, suggested: last.suggested).choice, m.id)
            XCTAssertEqual(last.suggested, usual, m.id)
        }
        XCTAssertGreaterThanOrEqual(seen, 160)
    }

    private func lastOffer(_ m: Meeting) -> N.Offer? {
        m.events.reversed().compactMap { e -> N.Offer? in
            switch e.event { case .setup(let o), .propertyChange(let o): return o; default: return nil }
        }.first
    }
}
