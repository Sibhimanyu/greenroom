import XCTest

/// The helper's real socket client against a plain POSIX server in this process, speaking the service's side.
final class HelperLinkTests: XCTestCase {
    private func makeServer() throws -> (path: String, accept: () throws -> Int32) {
        let path = NSTemporaryDirectory() + "lh-\(getpid())-\(UInt32.random(in: 0...99999)).sock"
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in for (i, b) in path.utf8.enumerated() { raw[i] = b } }
        let rc = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        XCTAssertEqual(rc, 0)
        listen(s, 1)
        addTeardownBlock { Darwin.close(s); unlink(path) }
        return (path, { Darwin.accept(s, nil, nil) })
    }

    func testLinkAndControllerSpeakTheProtocolOverARealUnixSocket() throws {
        let server = try makeServer()
        let link = HelperLink()
        try link.connect(path: server.path)
        let peer = try server.accept()
        XCTAssertGreaterThanOrEqual(peer, 0)
        defer { Darwin.close(peer) }

        let platform = SyntheticPlatform()
        let controller = HelperController(platform: platform, send: { [weak link] f, d in link?.send(f, droppable: d) ?? false })
        link.onFrame = { controller.handle($0) }
        let closed = expectation(description: "closed")
        link.onClose = { controller.linkClosed(); closed.fulfill() }
        link.startReading()

        func write(_ m: ToHelper) { let d = HelperFraming.encode(.text(HelperJSON.encode(m))); _ = d.withUnsafeBytes { Darwin.write(peer, $0.baseAddress!, d.count) } }
        write(.serviceHello(v: 1))
        write(.captureStart(sessionID: "s1", screen: true, camera: false, mic: true, fps: 30, maxDimension: 320, agentClockUS: 1_000_000))

        var decoder = HelperFraming.Decoder()
        var frames: [HelperFrame] = []
        var buf = [UInt8](repeating: 0, count: 256 * 1024)
        var tv = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(peer, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        let end = Date().addingTimeInterval(10)
        func has(_ f: (HelperFrame) -> Bool) -> Bool { frames.contains(where: f) }
        while Date() < end {
            let n = read(peer, &buf, buf.count)
            if n > 0 { frames += try decoder.feed(Data(buf[0..<n])) }
            let hello = has { if case .text(let t) = $0 { return t.contains("helper.hello") } else { return false } }
            let key = has { if case .binary(let b) = $0 { return b.count > 10 && b[0] == 1 && b[1] == 1 } else { return false } }
            let audio = has { if case .binary(let b) = $0 { return b.count > 10 && b[0] == 3 && b[1] == 4 } else { return false } }
            if hello && key && audio { break }
        }
        XCTAssertTrue(has { if case .text(let t) = $0 { return t.contains("helper.hello") && t.contains("\"display_width\":2880") } else { return false } })
        XCTAssertTrue(has { if case .binary(let b) = $0 { return b.count > 10 && b[0] == 1 && b[1] == 1 } else { return false } }, "screen key frame")
        XCTAssertTrue(has { if case .binary(let b) = $0 { return b.count > 10 && b[0] == 3 && b[1] == 4 } else { return false } }, "mic opus block")

        Darwin.close(peer)          // the service goes away: the helper notices and stops
        wait(for: [closed], timeout: 5)
        XCTAssertTrue(link.isClosed)
        XCTAssertFalse(link.send(.text("x")), "nothing is sent on a closed link")
    }

    func testConnectingToNothingThrows() {
        XCTAssertThrowsError(try HelperLink().connect(path: "/tmp/definitely-not-a-socket-\(getpid())"))
    }
}
