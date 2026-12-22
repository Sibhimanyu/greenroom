import XCTest

final class CarrierRulesTests: XCTestCase {
    private func d(_ s: String) -> Data { Data(s.utf8) }

    func testServerFailuresBecomePlainProblems() {
        XCTAssertEqual(CarrierRules.problem(status: 503, body: d(#"{"code":"not_configured","error":"x"}"#)), .notSetUp)
        XCTAssertEqual(CarrierRules.problem(status: 409, body: d(#"{"code":"not_connected","error":"x"}"#)), .notConnected)
        XCTAssertEqual(CarrierRules.problem(status: 409, body: d(#"{"code":"reconnect","error":"x"}"#)), .reconnect)
        XCTAssertEqual(CarrierRules.problem(status: 409, body: d(#"{"code":"owner_not_connected","error":"Sam needs to reconnect WorkDrive in Greenroom."}"#)),
                       .ownerNotConnected("Sam needs to reconnect WorkDrive in Greenroom."))
        XCTAssertEqual(CarrierRules.problem(status: 404, body: d(#"{"error":"not found"}"#)), .accessRemoved)
        XCTAssertEqual(CarrierRules.problem(status: 429, body: d("{}")), .rateLimited)
        XCTAssertEqual(CarrierRules.problem(status: 502, body: d("nope")), .serverTrouble(502))
        XCTAssertEqual(CarrierRules.problem(status: 409, body: d(#"{"error":"This session is shared with the most people it can be (50)."}"#)).message,
                       "This session is shared with the most people it can be (50).")
    }

    func testMailNoticeAsksWhenNeededAndSaysNoWhenTheOrganisationRefused() {
        let off = CarrierRules.decodeStatus(d(#"{"configured":true,"connected":true,"dc":"in","mail":false,"mailState":"off","mailFrom":"inv@gr.org"}"#))
        let on = CarrierRules.decodeStatus(d(#"{"configured":true,"connected":true,"dc":"in","mail":true,"mailState":"on"}"#))
        let blocked = CarrierRules.decodeStatus(d(#"{"configured":true,"connected":true,"dc":"in","mail":false,"mailState":"blocked","mailFrom":"inv@gr.org"}"#))
        XCTAssertNil(MailNotice.of(nil)); XCTAssertNil(MailNotice.of(on))
        XCTAssertEqual(MailNotice.of(off), .ask); XCTAssertEqual(MailNotice.of(CarrierStatus(configured: true, connected: false)), .ask)
        XCTAssertEqual(MailNotice.of(off)?.text, "Send from your own address?")
        XCTAssertEqual(MailNotice.of(blocked)?.text, "Your organization doesn\u{2019}t allow Greenroom to send from your mail, so invites come from inv@gr.org.")
        XCTAssertNil(MailNotice.of(CarrierStatus(configured: false, connected: false)))
        XCTAssertTrue(MailNotice.isOn(on)); XCTAssertFalse(MailNotice.isOn(off)); XCTAssertFalse(MailNotice.isOn(blocked))
    }

    func testStatusAndTokenAnswers() {
        let s = CarrierRules.decodeStatus(d(#"{"configured":true,"connected":true,"dc":"in"}"#))
        XCTAssertEqual(s, CarrierStatus(configured: true, connected: true, region: .in))
        XCTAssertEqual(CarrierRules.decodeStatus(d(#"{"configured":false,"connected":false}"#))?.region, nil)
        XCTAssertEqual(CarrierRules.decodeStatus(d(#"{"configured":true,"connected":true,"dc":"in","mail":true}"#))?.mail, true)
        XCTAssertEqual(s?.mail, false)
        XCTAssertNil(CarrierRules.decodeStatus(d("[]")))
        let now = Date(timeIntervalSince1970: 100)
        let t = CarrierRules.decodeToken(d(#"{"accessToken":"A","expiresIn":3600,"dc":"eu"}"#), now: now)
        XCTAssertEqual(t, CarrierToken(accessToken: "A", expiresAt: now.addingTimeInterval(3600), region: .eu))
        XCTAssertNil(CarrierRules.decodeToken(d(#"{"accessToken":"","dc":"eu"}"#), now: now))
        XCTAssertNil(CarrierRules.decodeToken(d(#"{"accessToken":"A","dc":"mars"}"#), now: now))
    }

    func testConnectAddressMustBeSecure() {
        XCTAssertNotNil(CarrierRules.decodeConnectURL(d(#"{"url":"https://x.catalystappsail.in/api/workdrive/connect?t=1"}"#)))
        XCTAssertNil(CarrierRules.decodeConnectURL(d(#"{"url":"http://evil.example/x"}"#)))
        XCTAssertNil(CarrierRules.decodeConnectURL(d(#"{"url":"file:///etc/passwd"}"#)))
    }

    func testPackageAndVersionsAreReadNewestFirst() throws {
        let body = #"{"package":{"title":"Maths","ownerName":"Sam","updated":1800000000000,"size":900,"lengthSeconds":61,"canEdit":true,"ready":true},"#
            + #""versions":[{"id":"a","name":"x","by":"Meera","at":1800000001000,"size":5},{"id":"b","name":"y","by":"Sam","at":1800000009000,"size":6},{"name":"no id"}]}"#
        let p = try XCTUnwrap(CarrierRules.decodePackage(d(body)))
        XCTAssertEqual(p.title, "Maths"); XCTAssertEqual(p.ownerName, "Sam"); XCTAssertTrue(p.canEdit && p.ready)
        XCTAssertEqual(p.size, 900); XCTAssertEqual(p.lengthSeconds, 61)
        XCTAssertEqual(p.versions.map(\.id), ["b", "a"])
        XCTAssertNil(CarrierRules.decodePackage(d(#"{"package":null,"versions":[]}"#)))
    }

    func testLinksDropUnsafePaths() {
        let body = #"{"files":[{"path":"T.mp4","size":9,"url":"https://d.example/1"},{"path":"../x","size":1,"url":"https://d.example/2"},{"path":"/abs","size":1,"url":"u"},{"path":"a/b","size":1,"url":""}]}"#
        XCTAssertEqual(CarrierRules.decodeLinks(d(body)), [PackageLink(path: "T.mp4", size: 9, location: "https://d.example/1")])
    }

    func testRequestBodies() throws {
        func obj(_ x: Data) throws -> [String: Any] { try XCTUnwrap(JSONSerialization.jsonObject(with: x) as? [String: Any]) }
        let c = try obj(CarrierRules.createBody(key: "k", title: String(repeating: "t", count: 200), lengthSeconds: 61.9))
        XCTAssertEqual((c["title"] as? String)?.count, 80); XCTAssertEqual(c["lengthSeconds"] as? Int, 61)
        XCTAssertNil(try obj(CarrierRules.createBody(key: "k", title: "t", lengthSeconds: nil))["lengthSeconds"])
        XCTAssertEqual(try obj(CarrierRules.shareBody(email: "a@x.com", role: .editor))["role"] as? String, "edit")
        XCTAssertEqual(try obj(CarrierRules.shareBody(email: "a@x.com", role: .viewer))["role"] as? String, "view")
        XCTAssertNil(try obj(CarrierRules.accessBody(paths: nil))["paths"])
        XCTAssertEqual((try obj(CarrierRules.accessBody(paths: Array(repeating: "a", count: 300)))["paths"] as? [String])?.count, 200)
        XCTAssertEqual(try obj(CarrierRules.removeBody(deleteCopy: true))["deleteCopy"] as? Bool, true)
        let p = try obj(CarrierRules.commitBody(CloudCommit(folderID: "F1", size: 7, lengthSeconds: nil, title: "T", fileCount: 1, files: [])))
        XCTAssertEqual(p["folderId"] as? String, "F1"); XCTAssertEqual(p["size"] as? Int, 7)
    }

    func testACloudCopySaysWhatKindOfSessionItIs() throws {
        func obj(_ x: Data) throws -> [String: Any] { try XCTUnwrap(JSONSerialization.jsonObject(with: x) as? [String: Any]) }
        XCTAssertEqual(try obj(CarrierRules.createBody(key: "k", title: "t", lengthSeconds: nil, mode: "stage"))["mode"] as? String, "stage")
        XCTAssertNil(try obj(CarrierRules.createBody(key: "k", title: "t", lengthSeconds: nil))["mode"])
        XCTAssertEqual(CarrierRules.folderMode(mode: "stage", kind: "recording"), "stage")
        XCTAssertEqual(CarrierRules.folderMode(mode: nil, kind: "stage"), "stage")
        XCTAssertEqual(CarrierRules.folderMode(mode: nil, kind: "recording"), "record")
        XCTAssertEqual(CarrierRules.folderMode(mode: nil, kind: "green"), "meeting")
        XCTAssertNil(CarrierRules.folderMode(mode: nil, kind: nil))
    }

    func testKeyUsesOnlyTheSafeAlphabet() {
        XCTAssertEqual(CarrierRules.packageKey(folderName: "Maths - 2026-12-01 10:00"), "Maths---2026-12-01-10-00")
        XCTAssertEqual(CarrierRules.packageKey(folderName: String(repeating: "a", count: 200)).count, 80)
    }

    func testAVersionTravelsAsAnEnvelopeAndOnlyVersionPathsComeBack() throws {
        let id = "20261218T101500Z-a1b2c3d4"
        let path = "Take 1.versions/\(id).version.json"
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: CarrierRules.versionBody(path: path, content: #"{"edit":{}}"#)) as? [String: Any])
        XCTAssertEqual(body["name"] as? String, "\(id).version.json")
        let opened = try XCTUnwrap(CarrierRules.openEnvelope(try XCTUnwrap(body["text"] as? String)))
        XCTAssertEqual(opened.path, path); XCTAssertEqual(opened.content, #"{"edit":{}}"#)
        XCTAssertNil(CarrierRules.openEnvelope(CarrierRules.versionEnvelope(path: "../\(id).version.json", content: "x")))
        XCTAssertNil(CarrierRules.openEnvelope(CarrierRules.versionEnvelope(path: "a/b/c.versions/\(id).version.json", content: "x")))
        XCTAssertNil(CarrierRules.openEnvelope(CarrierRules.versionEnvelope(path: "T.versions/evil.sh", content: "x")))
        XCTAssertNil(CarrierRules.openEnvelope("not json"))
        XCTAssertEqual(CarrierRules.versionPath(takeFileName: "Take 1.mp4", versionID: id), path)
    }

    func testVersionLines() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let at = Date(timeIntervalSince1970: 1_766_059_920)   // 2025-12-18 12:12 UTC
        XCTAssertEqual(CarrierRules.versionLine(by: "Meera", at: at, now: at.addingTimeInterval(60), calendar: cal), "Meera saved a new version \u{B7} 12:12 pm")
        XCTAssertEqual(CarrierRules.versionLine(by: " ", at: at.addingTimeInterval(4 * 3600), now: at.addingTimeInterval(2 * 86400), calendar: cal),
                       "Someone saved a new version \u{B7} 18 Dec, 4:12 pm")
    }

    func testWhoSendsSavedVersions() {
        XCTAssertTrue(CarrierRules.shouldUploadSavedVersion(role: .editor, ownsShare: false))
        XCTAssertFalse(CarrierRules.shouldUploadSavedVersion(role: .viewer, ownsShare: false))
        XCTAssertTrue(CarrierRules.shouldUploadSavedVersion(role: .viewer, ownsShare: true))
        XCTAssertFalse(CarrierRules.shouldUploadSavedVersion(role: nil, ownsShare: false))
    }

    func testPeopleLines() {
        let people = AccountRules.decodePeople(d(#"{"people":[{"email":"a@x.com","role":"owner"},{"email":"b@x.com","role":"editor"},{"email":"c@x.com","role":"invited"},{"role":"x"}]}"#))
        XCTAssertEqual(people?.map(\.roleLine), ["Host", "Can edit", "Can view"])
        XCTAssertEqual(people?.map(\.canEdit), [true, true, false])
        let rows = AccountRules.decodeList(d(#"{"sessions":[{"id":"1","title":"T","started":5,"owner":{"name":"Sam"},"mine":false,"hasPackage":true,"canEdit":true}]}"#))
        XCTAssertEqual(rows?.first?.hasPackage, true); XCTAssertEqual(rows?.first?.canEdit, true)
    }
}
