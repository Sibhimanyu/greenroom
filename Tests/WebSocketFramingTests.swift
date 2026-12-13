import XCTest

// Spec: studio-recording R39.4, RFC 6455 server side.
final class WebSocketFramingTests: XCTestCase {
    /// A client frame as a browser writes it: masked.
    private func clientFrame(_ opcode: UInt8, _ payload: [UInt8], fin: Bool = true, mask: [UInt8] = [0x37, 0xfa, 0x21, 0x3d]) -> Data {
        var d = [UInt8]()
        d.append((fin ? 0x80 : 0) | opcode)
        let n = payload.count
        if n < 126 { d.append(0x80 | UInt8(n)) }
        else if n <= 0xFFFF { d.append(0x80 | 126); d.append(UInt8(n >> 8)); d.append(UInt8(n & 0xFF)) }
        else { d.append(0x80 | 127); for s in stride(from: 56, through: 0, by: -8) { d.append(UInt8((UInt64(n) >> UInt64(s)) & 0xFF)) } }
        d.append(contentsOf: mask)
        for (i, b) in payload.enumerated() { d.append(b ^ mask[i % 4]) }
        return Data(d)
    }

    // Spec: studio-recording R39.4
    func testAcceptKeyMatchesTheRFCExample() {
        XCTAssertEqual(WebSocketHandshake.acceptKey(for: "dGhlIHNhbXBsZSBub25jZQ=="), "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=")
        let r = String(decoding: WebSocketHandshake.upgradeResponse(clientKey: "dGhlIHNhbXBsZSBub25jZQ=="), as: UTF8.self)
        XCTAssertTrue(r.hasPrefix("HTTP/1.1 101 Switching Protocols\r\n"))
        XCTAssertTrue(r.contains("Sec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=\r\n"))
        XCTAssertTrue(r.hasSuffix("\r\n\r\n"))
    }

    // Spec: studio-recording R39.4
    func testDecodesTheRFCMaskedHello() {
        var p = WebSocketParser()
        p.append(Data([0x81, 0x85, 0x37, 0xfa, 0x21, 0x3d, 0x7f, 0x9f, 0x4d, 0x51, 0x58]))
        XCTAssertEqual(p.next(), .message(.text("Hello")))
        XCTAssertEqual(p.next(), .needMore)
    }

    // Spec: studio-recording R39.4
    func testEncodesUnmaskedWithEachLengthForm() {
        XCTAssertEqual(Array(WebSocketEncoder.text("Hello")), [0x81, 0x05, 0x48, 0x65, 0x6c, 0x6c, 0x6f])
        let mid = WebSocketEncoder.frame(.binary, Data(count: 300))
        XCTAssertEqual(Array(mid.prefix(4)), [0x82, 126, 0x01, 0x2C])
        XCTAssertEqual(mid.count, 4 + 300)
        let big = WebSocketEncoder.frame(.binary, Data(count: 70_000))
        XCTAssertEqual(Array(big.prefix(10)), [0x82, 127, 0, 0, 0, 0, 0, 1, 0x11, 0x70])
        XCTAssertEqual(Array(WebSocketEncoder.close(code: 4000, reason: "replaced").prefix(4)), [0x88, 10, 0x0F, 0xA0])
    }

    // Spec: studio-recording R39.4
    func testDecodes16And64BitLengths() {
        var p = WebSocketParser()
        let a = (0..<300).map { UInt8($0 & 0xFF) }
        let b = (0..<70_000).map { UInt8(($0 * 7) & 0xFF) }
        p.append(clientFrame(2, a)); p.append(clientFrame(2, b))
        XCTAssertEqual(p.next(), .message(.binary(Data(a))))
        XCTAssertEqual(p.next(), .message(.binary(Data(b))))
    }

    // Spec: studio-recording R39.4
    func testWaitsForPartialFramesByteByByte() {
        var p = WebSocketParser()
        let f = clientFrame(1, Array("hi there".utf8))
        for (i, byte) in f.enumerated() {
            XCTAssertEqual(p.next(), .needMore)
            p.append(Data([byte]))
            if i < f.count - 1 { XCTAssertEqual(p.next(), .needMore) }
        }
        XCTAssertEqual(p.next(), .message(.text("hi there")))
    }

    // Spec: studio-recording R39.4
    func testJoinsFragmentsAndAllowsAPingBetween() {
        var p = WebSocketParser()
        p.append(clientFrame(2, [1, 2], fin: false))
        p.append(clientFrame(9, [9]))
        p.append(clientFrame(0, [3], fin: false))
        p.append(clientFrame(0, [4, 5], fin: true))
        XCTAssertEqual(p.next(), .message(.ping(Data([9]))))
        XCTAssertEqual(p.next(), .message(.binary(Data([1, 2, 3, 4, 5]))))
    }

    // Spec: studio-recording R39.4
    func testCloseCarriesCodeAndReason() {
        var p = WebSocketParser()
        p.append(clientFrame(8, [0x03, 0xE8] + Array("bye".utf8)))
        XCTAssertEqual(p.next(), .message(.close(code: 1000, reason: "bye")))
        p.append(clientFrame(8, []))
        XCTAssertEqual(p.next(), .message(.close(code: nil, reason: "")))
    }

    // Spec: studio-recording R39.4
    func testRefusesUnmaskedOversizedAndBrokenFrames() {
        var a = WebSocketParser()
        a.append(Data([0x81, 0x01, 0x41]))
        guard case .failure = a.next() else { return XCTFail("unmasked") }

        var b = WebSocketParser()   // a 9 MB frame header, over the 8 MB cap
        b.append(Data([0x82, 0x80 | 127, 0, 0, 0, 0, 0, 0x90, 0, 0, 1, 2, 3, 4]))
        guard case .failure = b.next() else { return XCTFail("too big") }
        XCTAssertEqual(b.next(), .failure("frame too large"), "stays failed")

        var c = WebSocketParser()
        c.append(clientFrame(0, [1]))
        guard case .failure = c.next() else { return XCTFail("stray continuation") }

        var d = WebSocketParser()
        d.append(clientFrame(9, [1], fin: false))
        guard case .failure = d.next() else { return XCTFail("fragmented control") }
    }

    // Spec: studio-recording R39.4
    func testManyFramesInOneChunkKeepOrder() {
        var p = WebSocketParser()
        var chunk = Data()
        for i in 0..<50 { chunk.append(clientFrame(2, [UInt8(i)])) }
        p.append(chunk)
        for i in 0..<50 { XCTAssertEqual(p.next(), .message(.binary(Data([UInt8(i)])))) }
        XCTAssertEqual(p.next(), .needMore)
    }
}
