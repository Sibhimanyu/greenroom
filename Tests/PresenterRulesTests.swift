import XCTest

// Spec: stage-mode S3, S4, S6: the presenter routes, their token and the upload rules.
final class PresenterRulesTests: XCTestCase {
    // Spec: stage-mode S3
    func testRoutesByPath() {
        XCTAssertEqual(PresenterRules.route(path: "/present"), .page)
        XCTAssertEqual(PresenterRules.route(path: "/present/"), .page)
        XCTAssertEqual(PresenterRules.route(path: "/present.js"), .script)
        XCTAssertEqual(PresenterRules.route(path: "/present.css"), .style)
        XCTAssertEqual(PresenterRules.route(path: "/present/upload"), .upload)
        XCTAssertEqual(PresenterRules.route(path: "/present/ws"), .socket)
        XCTAssertNil(PresenterRules.route(path: "/ws"), "the phone's socket is not the presenter's")
        XCTAssertNil(PresenterRules.route(path: "/cam"))
        XCTAssertNil(PresenterRules.route(path: "/present/other"))
    }

    // Spec: stage-mode S3.1
    func testSlideRouteReadsIndexAndClampsWidth() {
        XCTAssertEqual(PresenterRules.route(path: "/present/slide/3.png"), .slide(index: 3, width: 1920))
        XCTAssertEqual(PresenterRules.route(path: "/present/slide/0.png", query: ["w": "1280"]), .slide(index: 0, width: 1280))
        XCTAssertEqual(PresenterRules.route(path: "/present/slide/0.png", query: ["w": "99999"]), .slide(index: 0, width: 4096))
        XCTAssertEqual(PresenterRules.route(path: "/present/slide/0.png", query: ["w": "5"]), .slide(index: 0, width: 200))
        XCTAssertEqual(PresenterRules.route(path: "/present/slide/0.png", query: ["w": "x"]), .slide(index: 0, width: 1920))
        XCTAssertNil(PresenterRules.route(path: "/present/slide/-1.png"))
        XCTAssertNil(PresenterRules.route(path: "/present/slide/a.png"))
        XCTAssertNil(PresenterRules.route(path: "/present/slide/.png"))
        XCTAssertNil(PresenterRules.route(path: "/present/slide/1"))
    }

    // Spec: stage-mode S3
    func testEachRouteHasOneMethod() {
        XCTAssertEqual(PresenterRoute.upload.method, "POST")

        XCTAssertEqual(PresenterRoute.page.method, "GET")
        XCTAssertEqual(PresenterRoute.socket.method, "GET")
        XCTAssertEqual(PresenterRoute.slide(index: 1, width: 800).method, "GET")
    }

    // Spec: stage-mode S6
    func testTokenMustMatch() {
        let t = WifiCamWire.makeToken()
        XCTAssertTrue(PresenterRules.authorized(query: ["k": t], token: t))
        XCTAssertFalse(PresenterRules.authorized(query: ["k": t + "x"], token: t))
        XCTAssertFalse(PresenterRules.authorized(query: ["k": "wrong"], token: t))
        XCTAssertFalse(PresenterRules.authorized(query: [:], token: t))
        XCTAssertFalse(PresenterRules.authorized(query: ["k": ""], token: t))
    }

    // Spec: stage-mode S6
    func testPresenterTokenDiffersFromAnotherMakeAndAddressCarriesIt() {
        XCTAssertNotEqual(WifiCamWire.makeToken(), WifiCamWire.makeToken())
        XCTAssertEqual(PresenterRules.pageURL(ip: "192.168.1.5", httpsPort: 8743, token: "abc")?.absoluteString,
                       "https://192.168.1.5:8743/present?k=abc")
    }

    // Spec: stage-mode S3.1
    func testUploadVerdict() {
        XCTAssertEqual(PresenterRules.uploadVerdict(contentLength: "1000"), .ok(length: 1000))
        XCTAssertEqual(PresenterRules.uploadVerdict(contentLength: String(PresenterRules.maxUploadBytes)), .ok(length: PresenterRules.maxUploadBytes))
        guard case .refuse(let big, _) = PresenterRules.uploadVerdict(contentLength: String(PresenterRules.maxUploadBytes + 1)) else { return XCTFail() }
        XCTAssertEqual(big, 413)
        guard case .refuse(let none, _) = PresenterRules.uploadVerdict(contentLength: nil) else { return XCTFail() }
        XCTAssertEqual(none, 411)
        guard case .refuse(let zero, _) = PresenterRules.uploadVerdict(contentLength: "0") else { return XCTFail() }
        XCTAssertEqual(zero, 400)
        guard case .refuse(let junk, _) = PresenterRules.uploadVerdict(contentLength: "abc") else { return XCTFail() }
        XCTAssertEqual(junk, 400)
    }

    // Spec: stage-mode S3.1
    func testLooksLikePDF() {
        XCTAssertTrue(PresenterRules.looksLikePDF(Data("%PDF-1.7\n...".utf8)))
        XCTAssertFalse(PresenterRules.looksLikePDF(Data("PK\u{3}\u{4}pptx".utf8)))
        XCTAssertFalse(PresenterRules.looksLikePDF(Data()))
    }

    // Spec: stage-mode S3, S4
    func testMessagesFromThePage() {
        XCTAssertEqual(PresenterRules.parse(#"{"type":"goto","slide":4}"#), .goTo(4))
        XCTAssertEqual(PresenterRules.parse(#"{"type":"goto","slide":-1}"#), .phone(.unknown))
        XCTAssertEqual(PresenterRules.parse(#"{"type":"stop"}"#), .stop)
        XCTAssertEqual(PresenterRules.parse(#"{"type":"hello","mode":"stream"}"#), .hello)
        XCTAssertEqual(PresenterRules.parse(#"{"type":"banana"}"#), .phone(.unknown))
        XCTAssertEqual(PresenterRules.parse(#"{"type":"ping"}"#), .phone(.ping))
        XCTAssertEqual(PresenterRules.parse(#"{"type":"note","text":"hi"}"#), .phone(.note("hi")))
        XCTAssertEqual(PresenterRules.parse("not json"), .phone(.unknown))
    }

    // Spec: stage-mode S3.1
    func testDeckMessage() {
        XCTAssertEqual(PresenterRules.deckMessage(count: 12), #"{"type":"deck","count":12}"#)
    }

    // Spec: stage-mode S3
    func testPresenterRoutesDoNotShadowPhoneFiles() {
        for p in ["/", "/cam", "/cam.js", "/rules.js", "/cam.css", "/ws"] { XCTAssertNil(PresenterRules.route(path: p), p) }
    }

    // Spec: stage-mode S3 (the projector's top layer)
    func testOverlayMessage() {
        XCTAssertEqual(PresenterRules.overlayMessage(title: "Q", body: "Why?"), #"{"card":{"body":"Why?","title":"Q"},"type":"overlay"}"#)
        XCTAssertEqual(PresenterRules.overlayMessage(title: nil, body: nil), #"{"card":null,"type":"overlay"}"#)
    }

    // Spec: stage-mode S8 (one upload at a time, and room on the disk)
    func testUploadRefusals() {
        XCTAssertNil(PresenterRules.uploadRefusal(busy: false, freeBytes: 50 * 1024 * 1024 * 1024))
        XCTAssertNil(PresenterRules.uploadRefusal(busy: false, freeBytes: nil), "an unreadable disk size does not block")
        XCTAssertEqual(PresenterRules.uploadRefusal(busy: true, freeBytes: 50 * 1024 * 1024 * 1024)?.status, 409)
        XCTAssertEqual(PresenterRules.uploadRefusal(busy: false, freeBytes: PresenterRules.minFreeDiskBytes - 1)?.status, 507)
        XCTAssertNil(PresenterRules.uploadRefusal(busy: false, freeBytes: PresenterRules.minFreeDiskBytes))
        XCTAssertEqual(PresenterRules.uploadRefusal(busy: true, freeBytes: 1)?.status, 409)
    }

    // Spec: stage-mode S8 (an idle timeout that does not kill work in progress)
    func testIdleCutSparesWorkInProgress() {
        XCTAssertFalse(PresenterRules.shouldCut(idle: 5, uploading: false, workElapsed: nil, workLimit: 30))
        XCTAssertTrue(PresenterRules.shouldCut(idle: 11, uploading: false, workElapsed: nil, workLimit: 30), "a silent connection is let go")
        XCTAssertFalse(PresenterRules.shouldCut(idle: 60, uploading: false, workElapsed: 20, workLimit: 30), "a reply being worked on is not idle")
        XCTAssertTrue(PresenterRules.shouldCut(idle: 0, uploading: false, workElapsed: 31, workLimit: 30), "work has its own limit")
        XCTAssertFalse(PresenterRules.shouldCut(idle: 15, uploading: true, workElapsed: nil, workLimit: 30), "an upload may pause a few seconds")
        XCTAssertTrue(PresenterRules.shouldCut(idle: 26, uploading: true, workElapsed: nil, workLimit: 30))
        XCTAssertGreaterThan(PresenterRules.mirrorSeconds, PresenterRules.requestSeconds)
        XCTAssertGreaterThan(PresenterRules.linkCheckSeconds, PresenterRules.idleSeconds)
        XCTAssertGreaterThan(PresenterRules.uploadLoadSeconds, PresenterRules.mirrorSeconds)
    }
}
