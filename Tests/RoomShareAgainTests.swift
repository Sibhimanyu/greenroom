//
//  RoomShareAgainTests.swift
//  GreenroomTests
//

import XCTest

final class RoomShareAgainTests: XCTestCase {
    private let builtIn = RoomShareDisplay(id: "in", name: "Built-in display", isMain: true)
    private let tv = RoomShareDisplay(id: "tv", name: "LG TV", isMain: false)
    private let deck = RoomWindowChoice(id: "7", app: "Keynote", title: "Lecture", appID: "k")
    private let screen = RoomKeptShare(what: .screen, display: "tv", name: "LG TV")
    private let window = RoomKeptShare(what: .window, appID: "k", app: "Keynote", title: "Lecture")

    private func facts(_ change: (inout RoomShareFacts) -> Void = { _ in }) -> RoomShareFacts {
        var f = RoomShareFacts(displays: [builtIn, tv], windows: [deck])
        change(&f)
        return f
    }
    private var sharing: RoomShareFacts { facts { $0.sharing = true; $0.sharedWindow = "7" } }
    private var unplugged: RoomShareFacts { facts { $0.displays = [builtIn] } }
    private var closed: RoomShareFacts { facts { $0.windows = [] } }

    /// Shared, then it went away and stopped, then came back and stayed a moment.
    private func back(_ kept: RoomKeptShare, gone: RoomShareFacts) -> RoomShareAgain {
        var a = RoomShareAgain()
        a.follow(sharing, windows: true, shared: kept, at: 0)
        a.follow(gone, windows: true, shared: nil, at: 1)
        a.follow(facts(), windows: true, shared: nil, at: 2)
        a.follow(facts(), windows: true, shared: nil, at: 4)
        return a
    }

    func testAScreenThatComesBackIsOffered() {
        var a = back(screen, gone: unplugged)
        XCTAssertEqual(a.offer(facts(), at: 4), screen)
        XCTAssertEqual(RoomShareAgain.words(screen), "LG TV is back.")
        XCTAssertEqual(a.take(facts(), at: 4), .screen("tv"))
        XCTAssertNil(a.offer(facts(), at: 5))
    }

    func testAWindowComesBackOnlyByItsExactTitle() {
        var a = back(window, gone: closed)
        XCTAssertEqual(a.offer(facts(), at: 4), window)
        XCTAssertEqual(RoomShareAgain.words(window), "Lecture is back.")
        XCTAssertEqual(a.take(facts(), at: 4), .window("7"))
        var b = RoomShareAgain()
        b.follow(sharing, windows: true, shared: window, at: 0)
        b.follow(closed, windows: true, shared: nil, at: 1)
        let other = facts { $0.windows = [RoomWindowChoice(id: "9", app: "Keynote", title: "Lecture 2", appID: "k")] }
        b.follow(other, windows: true, shared: nil, at: 2)
        XCTAssertNil(b.offer(other, at: 9))
    }

    func testNotBeforeItHasSettledAndNeverByItself() {
        var a = RoomShareAgain()
        a.follow(sharing, windows: true, shared: screen, at: 0)
        a.follow(unplugged, windows: true, shared: nil, at: 1)
        XCTAssertNil(a.offer(unplugged, at: 9))
        XCTAssertNil(a.take(unplugged, at: 9))
        a.follow(facts(), windows: true, shared: nil, at: 10)
        XCTAssertNil(a.offer(facts(), at: 10.2))
        XCTAssertNotNil(a.offer(facts(), at: 11))
    }

    func testStoppingByHandOffersNothing() {
        let a = back(screen, gone: facts())
        XCTAssertNil(a.offer(facts(), at: 9))
    }

    func testTheScreenTheCaptureMovesToDoesNotTakeItsPlace() {
        var a = RoomShareAgain()
        a.follow(sharing, windows: true, shared: screen, at: 0)
        var moved = unplugged
        moved.sharing = true
        a.follow(moved, windows: true, shared: RoomKeptShare(what: .screen, display: "in"), at: 1)
        XCTAssertEqual(a.last, screen)
        a.follow(unplugged, windows: true, shared: nil, at: 2)
        XCTAssertEqual(a.gone, screen)
    }

    private func twin(_ id: String, _ title: String = "Lecture") -> RoomWindowChoice {
        RoomWindowChoice(id: id, app: "Keynote", title: title, appID: "k")
    }
    private func shared(_ list: [RoomWindowChoice]) -> RoomShareFacts {
        facts { $0.sharing = true; $0.sharedWindow = "7"; $0.windows = list }
    }
    private func offered(_ a: inout RoomShareAgain, after list: [RoomWindowChoice], at now: TimeInterval) -> RoomKeptShare? {
        let f = facts { $0.windows = list }
        a.follow(f, windows: true, shared: nil, at: now)
        a.follow(f, windows: true, shared: nil, at: now + 2)
        return a.offer(f, at: now + 2)
    }

    // n2-V18, finding 1
    func testAStopYouMadeForgetsTheShare() {
        var a = RoomShareAgain()
        a.follow(shared([twin("7", "Page two")]), windows: true, shared: window, at: 0)
        a.forget()
        XCTAssertNil(offered(&a, after: [], at: 1))
        XCTAssertNil(offered(&a, after: [deck], at: 5))
    }

    func testAWindowWhoseTitleHadChangedIsNotLookedFor() {
        var a = RoomShareAgain()
        a.follow(shared([deck]), windows: true, shared: window, at: 0)
        a.follow(shared([twin("7", "Page two")]), windows: true, shared: window, at: 2)
        XCTAssertNil(offered(&a, after: [], at: 3))
        XCTAssertNil(offered(&a, after: [deck], at: 7))
    }

    func testATitleThatCameBackBeforeItClosedIsOffered() {
        var a = RoomShareAgain()
        a.follow(shared([twin("7", "Page two")]), windows: true, shared: window, at: 0)
        a.follow(shared([deck]), windows: true, shared: window, at: 2)
        XCTAssertNil(offered(&a, after: [], at: 3))
        XCTAssertEqual(offered(&a, after: [deck], at: 7), window)
    }

    // n2-V18, finding 2
    func testTheOtherWindowOfTheSameNameIsNeverOffered() {
        var a = RoomShareAgain()
        a.follow(sharing, windows: true, shared: window, at: 0)
        XCTAssertNil(offered(&a, after: [twin("8")], at: 1), "one of that name is still here: it never left")
        XCTAssertNil(offered(&a, after: [], at: 5))
        XCTAssertNil(offered(&a, after: [twin("8")], at: 9))
    }

    /// The review\u{2019}s own steps: the share ends with both still open, then the shared one is closed.
    func testTheWindowThatStaysIsNotTakenForTheOneThatWasShared() {
        var a = RoomShareAgain()
        a.follow(sharing, windows: true, shared: window, at: 0)
        XCTAssertNil(offered(&a, after: [deck, twin("8")], at: 1))
        XCTAssertNil(offered(&a, after: [twin("8")], at: 5))
    }

    func testTwoOfTheSameNameWhileSharingMeanNothingIsOfferedLater() {
        var a = RoomShareAgain()
        a.follow(shared([deck, twin("8")]), windows: true, shared: window, at: 0)
        a.follow(shared([deck]), windows: true, shared: window, at: 2)
        XCTAssertNil(offered(&a, after: [], at: 3))
        XCTAssertNil(offered(&a, after: [twin("9")], at: 7))
    }

    func testEveryStopOfYoursReachesTheForgetting() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        func source(_ path: String) throws -> String {
            try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        }
        let live = try source("App/UI/Rooms/Live/LiveRoomShareKept.swift")
        XCTAssertTrue(live.contains("a.stopShare = "), "the room\u{2019}s, the bar\u{2019}s and the web\u{2019}s Stop")
        XCTAssertTrue(live.contains(".roomShareStoppedBySystem"), "macOS\u{2019}s own Stop sharing")
        XCTAssertTrue(try source("App/CoordinatorController+Room.swift").contains("post(name: .roomShareStoppedBySystem"))
    }

    func testAnotherShareForgetsIt() {
        for other in [sharing, facts { $0.someoneElseShares = true }] {
            var a = back(screen, gone: unplugged)
            a.follow(other, windows: true, shared: nil, at: 5)
            a.follow(facts(), windows: true, shared: nil, at: 9)
            XCTAssertNil(a.offer(facts(), at: 20))
        }
    }

    func testNotNowIsForThisReturnAndLeavingAgainTakesItAway() {
        var a = back(screen, gone: unplugged)
        a.notAgain()
        XCTAssertNil(a.offer(facts(), at: 9))
        a.follow(facts(), windows: true, shared: nil, at: 9)
        XCTAssertNil(a.offer(facts(), at: 12))
        a.follow(unplugged, windows: true, shared: nil, at: 13)
        XCTAssertNil(a.offer(unplugged, at: 13))
        a.follow(facts(), windows: true, shared: nil, at: 14)
        a.follow(facts(), windows: true, shared: nil, at: 16)
        XCTAssertEqual(a.offer(facts(), at: 16), screen, "once for each return")
    }

    func testAScreenTakenForSomethingElseIsNotOffered() {
        let a = back(screen, gone: unplugged)
        XCTAssertNil(a.offer(facts { $0.taken = ["tv"] }, at: 4))
    }

    func testWithoutScreenRecordingAWindowIsNeverGuessedAt() {
        let a = back(window, gone: facts { $0.windows = []; $0.allowed = false })
        XCTAssertNil(a.offer(facts(), at: 9))
    }

    func testAWhiteboardNeverComesBack() {
        let a = back(RoomKeptShare(what: .whiteboard), gone: unplugged)
        XCTAssertNil(a.offer(facts(), at: 9))
    }

    func testItWaitsBehindTheOtherQuestionsAndTheCountDown() {
        XCTAssertTrue(RoomModel.saysAgain(asking: nil, countdown: nil))
        for asked in [RoomAsking.door, .share, .screen] { XCTAssertFalse(RoomModel.saysAgain(asking: asked, countdown: nil)) }
        XCTAssertFalse(RoomModel.saysAgain(asking: nil, countdown: 3))
    }
}
