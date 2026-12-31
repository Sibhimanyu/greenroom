import XCTest

/// Pictures and videos with a presenter's page (day 28): the pieces both ways, who may send and be sent to, the
/// limits, what the page's log says later, and that a file never reaches a disk.
@MainActor final class RoomPresenterFilesTests: XCTestCase {
    private final class Line: RoomPresenterFileLine {
        var chatters = [StageChatter(slot: 1, seat: "A", name: "Maya")]
        var filesHeard: ((Int, StageFileEvent) -> Void)?
        var open = true
        var buffered = 0
        var texts: [[String: Any]] = []
        var bytes = Data()

        func takesFiles(slot: Int) -> Bool { open }
        func sendFile(_ data: Data, binary: Bool, slot: Int) -> Bool {
            if binary {
                XCTAssertLessThanOrEqual(data.count, 16 * 1024)
                bytes.append(data)
            } else {
                texts.append((try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:])
            }
            return open
        }
        func filesBuffered(slot: Int) -> Int { buffered }
        func say(_ message: [String: Any]) {
            filesHeard?(1, .frame(try! JSONSerialization.data(withJSONObject: message), binary: false))
        }
    }

    private let line = Line()
    private var timers: [(wait: TimeInterval, then: @MainActor () -> Void)] = []
    private var heard: [RoomChatArrival] = []
    private var crossed: [(line: String, mine: Bool, kind: RoomChatMediaKind)] = []
    private lazy var files: RoomPresenterFiles = {
        let files = RoomPresenterFiles(line: line, after: { [unowned self] in timers.append(($0, $1)) })
        files.hostName = { "Sibhi" }
        files.writer = { $0 == "crew:r" ? StageChatWriter(name: "Ravi", role: .moderator) : nil }
        files.arrived = { [unowned self] in heard.append($0) }
        files.crossed = { [unowned self] _, line, mine, _, _, kind, _ in crossed.append((line, mine, kind)) }
        return files
    }()
    private let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data(count: 40_000)

    private func out(to: String? = "present:A", from: String? = nil, quote: RoomChatQuote? = nil) -> RoomChatOutgoing {
        RoomChatOutgoing(line: "l1", media: RoomChatMedia(id: "m", name: "a.png", kind: .picture, type: "image/png",
                                                          bytes: png.count),
                         content: .data(png), to: to, text: "look", from: from, quote: quote)
    }

    func testOnlyThatPresenterWithAPageThatCanTakeIt() {
        XCTAssertTrue(files.canSend(to: "present:A"))
        XCTAssertFalse(files.canSend(to: nil), "a presenter is never part of everyone")
        XCTAssertFalse(files.canSend(to: "present:B"))
        XCTAssertFalse(files.canSend(to: "direct:A"))
        line.open = false
        XCTAssertFalse(files.canSend(to: "present:A"), "an older page never opens the channel")
    }

    func testAFileGoesInPiecesAndIsDoneOnlyWhenThePageSaysSo() {
        var percents: [Int] = [], ended: [String?] = []
        files.send(out(from: "crew:r", quote: RoomChatQuote(name: "Maya", text: "which one?")), progress: { percents.append($0) }, done: { ended.append($0) })
        XCTAssertEqual(line.texts.map { $0["type"] as? String }, ["file", "file-end"])
        XCTAssertEqual(line.bytes, png)
        let chat = line.texts.first?["chat"] as? [String: Any]
        XCTAssertEqual(chat?["text"] as? String, "look")
        XCTAssertEqual((chat?["from"] as? [String: String]), ["name": "Ravi", "role": "moderator"])
        XCTAssertEqual(chat?["reply"] as? [String: String], ["name": "Maya", "text": "which one?"])
        XCTAssertEqual(percents.last, 99)
        XCTAssertTrue(ended.isEmpty)
        line.say(["type": "file-ok", "id": "l1"])
        XCTAssertEqual(ended, [nil])
        XCTAssertEqual(crossed.map(\.mine), [false])
    }

    func testAFullChannelIsWaitedOnAndStopTakesItBack() {
        line.buffered = RoomPresenterFiles.high
        files.send(out(), progress: { _ in }, done: { _ in XCTFail("stopped, not finished") })
        XCTAssertTrue(line.bytes.isEmpty)
        XCTAssertEqual(timers.map(\.wait), [RoomPresenterFiles.again])
        files.stop(line: "l1")
        XCTAssertEqual(line.texts.last?["type"] as? String, "file-stop")
        line.buffered = 0
        timers.removeFirst().then()
        XCTAssertTrue(line.bytes.isEmpty)
    }

    func testLeavingOrNoAnswerSaysNotSent() {
        var ended: [String?] = []
        files.send(out(), progress: { _ in }, done: { ended.append($0) })
        timers.last?.then()
        XCTAssertEqual(ended, [RoomChatMediaRules.notSentWords])
        files.send(out(), progress: { _ in }, done: { ended.append($0) })
        line.filesHeard?(1, .gone)
        XCTAssertEqual(ended.last, RoomPresenterChat.leftWords)
        XCTAssertTrue(crossed.isEmpty)
    }

    private func offer(_ bytes: Int, mime: String = "image/png") {
        _ = files
        line.say(["type": "file", "id": "p1", "name": "../x.png", "mime": mime, "bytes": bytes,
                  "chat": ["id": "c1", "text": " here ", "to": "everyone", "from": ["name": "Host"]]])
    }

    func testFromThePageItIsTheSeatThatSaysWhoAndForWhom() {
        offer(png.count)
        guard case .coming(let coming)? = heard.first else { return XCTFail("nothing came") }
        XCTAssertEqual(coming.from, "present:A")
        XCTAssertEqual(coming.to, "present:A")
        XCTAssertEqual(coming.fromName, "Maya")
        XCTAssertEqual(coming.text, "here")
        XCTAssertEqual(coming.media.name, "x.png")
        XCTAssertNotEqual(coming.line, "c1")
        line.filesHeard?(1, .frame(png, binary: true))
        line.say(["type": "file-end", "id": "p1"])
        XCTAssertEqual(line.texts.last?["type"] as? String, "file-ok")
        guard case .came(_, .data(let data))? = heard.last else { return XCTFail("not all of it") }
        XCTAssertEqual(data, png)
        XCTAssertEqual(crossed.map(\.mine), [true])
        XCTAssertEqual(crossed.map(\.line), ["c1"], "the page\u{2019}s own id, so a reconnect adds no second line")
    }

    func testTooLargeNotAPictureAndMoreThanSaidAreRefused() {
        offer(RoomChatMediaRules.pictureLimit + 1)
        XCTAssertEqual(line.texts.last?["why"] as? String, "too large")
        offer(10, mime: "image/svg+xml")
        XCTAssertEqual(line.texts.last?["why"] as? String, "refused")
        offer(4)
        line.filesHeard?(1, .frame(png, binary: true))
        XCTAssertEqual(line.texts.last?["type"] as? String, "file-no")
        offer(4)
        line.filesHeard?(1, .frame(Data("<svg".utf8), binary: true))
        line.say(["type": "file-end", "id": "p1"])
        XCTAssertEqual(line.texts.last?["type"] as? String, "file-no")
        XCTAssertTrue(crossed.isEmpty)
    }

    func testAReloadedPageIsToldTheLineButNeverTheFile() {
        let entry = StageChatEntry(id: "a", mine: false, text: "look", at: Date(timeIntervalSince1970: 1), gone: "picture")
        XCTAssertTrue(StageChatRules.log([entry]).contains("\"gone\":\"picture\""))
        XCTAssertFalse(StageChatRules.log([StageChatEntry(id: "b", mine: true, text: "hi", at: Date())]).contains("gone"))
    }
}
