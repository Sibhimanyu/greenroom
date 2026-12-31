import XCTest

/// Day 12: a laptop that was let in is shown when it shares (plans/rooms/briefs/day-12-laptop-shows.md).
final class RoomLaptopShowsTests: XCTestCase {
    private let maya = RoomLaptopShows.Laptop(slot: 1, name: "Maya")
    private let ravi = RoomLaptopShows.Laptop(slot: 2, name: "Ravi")

    func testTheCableQuestionComesFirst() {
        var shows = RoomLaptopShows()
        _ = shows.step(pictured: [maya], shared: .yourScreen)
        XCTAssertNil(shows.question(behind: "Maya"))
        XCTAssertEqual(shows.question(behind: nil), maya)
    }

    func testChoosingALaptopShowsItOnlyWhenNothingIsShared() {
        XCTAssertTrue(RoomLaptopShows.choosingShows(.nothing))
        for shared in [RoomLaptopShows.Shared.yourScreen, .guest("Noor"), .laptop(slot: 2)] {
            XCTAssertFalse(RoomLaptopShows.choosingShows(shared), "\(shared)")
        }
    }

    func testALaptopThatWasInThePictureAndIsGoneIsSaid() {
        XCTAssertEqual(RoomLaptopShows.gone(was: "Maya", now: nil, arriving: [], recording: false),
                       "Maya\u{2019}s screen is no longer shown.")
        XCTAssertEqual(RoomLaptopShows.gone(was: "Maya", now: "Ravi", arriving: ["Ravi"], recording: true),
                       "Maya\u{2019}s screen is no longer shown or recorded.")
        XCTAssertNil(RoomLaptopShows.gone(was: nil, now: nil, arriving: [], recording: true), "the host took it down")
        XCTAssertNil(RoomLaptopShows.gone(was: "Maya", now: "Maya", arriving: [], recording: false))
        XCTAssertNil(RoomLaptopShows.gone(was: "Maya", now: "Ravi", arriving: ["Maya", "Ravi"], recording: false),
                     "another was chosen")
    }

    func testAPictureGoesUpByItselfWhenNothingIsShared() {
        var shows = RoomLaptopShows()
        XCTAssertEqual(shows.step(pictured: [], shared: .nothing), [], "joined without a picture")
        XCTAssertEqual(shows.step(pictured: [maya], shared: .nothing), [.show(maya)])
        XCTAssertEqual(shows.step(pictured: [maya], shared: .laptop(slot: 1)), [])
        XCTAssertNil(shows.asking)
    }

    func testAskedOnceWhenSomethingElseIsShared() {
        for shared in [RoomLaptopShows.Shared.yourScreen, .guest("Noor"), .laptop(slot: 2)] {
            var shows = RoomLaptopShows()
            let pictured = shared == .laptop(slot: 2) ? [maya, ravi] : [maya]
            if shared == .laptop(slot: 2) { _ = shows.step(pictured: [ravi], shared: shared) }
            XCTAssertEqual(shows.step(pictured: pictured, shared: shared), [])
            XCTAssertEqual(shows.asking, maya)
            XCTAssertNotNil(shows.held, "the log says why it did not go up")
            _ = shows.step(pictured: pictured, shared: shared)
            XCTAssertNil(shows.held, "said once")
        }
        XCTAssertEqual(RoomLaptopShows.question("Maya"), "Maya is sharing. Show it?")
    }

    func testNotNowIsKeptUntilTheyStopAndShareAgain() {
        var shows = RoomLaptopShows()
        _ = shows.step(pictured: [maya], shared: .yourScreen)
        shows.answered()
        XCTAssertNil(shows.asking)
        XCTAssertEqual(shows.step(pictured: [maya], shared: .yourScreen), [])
        XCTAssertEqual(shows.step(pictured: [maya], shared: .nothing), [], "your screen stopped: still not now")
        XCTAssertNil(shows.asking)
        _ = shows.step(pictured: [], shared: .nothing)
        XCTAssertEqual(shows.step(pictured: [maya], shared: .nothing), [.show(maya)])
    }

    func testTheShownOneStoppingTakesItDownAndNobodyTakesItsPlace() {
        // Still on air with nothing arriving, gone with nobody on air, or the other on air by itself.
        for onAir in [1, 0] {
            var shows = RoomLaptopShows()
            _ = shows.step(pictured: [maya], shared: .nothing)
            _ = shows.step(pictured: [maya, ravi], shared: .laptop(slot: 1))
            XCTAssertEqual(shows.asking, ravi)
            XCTAssertEqual(shows.step(pictured: [ravi], shared: .laptop(slot: onAir)), [.takeDown])
            XCTAssertEqual(shows.step(pictured: [ravi], shared: .nothing), [])
            XCTAssertEqual(shows.asking, ravi, "still asked: the row and the notice both show it")
        }
    }

    func testAnotherLaptopPickedByHandIsNotTakenDown() {
        var shows = RoomLaptopShows()
        _ = shows.step(pictured: [maya], shared: .nothing)
        _ = shows.step(pictured: [maya, ravi], shared: .laptop(slot: 1))
        XCTAssertEqual(shows.step(pictured: [maya, ravi], shared: .laptop(slot: 2)), [])
        XCTAssertNil(shows.asking, "it is on screen")
        XCTAssertEqual(shows.step(pictured: [ravi], shared: .laptop(slot: 2)), [], "the one not on screen stopped")
    }

    func testTwoAtOnceShowsOneAndAsksAboutTheOther() {
        var shows = RoomLaptopShows()
        XCTAssertEqual(shows.step(pictured: [maya, ravi], shared: .nothing), [.show(maya)])
        XCTAssertEqual(shows.asking, ravi)
    }

    func testAutoNamesTheLaptopNotYou() {
        var auto = RoomAuto()
        var inputs = RoomAuto.Inputs()
        inputs.screen = true
        inputs.laptop = "Maya"
        XCTAssertEqual(auto.step(inputs, now: 0).sentence, "Showing Maya\u{2019}s screen")
        inputs.sounding = [SpeakerDwell.owner]
        var sentence = ""
        for tick in 1...20 { sentence = auto.step(inputs, now: Double(tick) * 0.1).sentence }
        XCTAssertEqual(sentence, "You are talking over Maya\u{2019}s screen")
    }
}
