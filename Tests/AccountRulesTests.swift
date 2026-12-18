import XCTest

/// The Greenroom account on this Mac (docs/specs/accounts.md A3 to A7): the device link's wire shapes, who is signed in,
/// what an ended session sends, and what the shared page reads.
final class AccountRulesTests: XCTestCase {
    private let R = AccountRules.self
    private let dc = String(repeating: "ab12", count: 10)
    private let token = String(repeating: "0f", count: 32)

    private func json(_ o: Any) -> Data { try! JSONSerialization.data(withJSONObject: o) }

    func testLinkStartReadsTheServicesAnswerAndRefusesOddOnes() {
        let ok = R.decodeLinkStart(json(["deviceCode": dc, "userCode": "ABCD-2345", "url": "/app/link?d=\(dc)", "expiresIn": 600, "interval": 3]))
        XCTAssertEqual(ok, AccountRules.LinkStart(deviceCode: dc, userCode: "ABCD-2345", path: "/app/link?d=\(dc)", expiresIn: 600, interval: 3))
        XCTAssertNil(R.decodeLinkStart(json(["deviceCode": "short", "url": "/app/link?d=x"])))
        XCTAssertNil(R.decodeLinkStart(json(["deviceCode": dc, "url": "https://evil.example/"])), "only our own link page is ever opened")
        XCTAssertNil(R.decodeLinkStart(Data("nope".utf8)))
        XCTAssertEqual(R.linkPage(origin: "https://a.example", path: "/app/link?d=\(dc)")?.absoluteString, "https://a.example/app/link?d=\(dc)")
    }

    func testPollingAnswers() {
        XCTAssertEqual(R.decodePoll(json(["state": "pending"]), status: 200), .pending)
        XCTAssertEqual(R.decodePoll(json(["state": "approved", "token": token]), status: 200), .approved(token: token))
        XCTAssertEqual(R.decodePoll(json(["state": "approved", "token": "weak"]), status: 200), .failed, "a token of the wrong shape is never kept")
        XCTAssertEqual(R.decodePoll(json(["state": "expired"]), status: 404), .expired)
        XCTAssertEqual(R.decodePoll(json(["error": "slow_down"]), status: 429), .slowDown)
        XCTAssertEqual(R.decodePoll(Data(), status: 503), .failed, "a server hiccup is not an expired link")
        XCTAssertEqual(R.pollDelay(interval: 3, slowDowns: 0), 3)
        XCTAssertEqual(R.pollDelay(interval: 3, slowDowns: 2), 7)
        XCTAssertEqual(R.pollDelay(interval: 0, slowDowns: 99), 11)
    }

    func testWhoIsSignedIn() {
        XCTAssertEqual(R.decodeMe(json(["signedIn": true, "name": "Ada L", "email": "ada@x.org"]), status: 200), .signedIn(AccountRules.Profile(name: "Ada L", email: "ada@x.org")))
        XCTAssertEqual(R.decodeMe(json(["signedIn": true, "name": "", "email": "ada@x.org"]), status: 200), .signedIn(AccountRules.Profile(name: "ada@x.org", email: "ada@x.org")))
        XCTAssertEqual(R.decodeMe(json(["signedIn": false]), status: 200), .signedOut, "a revoked token is signed out")
        XCTAssertEqual(R.decodeMe(Data(), status: 500), .unknown, "a network or server problem keeps the token")
        XCTAssertEqual(AccountRules.Profile(name: "Ada Lovelace King", email: "").initials, "AL")
        XCTAssertEqual(R.deviceName("  "), "A Mac")
        XCTAssertEqual(R.deviceName(nil), "A Mac")
        XCTAssertEqual(R.deviceName("Ada\u{2019}s MacBook"), "Ada\u{2019}s MacBook")
        XCTAssertTrue(R.isToken(token)); XCTAssertFalse(R.isToken(token.uppercased())); XCTAssertFalse(R.isToken("x"))
    }

    func testTheEndedSessionBody() throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let body = try XCTUnwrap(R.saveBody(code: "123456", title: "Optics", started: start, ended: start.addingTimeInterval(600), youtubeID: nil,
                                            crew: [.init(name: "Bo", role: "operator")]))
        let o = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(o["code"] as? String, "123456")
        XCTAssertEqual(o["started"] as? Int, 1_700_000_000_000)
        XCTAssertEqual(o["ended"] as? Int, 1_700_000_600_000)
        XCTAssertNil(o["youtubeId"])
        XCTAssertEqual((o["crew"] as? [[String: String]])?.first, ["name": "Bo", "role": "operator"])
        let backwards = try XCTUnwrap(R.saveBody(code: "123456", title: "x", started: start, ended: start.addingTimeInterval(-5), youtubeID: "dQw4w9WgXcQ", crew: []))
        let b = try XCTUnwrap(try JSONSerialization.jsonObject(with: backwards) as? [String: Any])
        XCTAssertEqual(b["ended"] as? Int, b["started"] as? Int, "an end before the start is the start")
        XCTAssertEqual(b["youtubeId"] as? String, "dQw4w9WgXcQ")
    }

    func testSharedWithMeIsOthersNewestFirst() throws {
        let list = json(["sessions": [
            ["id": "1", "title": "Mine", "started": 5_000, "owner": ["name": "Me"], "mine": true],
            ["id": "2", "title": "Old", "started": 1_000, "owner": ["name": "Ada L"], "mine": false, "youtubeId": "dQw4w9WgXcQ"],
            ["id": "3", "title": "New", "started": 9_000, "owner": ["name": ""], "mine": false],
        ]])
        let rows = try XCTUnwrap(R.decodeList(list))
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(R.sharedWithMe(rows).map(\.id), ["3", "2"])
        XCTAssertTrue(R.rowLine(R.sharedWithMe(rows)[0]).hasPrefix("someone"))
        XCTAssertTrue(R.rowLine(R.sharedWithMe(rows)[1]).hasPrefix("Ada L \u{B7} "))
        XCTAssertNil(R.decodeList(Data("{}".utf8)))
    }

    func testTheDetailMergesNotesAndQuestionsInOrder() throws {
        let d = try XCTUnwrap(R.decodeDetail(json([
            "session": ["title": "Optics", "started": 1_000, "owner": ["name": "Ada L"], "youtubeId": "dQw4w9WgXcQ", "crew": [["name": "Bo", "role": "operator"]]],
            "notes": [["id": "n1", "by": "Bo", "role": "operator", "text": "Slide 4", "at": 5_000, "take": 75, "reactions": ["+1": 2]]],
            "questions": [["id": "q1", "text": "Why blue?", "name": "", "votes": 3, "status": "answered", "at": 2_000]],
            "reactions": ["total": 7, "byEmoji": ["\u{1F44F}": 6, "\u{2764}\u{FE0F}": 1]],
        ])))
        XCTAssertEqual(d.entries.map(\.text), ["Why blue?", "Slide 4"])
        XCTAssertEqual(d.entries[0].who, "Audience")
        XCTAssertEqual(d.entries[0].detail, "3 votes, answered")
        XCTAssertEqual(d.entries[1].who, "Bo (operator)")
        XCTAssertEqual(d.entries[1].take, 75)
        XCTAssertEqual(d.entries[1].detail, "+1 2")
        XCTAssertEqual(R.reactionLine(d.reactions), "\u{1F44F} 6  \u{2764}\u{FE0F} 1")
        XCTAssertEqual(d.crew, [.init(name: "Bo", role: "operator")])
        XCTAssertEqual(R.clock(75), "1:15")
        XCTAssertNil(R.decodeDetail(Data("[]".utf8)))
    }

    func testOnlyAYouTubeShapedIdOpens() {
        XCTAssertEqual(R.youtubeURL("dQw4w9WgXcQ")?.absoluteString, "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
        for bad in ["", "x", "a b c d e f", "x&y=https://evil.example", "dQw4w9WgXcQ/../x"] { XCTAssertNil(R.youtubeURL(bad), bad) }
    }
}
