import XCTest

private final class ScriptedTransport: ServiceTransport, @unchecked Sendable {
    var answers: [(Int, String)] = []
    private(set) var requests: [URLRequest] = []
    var delay: UInt64 = 0
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
        let (code, body) = answers.isEmpty ? (200, "{}") : answers.removeFirst()
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!)
    }
}

final class CarrierClientTests: XCTestCase {
    private func make(_ t: ScriptedTransport, signedIn: Bool = true, now: @escaping () -> Date = Date.init) -> CarrierClient {
        CarrierClient(service: ServiceClient(origin: "https://svc.example", transport: t, token: { signedIn ? "T" : nil }, onSignedOut: {}), now: now)
    }

    func testSignedOutMakesNoRequest() async {
        let t = ScriptedTransport()
        do { _ = try await make(t, signedIn: false).status(); XCTFail() } catch { XCTAssertEqual(error as? ShareProblem, .signedOut) }
        XCTAssertTrue(t.requests.isEmpty)
    }

    func testA401IsSignedOut() async {
        let t = ScriptedTransport(); t.answers = [(401, #"{"error":"Sign in first."}"#)]
        do { _ = try await make(t).status(); XCTFail() } catch { XCTAssertEqual(error as? ShareProblem, .signedOut) }
    }

    func testTokenIsKeptUntilTwoMinutesBeforeItEndsAndFetchedOnceForManyCalls() async throws {
        let t = ScriptedTransport(); t.delay = 20_000_000
        t.answers = [(200, #"{"accessToken":"A1","expiresIn":3600,"dc":"in"}"#), (200, #"{"accessToken":"A2","expiresIn":3600,"dc":"in"}"#)]
        let clock = Box(Date(timeIntervalSince1970: 1000))
        let c = make(t, now: { clock.value })
        async let a = c.accessToken(), b = c.accessToken(), d = c.accessToken()
        let results = try await [a, b, d]
        XCTAssertEqual(results.map(\.token), ["A1", "A1", "A1"])
        XCTAssertEqual(t.requests.count, 1)
        XCTAssertEqual(results[0].region, .in)
        clock.value = Date(timeIntervalSince1970: 1000 + 3600 - 200)
        _ = try await c.accessToken()
        XCTAssertEqual(t.requests.count, 1, "still good")
        clock.value = Date(timeIntervalSince1970: 1000 + 3600 - 100)
        let renewed = try await c.accessToken()
        XCTAssertEqual(renewed.token, "A2")
        XCTAssertEqual(t.requests.count, 2)
        XCTAssertEqual(t.requests[0].value(forHTTPHeaderField: "Authorization"), "Bearer T")
    }

    func testAWorkDriveTokenIsForgottenWhenTheAccountChanges() async throws {
        let t = ScriptedTransport()
        t.answers = [(200, #"{"accessToken":"A","expiresIn":3600,"dc":"in"}"#), (200, #"{"accessToken":"B","expiresIn":3600,"dc":"in"}"#)]
        let c = make(t)
        let first = try await c.accessToken()
        await c.forgetToken()
        let second = try await c.accessToken()
        XCTAssertEqual([first.token, second.token], ["A", "B"])
    }

    func testNotConnectedAndNotSetUpReadPlainlyAndAreNotCached() async throws {
        let t = ScriptedTransport()
        t.answers = [(409, #"{"code":"not_connected","error":"x"}"#), (503, #"{"code":"not_configured","error":"y"}"#), (200, #"{"accessToken":"A","expiresIn":60,"dc":"us"}"#)]
        let c = make(t)
        do { _ = try await c.accessToken(); XCTFail() } catch { XCTAssertEqual(error as? ShareProblem, .notConnected) }
        do { _ = try await c.accessToken(); XCTFail() } catch { XCTAssertEqual(error as? ShareProblem, .notSetUp) }
        let ok = try await c.accessToken()
        XCTAssertEqual(ok.token, "A")
    }

    func testTheCallsGoWhereTheServerExpectsThem() async throws {
        let t = ScriptedTransport()
        t.answers = [(200, #"{"id":"S9"}"#), (200, "{}"), (200, "{}"), (200, "{}"), (200, "{}"), (200, #"{"url":"https://svc.example/api/workdrive/connect?t=x"}"#), (200, #"{"url":"https://svc.example/api/workdrive/connect?t=x&mail=1"}"#), (200, "{}")]
        let c = make(t)
        let id = try await c.createPackage(key: "k", title: "T", lengthSeconds: nil)
        XCTAssertEqual(id, "S9")
        try await c.commitUpload(sessionID: "S9", commit: CloudCommit(folderID: "F", size: 1, lengthSeconds: nil, title: "T", fileCount: 1, files: []))
        try await c.share(sessionID: "S9", email: "a@x.com", role: .editor)
        try await c.unshare(sessionID: "S9", email: "a@x.com")
        try await c.removePackage(sessionID: "S9", deleteCopy: true)
        _ = try await c.connectURL()
        let mailURL = try await c.connectURL(mail: true)
        XCTAssertEqual(mailURL.query, "t=x&mail=1")
        try await c.uploadVersion(sessionID: "S9", path: "T.versions/20261218T101500Z-a1b2c3d4.version.json", content: "{}")
        XCTAssertEqual(t.requests.map { "\($0.httpMethod ?? "") \($0.url!.path)" }, [
            "POST /api/library/packages", "POST /api/library/sessions/S9/package/commit", "POST /api/library/sessions/S9/share",
            "POST /api/library/sessions/S9/unshare", "POST /api/library/sessions/S9/package/remove", "POST /api/workdrive/connect", "POST /api/workdrive/connect",
            "POST /api/library/sessions/S9/package/versions"])
    }

    func testLinksAskInBatchesOf200() async throws {
        let t = ScriptedTransport()
        t.answers = [(200, #"{"files":[{"path":"a","size":1,"url":"https://d/1"}]}"#), (200, #"{"files":[{"path":"b","size":2,"url":"https://d/2"}]}"#)]
        let paths = (0..<201).map { "f\($0)" }
        let links = try await make(t).links(sessionID: "S", paths: paths)
        XCTAssertEqual(links.map(\.path), ["a", "b"])
        XCTAssertEqual(t.requests.count, 2)
        let first = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(t.requests[0].httpBody)) as? [String: Any])
        XCTAssertEqual((first["paths"] as? [String])?.count, 200)
    }

    func testAVersionIsReadBackFromItsEnvelope() async throws {
        let id = "20261218T101500Z-a1b2c3d4"
        let text = CarrierRules.versionEnvelope(path: "T.versions/\(id).version.json", content: "{}")
        let body = String(decoding: try JSONSerialization.data(withJSONObject: ["text": text]), as: UTF8.self)
        let t = ScriptedTransport(); t.answers = [(200, body)]
        let v = try await make(t).version(sessionID: "S", versionID: "9")
        XCTAssertEqual(v?.path, "T.versions/\(id).version.json")
        XCTAssertEqual(v?.content, "{}")
    }
}
