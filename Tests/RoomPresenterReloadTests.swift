import XCTest

/// A presenter who reloads is the same presenter: who somebody is, is their pass.
final class RoomPresenterReloadTests: XCTestCase {
    private typealias Passes = HotSwitchRules.Passes

    /// The user\u{2019}s log, 29 Dec: "presenter 1 left", then "presenter 1 joined" on the kept pass, with no knock.
    func testAReloadKeepsItsName() {
        var passes = Passes()
        let first = passes.joined(1, allowed: "sibhi", pass: "a", was: nil)
        passes.left(1, at: 0)
        let back = passes.joined(1, allowed: nil, pass: "a", was: nil)
        XCTAssertEqual(back, first, "name and who")
        passes.left(1, at: 9)
        XCTAssertEqual(passes.joined(1, allowed: nil, pass: "a", was: nil), first, "twice in a row")
        XCTAssertEqual(passes.joined(1, allowed: nil, pass: "a", was: nil), first, "joined with no left")
        XCTAssertEqual(passes.joined(1, allowed: nil, pass: "b", was: "a"), first, "moved to another browser")
        passes.left(1, at: 10)
        XCTAssertEqual(passes.joined(1, allowed: nil, pass: nil, was: nil), first, "a service that names no pass")
    }

    /// "Hidden" is the page\u{2019}s: the same pass keeps it, another browser or laptop shares as it is until it says so.
    func testHiddenIsNotCarriedToAnotherPass() {
        var passes = Passes()
        _ = passes.joined(1, allowed: "sibhi", pass: "a", was: nil)
        passes.hide(1, true)
        XCTAssertTrue(passes.joined(1, allowed: nil, pass: "a", was: nil).hidden, "a reload")
        XCTAssertFalse(passes.joined(1, allowed: nil, pass: "b", was: "a").hidden, "moved to another browser")
    }

    func testSomebodyElseInThatPlaceIsSomebodyElse() {
        var passes = Passes()
        let first = passes.joined(1, allowed: "sibhi", pass: "a", was: nil)
        let other = passes.joined(1, allowed: nil, pass: "c", was: nil)
        XCTAssertNotEqual(other.who, first.who)
        XCTAssertEqual(other.name, "", "never a name by the place alone")
        let knocked = passes.joined(1, allowed: "sibhi", pass: "d", was: nil)
        XCTAssertNotEqual(knocked.who, first.who, "two of one name stay two")
        passes.forget(1)
        XCTAssertEqual(passes.joined(1, allowed: nil, pass: "d", was: nil).name, "", "removed")
    }

    func testAPlaceIsKeptForTwentySeconds() {
        var passes = Passes()
        _ = passes.joined(1, allowed: "sibhi", pass: nil, was: nil)
        XCTAssertEqual(passes.reserved(now: 0), [])
        passes.left(1, at: 100)
        XCTAssertEqual(passes.reserved(now: 119), [1])
        XCTAssertEqual(passes.reserved(now: 120), [])
    }

    func testAHiddenScreenIsTheirsUntilTheySayOtherwise() {
        var passes = Passes()
        _ = passes.joined(1, allowed: "sibhi", pass: "a", was: nil)
        passes.hide(1, true)
        passes.left(1, at: 0)
        XCTAssertTrue(passes.joined(1, allowed: nil, pass: "a", was: nil).hidden, "through a reload")
        passes.hide(1, false)
        XCTAssertFalse(passes.joined(1, allowed: nil, pass: "a", was: nil).hidden)
        passes.hide(1, true)
        XCTAssertFalse(passes.joined(1, allowed: nil, pass: "b", was: nil).hidden, "somebody else")
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"hidden","hidden":true}"#), .hidden(true))
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"hidden","hidden":false}"#), .hidden(false))
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"hidden"}"#), .unknown)
    }

    func testTheServicesNamesAndTheLeave() {
        let joined = StageSignalRules.decode(object: ["type": "joined", "data": ["pass": "a", "was": "b"]])
        XCTAssertEqual(joined?.pass, "a")
        XCTAssertEqual(joined?.was, "b")
        XCTAssertNil(StageSignalRules.decode(object: ["type": "joined", "data": [String: Any]()])?.pass)
        XCTAssertEqual(StageSignalRules.decode(object: ["type": "bye", "data": ["why": "left"]])?.goodbye, true)
        XCTAssertEqual(StageSignalRules.decode(object: ["type": "bye", "data": [String: Any]()])?.goodbye, false)
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"big","can":true,"second":false,"state":"plug","why":"unplugged"}"#),
                       .big(StageBigReport(can: true, second: false, state: .plug, why: .unplugged)))
    }
}
