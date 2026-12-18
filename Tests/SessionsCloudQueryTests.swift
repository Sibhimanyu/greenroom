import XCTest

/// The Sessions grid's Library places and the cloud chips (SessionsQuery, SessionChips with CloudStatus).
final class SessionsCloudQueryTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        return c
    }
    private let now = Date(timeIntervalSince1970: 1_794_484_800)

    private func card(_ id: String, _ title: String, _ kind: SessionKind, daysAgo: Int) -> SessionCardModel {
        SessionCardModel(id: id, title: title, kind: kind, date: calendar.date(byAdding: .day, value: -daysAgo, to: now)!, duration: 600,
                         isUploaded: false, isAnalysed: false)
    }

    func testPlaceFilterAndCountsIncludeRemoteCards() {
        var local = card("a", "Local", .recording, daysAgo: 1)
        local.cloud.inCloud = true
        var remote = card("cloud:9", "Far away", .recording, daysAgo: 2)
        remote.isRemote = true
        remote.cloud.onThisMac = false; remote.cloud.inCloud = true
        var shared = card("shared:4", "Theirs", .recording, daysAgo: 3)
        shared.isRemote = true
        var s = CloudStatus(); s.onThisMac = false; s.inCloud = true; s.isOwner = false; s.sharedWithMe = true
        shared.cloud = s
        let all = [local, remote, shared, card("z", "Plain", .classSession, daysAgo: 4)]
        func ids(_ p: CloudPlace, _ show: SessionsShow = .everything) -> [String] {
            SessionsQuery(cards: all, show: show, place: p, now: now, calendar: calendar).visible.map(\.id)
        }
        XCTAssertEqual(ids(.all).count, 4)
        XCTAssertEqual(ids(.onThisMac), ["a", "z"])
        XCTAssertEqual(ids(.inTheCloud), ["a", "cloud:9"])
        XCTAssertEqual(ids(.sharedWithMe), ["shared:4"])
        // A kind never matches a session whose kind is not known.
        XCTAssertEqual(ids(.all, .recordings), ["a"])
        let q = SessionsQuery(cards: all, now: now, calendar: calendar)
        XCTAssertEqual(q.count(for: CloudPlace.inTheCloud), 2)
        XCTAssertEqual(q.count(for: CloudPlace.sharedWithMe), 1)
        XCTAssertTrue(SessionsQuery(cards: all, place: .inTheCloud, now: now, calendar: calendar).isFiltering)
    }

    func testChipsSayWhereASessionIsKept() {
        var c = card("a", "A", .recording, daysAgo: 1)
        XCTAssertTrue(SessionChips.chips(for: c).isEmpty)
        c.cloud.inCloud = true; c.cloud.sharedWith = 2; c.cloud.versions = 3
        XCTAssertEqual(SessionChips.chips(for: c).map(\.id), ["cloud", "shared", "versions"])
        XCTAssertEqual(SessionChips.chips(for: c).map(\.text), ["In the cloud", "Shared with 2 people", "3 versions"])
        c.cloud.uploading = 0.5
        XCTAssertEqual(SessionChips.chips(for: c).first?.text, "Uploading 50%")
        var gone = card("b", "B", .recording, daysAgo: 1)
        gone.cloud.onThisMac = false; gone.cloud.inCloud = true
        XCTAssertEqual(SessionChips.chips(for: gone).first?.text, "Cloud only")
    }

    func testSubtitleNamesThePlace() {
        let q = SessionsQuery(cards: [], place: .inTheCloud, now: now, calendar: calendar)
        XCTAssertEqual(q.subtitle, "In the cloud \u{00B7} 0 sessions")
    }
}
