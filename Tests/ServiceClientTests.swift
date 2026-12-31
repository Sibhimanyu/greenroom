import XCTest

/// A scripted `ServiceTransport`: answers in order (default 200 `{}`), or throws; records every request.
final class FakeServiceTransport: ServiceTransport, @unchecked Sendable {
    enum Step { case reply(Int, String), fail(Error) }
    var script: [Step] = []
    private(set) var requests: [URLRequest] = []
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        switch script.isEmpty ? .reply(200, "{}") : script.removeFirst() {
        case .reply(let code, let body):
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!)
        case .fail(let e): throw e
        }
    }
}

private final class Count: @unchecked Sendable { var n = 0 }

final class ServiceClientTests: XCTestCase {
    private func make(_ t: FakeServiceTransport, token: String? = "T", told: Count = Count()) -> ServiceClient {
        ServiceClient(origin: "https://svc.example", transport: t, token: { token }, onSignedOut: { told.n += 1 })
    }

    func testOkReturnsTheBodyAndSignsTheRequest() async {
        let t = FakeServiceTransport(); t.script = [.reply(200, #"{"a":1}"#)]
        guard case .ok(let d) = await make(t).call("/api/x", method: "POST", json: Data("{}".utf8)) else { return XCTFail() }
        XCTAssertEqual(String(decoding: d, as: UTF8.self), #"{"a":1}"#)
        let r = t.requests[0]
        XCTAssertEqual(r.url?.absoluteString, "https://svc.example/api/x")
        XCTAssertEqual(r.value(forHTTPHeaderField: "X-Greenroom-Version"), GreenroomServerVersion.current)
        XCTAssertEqual(r.httpMethod, "POST")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer T")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Accept"), "application/json")
        XCTAssertEqual(r.httpBody, Data("{}".utf8))
        XCTAssertNil(r.value(forHTTPHeaderField: "X-Host-Key"))
    }

    func testUpdateRequiredNeedsBothStatusAndBody() {
        XCTAssertTrue(MandatoryUpdateRules.isRequired(status: 426, data: Data(#"{"error":"update_required"}"#.utf8)))
        XCTAssertFalse(MandatoryUpdateRules.isRequired(status: 426, data: Data(#"{"error":"other"}"#.utf8)))
        XCTAssertFalse(MandatoryUpdateRules.isRequired(status: 200, data: Data(#"{"error":"update_required"}"#.utf8)))
    }

    func testAGetHasNoBodyHeaders() async {
        let t = FakeServiceTransport()
        _ = await make(t).call("/api/x")
        XCTAssertEqual(t.requests[0].httpMethod, "GET")
        XCTAssertNil(t.requests[0].value(forHTTPHeaderField: "Content-Type"))
    }

    func testTheHostKeyIsPassedOn() async {
        let t = FakeServiceTransport()
        _ = await make(t).call("/api/x", hostKey: "HK")
        XCTAssertEqual(t.requests[0].value(forHTTPHeaderField: "X-Host-Key"), "HK")
    }

    func testA401IsSignedOutAndTheAccountIsToldOnce() async {
        let t = FakeServiceTransport(); t.script = [.reply(401, #"{"error":"Sign in first."}"#)]
        let told = Count()
        guard case .signedOut = await make(t, told: told).call("/api/x") else { return XCTFail() }
        XCTAssertEqual(told.n, 1)
    }

    func testNoTokenIsSignedOutWithNothingSentAndNobodyTold() async {
        let t = FakeServiceTransport(); let told = Count()
        guard case .signedOut = await make(t, token: nil, told: told).call("/api/x") else { return XCTFail() }
        XCTAssertTrue(t.requests.isEmpty)
        XCTAssertEqual(told.n, 0)
    }

    func testOtherFailuresAreRefusedWithTheirStatusAndBody() async {
        let t = FakeServiceTransport(); let told = Count()
        t.script = [.reply(404, "nope"), .reply(409, "busy"), .reply(503, "down")]
        let c = make(t, told: told)
        for expected in [404, 409, 503] {
            guard case .refused(let status, let body) = await c.call("/api/x") else { return XCTFail() }
            XCTAssertEqual(status, expected)
            XCTAssertFalse(body.isEmpty)
        }
        XCTAssertEqual(told.n, 0)
    }

    func testATransportErrorIsUnreachable() async {
        let t = FakeServiceTransport(); t.script = [.fail(URLError(.notConnectedToInternet))]
        guard case .unreachable(let e) = await make(t).call("/api/x") else { return XCTFail() }
        XCTAssertEqual((e as? URLError)?.code, .notConnectedToInternet)
    }

    func testAnonymousCallsSendNoTokenAndDoNotTellTheAccountOf401() async {
        let t = FakeServiceTransport(); t.script = [.reply(401, "{}")]; let told = Count()
        guard case .refused(401, _) = await make(t, token: nil, told: told).call("/api/account/link", as: .anonymous) else { return XCTFail() }
        XCTAssertNil(t.requests[0].value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(told.n, 0)
    }

    func testAHeldTokenGoesOutEvenAfterTheAccountLetGo() async {
        let t = FakeServiceTransport(); t.script = [.reply(401, "{}")]; let told = Count()
        _ = await make(t, token: nil, told: told).call("/api/account/devices/current/revoke", method: "POST", as: .token("OLD"))
        XCTAssertEqual(t.requests[0].value(forHTTPHeaderField: "Authorization"), "Bearer OLD")
        XCTAssertEqual(told.n, 0)
    }
}
