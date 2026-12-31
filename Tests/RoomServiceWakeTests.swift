import XCTest

@MainActor
final class RoomServiceWakeTests: XCTestCase {
    private var sent: [URLRequest] = []
    private var took: [TimeInterval] = []
    private var time = 1000.0

    private func wake(answers: Bool = true) -> RoomServiceWake {
        let made = RoomServiceWake(origin: "https://service.example")
        made.now = { [unowned self] in time }
        made.send = { [unowned self] in sent.append($0); time += 13; return answers }
        made.answered = { [unowned self] in took.append($0) }
        return made
    }

    func testItAsksTheHealthAddressWithNothingInIt() async {
        let wake = wake()
        wake.wake()
        await wake.asking?.value
        XCTAssertEqual(sent.map(\.url?.absoluteString), ["https://service.example/health"])
        XCTAssertNil(sent.first?.httpBody)
        XCTAssertNil(sent.first?.allHTTPHeaderFields?.first)
        XCTAssertEqual(sent.first?.httpShouldHandleCookies, false)
        XCTAssertEqual(took, [13])
    }

    func testNotMoreThanOnceInTenMinutes() async {
        let wake = wake()
        wake.wake()
        await wake.asking?.value
        time = 1000 + 599
        wake.wake()
        await wake.asking?.value
        XCTAssertEqual(sent.count, 1)
        time = 1000 + 600
        wake.wake()
        await wake.asking?.value
        XCTAssertEqual(sent.count, 2)
    }

    func testOfflineAsksNothingAndDoesNotUseUpTheTurn() async {
        let wake = wake()
        var online = false
        wake.online = { online }
        wake.wake()
        XCTAssertNil(wake.asking)
        online = true
        wake.wake()
        await wake.asking?.value
        XCTAssertEqual(sent.count, 1)
    }

    func testAFailureSaysNothing() async {
        let wake = wake(answers: false)
        wake.wake()
        await wake.asking?.value
        XCTAssertEqual(took, [])
    }

    func testTheAppAsksAtItsStartARoomsStartAndAddPeople() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        func source(_ name: String) throws -> String {
            try String(contentsOf: root.appendingPathComponent("App/UI/Rooms/Live/\(name).swift"), encoding: .utf8)
        }
        XCTAssertTrue(try source("RoomVisit").contains("waits.begin(.open)\n        wakeService()"))
        XCTAssertEqual(try source("RoomPanels").components(separatedBy: "visit.wakeService()").count - 1, 2)
        let store = try source("LiveRoomStore+Waits")
        XCTAssertTrue(store.contains("visit.wakeService = { wake.wake() }"))
        XCTAssertTrue(store.contains("visit.wakeService()"))
    }
}
