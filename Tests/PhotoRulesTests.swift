import XCTest

final class PhotoRulesTests: XCTestCase {
    func testTheDomainAndSignInPageFollowThePhotoHost() {
        XCTAssertEqual(PhotoRules.domain(photoHost: "contacts.zoho.in"), "zoho.in")
        XCTAssertEqual(PhotoRules.domain(photoHost: nil), "zoho.com")
        XCTAssertEqual(PhotoRules.domain(photoHost: "bad host"), "zoho.com")
        XCTAssertEqual(PhotoRules.signInURL(photoHost: "contacts.zoho.in")?.absoluteString, "https://accounts.zoho.in/signin")
        XCTAssertEqual(PhotoRules.signInURL(photoHost: nil)?.absoluteString, "https://accounts.zoho.com/signin")
    }

    func testThePhotoURLIsTheThumbWithNoPhotoAs404() {
        XCTAssertEqual(PhotoRules.photoURL(photoHost: "contacts.zoho.in", zuid: "123")?.absoluteString,
                       "https://contacts.zoho.in/file?t=user&ID=123&fs=thumb&nps=404")
        XCTAssertEqual(PhotoRules.photoURL(photoHost: nil, zuid: " 5 ")?.host, "contacts.zoho.com")
        XCTAssertNil(PhotoRules.photoURL(photoHost: nil, zuid: ""))
        XCTAssertNil(PhotoRules.photoURL(photoHost: nil, zuid: "1&x=2"))
        // A host with a path or scheme in it is not used.
        XCTAssertEqual(PhotoRules.photoURL(photoHost: "https://evil.com/", zuid: "1")?.host, "contacts.zoho.com")
    }

    func testCookiesGoOnlyToTheirOwnHost() {
        XCTAssertTrue(PhotoRules.cookieApplies(cookieDomain: ".zoho.in", toHost: "contacts.zoho.in"))
        XCTAssertTrue(PhotoRules.cookieApplies(cookieDomain: "contacts.zoho.in", toHost: "contacts.zoho.in"))
        XCTAssertFalse(PhotoRules.cookieApplies(cookieDomain: "accounts.zoho.in", toHost: "contacts.zoho.in"))
        XCTAssertFalse(PhotoRules.cookieApplies(cookieDomain: ".zoho.com", toHost: "contacts.zoho.in"))
        XCTAssertFalse(PhotoRules.cookieApplies(cookieDomain: ".google.com", toHost: "contacts.zoho.in"))
        XCTAssertFalse(PhotoRules.cookieApplies(cookieDomain: "", toHost: "contacts.zoho.in"))
        XCTAssertFalse(PhotoRules.cookieApplies(cookieDomain: "oho.in", toHost: "contacts.zoho.in"))
    }

    func testZohoCookiesAreTheDataCentresOwn() {
        XCTAssertTrue(PhotoRules.isZohoCookie(domain: "accounts.zoho.in", zohoDomain: "zoho.in"))
        XCTAssertTrue(PhotoRules.isZohoCookie(domain: ".zoho.in", zohoDomain: "zoho.in"))
        XCTAssertFalse(PhotoRules.isZohoCookie(domain: ".zoho.com", zohoDomain: "zoho.in"))
        XCTAssertFalse(PhotoRules.isZohoCookie(domain: "notzoho.in", zohoDomain: "zoho.in"))
        XCTAssertTrue(PhotoRules.isSessionCookie(name: "_iamadt"))
        XCTAssertFalse(PhotoRules.isSessionCookie(name: "iamcsr"))
    }

    func testAnswersAreKeptADayAndMissesAnHour() {
        XCTAssertTrue(PhotoRules.isFresh(kind: .hit, age: 23 * 3600))
        XCTAssertFalse(PhotoRules.isFresh(kind: .hit, age: 24 * 3600))
        XCTAssertTrue(PhotoRules.isFresh(kind: .miss, age: 3599))
        XCTAssertFalse(PhotoRules.isFresh(kind: .miss, age: 3600))
        XCTAssertFalse(PhotoRules.isFresh(kind: .hit, age: -1))
    }

    func testFileNamesAreHashedAndIgnoreCase() {
        let a = PhotoRules.fileName(email: "Asha@Z.com ", kind: .hit)
        XCTAssertEqual(a, PhotoRules.fileName(email: "asha@z.com", kind: .hit))
        XCTAssertFalse(a.contains("asha"))
        XCTAssertTrue(a.hasSuffix(".img"))
        XCTAssertTrue(PhotoRules.fileName(email: "asha@z.com", kind: .miss).hasSuffix(".miss"))
        XCTAssertEqual(a.dropLast(4), PhotoRules.fileName(email: "asha@z.com", kind: .miss).dropLast(5))
        XCTAssertNotEqual(a, PhotoRules.fileName(email: "other@z.com", kind: .hit))
    }

    func testOnlyARealPictureCounts() {
        XCTAssertTrue(PhotoRules.isPicture(status: 200, contentType: "image/jpeg", pixelsWide: 64, pixelsHigh: 64))
        XCTAssertFalse(PhotoRules.isPicture(status: 404, contentType: "image/jpeg", pixelsWide: 64, pixelsHigh: 64))
        XCTAssertFalse(PhotoRules.isPicture(status: 200, contentType: "text/html", pixelsWide: 64, pixelsHigh: 64))
        XCTAssertFalse(PhotoRules.isPicture(status: 200, contentType: nil, pixelsWide: 64, pixelsHigh: 64))
        XCTAssertFalse(PhotoRules.isPicture(status: 200, contentType: "image/gif", pixelsWide: 1, pixelsHigh: 1))
        XCTAssertFalse(PhotoRules.isPicture(status: 200, contentType: "image/png", pixelsWide: 7, pixelsHigh: 64))
    }

    func testBatchesAreLowerCasedDedupedAndAtMost50() {
        XCTAssertEqual(PhotoRules.batches(["A@z.com", "a@z.com", " ", "junk", "b@z.com"]), [["a@z.com", "b@z.com"]])
        let many = (1...120).map { "p\($0)@z.com" }
        XCTAssertEqual(PhotoRules.batches(many).map(\.count), [50, 50, 20])
        XCTAssertEqual(PhotoRules.batches([]), [])
    }
}
