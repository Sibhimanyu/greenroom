import XCTest

/// server/questions/test/cohost-contract-fixtures.json: what the server lets through and the page reads, run against the Mac's decode and
/// snapshot. The server side of the same file is `cohost-contract.test.js`.
final class CoHostContractTests: XCTestCase {
    private typealias R = CoHostRules

    private var repo: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent() }

    private func fixtures() throws -> [String: Any] {
        let data = try Data(contentsOf: repo.appendingPathComponent("server/questions/test/cohost-contract-fixtures.json"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func list(_ any: Any?) -> [[String: Any]] { any as? [[String: Any]] ?? [] }

    /// A command as the fixtures write it: its name, then its values.
    private func words(_ c: R.Command) -> [Any] {
        switch c {
        case .record: return ["record"]
        case .togglePause: return ["togglePause"]
        case .stopRecording: return ["stopRecording"]
        case .keepRecording: return ["keepRecording"]
        case .pickLayout(let id): return ["pickLayout", id]
        case .toggleCamera(let id): return ["toggleCamera", id]
        case .setCamera(let id, let on): return ["setCamera", id, on]
        case .setPaused(let on): return ["setPaused", on]
        case .setProjector(let on): return ["setProjector", on]
        case .usePresentation: return ["usePresentation"]
        case .stopPresenting: return ["stopPresenting"]
        case .removePresenter(let slot): return ["removePresenter", slot.map { $0 as Any } ?? NSNull()]
        case .goToSlide(let to): return ["goToSlide", to]
        case .setJoinCard(let on): return ["setJoinCard", on]
        case .clearQuestion: return ["clearQuestion"]
        case .startFresh: return ["startFresh"]
        case .question(let a, let id):
            let name: String
            switch a {
            case .show: name = "show"
            case .hide: name = "hide"
            case .answered: name = "answered"
            case .remove: name = "remove"
            case .reopen: name = "reopen"
            case .restore: name = "restore"
            }
            return ["question", name, id]
        case .addQuestion(let t): return ["addQuestion", t]
        case .setEveryoneSees(let on): return ["setEveryoneSees", on]
        case .replyQuestion(let id, let t): return ["replyQuestion", id, t]
        case .editQuestion(let id, let t): return ["editQuestion", id, t]
        case .allowKnock(let id): return ["allowKnock", id]
        case .declineKnock(let id): return ["declineKnock", id]
        case .pickMic(let id): return ["pickMic", id]
        case .setMacSound(let on): return ["setMacSound", on]
        case .toggleProjector: return ["toggleProjector"]
        case .clip(let m): return ["clip", m]
        case .pickSlide(let id): return ["pickSlide", id]
        case .removeSlide(let id): return ["removeSlide", id]
        case .note(let t): return ["note", t]
        case .addSlide(let id, let name, let size, let mime): return ["addSlide", id, name, size, mime]
        }
    }

    /// Through JSON, so the values arrive as they do from the service (a boolean is not a number).
    private func decode(_ type: String, _ args: Any?) throws -> R.Decoded {
        let data = try JSONSerialization.data(withJSONObject: args ?? [String: Any]())
        return R.decode(type: type, args: try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]))
    }

    private func json(_ any: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: any, options: [.sortedKeys]), as: UTF8.self)
    }

    private func assertCommand(_ type: String, _ args: Any?, _ expected: Any?) throws {
        guard case .command(let c) = try decode(type, args) else { return XCTFail("\(type) \(String(describing: args)) was refused") }
        XCTAssertEqual(try json(words(c)), try json(expected ?? []), type)
    }

    func testEveryValidFixtureMeansTheSameOnTheMacAndEveryInvalidOneIsRefused() throws {
        let fx = try fixtures()
        let actions = list(fx["actions"])
        XCTAssertGreaterThanOrEqual(actions.count, 30)
        for a in actions {
            let type = try XCTUnwrap(a["type"] as? String)
            // The Mac gets what the server cleaned.
            for v in list(a["valid"]) { try assertCommand(type, v["clean"] ?? v["args"], v["mac"]) }
            for bad in list(a["invalid"]) { XCTAssertEqual(try decode(type, bad), .refused(R.badArgumentsError), "\(type) \(bad)") }
        }
        for a in list(fx["serverActions"]) { try assertCommand(try XCTUnwrap(a["type"] as? String), a["args"], a["mac"]) }
        for x in list(fx["refused"]) {
            XCTAssertEqual(try decode(try XCTUnwrap(x["type"] as? String), nil), .refused(try XCTUnwrap(x["mac"] as? String)), "\(x)")
        }
    }

    /// Swift cannot list a switch's cases at run time, so they are read from the source.
    func testEveryDecodeCaseHasAFixture() throws {
        let source = try String(contentsOf: repo.appendingPathComponent("App/CoHost/CoHostRules.swift"), encoding: .utf8)
        let start = try XCTUnwrap(source.range(of: "static func decode(type: String, args: [String: Any]) -> Decoded {"))
        let end = try XCTUnwrap(source.range(of: "default: return .refused(unknownActionError)", range: start.upperBound..<source.endIndex))
        // Only the outer switch's cases: eight spaces in (the question's own `case "show"` is deeper).
        let cases = source[start.upperBound..<end.lowerBound].components(separatedBy: "\n")
            .filter { $0.hasPrefix("        case \"") }.compactMap { $0.components(separatedBy: "\"").dropFirst().first }
        XCTAssertGreaterThanOrEqual(cases.count, 30)
        let fx = try fixtures()
        let covered = Set(["actions", "serverActions", "refused"].flatMap { list(fx[$0]) }.compactMap { $0["type"] as? String })
        XCTAssertEqual(Set(cases).union(R.macOnlyTypes).subtracting(covered), [])
    }

    /// Each snapshot decodes and encodes back to itself, so the page's side of the fixtures reads exactly the keys and nulls the Mac sends.
    func testTheSnapshotsAreWhatTheMacEncodes() throws {
        let states = list(try fixtures()["states"])
        XCTAssertGreaterThanOrEqual(states.count, 3)
        for s in states {
            let state = try XCTUnwrap(s["state"])
            let snapshot = try JSONDecoder().decode(R.Snapshot.self, from: JSONSerialization.data(withJSONObject: state))
            let body = try XCTUnwrap(R.encode(snapshot, rev: 1))
            let sent = try XCTUnwrap((JSONSerialization.jsonObject(with: body) as? [String: Any])?["state"])
            XCTAssertEqual(try json(sent), try json(state), s["name"] as? String ?? "")
        }
    }

    func testARemovedSlotIsCheckedAgainstTheCardsAndKeptInTheSnapshot() {
        var i = R.Input()
        i.slideCards = OwnSlideRules.cards([], onAir: nil, presenters: HotSwitchRules.tiles([.init(slot: 1, name: "Asha"), .init(slot: 3, name: "Ravi")], onAir: 1), presenterOnAir: 1)
        let s = R.snapshot(i, clock: nil, nowMs: 0, thumbs: [:])
        XCTAssertEqual(s.slideCards.map(\.slot), [1, 3])
        XCTAssertNil(R.check(.removePresenter(3), against: s), "a standby presenter can be removed")
        XCTAssertEqual(R.check(.removePresenter(2), against: s), "There is no presenter to remove.")
    }
}
