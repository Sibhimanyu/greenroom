import XCTest

// Spec: studio-recording R39.4, the small HTTP reader and writer.
final class WifiCamHTTPTests: XCTestCase {
    private func parse(_ s: String) -> WifiHTTPRequest.Parse { WifiHTTPRequest.parse(Data(s.utf8)) }

    // Spec: studio-recording R39.4
    func testParsesAGetWithQueryAndHeaders() {
        let raw = "GET /cam?k=abc_-&x=a%20b HTTP/1.1\r\nHost: 192.168.1.2:8743\r\nUser-Agent: Test\r\n\r\n"
        guard case .request(let r, let used) = parse(raw) else { return XCTFail("not parsed") }
        XCTAssertEqual(r.method, "GET")
        XCTAssertEqual(r.path, "/cam")
        XCTAssertEqual(r.query["k"], "abc_-")
        XCTAssertEqual(r.query["x"], "a b")
        XCTAssertEqual(r.headers["host"], "192.168.1.2:8743")
        XCTAssertEqual(used, raw.utf8.count)
        XCTAssertFalse(r.isWebSocketUpgrade)
    }

    // Spec: studio-recording R39.4
    func testNeedsTheWholeHead() {
        XCTAssertEqual(parse("GET / HTTP/1.1\r\nHost: x\r\n"), .needMore)
        XCTAssertEqual(parse(""), .needMore)
    }

    // Spec: studio-recording R39.4
    func testRejectsGarbageAndHugeHeads() {
        XCTAssertEqual(parse("hello\r\n\r\n"), .invalid)
        XCTAssertEqual(parse("GET nothing HTTP/1.1\r\n\r\n"), .invalid)
        XCTAssertEqual(parse("GET / HTTP/1.1\r\nbroken header\r\n\r\n"), .invalid)
        XCTAssertEqual(WifiHTTPRequest.parse(Data(repeating: 0x41, count: WifiHTTPRequest.maxHeadBytes + 10)), .invalid)
    }

    // Spec: studio-recording R39.4
    func testDetectsAWebSocketUpgrade() {
        let raw = "GET /ws?k=T HTTP/1.1\r\nHost: h\r\nUpgrade: websocket\r\nConnection: keep-alive, Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n"
        guard case .request(let r, _) = parse(raw) else { return XCTFail() }
        XCTAssertTrue(r.isWebSocketUpgrade)
        XCTAssertEqual(r.headers["sec-websocket-key"], "dGhlIHNhbXBsZSBub25jZQ==")
    }

    // Spec: studio-recording R39.4
    func testResponseHasLengthAndNoStore() {
        let d = WifiHTTPResponse.make(status: 404, body: Data("no".utf8))
        let s = String(decoding: d, as: UTF8.self)
        XCTAssertTrue(s.hasPrefix("HTTP/1.1 404 Not Found\r\n"))
        XCTAssertTrue(s.contains("Content-Length: 2\r\n"))
        XCTAssertTrue(s.contains("Cache-Control: no-store"))
        XCTAssertTrue(s.hasSuffix("\r\n\r\nno"))
        XCTAssertEqual(WifiHTTPResponse.contentType(forFile: "cam.js"), "application/javascript; charset=utf-8")
        XCTAssertEqual(WifiHTTPResponse.contentType(forFile: "cam.css"), "text/css; charset=utf-8")
        XCTAssertEqual(WifiHTTPResponse.contentType(forFile: "intro.html"), "text/html; charset=utf-8")
    }
}
