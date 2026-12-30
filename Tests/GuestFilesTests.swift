import XCTest

/// Pictures and videos with the guests' pages: the `files` channel as the Mac speaks it.
@MainActor final class GuestFilesTests: XCTestCase {

    private final class Page {
        var texts: [[String: Any]] = []
        var bytes = Data()
        var pieces: [Int] = []
        var buffered = 0
        var name: String? = "Maya"
        var takesPrivate = true
        var line: GuestFileDesk.Line {
            .init(name: { self.name }, takesPrivate: { self.takesPrivate },
                  send: { data, binary in
                      if binary { self.bytes.append(data); self.pieces.append(data.count) }
                      else if let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { self.texts.append(o) }
                      return true
                  }, buffered: { self.buffered })
        }
        var types: [String] { texts.compactMap { $0["type"] as? String } }
    }

    private let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0]) + Data(repeating: 7, count: 40_000)

    private func outgoing(to: String? = nil, from: String? = nil) -> RoomChatOutgoing {
        let media = RoomChatMedia(id: "m", name: "a.jpg", kind: .picture, type: "image/jpeg", bytes: jpeg.count)
        return RoomChatOutgoing(line: "m", media: media, content: .data(jpeg), to: to, text: "look", from: from,
                                fromName: from == nil ? "Host" : "Ben")
    }

    private func say(_ desk: GuestFileDesk, _ key: String, _ message: [String: Any]) {
        desk.hear(key, try! JSONSerialization.data(withJSONObject: message), binary: false)
    }

    func testAFileForEveryoneReachesEachPageButTheSenders() {
        let desk = GuestFileDesk(), a = Page(), b = Page()
        desk.open("a", a.line)
        desk.open("b", b.line)
        var results: [String?] = []
        desk.send(outgoing(from: "direct:a"), progress: { _ in }, done: { results.append($0) })
        XCTAssertTrue(a.texts.isEmpty)
        XCTAssertEqual(b.types, ["file", "file-end"])
        XCTAssertEqual(b.bytes, jpeg)
        XCTAssertTrue(b.pieces.allSatisfy { $0 <= RoomChatMediaRules.piece })
        XCTAssertNil((b.texts[0]["chat"] as? [String: Any])?["to"])
        XCTAssertTrue(results.isEmpty, "not sent until they say they have it")
        say(desk, "b", ["type": "file-ok", "id": "m"])
        XCTAssertEqual(results, [nil])
    }

    func testAPrivateFileGoesToThatGuestAlone() {
        let desk = GuestFileDesk(), a = Page(), b = Page()
        desk.open("a", a.line)
        desk.open("b", b.line)
        desk.send(outgoing(to: "direct:b"), progress: { _ in }, done: { _ in })
        XCTAssertTrue(a.texts.isEmpty)
        XCTAssertEqual((b.texts[0]["chat"] as? [String: Any])?["to"] as? String, "you")
        b.takesPrivate = false
        XCTAssertFalse(desk.canSend(to: "direct:b"))
        XCTAssertFalse(desk.canSend(to: "direct:gone"))
        XCTAssertFalse(desk.canSend(to: "zoom:1"))
    }

    func testAFullChannelWaits() {
        let desk = GuestFileDesk(), a = Page()
        a.buffered = GuestFileDesk.high
        desk.open("a", a.line)
        desk.send(outgoing(), progress: { _ in }, done: { _ in })
        XCTAssertEqual(a.types, ["file"])
        a.buffered = 0
        desk.pump("a")
        XCTAssertEqual(a.bytes, jpeg)
    }

    func testRefusedIsNotSentAndSomeoneWhoLeftIsNotAFailure() {
        let desk = GuestFileDesk(), a = Page(), b = Page()
        desk.open("a", a.line)
        desk.open("b", b.line)
        var results: [String?] = []
        desk.send(outgoing(), progress: { _ in }, done: { results.append($0) })
        desk.leave("a")
        say(desk, "b", ["type": "file-no", "id": "m", "why": "no"])
        XCTAssertEqual(results, [RoomChatMediaRules.notSentWords])
    }

    func testNoAnswerIsNotSent() {
        let desk = GuestFileDesk(), a = Page()
        var clock: TimeInterval = 0
        desk.now = { clock }
        desk.open("a", a.line)
        var results: [String?] = []
        desk.send(outgoing(), progress: { _ in }, done: { results.append($0) })
        clock = GuestFileDesk.answerSeconds + 1
        desk.tick()
        XCTAssertEqual(results, [RoomChatMediaRules.notSentWords])
    }

    func testWhatAGuestSendsArrivesAsTheirs() {
        let desk = GuestFileDesk(), a = Page()
        var got: [RoomChatArrival] = []
        desk.arrived = { got.append($0) }
        desk.open("a", a.line)
        say(desk, "a", ["type": "file", "id": "p1", "name": "../x.jpg", "mime": "image/jpeg", "bytes": jpeg.count,
                        "chat": ["text": "mine", "to": "host", "from": "Host"]])
        desk.hear("a", jpeg, binary: true)
        say(desk, "a", ["type": "file-end", "id": "p1"])
        guard case .coming(let coming) = got.first, case .came(let line, let content) = got.last else { return XCTFail() }
        XCTAssertEqual([coming.from, coming.fromName, coming.to, coming.text, coming.media.name],
                       ["direct:a", "Maya", "direct:a", "mine", "x.jpg"])
        XCTAssertEqual(line, coming.line)
        XCTAssertEqual(content, .data(jpeg))
        XCTAssertEqual(a.types, ["file-ok"])
    }

    func testWhatMayNotComeIsRefused() {
        let desk = GuestFileDesk(), a = Page()
        var got: [RoomChatArrival] = []
        desk.arrived = { got.append($0) }
        desk.open("a", a.line)
        let header: [String: Any] = ["type": "file", "id": "p", "name": "a", "mime": "image/jpeg", "bytes": 10]
        a.name = nil
        say(desk, "a", header)
        a.name = "Maya"
        say(desk, "a", header.merging(["mime": "image/svg+xml"]) { $1 })
        say(desk, "a", header.merging(["bytes": RoomChatMediaRules.pictureLimit + 1]) { $1 })
        XCTAssertTrue(got.isEmpty)
        XCTAssertEqual(a.types, ["file-no", "file-no", "file-no"])
        // Words that call themselves a picture.
        say(desk, "a", header)
        desk.hear("a", Data("<svg/>    ".utf8), binary: true)
        say(desk, "a", ["type": "file-end", "id": "p"])
        guard case .lost = got.last else { return XCTFail() }
    }

    func testAnAnswerKeepsItsQuoteBothWays() {
        let desk = GuestFileDesk(), a = Page()
        var got: [RoomChatArrival] = []
        desk.arrived = { got.append($0) }
        desk.open("a", a.line)
        var out = outgoing()
        out.quote = RoomChatQuote(name: "Maya", text: "where?")
        desk.send(out, progress: { _ in }, done: { _ in })
        XCTAssertEqual((a.texts[0]["chat"] as? [String: Any])?["reply"] as? [String: String], ["name": "Maya", "text": "where?"])
        say(desk, "a", ["type": "file", "id": "p", "name": "a", "mime": "image/jpeg", "bytes": 10,
                        "chat": ["reply": ["name": "Host", "text": "send it"]]])
        guard case .coming(let coming) = got.last else { return XCTFail() }
        XCTAssertEqual(coming.quote, RoomChatQuote(name: "Host", text: "send it"))
    }

    func testAnOlderPageIsToldInWords() {
        XCTAssertEqual(GuestLinkRules.olderPageWords("Maya", .picture),
                       "Maya sent a picture. Reload this page to see pictures.")
        XCTAssertEqual(GuestLinkRules.olderPageWords("Maya", .video),
                       "Maya sent a video. Reload this page to see videos.")
    }

    func testStopCancelsBothWays() {
        let desk = GuestFileDesk(), a = Page()
        a.buffered = GuestFileDesk.high
        desk.open("a", a.line)
        desk.send(outgoing(), progress: { _ in }, done: { _ in XCTFail("stopped is not finished") })
        desk.stop(line: "m")
        XCTAssertEqual(a.types, ["file", "file-stop"])
        var got: [RoomChatArrival] = []
        desk.arrived = { got.append($0) }
        say(desk, "a", ["type": "file", "id": "p", "name": "a", "mime": "image/jpeg", "bytes": 10])
        say(desk, "a", ["type": "file-stop", "id": "p"])
        guard case .lost = got.last else { return XCTFail() }
    }
}
