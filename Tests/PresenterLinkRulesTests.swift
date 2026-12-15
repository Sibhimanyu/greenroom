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
        let src = PresenterFrameRules.mirrorTarget(final: URL(string: "https://x.onslate.in/")!, pasted: URL(string: "https://x.onslate.in/#hook/1")!)
        XCTAssertEqual(src, "/#hook/1")
        XCTAssertEqual(PresenterFrameRules.mirrorTarget(final: URL(string: "https://x.org/a/b.html?q=1")!, pasted: URL(string: "https://x.org/a")!), "/a/b.html?q=1")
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

    // Spec: stage-mode S3.2 (published links are always public; the embed is the same player)
    func testPublishToTheWebLinksBecomeTheEmbed() {
        let want = "https://docs.google.com/presentation/d/e/2PACX-1vTx_abc-DEF/embed?start=false&loop=false&delayms=60000"
        for tail in ["pub?start=true&loop=false&delayms=3000", "embed?start=false", "pub", "embed"] {
            let l = n("https://docs.google.com/presentation/d/e/2PACX-1vTx_abc-DEF/" + tail)
            XCTAssertEqual(l?.url, want, tail)
            XCTAssertEqual(l?.site, .googleSlides)
        }
        for tail in ["edit", "view", "present"] {
            XCTAssertEqual(n("https://docs.google.com/presentation/d/AbC123/" + tail)?.url,
                           "https://docs.google.com/presentation/d/AbC123/embed?start=false&loop=false&delayms=60000", tail)
        }
    }

    // Spec: stage-mode S3.2, S8.4 (the Mac may look at a known player, never mirror it)
    func testKnownPlayersAreLookedAtNotProbedForFraming() {
        for u in ["https://docs.google.com/presentation/d/X/edit", "https://show.zoho.com/show/open/a", "https://1drv.ms/p/s!A"] {
            let l = n(u)!
            XCTAssertTrue(PresenterLinkRules.needsSignInLook(l), u)
            XCTAssertFalse(PresenterLinkRules.needsProbe(l), u)
        }
        XCTAssertFalse(PresenterLinkRules.needsSignInLook(n("https://pitch.com/x")!))
    }

    // Spec: stage-mode S3.2, S8.4 (looks follow redirects inside the player's hosts only)
    func testLookRedirectHosts() {
        let g = PresenterLinkRules.Site.googleSlides
        XCTAssertTrue(PresenterSignInRules.mayFollow(site: g, host: "accounts.google.com"))
        XCTAssertTrue(PresenterSignInRules.mayFollow(site: g, host: "docs.google.com"))
        XCTAssertFalse(PresenterSignInRules.mayFollow(site: g, host: "evil.example.com"))
        XCTAssertFalse(PresenterSignInRules.mayFollow(site: g, host: "docs.google.com.evil.com"))
        XCTAssertTrue(PresenterSignInRules.mayFollow(site: .zohoShow(embed: false), host: "accounts.zoho.in"))
        XCTAssertFalse(PresenterSignInRules.mayFollow(site: .zohoShow(embed: false), host: "zoho.evil.com"))
        XCTAssertTrue(PresenterSignInRules.mayFollow(site: .powerPoint, host: "contoso.sharepoint.com"))
        XCTAssertFalse(PresenterSignInRules.mayFollow(site: .other, host: "docs.google.com"))
    }

    // Spec: stage-mode S3.2 (what Google answered, with no cookies)
    func testGoogleVerdicts() {
        let g = PresenterLinkRules.Site.googleSlides
        func v(_ status: Int, _ host: String = "docs.google.com", _ path: String = "/presentation/d/X/embed", body: String = "") -> PresenterSignInRules.Verdict {
            PresenterSignInRules.verdict(site: g, status: status, finalHost: host, finalPath: path, body: body)
        }
        let blocked = PresenterSignInRules.Verdict.blocked("google-private")
        XCTAssertEqual(v(200, "accounts.google.com", "/v3/signin/identifier"), blocked)
        XCTAssertEqual(v(200, "accounts.google.com", "/ServiceLogin"), blocked)
        XCTAssertEqual(v(200, "docs.google.com", "/ServiceLogin"), blocked)
        XCTAssertEqual(v(401), blocked)
        XCTAssertEqual(v(403), blocked)
        XCTAssertEqual(v(404), blocked)
        XCTAssertEqual(v(200, body: "<h1>Can\u{2019}t access your Google Account</h1>"), blocked)
        XCTAssertEqual(v(200, body: "We can't access this content right now. Try signing in"), blocked)
        // observed: a public deck is 200 with the viewer and no sign-in words
        XCTAssertEqual(v(200, body: "<title>Kit Shipping - Google Slides</title><div class=\"punch-viewer-butter\">"), .open)
        XCTAssertEqual(v(429), .open)
        XCTAssertEqual(v(503), .open)
    }

    // Spec: stage-mode S3.2 (Zoho Show and PowerPoint Online: a sign-in host or 401/403)
    func testZohoAndPowerPointVerdicts() {
        let z = PresenterLinkRules.Site.zohoShow(embed: false)
        XCTAssertEqual(PresenterSignInRules.verdict(site: z, status: 200, finalHost: "accounts.zoho.com", finalPath: "/signin", body: ""), .blocked("zoho-private"))
        XCTAssertEqual(PresenterSignInRules.verdict(site: z, status: 200, finalHost: "show.zoho.com", finalPath: "/show/open/a", body: ""), .open)
        let p = PresenterLinkRules.Site.powerPoint
        XCTAssertEqual(PresenterSignInRules.verdict(site: p, status: 200, finalHost: "login.live.com", finalPath: "/login.srf", body: ""), .blocked("powerpoint-private"))
        XCTAssertEqual(PresenterSignInRules.verdict(site: p, status: 403, finalHost: "onedrive.live.com", finalPath: "/", body: ""), .blocked("powerpoint-private"))
        XCTAssertEqual(PresenterSignInRules.verdict(site: p, status: 404, finalHost: "onedrive.live.com", finalPath: "/", body: ""), .open)
        XCTAssertEqual(PresenterSignInRules.verdict(site: .other, status: 403, finalHost: "x.com", finalPath: "/", body: ""), .open)
    }
}
