import XCTest

final class LabObserverPointerTests: XCTestCase {
    func testAPointMapsThroughTheLetterboxedPicture() {
        let picture = CGRect(x: 100, y: 0, width: 800, height: 450)
        let mid = LabObserverPointerRules.unit(CGPoint(x: 500, y: 225), picture: picture)
        XCTAssertEqual(mid?.x, 0.5); XCTAssertEqual(mid?.y, 0.5)
        let corner = LabObserverPointerRules.unit(CGPoint(x: 900, y: 450), picture: picture)
        XCTAssertEqual(corner?.x, 1); XCTAssertEqual(corner?.y, 1)
        XCTAssertNil(LabObserverPointerRules.unit(CGPoint(x: 50, y: 225), picture: picture), "on the black bar")
        XCTAssertNil(LabObserverPointerRules.unit(.zero, picture: .zero))
    }

    func testAtMostThirtyPositionsASecondAndTheNewestWins() {
        var c = LabPointerCoalescer()
        XCTAssertEqual(c.offer(CGPoint(x: 0.1, y: 0), at: 10), .send(CGPoint(x: 0.1, y: 0)))
        guard case .wait(let delay) = c.offer(CGPoint(x: 0.2, y: 0), at: 10.01) else { return XCTFail("held") }
        XCTAssertEqual(delay, 1.0 / 30 - 0.01, accuracy: 0.0001)
        XCTAssertEqual(c.offer(CGPoint(x: 0.3, y: 0), at: 10.02), .held)
        XCTAssertEqual(c.flush(at: 10.034), CGPoint(x: 0.3, y: 0))
        XCTAssertNil(c.flush(at: 10.05))
        guard case .wait = c.offer(CGPoint(x: 0.4, y: 0), at: 10.04) else { return XCTFail("the flush counts as a send") }
        c.reset()
        XCTAssertNil(c.flush(at: 10.1))
        XCTAssertEqual(c.offer(CGPoint(x: 0.5, y: 0), at: 10.2), .send(CGPoint(x: 0.5, y: 0)))
    }

    func testTheDotFadesAfterASecondAndTheRippleEnds() {
        var trail = PointerTrail()
        trail.move(x: 0.2, y: 0.2, at: 5)
        trail.click(x: 0.3, y: 0.2, at: 5.1)
        XCTAssertEqual(trail.frame(at: 5.2).head?.alpha, 1)
        XCTAssertEqual(trail.frame(at: 5.2).trail.count, 2)
        XCTAssertEqual(trail.frame(at: 5.2).ripples.count, 1)
        XCTAssertEqual(trail.frame(at: 5.1 + 0.85).head?.alpha ?? 0, 0.5, accuracy: 0.001)
        XCTAssertTrue(trail.frame(at: 5.1 + 0.85).ripples.isEmpty)
        XCTAssertTrue(trail.frame(at: 6.2).isEmpty)
        trail.move(x: 0.9, y: 0.9, at: 7)
        XCTAssertEqual(trail.frame(at: 7).trail.count, 1, "no line from where it was before the pause")
        trail.hide()
        XCTAssertTrue(trail.frame(at: 7).isEmpty)
    }

    func testThePlayerRedrawsFromTheTakeAndTurningTheToolOffClearsIt() {
        let track = LabPointerTrack(t: [1000, 1100, 4000], x: [0.1, 0.2, 0.8], y: [0.5, 0.5, 0.5],
                                    clicks: [LabPointerClick(t: 1100, x: 0.2, y: 0.5, button: "left")])
        let at = LabObserverPointerRules.trail(track, offs: [], atMs: 1200).frame(at: 1.2)
        XCTAssertEqual(at.head?.x, 0.2); XCTAssertEqual(at.ripples.count, 1)
        XCTAssertTrue(LabObserverPointerRules.trail(track, offs: [1150], atMs: 1200).frame(at: 1.2).isEmpty)
        XCTAssertTrue(LabObserverPointerRules.trail(track, offs: [], atMs: 3000).frame(at: 3).isEmpty)
        XCTAssertTrue(LabObserverPointerRules.trail(track, offs: [], atMs: 900).frame(at: 0.9).isEmpty)
        let spans = LabObserverPointerRules.spans(track, offs: [4300])
        XCTAssertEqual(spans.map(\.start), [1000, 4000])
        XCTAssertEqual(spans.map(\.end), [2100, 4300])
    }

    func testTheTakeKeepsTenPositionsASecondAndEveryClick() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let take = LabTakeFiles.takeURL(name: "Take 1", in: folder)
        var log = LabObserverPointerLog(take: take, folderNames: ["d1": "Lab Mac"])
        for i in 0..<30 { log.move(device: "d1", atMs: i * 34, x: 0.5, y: 0.5) }
        log.click(device: "d1", atMs: 1050, x: 0.25, y: 0.75)
        log.move(device: "unknown", atMs: 2000, x: 0.5, y: 0.5)
        log.flush()
        XCTAssertNotNil(LabPointerStore.load(device: "Lab Mac.observer", for: take), "the live file, for a take cut short")
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(LabTakeRules.pointerDevicesToFinish(takeName: "Take 1", inFolderNames: names), ["Lab Mac.observer"])
        log.finish()
        let track = try XCTUnwrap(LabPointerStore.load(device: "Lab Mac.observer", for: take))
        XCTAssertEqual(track.count, 10)
        XCTAssertEqual(track.clicks.map(\.t), [1050])
        XCTAssertNil(LabPointerStore.load(device: "Lab Mac", for: take), "the tester's own pointer file is another one")
    }

    func testWhyAPointerMessageIsDropped() {
        XCTAssertNil(LabObserverPointerRules.dropReason(sessionRunning: true, preview: false, capable: true))
        XCTAssertEqual(LabObserverPointerRules.dropReason(sessionRunning: false, preview: false, capable: true), "no session running")
        XCTAssertEqual(LabObserverPointerRules.dropReason(sessionRunning: true, preview: true, capable: true), "the session is a preview")
        XCTAssertEqual(LabObserverPointerRules.dropReason(sessionRunning: true, preview: false, capable: false), "the device does not list the pointer capability")
    }

    func testTheWireAndTheEventLog() throws {
        for message in [HostMessage.pointerMove(x: 0.5, y: 0.25), .pointerClick(x: 0.5, y: 0.25), .pointerHide] {
            let text = LabWire.host(message)
            XCTAssertTrue(text.contains("\"pointer."), text)
            XCTAssertEqual(try JSONDecoder().decode(HostMessage.self, from: Data(text.utf8)), message)
        }
        XCTAssertTrue(LabCapabilities(["pointer"]).has(.pointer))
        let click = LabEventRules.pointer(.pointerClick, at: 40, device: "d1", x: 0.5, y: 0.25)
        XCTAssertEqual(click.actor, .observer)
        let line = try XCTUnwrap(LabEventRules.jsonLine(click))
        XCTAssertEqual(LabEventRules.parseLines(line), [click])
        let items = LabTimelineRules.items(events: [click], notes: [], deviceNames: ["d1": "Lab Mac"])
        XCTAssertEqual(items.first?.text, "Pointed \u{201C}look here\u{201D} on Lab Mac")
    }
}
