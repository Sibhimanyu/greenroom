import XCTest

final class ZohoRulesTests: XCTestCase {
    func testRegionFromEveryKindOfAnswer() {
        XCTAssertEqual(ZohoRegion(url: URL(string: "https://accounts.zoho.in")!), .in)
        XCTAssertEqual(ZohoRegion(url: URL(string: "https://www.zohoapis.in")!), .in)
        XCTAssertEqual(ZohoRegion(url: URL(string: "https://accounts.zoho.com")!), .us)
        XCTAssertEqual(ZohoRegion(url: URL(string: "https://accounts.zoho.com.au")!), .au)
        XCTAssertEqual(ZohoRegion(url: URL(string: "https://www.zohoapis.com.au")!), .au)
        XCTAssertEqual(ZohoRegion(url: URL(string: "https://accounts.zohocloud.ca")!), .ca)
        XCTAssertEqual(ZohoRegion(url: URL(string: "https://accounts.zoho.eu")!), .eu)
        XCTAssertEqual(ZohoRegion(url: URL(string: "https://accounts.zoho.jp")!), .jp)
        XCTAssertNil(ZohoRegion(url: URL(string: "https://example.com")!))
        XCTAssertNil(ZohoRegion(url: URL(string: "https://evilzoho.com")!))
        XCTAssertEqual(ZohoRegion(location: "IN"), .in)
    }

    func testResolveOrder() {
        XCTAssertEqual(ZohoRegion.resolve(apiDomain: "https://www.zohoapis.eu", accountsServer: "https://accounts.zoho.in", location: "us"), .eu)
        XCTAssertEqual(ZohoRegion.resolve(apiDomain: nil, accountsServer: "https://accounts.zoho.in", location: "us"), .in)
        XCTAssertEqual(ZohoRegion.resolve(apiDomain: nil, accountsServer: nil, location: "jp"), .jp)
        XCTAssertNil(ZohoRegion.resolve(apiDomain: nil, accountsServer: nil, location: nil))
    }

    func testHostsPerRegion() {
        XCTAssertEqual(ZohoRegion.in.upload.absoluteString, "https://upload.zoho.in")
        XCTAssertEqual(ZohoRegion.in.download.absoluteString, "https://download.zoho.in")
        XCTAssertEqual(ZohoRegion.us.upload.absoluteString, "https://upload.zoho.com")
        XCTAssertEqual(ZohoRegion.au.download.absoluteString, "https://download.zoho.com.au")
        XCTAssertEqual(ZohoRegion.ca.upload.absoluteString, "https://upload.zohocloud.ca")
        XCTAssertEqual(ZohoRegion.ae.upload.absoluteString, "https://files.zoho.ae")
        XCTAssertEqual(ZohoRegion.in.api.absoluteString, "https://www.zohoapis.in")
        for r in ZohoRegion.allCases {
            // Every centre maps back to itself from its own hosts.
            XCTAssertEqual(ZohoRegion(url: r.accounts), r)
            XCTAssertEqual(ZohoRegion(url: r.api), r)
        }
    }

    func testPKCEMatchesTheRFCExample() {
        XCTAssertEqual(ZohoPKCE.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"),
                       "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    func testVerifierIsUrlSafeAndLongEnough() {
        let v = ZohoPKCE.verifier(from: ZohoPKCE.randomBytes())
        XCTAssertEqual(v.count, 43)
        XCTAssertFalse(v.contains("+") || v.contains("/") || v.contains("="))
        XCTAssertNotEqual(v, ZohoPKCE.verifier(from: ZohoPKCE.randomBytes()))
    }

    func testAuthURLCarriesEverythingZohoNeeds() {
        let url = ZohoAuthRules.authURL(clientID: "CID", state: "S", challenge: "CH")
        let c = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        XCTAssertEqual(c.host, "accounts.zoho.com")
        XCTAssertEqual(c.path, "/oauth/v2/auth")
        func q(_ n: String) -> String? { c.queryItems?.first { $0.name == n }?.value }
        XCTAssertEqual(q("client_id"), "CID")
        XCTAssertEqual(q("response_type"), "code")
        XCTAssertEqual(q("redirect_uri"), "greenroom://oauth/zoho")
        XCTAssertEqual(q("access_type"), "offline")
        XCTAssertEqual(q("prompt"), "consent")
        XCTAssertEqual(q("state"), "S")
        XCTAssertEqual(q("code_challenge"), "CH")
        XCTAssertEqual(q("code_challenge_method"), "S256")
        XCTAssertEqual(q("scope"), "WorkDrive.users.READ,WorkDrive.team.READ,WorkDrive.files.ALL,ZohoFiles.files.ALL")
    }

    func testCallbackReading() {
        let ok = URL(string: "greenroom://oauth/zoho?code=abc&state=S&location=in&accounts-server=https%3A%2F%2Faccounts.zoho.in")!
        XCTAssertEqual(ZohoAuthRules.parseCallback(ok, expectedState: "S"),
                       .code("abc", accountsServer: "https://accounts.zoho.in", location: "in"))
        guard case .failed = ZohoAuthRules.parseCallback(ok, expectedState: "OTHER") else { return XCTFail("state must match") }
        XCTAssertEqual(ZohoAuthRules.parseCallback(URL(string: "greenroom://oauth/zoho?error=access_denied&state=S")!, expectedState: "S"), .cancelled)
        XCTAssertEqual(ZohoAuthRules.parseCallback(URL(string: "greenroom://oauth/zoho?error=access_denied&error_description=Access%20restricted%20by%20your%20administrator")!, expectedState: "S"), .adminBlocked)
        guard case .failed = ZohoAuthRules.parseCallback(URL(string: "greenroom://oauth/zoho?state=S")!, expectedState: "S") else { return XCTFail("no code") }
    }

    func testAdminBlockWords() {
        XCTAssertTrue(ZohoAuthRules.looksLikeAdminBlock("Access restricted. This app is restricted by your administrator"))
        XCTAssertFalse(ZohoAuthRules.looksLikeAdminBlock("invalid_code"))
        XCTAssertFalse(ZohoAuthRules.looksLikeAdminBlock(nil))
    }

    func testFormBodiesSendNoEmptySecret() {
        let withSecret = String(decoding: ZohoAuthRules.formBody(ZohoAuthRules.exchangeFields(clientID: "c", secret: "s e", code: "k", verifier: "v")), as: UTF8.self)
        XCTAssertTrue(withSecret.contains("client_secret=s%20e"))
        XCTAssertTrue(withSecret.contains("grant_type=authorization_code"))
        XCTAssertTrue(withSecret.contains("redirect_uri=greenroom%3A%2F%2Foauth%2Fzoho"))
        XCTAssertTrue(withSecret.contains("code_verifier=v"))
        let without = String(decoding: ZohoAuthRules.formBody(ZohoAuthRules.exchangeFields(clientID: "c", secret: "", code: "k", verifier: "v")), as: UTF8.self)
        XCTAssertFalse(without.contains("client_secret"))
        let refresh = String(decoding: ZohoAuthRules.formBody(ZohoAuthRules.refreshFields(clientID: "c", secret: "", refreshToken: "r")), as: UTF8.self)
        XCTAssertTrue(refresh.contains("grant_type=refresh_token") && refresh.contains("refresh_token=r"))
    }

    func testRefreshTwoMinutesBeforeExpiry() {
        let now = Date(timeIntervalSince1970: 1000)
        XCTAssertFalse(ZohoTokenRules.needsRefresh(expiresAt: now.addingTimeInterval(121), now: now))
        XCTAssertTrue(ZohoTokenRules.needsRefresh(expiresAt: now.addingTimeInterval(120), now: now))
        XCTAssertTrue(ZohoTokenRules.needsRefresh(expiresAt: now.addingTimeInterval(-5), now: now))
    }

    func testTokenAnswers() {
        let ok = #"{"access_token":"A","refresh_token":"R","expires_in":3600,"api_domain":"https://www.zohoapis.in","token_type":"Bearer"}"#
        XCTAssertEqual(ZohoTokenRules.parse(Data(ok.utf8)), .tokens(access: "A", refresh: "R", expiresIn: 3600, apiDomain: "https://www.zohoapis.in"))
        XCTAssertEqual(ZohoTokenRules.parse(Data(#"{"error":"invalid_code"}"#.utf8)), .error("invalid_code"))
        XCTAssertEqual(ZohoTokenRules.parse(Data("nope".utf8)), .error("unreadable"))
    }

    func testRefreshAnswerKeepsTheOldRefreshToken() {
        let old = ZohoTokenSet(accessToken: "old", refreshToken: "R", expiresAt: Date(), region: .in)
        let answer = ZohoTokenAnswer.tokens(access: "new", refresh: nil, expiresIn: 3600, apiDomain: nil)
        let now = Date(timeIntervalSince1970: 5)
        let merged = ZohoTokenRules.merge(answer, previous: old, accountsServer: nil, location: nil, now: now)
        XCTAssertEqual(merged?.refreshToken, "R")
        XCTAssertEqual(merged?.accessToken, "new")
        XCTAssertEqual(merged?.region, .in)
        XCTAssertEqual(merged?.expiresAt, now.addingTimeInterval(3600))
        // A first sign-in with no refresh token is no sign-in.
        XCTAssertNil(ZohoTokenRules.merge(answer, previous: nil, accountsServer: nil, location: "in", now: now))
    }
}
