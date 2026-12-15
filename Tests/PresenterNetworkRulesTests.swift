import XCTest

// Spec: stage-mode S8: which hosts the Mac may fetch for the presenter, and the deck origin's small rules.
final class PresenterNetworkRulesTests: XCTestCase {
    func testBlockedHostNames() {
        for h in ["localhost", "LOCALHOST", "foo.localhost", "printer.local", "Mac.LOCAL.", "", "127.0.0.1", "10.0.0.5", "192.168.1.1", "8.8.8.8",
                  "[::1]", "::1", "fe80::1", "2130706433", "0x7f.1", "017700000001", "1.2.3"] {
            XCTAssertTrue(PresenterNetworkRules.isBlockedHost(h), h)
        }
        for h in ["example.com", "www.canva.com", "x.onslate.in", "local.example.com", "notlocalhost.com"] {
            XCTAssertFalse(PresenterNetworkRules.isBlockedHost(h), h)
        }
    }

    func testBlockedAddresses() {
        for a in ["127.0.0.1", "127.9.9.9", "0.0.0.0", "10.1.2.3", "172.16.0.1", "172.31.255.255", "192.168.0.10", "100.64.0.1", "100.127.255.255",
                  "169.254.169.254", "224.0.0.1", "255.255.255.255", "::", "::1", "fc00::1", "fd12:3456::1", "fe80::1", "febf::1", "ff02::1",
                  "::ffff:10.0.0.1", "::ffff:127.0.0.1", "64:ff9b::a00:1", "not an address"] {
            XCTAssertTrue(PresenterNetworkRules.isBlockedAddress(a), a)
        }
        for a in ["8.8.8.8", "93.184.216.34", "172.15.0.1", "172.32.0.1", "100.63.255.255", "100.128.0.1", "192.169.0.1", "2606:4700:4700::1111", "::ffff:8.8.8.8"] {
            XCTAssertFalse(PresenterNetworkRules.isBlockedAddress(a), a)
        }
    }

    func testRedirectsStayOnTheSameSite() {
        let from = URL(string: "https://canva.com/design/x")!
        XCTAssertTrue(PresenterNetworkRules.mayFollowRedirect(from: from, to: URL(string: "https://www.canva.com/design/x")!))
        XCTAssertTrue(PresenterNetworkRules.mayFollowRedirect(from: URL(string: "http://a.example/")!, to: URL(string: "https://a.example/en")!))
        XCTAssertFalse(PresenterNetworkRules.mayFollowRedirect(from: from, to: URL(string: "https://evil.example/")!))
        XCTAssertFalse(PresenterNetworkRules.mayFollowRedirect(from: from, to: URL(string: "https://canva.com.evil.example/")!))
        XCTAssertFalse(PresenterNetworkRules.mayFollowRedirect(from: from, to: URL(string: "file:///etc/passwd")!))
        XCTAssertFalse(PresenterNetworkRules.mayFollowRedirect(from: from, to: URL(string: "http://127.0.0.1/")!))
        XCTAssertTrue(PresenterNetworkRules.isWebURL(URL(string: "http://x.example")!))
        XCTAssertFalse(PresenterNetworkRules.isWebURL(URL(string: "ftp://x.example")!))
    }

    func testEnterTargetStaysOnTheOrigin() {
        XCTAssertEqual(DeckOriginRules.enterTarget(nil), "/")
        XCTAssertEqual(DeckOriginRules.enterTarget("/index.html#s/3"), "/index.html#s/3")
        XCTAssertEqual(DeckOriginRules.enterTarget("/a/b.html?x=1"), "/a/b.html?x=1")
        for bad in ["//evil.example/", "https://evil.example/", "index.html", "/a\\b", "/a\r\nSet-Cookie: x=1", "/a\u{7f}"] {
            XCTAssertNil(DeckOriginRules.enterTarget(bad), bad)
        }
    }

    func testEnterAddressEncodesTheTarget() {
        XCTAssertEqual(DeckOriginRules.enterPathAndQuery(key: "K", to: "/a b/c.html?x=1#s"), "/__enter?k=K&to=/a%20b/c.html%3Fx%3D1%23s")
    }

    func testCookieCarriesTheKey() {
        let set = DeckOriginRules.setCookieValue(key: "KEY")
        XCTAssertTrue(set.hasPrefix("gr_deck=KEY;"))
        for flag in ["HttpOnly", "Secure", "SameSite=None", "Path=/"] { XCTAssertTrue(set.contains(flag), flag) }
        XCTAssertEqual(DeckOriginRules.cookieKey(header: "a=1; gr_deck=KEY; b=2"), "KEY")
        XCTAssertNil(DeckOriginRules.cookieKey(header: "a=1"))
        XCTAssertNil(DeckOriginRules.cookieKey(header: nil))
        XCTAssertTrue(DeckOriginRules.authorized(cookieHeader: "gr_deck=KEY", key: "KEY"))
        XCTAssertFalse(DeckOriginRules.authorized(cookieHeader: "gr_deck=OTHER", key: "KEY"))
        XCTAssertFalse(DeckOriginRules.authorized(cookieHeader: nil, key: "KEY"))
        XCTAssertFalse(DeckOriginRules.authorized(cookieHeader: "gr_deck=", key: ""), "an empty key never opens anything")
    }

    func testMirrorRedirectsAreRewrittenOrRefused() {
        let origin = URL(string: "https://x.example")!
        XCTAssertEqual(DeckOriginRules.rewriteLocation("/next?a=1", origin: origin), "/next?a=1")
        XCTAssertEqual(DeckOriginRules.rewriteLocation("https://x.example/a/b?c=1#d", origin: origin), "/a/b?c=1#d")
        XCTAssertEqual(DeckOriginRules.rewriteLocation("https://www.x.example/a", origin: origin), "/a")
        XCTAssertEqual(DeckOriginRules.rewriteLocation("next.html", origin: origin), "next.html")
        XCTAssertNil(DeckOriginRules.rewriteLocation("https://evil.example/a", origin: origin))
        XCTAssertNil(DeckOriginRules.rewriteLocation("//evil.example/a", origin: origin))
        XCTAssertNil(DeckOriginRules.rewriteLocation("http://127.0.0.1/a", origin: origin))
    }
}
