import XCTest

final class ZohoSessionTests: XCTestCase {
    private func tokensJSON(access: String = "A1", refresh: String? = "R1", expires: Int = 3600) -> String {
        var s = #"{"access_token":"\#(access)","expires_in":\#(expires),"api_domain":"https://www.zohoapis.in""#
        if let refresh { s += #","refresh_token":"\#(refresh)""# }
        return s + "}"
    }

    private func make(transport: FakeTransport, keychain: FakeKeychain = FakeKeychain(), now: @escaping () -> Date = Date.init) -> ZohoSession {
        ZohoSession(store: ZohoTokenStore(keychain: keychain), transport: transport, clientID: "cid", secret: "", now: now)
    }

    func testSignInKeepsTokensInTheKeychainItemNamedGreenroomZoho() async throws {
        let kc = FakeKeychain()
        let t = FakeTransport()
        t.responses = [(200, tokensJSON())]
        let s = make(transport: t, keychain: kc)
        try await s.complete(code: "code", verifier: "v", accountsServer: "https://accounts.zoho.in", location: "in")
        XCTAssertTrue(kc.items.keys.contains(FakeKeychain.ID("Greenroom Zoho", "tokens")))
        let req = t.requests[0]
        XCTAssertEqual(req.url?.absoluteString, "https://accounts.zoho.in/oauth/v2/token")
        let body = String(decoding: req.httpBody ?? Data(), as: UTF8.self)
        XCTAssertTrue(body.contains("code=code") && body.contains("code_verifier=v") && !body.contains("client_secret"))
        let a = await s.current
        XCTAssertEqual(a?.tokens.region, .in)
        // A new session object finds the sign-in again.
        let again = make(transport: FakeTransport(), keychain: kc)
        let signedIn = await again.isSignedIn
        XCTAssertTrue(signedIn)
    }

    func testAnErrorAnswerIsNoSignIn() async {
        let t = FakeTransport()
        t.responses = [(200, #"{"error":"invalid_code"}"#)]
        let s = make(transport: t)
        do { try await s.complete(code: "x", verifier: "v", accountsServer: nil, location: nil); XCTFail("should throw") }
        catch { XCTAssertEqual(error as? ShareProblem, .signedOut) }
        let signedIn = await s.isSignedIn
        XCTAssertFalse(signedIn)
    }

    func testAdminBlockFromTheTokenEndpoint() async {
        let t = FakeTransport()
        t.responses = [(400, #"{"error":"access_denied","error_description":"Access restricted by your administrator"}"#)]
        let s = make(transport: t)
        do { try await s.complete(code: "x", verifier: "v", accountsServer: nil, location: nil); XCTFail("should throw") }
        catch { XCTAssertEqual(error as? ShareProblem, .adminBlock) }
    }

    func testAFreshTokenIsUsedWithoutRefreshing() async throws {
        let t = FakeTransport()
        t.responses = [(200, tokensJSON())]
        let s = make(transport: t)
        try await s.complete(code: "c", verifier: "v", accountsServer: nil, location: "in")
        let (token, region) = try await s.accessToken()
        XCTAssertEqual(token, "A1")
        XCTAssertEqual(region, .in)
        XCTAssertEqual(t.requests.count, 1)
    }

    func testRefreshRunsOnceForManyCallers() async throws {
        let clock = Box(Date(timeIntervalSince1970: 0))
        let t = FakeTransport()
        t.responses = [(200, tokensJSON(expires: 3600)), (200, tokensJSON(access: "A2", refresh: nil))]
        let s = make(transport: t, now: { clock.value })
        try await s.complete(code: "c", verifier: "v", accountsServer: nil, location: "in")
        clock.value = Date(timeIntervalSince1970: 3600 - 60)   // inside the two-minute lead
        t.delay = 50_000_000
        let tokens = try await withThrowingTaskGroup(of: String.self) { group -> [String] in
            for _ in 0..<6 { group.addTask { try await s.accessToken().token } }
            var out: [String] = []
            for try await t in group { out.append(t) }
            return out
        }
        XCTAssertEqual(Set(tokens), ["A2"])
        let count = await s.refreshCount
        XCTAssertEqual(count, 1)
        XCTAssertEqual(t.requests.count, 2)
        XCTAssertTrue(String(decoding: t.requests[1].httpBody ?? Data(), as: UTF8.self).contains("grant_type=refresh_token"))
    }

    func testARefreshThatZohoRefusesSignsOut() async throws {
        let clock = Box(Date(timeIntervalSince1970: 0))
        let kc = FakeKeychain()
        let t = FakeTransport()
        t.responses = [(200, tokensJSON()), (200, #"{"error":"invalid_code"}"#)]
        let s = make(transport: t, keychain: kc, now: { clock.value })
        try await s.complete(code: "c", verifier: "v", accountsServer: nil, location: "in")
        clock.value = Date(timeIntervalSince1970: 4000)
        do { _ = try await s.accessToken(); XCTFail("should throw") } catch { XCTAssertEqual(error as? ShareProblem, .signedOut) }
        let signedIn = await s.isSignedIn
        XCTAssertFalse(signedIn)
        XCTAssertTrue(kc.items.isEmpty)
    }

    func testNoNetworkDuringRefreshKeepsTheSignIn() async throws {
        let clock = Box(Date(timeIntervalSince1970: 0))
        let t = FakeTransport()
        t.responses = [(200, tokensJSON())]
        let s = make(transport: t, now: { clock.value })
        try await s.complete(code: "c", verifier: "v", accountsServer: nil, location: "in")
        clock.value = Date(timeIntervalSince1970: 4000)
        t.failure = URLError(.notConnectedToInternet)
        do { _ = try await s.accessToken(); XCTFail("should throw") } catch { XCTAssertEqual(error as? ShareProblem, .noNetwork) }
        let signedIn = await s.isSignedIn
        XCTAssertTrue(signedIn)
    }

    func testSignOutRevokesTheRefreshToken() async throws {
        let kc = FakeKeychain()
        let t = FakeTransport()
        t.responses = [(200, tokensJSON()), (200, "{}")]
        let s = make(transport: t, keychain: kc)
        try await s.complete(code: "c", verifier: "v", accountsServer: "https://accounts.zoho.in", location: "in")
        let ok = await s.signOut()
        XCTAssertTrue(ok)
        let u = t.requests.last!.url!.absoluteString
        XCTAssertTrue(u.hasPrefix("https://accounts.zoho.in/oauth/v2/token/revoke?token=R1"), u)
        XCTAssertEqual(t.requests.last?.httpMethod, "POST")
        XCTAssertTrue(kc.items.isEmpty)
        let signedIn = await s.isSignedIn
        XCTAssertFalse(signedIn)
    }

    func testSignedOutAsksForSignIn() async {
        let s = make(transport: FakeTransport())
        do { _ = try await s.accessToken(); XCTFail("should throw") } catch { XCTAssertEqual(error as? ShareProblem, .signedOut) }
    }
}

final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ v: T) { value = v }
}
