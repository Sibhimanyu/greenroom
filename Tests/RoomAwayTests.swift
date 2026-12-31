import XCTest

/// A helper or presenter who was let in and is away: still listed, so the host can always take back what they gave.

private let listingJSON: [String: Any] = [
    "ok": true, "code": "482913", "link": "https://x.example/#helper=482913", "operatorFree": true, "seen": "s",
    "away": [["person": "2001", "ask": "9f", "name": "Asha", "email": "asha@example.com", "role": "operator"],
             ["person": "g_1", "ask": "pick:1", "name": "Ben", "email": "", "role": "moderator", "ref": "ref-ben"]]]

private func json(_ o: [String: Any]) -> Data { try! JSONSerialization.data(withJSONObject: o) }

@MainActor private final class AwayLine: RoomHelperCodeHost, RoomHelperCodeService {
    var helperFacts = RoomHelperCodeFacts(account: "token", opening: 1, room: "room-1")
    func helperConnect() async -> String? { nil }
    func helperSay(_ words: String) {}
    private(set) var cancels: [String] = []

    func helpers(_ body: Data, account: String) async -> (status: Int, data: Data) {
        let o = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        if let person = o["cancel"] as? String { cancels.append(person) }
        return (200, json(listingJSON))
    }

    func settle() async { for _ in 0..<20 { await Task.yield() } }
}

final class RoomAwayRowTests: XCTestCase {

    private var facts: RoomScreenFacts {
        var f = RoomScreenFacts()
        f.helperCode = RoomHelperCodeRules.listing(json(listingJSON))
        f.laptopAsked = true
        f.laptopsAway = [HotSwitchRules.Presenter(slot: 2, name: "Ravi")]
        return f
    }

    private func model() -> RoomModel {
        var colours = RoomPersonColours()
        var m = RoomModel(room: SavedRoom(name: "Hall"))
        m.phase = .live
        m.people = RoomModel.people(facts, shownHold: RoomShownHold(), colours: &colours)
        return m
    }

    func testTheyAreListedWithTheirRoleAndAwayAndOnlyRemove() {
        let m = model()
        let away = m.people.filter(\.isAway)
        XCTAssertEqual(away.map(\.id), ["laptop:2", "away:2001", "away:g_1"])
        XCTAssertEqual(away.map(\.place), ["Presenter \u{00B7} Away", "Operator \u{00B7} Away", "Moderator \u{00B7} Away"])
        XCTAssertEqual(away.map(\.menu), [[.remove], [.remove], [.remove]])
        XCTAssertEqual(away.map(\.helperRole), [nil, .operatorRole, .moderator])
        XCTAssertFalse(away.contains { $0.hasMic || $0.hasCamera })
    }

    func testTheyAreNotCountedAsHere() {
        let m = model()
        XCTAssertEqual(m.counted.map(\.id), ["you"])
        XCTAssertEqual(m.othersCount, 0)
        XCTAssertEqual(m.onStage.map(\.id), ["you"])
        XCTAssertFalse(m.hasHelperHere)
    }

    func testALinkHolderStillInTheCallHasOneRow() {
        var people = model().people
        people.append(RoomPerson(id: "zoom:4", name: "Ben", tint: .oat, place: "Participant", isRemote: true, menu: [.remove]))
        RoomPickRules.apply(&people, picks: [RoomPick(ref: "ref-ben", name: "Ben", role: .moderator)], seats: [],
                            refs: ["zoom:4": "ref-ben"], offers: [], runTaken: nil)
        XCTAssertEqual(people.filter { $0.name == "Ben" }.map(\.id), ["zoom:4"])
    }

    func testOnTheWebTheyShowAsAwayAndOnlyTheHostRemovesAnOperator() {
        let m = model()
        let web = RoomWebControls.make(m, hostName: "Ada", share: nil)
        let rows = (web.people ?? []).filter { $0.you != true }
        XCTAssertEqual(rows.map(\.away), [true, true, true])
        XCTAssertEqual(rows.map(\.role), ["", "operator", "moderator"])
        XCTAssertEqual(rows.map(\.remove), [true, true, true])
        var removed: [String] = []
        var actions = RoomActions()
        actions.removeConfirmed = { removed.append($0) }
        let operatorOnTheWeb = CoHostRules.RoomSender(role: CoHostRules.roleOperator)
        for row in rows {
            _ = RoomWebControls.perform(.remove(row.id), from: operatorOnTheWeb, model: m, hostName: "Ada", share: nil,
                                        actions: actions)
        }
        XCTAssertEqual(removed, ["laptop:2", "away:g_1"], "not the operator")
    }

    func testAPresenterWhoseSlotIsTakenBackIsNoLongerAway() {
        var away = HotSwitchRules.away([], left: HotSwitchRules.Presenter(slot: 2, name: "Ravi"))
        away = HotSwitchRules.away(away, left: HotSwitchRules.Presenter(slot: 1, name: "Sam"))
        away = HotSwitchRules.away(away, left: HotSwitchRules.Presenter(slot: 2, name: "Ravi"))
        XCTAssertEqual(away.map(\.slot), [1, 2])
    }

    /// `PresenterRTC` needs WebRTC and a service, so what it keeps is read from its source.
    func testThePresentersLineKeepsWhoLeftAndForgetsThemWhenTheirPlaceGoes() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let line = try String(contentsOf: root.appendingPathComponent("App/Presentation/PresenterRTC.swift"), encoding: .utf8)
        XCTAssertTrue(line.contains("away = HotSwitchRules.away(away, left: gone)"), "a bye keeps them")
        XCTAssertEqual(line.components(separatedBy: "away.removeAll { $0.slot == slot }").count - 1, 4,
                       "back, let in again, removed, or their own Leave: that page forgot its pass, so it must ask again")
        XCTAssertTrue(line.contains("presenters = []; onAirSlot = nil; away = []"), "gone with the run")
    }
}

@MainActor final class RoomAwayRemoveTests: XCTestCase {
    private var home: URL!
    private var engine: FakeRoom!
    private var visit: RoomVisit!
    private var door: RoomEntrance!
    private var actions = RoomActions()
    private var model: RoomModel!
    private var asked: (question: RoomDeleteQuestion, then: () -> Void)?

    override func setUp() async throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("away-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        engine = FakeRoom()
        visit = RoomVisit(engine: engine, library: RoomLibrary(folder: home, firstName: "Hall"))
        XCTAssertTrue(visit.open(visit.library.rooms[0].id))
        engine.up()
        model = RoomModel(room: visit.library.rooms[0])
        door = RoomEntrance(engine: engine, visit: visit)
        door.shown = { [unowned self] in model }
        door.ask = { [unowned self] in asked = ($0, $1) }
        door.wire(&actions)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: home) }

    private func away(_ id: String, _ name: String) -> RoomPerson {
        RoomPerson(id: id, name: name, tint: .oat, pass: .crew, place: "Moderator \u{00B7} Away", menu: [.remove],
                   away: RoomPersonAway(role: .moderator))
    }

    func testRemoveAsksAsForAnyoneAndTakesTheYesBack() async {
        let line = AwayLine()
        engine.roomHelperCode = RoomHelperCodeLink(host: line, service: line)
        actions.helperCodeWanted()
        await line.settle()
        model.people = [away("away:2001", "Asha")]
        actions.personMenu("away:2001", .remove)
        XCTAssertEqual(asked?.question, RoomAskFirst.remove("Asha", device: false))
        XCTAssertEqual(line.cancels, [])
        asked?.then()
        await line.settle()
        XCTAssertEqual(line.cancels, ["2001"])
        XCTAssertEqual(engine.roomHelperCode?.page?.away.map(\.person), ["g_1"], "gone from the list at once")
    }
}
