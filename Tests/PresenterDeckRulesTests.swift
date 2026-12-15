import XCTest

// Spec: stage-mode: an uploaded HTML deck (.html or .zip) plays like a live link.
final class PresenterDeckRulesTests: XCTestCase {
    // Spec: stage-mode S3
    func testUploadKind() {
        XCTAssertEqual(PresenterDeckRules.uploadKind(head: Data("%PDF-1.7".utf8), filename: "a.pdf"), .pdf)
        XCTAssertEqual(PresenterDeckRules.uploadKind(head: Data("%PDF-1.7".utf8), filename: "weird.html"), .pdf, "bytes win over the name")
        XCTAssertEqual(PresenterDeckRules.uploadKind(head: Data([0x50, 0x4B, 3, 4, 0]), filename: "deck.zip"), .zip)
        XCTAssertEqual(PresenterDeckRules.uploadKind(head: Data("<section>".utf8), filename: "talk.HTML"), .html)
        XCTAssertEqual(PresenterDeckRules.uploadKind(head: Data("<!DOCTYPE html><title>x".utf8), filename: nil), .html)
        XCTAssertEqual(PresenterDeckRules.uploadKind(head: Data("hello".utf8), filename: "notes.txt"), .unknown)
        XCTAssertEqual(PresenterDeckRules.uploadKind(head: Data(), filename: nil), .unknown)
    }

    // Spec: stage-mode S6 (no zip-slip)
    func testSafeEntries() {
        for ok in ["index.html", "deck/index.html", "assets/img/a.jpg", "a b/c.js"] { XCTAssertTrue(PresenterDeckRules.isSafeEntry(ok), ok) }
        for bad in ["", "/etc/passwd", "../x", "a/../../x", "a/..", "..\\x", "~/x", "a\0b"] { XCTAssertFalse(PresenterDeckRules.isSafeEntry(bad), bad) }
    }

    // Spec: stage-mode S6
    func testInsideTheFolder() {
        XCTAssertTrue(PresenterDeckRules.isInside(base: "/tmp/site-1", path: "/tmp/site-1/a/b.js"))
        XCTAssertTrue(PresenterDeckRules.isInside(base: "/tmp/site-1", path: "/tmp/site-1"))
        XCTAssertFalse(PresenterDeckRules.isInside(base: "/tmp/site-1", path: "/tmp/site-10/a"), "a sibling with the same prefix is outside")
        XCTAssertFalse(PresenterDeckRules.isInside(base: "/tmp/site-1", path: "/tmp/site-1/../x"))
        XCTAssertFalse(PresenterDeckRules.isInside(base: "/tmp/site-1", path: "/etc/passwd"))
    }

    // Spec: stage-mode
    func testEntryPage() {
        XCTAssertEqual(PresenterDeckRules.entryPage(files: ["index.html", "a.html", "assets/x.js"]), "index.html")
        XCTAssertEqual(PresenterDeckRules.entryPage(files: ["talk.html", "assets/x.js"]), "talk.html")
        XCTAssertNil(PresenterDeckRules.entryPage(files: ["a.html", "b.html"]))
        XCTAssertEqual(PresenterDeckRules.entryPage(files: ["deck/index.html", "deck/a.js", "__MACOSX/deck/._index.html"]), "deck/index.html")
        XCTAssertEqual(PresenterDeckRules.entryPage(files: ["deck/talk.html", "deck/css/s.css", ".DS_Store"]), "deck/talk.html")
        XCTAssertNil(PresenterDeckRules.entryPage(files: ["one/index.html", "two/index.html"]))
        XCTAssertNil(PresenterDeckRules.entryPage(files: ["a.js"]))
        XCTAssertNil(PresenterDeckRules.entryPage(files: []))
    }

    // Spec: stage-mode
    func testMimeTypes() {
        let want: [String: String] = ["a.html": "text/html; charset=utf-8", "a.js": "application/javascript; charset=utf-8", "a.css": "text/css; charset=utf-8",
            "a.svg": "image/svg+xml", "a.png": "image/png", "a.jpg": "image/jpeg", "a.JPEG": "image/jpeg", "a.webp": "image/webp", "a.gif": "image/gif",
            "a.mp4": "video/mp4", "a.webm": "video/webm", "a.woff": "font/woff", "a.woff2": "font/woff2", "a.json": "application/json; charset=utf-8",
            "a.xyz": "application/octet-stream"]
        for (k, v) in want { XCTAssertEqual(PresenterDeckRules.mimeType(forPath: k), v, k) }
    }

    // Spec: stage-mode S6
    func testRequestPaths() {
        XCTAssertTrue(PresenterDeckRules.isSafeRequestPath("assets/a.jpg"))
        XCTAssertTrue(PresenterDeckRules.isSafeRequestPath(""))
        XCTAssertFalse(PresenterDeckRules.isSafeRequestPath("../x"))
        XCTAssertFalse(PresenterDeckRules.isSafeRequestPath("a/../../x"))
    }

    // Spec: stage-mode S3, S6
    func testDeckAndSiteRoutesCarryTheTokenInThePath() {
        XCTAssertEqual(PresenterRules.route(path: "/present/deck/TOK/assets/a.jpg"), .deck(token: "TOK", path: "assets/a.jpg"))
        XCTAssertEqual(PresenterRules.route(path: "/present/deck/TOK/"), .deck(token: "TOK", path: ""))
        XCTAssertEqual(PresenterRules.route(path: "/present/deck/TOK"), .deck(token: "TOK", path: ""))
        XCTAssertEqual(PresenterRules.route(path: "/present/site/TOK/a/b.js"), .site(token: "TOK", path: "a/b.js"))
        XCTAssertNil(PresenterRules.route(path: "/present/deck/"))
        XCTAssertEqual(PresenterRules.route(path: "/present/link"), .link)
        XCTAssertEqual(PresenterRoute.link.method, "POST")
    }
}
