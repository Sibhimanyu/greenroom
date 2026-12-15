import XCTest

// Spec: stage-mode S3.2: a pasted link plays live in the page's frame; which link opens as what, and when the Mac mirrors a site.
final class PresenterLinkRulesTests: XCTestCase {
    private func n(_ s: String) -> PresenterLinkRules.Link? { PresenterLinkRules.normalize(s) }

    // Spec: stage-mode S3.2
    func testGoogleSlidesBecomesTheEmbedPlayer() {
        for tail in ["/edit", "/edit?usp=sharing", "/present", "/preview", "/htmlpresent", ""] {
            let l = n("https://docs.google.com/presentation/d/1AbC_dE-f" + tail)
            XCTAssertEqual(l?.url, "https://docs.google.com/presentation/d/1AbC_dE-f/embed?start=false&loop=false&delayms=60000", tail)
            XCTAssertEqual(l?.site, .googleSlides)
            XCTAssertFalse(PresenterLinkRules.needsProbe(l!))
        }
        XCTAssertEqual(n("docs.google.com/presentation/d/XYZ/edit#slide=id.p3")?.url,
                       "https://docs.google.com/presentation/d/XYZ/embed?start=false&loop=false&delayms=60000&slide=id.p3")
        XCTAssertEqual(n("https://docs.google.com/presentation/d/e/2PACX-abc/pub?start=true")?.url,
                       "https://docs.google.com/presentation/d/e/2PACX-abc/embed?start=false&loop=false&delayms=60000")
    }

    // Spec: stage-mode S3.2 (Zoho Show shapes unverified against a real deck)
    func testZohoShowHostsAndShapes() {
        for host in ["show.zoho.com", "show.zoho.in", "show.zoho.eu", "show.zoho.com.au", "show.zoho.jp", "show.zoho.com.cn", "show.zoho.sa", "show.zoho.ca"] {
            for shape in ["/show/publish/abc", "/show/embed/abc"] {
                let l = n("https://\(host)\(shape)")
                XCTAssertEqual(l?.site, .zohoShow(embed: true), host + shape)
                XCTAssertEqual(l?.url, "https://\(host)\(shape)")
                XCTAssertFalse(PresenterLinkRules.needsProbe(l!))
            }
        }
        let open = n("https://show.zoho.com/show/open/abc")
        XCTAssertEqual(open?.site, .zohoShow(embed: false))
        XCTAssertEqual(open?.url, "https://show.zoho.com/show/open/abc")
        XCTAssertEqual(open?.hint, PresenterLinkRules.zohoRefusal)
        XCTAssertTrue(PresenterLinkRules.zohoRefusal.contains("Share") && PresenterLinkRules.zohoRefusal.contains("Embed"))
        XCTAssertEqual(n("https://notshow.zoho.com/x")?.site, .other)
    }

    // Spec: stage-mode S3.2
    func testPowerPointOnlineKeptAndOthersProbed() {
        XCTAssertEqual(n("https://1drv.ms/p/s!Abc")?.site, .powerPoint)
        XCTAssertEqual(n("https://contoso.sharepoint.com/:p:/s/team/abc")?.site, .powerPoint)
        let site = n("https://larynx329-bjtzjcmb.onslate.in/#hook/1")
        XCTAssertEqual(site?.site, .other)
        XCTAssertTrue(PresenterLinkRules.needsProbe(site!))
        XCTAssertEqual(n("pitch.com/public/abc")?.url, "https://pitch.com/public/abc")
    }

    // Spec: stage-mode S3.2
    func testNotALink() {
        for t in ["", "  ", "my slides", "javascript:alert(1)", "file:///etc/passwd", "localhost", "ftp://x.org/a"] { XCTAssertNil(n(t), t) }
    }

    // Spec: stage-mode S3.2 (can the site be framed)
    func testFramingHeaders() {
        let allow = PresenterFrameRules.framingAllowed
        XCTAssertFalse(allow("DENY", nil, nil))
        XCTAssertFalse(allow("deny", nil, nil))
        XCTAssertFalse(allow("SAMEORIGIN", nil, nil))
        XCTAssertFalse(allow(nil, "frame-ancestors 'none'", nil))
        XCTAssertFalse(allow(nil, "default-src 'self'; frame-ancestors 'self'", nil))
        XCTAssertFalse(allow(nil, "frame-ancestors https://example.com https://other.org", nil))
        XCTAssertTrue(allow(nil, "frame-ancestors *", nil))
        XCTAssertTrue(allow(nil, "frame-ancestors https:", nil))
        XCTAssertTrue(allow(nil, "frame-ancestors https://10.0.0.2:8743", "https://10.0.0.2:8743"))
        XCTAssertTrue(allow(nil, "default-src 'self'", nil), "a policy without frame-ancestors allows framing")
        XCTAssertTrue(allow(nil, nil, nil))
        XCTAssertTrue(allow("", "", nil))
        XCTAssertFalse(allow(nil, "script-src 'self', frame-ancestors 'none'", nil), "any one policy forbidding is enough")
    }

    // Spec: stage-mode S3.2
    func testModeAndMirrorAddress() {
        let https = URL(string: "https://a.example/x")!, http = URL(string: "http://a.example/x")!
        XCTAssertEqual(PresenterFrameRules.mode(url: https, xFrameOptions: nil, csp: nil), .direct)
        XCTAssertEqual(PresenterFrameRules.mode(url: https, xFrameOptions: "DENY", csp: nil), .mirror)
        XCTAssertEqual(PresenterFrameRules.mode(url: http, xFrameOptions: nil, csp: nil), .mirror, "plain http is mixed content in our https page")
        let src = PresenterFrameRules.mirrorSource(final: URL(string: "https://x.onslate.in/")!, pasted: URL(string: "https://x.onslate.in/#hook/1")!, token: "TOK")
        XCTAssertEqual(src, "/present/site/TOK/#hook/1")
        XCTAssertEqual(PresenterFrameRules.mirrorSource(final: URL(string: "https://x.org/a/b.html?q=1")!, pasted: URL(string: "https://x.org/a")!, token: "T"), "/present/site/T/a/b.html?q=1")
    }

    // Spec: stage-mode S3.2, S6 (one origin per session, never a host from the request)
    func testUpstreamIsAlwaysTheSessionOrigin() {
        let origin = PresenterFrameRules.origin(of: URL(string: "https://x.onslate.in/deck/#a")!)!
        XCTAssertEqual(origin.absoluteString, "https://x.onslate.in")
        XCTAssertEqual(PresenterFrameRules.upstreamURL(origin: origin, path: "", rawQuery: "")?.absoluteString, "https://x.onslate.in/")
        XCTAssertEqual(PresenterFrameRules.upstreamURL(origin: origin, path: "assets/a b.jpg", rawQuery: "v=2&v=3")?.absoluteString, "https://x.onslate.in/assets/a%20b.jpg?v=2&v=3")
        for bad in ["//evil.com/x", "/etc/passwd", "../x", "a/../../b", "http://evil.com/", "a\\b", "x://y"] {
            XCTAssertNil(PresenterFrameRules.upstreamURL(origin: origin, path: bad, rawQuery: ""), bad)
        }
    }
}
