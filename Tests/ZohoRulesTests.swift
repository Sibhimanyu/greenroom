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

    func testAdminBlockWords() {
        XCTAssertTrue(ZohoAuthRules.looksLikeAdminBlock("Access restricted. This app is restricted by your administrator"))
        XCTAssertFalse(ZohoAuthRules.looksLikeAdminBlock("invalid_code"))
        XCTAssertFalse(ZohoAuthRules.looksLikeAdminBlock(nil))
    }

    func testRefreshTwoMinutesBeforeExpiry() {
        let now = Date(timeIntervalSince1970: 1000)
        XCTAssertFalse(ZohoTokenRules.needsRefresh(expiresAt: now.addingTimeInterval(121), now: now))
        XCTAssertTrue(ZohoTokenRules.needsRefresh(expiresAt: now.addingTimeInterval(120), now: now))
        XCTAssertTrue(ZohoTokenRules.needsRefresh(expiresAt: now.addingTimeInterval(-5), now: now))
    }
}
