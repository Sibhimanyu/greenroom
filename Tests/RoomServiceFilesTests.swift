//
//  RoomServiceFilesTests.swift
//  Greenroom Rooms
//
//  Pictures and videos between the Mac and the helpers through the service: a private one is never written here, is
//  "had" once it is here, and one to a helper counts as sent only when their page has it.
//

import XCTest

@MainActor private final class FakeFileLine: RoomServiceFileLine {
    var roomFilesReady = true
    var roomFileSeats = ["asha"]
    var calls: [String] = []
    var starts: [[String: Any]] = []
    var state = "delivered"
    var bytes = Data()

    func roomFile(_ method: String, path: [String], query: [String: String], json: [String: Any]?, raw: Data?) async -> RoomServiceAnswer? {
        calls.append(([method] + path).joined(separator: " "))
        func answer(_ o: [String: Any]) -> RoomServiceAnswer {
            RoomServiceAnswer(status: 200, body: (try? JSONSerialization.data(withJSONObject: o)) ?? Data())
        }
        if method == "POST", path.isEmpty, let json {
            starts.append(json)
            return answer(["fileId": Self.id, "chunkBytes": 4, "chunks": 3])
        }
        if method == "GET", path.count == 1 {
            return RoomServiceAnswer(status: 200, body: bytes, headers: [
                "content-type": "image/png", "x-file-name": "a%20b.png", "x-file-shape": "4,3,",
                "x-file-quote": "%7B%22name%22%3A%22Host%22%2C%22text%22%3A%22this%20one%3F%22%7D"])
        }
        if path.last == "state" { return answer(["state": state]) }
        return answer(["ok": true])
    }

    static let id = String(repeating: "a", count: 32)
}

@MainActor final class RoomServiceFilesTests: XCTestCase {
    private func made(_ line: FakeFileLine) -> RoomServiceFiles {
        let files = RoomServiceFiles(line: line)
        files.pause = 1
        return files
    }

    private func out(to: String?) -> RoomChatOutgoing {
        let data = Data(repeating: 7, count: 10)
        return RoomChatOutgoing(line: "one", media: RoomChatMedia(id: "m", name: "x.png", kind: .picture, type: "image/png", bytes: 10),
                                content: .data(data), to: to, text: "")
    }

    private func send(_ files: RoomServiceFiles, to: String?) async -> String? {
        await withCheckedContinuation { c in files.send(out(to: to), progress: { _ in }, done: { c.resume(returning: $0) }) }
    }

    func testOnlyWhereItCanArriveNow() {
        let line = FakeFileLine()
        let files = made(line)
        XCTAssertTrue(files.canSend(to: nil))
        XCTAssertTrue(files.canSend(to: "crew:asha"))
        XCTAssertFalse(files.canSend(to: "crew:old"))
        XCTAssertFalse(files.canSend(to: "zoom:1"))
        XCTAssertFalse(files.canSend(to: "present:p1"))
        files.presenterTakes = { _ in true }
        XCTAssertTrue(files.canSend(to: "present:p1"))
        line.roomFilesReady = false
        XCTAssertFalse(files.canSend(to: nil))
    }

    func testAPrivateOneIsSentOnlyWhenItWasFetched() async {
        let line = FakeFileLine()
        let files = made(line)
        let delivered = await send(files, to: "crew:asha")
        XCTAssertNil(delivered)
        XCTAssertEqual(line.starts.first?["to"] as? String, "asha")
        XCTAssertEqual(line.calls.filter { $0.contains("chunk") }.count, 3)
        line.state = "lost"
        let lost = await send(made(line), to: "crew:asha")
        XCTAssertEqual(lost, "Not delivered")
    }

    func testAPrivateOneThatCameIsKeptInMemoryAndSaidToBeHad() async {
        let line = FakeFileLine()
        line.bytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1])
        let files = made(line)
        var came: [RoomChatContent] = []
        var to: [String?] = []
        var quote: RoomChatQuote?
        files.arrived = {
            if case .coming(let c) = $0 { to.append(c.to); quote = c.quote }
            if case .came(_, let content) = $0 { came.append(content) }
        }
        var message = CrewRules.Message(seq: 1, id: "m1", from: CrewRules.Who(id: "asha", name: "Asha", role: "moderator"),
                                        to: CrewRules.hostId, text: "", at: 0)
        message.file = CrewRules.FileRef(id: FakeFileLine.id, kind: "picture")
        await files.received(message, name: "Asha")?.value
        XCTAssertEqual(came, [.data(line.bytes)])
        XCTAssertEqual(to, ["crew:asha"])
        XCTAssertEqual(quote, RoomChatQuote(name: "Host", text: "this one?"))
        XCTAssertEqual(line.calls.last, "POST \(FakeFileLine.id) got")
        XCTAssertNil(files.received(message, name: "Asha"), "never taken twice")
        // Nothing of a private one is told to the helpers\u{2019} pages.
        var web = CoHostRules.WebRoom()
        var said = RoomChatLine(id: "file:svc-\(FakeFileLine.id)", name: "Asha", text: "")
        said.partner = "crew:asha"
        said.toEveryone = false
        files.tell(&web, lines: [said], wire: { $0 })
        XCTAssertNil(web.chat)
        XCTAssertNil(web.presenters)
        XCTAssertEqual(web.files, true)
    }

    func testEveryonesIsNamedOnTheHelpersLineByItsID() async {
        let line = FakeFileLine()
        let files = made(line)
        let why = await send(files, to: nil)
        XCTAssertNil(why)
        XCTAssertEqual(line.starts.first?["to"] as? String, "all")
        var web = CoHostRules.WebRoom()
        web.chat = [CoHostRules.WebRoom.Line(id: "file:one", name: "Host", text: "x.png", at: 0, mine: true)]
        var said = RoomChatLine(id: "file:one", name: "You", text: "")
        said.toEveryone = true
        files.tell(&web, lines: [said], wire: { $0 })
        XCTAssertEqual(web.chat?.first?.file?.id, FakeFileLine.id)
        XCTAssertEqual(web.chat?.first?.text, "")
    }
}
