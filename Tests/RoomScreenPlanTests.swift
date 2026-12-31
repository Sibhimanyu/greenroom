import CoreImage
import CoreVideo
import XCTest

/// Day 31, D: one answer to what is on each display, and a picture made for it before a window is seen.
@MainActor final class RoomScreenPlanTests: XCTestCase {
    private let laptop = CGRect(x: 0, y: 0, width: 1512, height: 950)
    private let tv = CGRect(x: 1512, y: 0, width: 1920, height: 1050)

    /// A stored display is not used: a screen of yours opens on the display the rules give it.
    func testAnOldPlaceSavedOnAnotherDisplayOpensOnItsOwn() {
        let kept = RoomMineWindowRules.Kept(at: RoomChatPlacement.saved(laptop, screen: laptop), on: "lap")
        let opening = RoomMineWindowRules.opening(kept, own: "tv", free: ["tv": tv, "lap": laptop])
        XCTAssertEqual(opening.map(tv.contains), true, "\(String(describing: opening))")
    }

    private func buffer() throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 16, 9, kCVPixelFormatType_32BGRA, nil, &made)
        return try XCTUnwrap(made)
    }

    private func page(_ key: String) -> RoomAudienceFeed.Content {
        RoomAudienceFeed.Content(key: key, under: CIImage(color: .black), slots: [.init(rect: .zero, source: .own)])
    }

    /// One own layout\u{2019}s last picture is never shown as another\u{2019}s.
    func testAnotherOwnLayoutDoesNotKeepTheLastOnesPicture() throws {
        let feed = RoomAudienceFeed()
        feed.content = page("own:1")
        feed.offerOwn(try buffer())
        XCTAssertNotNil(feed.newestOwn)
        feed.content = page("own:2")
        XCTAssertNil(feed.newestOwn)
    }

    // MARK: The displays, as they are applied

    private let desk = FakeDesk()
    private var setup = RoomSetup()
    /// The room draws whenever it is told something changed, as the store does.
    private var draws = true
    private lazy var screens: RoomAudienceScreens = {
        let made = RoomAudienceScreens(desk: desk)
        made.keep = { [unowned self] _, change in change(&setup) }
        made.changed = { [unowned self, unowned made] in
            if draws && made.rules.on != nil { desk.draw(made.pictureRevision, made.rules.layout) }
        }
        desk.audience = { [unowned made] in made.audienceScreens }
        return made
    }()
    private let room = DisplayShow.audience(layout: "room")
    private let chat = DisplayShow.mine([.chat], own: nil)

    private func open(_ plugged: Set<String>) {
        desk.plugged = plugged
        desk.roomIsOpen = true
        screens.open(UUID(), setup: setup)
        screens.follow(up: true)
        desk.pass(1)
    }

    private func press(_ id: String, _ show: DisplayShow) {
        screens.show(id, show)
        desk.pass(1)
    }

    func testEveryDisplayIsInThePlan() {
        open(["a", "b", "c"])
        press("a", room)
        press("b", room)
        press("c", chat)
        let plan = screens.applied
        XCTAssertEqual(plan.displays.map(\.id), ["lap", "a", "b", "c"])
        XCTAssertEqual(plan.shows("lap"), .nothing)
        XCTAssertEqual(plan.projector, "a")
        XCTAssertEqual(plan.copies, ["b"])
        XCTAssertEqual(plan.mine, [RoomMineDisplay(id: "c", pieces: [.chat], own: nil)])
        XCTAssertEqual(plan.displays[1].frame, CGRect(x: 1920, y: 0, width: 1920, height: 1080))
        XCTAssertFalse(plan.roomInFront)
    }

    /// The picture is made before the window that shows it: one change, seen once.
    func testThePictureIsMadeBeforeTheWindowIsSeen() {
        open(["a"])
        desk.ops = []
        press("a", room)
        XCTAssertEqual(Array(desk.ops.prefix(2)), ["draw", "audience a"])
        XCTAssertEqual(desk.seen["a"], ["audience:room"])
    }

    func testWithNoPictureYetItIsOutOfSightThenPlainGround() {
        draws = false
        open(["a"])
        screens.show("a", room)
        desk.pass(0.1)
        XCTAssertEqual(desk.shows("a"), "-")
        desk.pass(0.6)
        XCTAssertEqual(desk.shows("a"), "ground")
        desk.draw(screens.pictureRevision, "room")
        XCTAssertEqual(desk.shows("a"), "audience:room")
    }

    /// An older picture on the feed does not bring a new window into sight.
    func testAPictureOfAnEarlierLayoutDoesNotCount() {
        open(["a", "b"])
        press("a", room)
        press("a", .nothing)
        draws = false
        screens.show("b", .audience(layout: "recording"))
        desk.pass(0.1)
        XCTAssertEqual(desk.shows("b"), "-")
    }

    func testAThenBAtOnceOnlyEverEndsOnB() {
        open(["a", "b"])
        screens.turnOn("a")
        screens.turnOn("b")
        desk.pass(1)
        XCTAssertNil(desk.seen["a"])
        XCTAssertEqual(desk.seen["b"], ["audience:room"])
        XCTAssertEqual(screens.applied.projector, "b")
    }

    func testASwapNeverShowsTheOthersContent() {
        open(["a", "b"])
        press("a", room)
        press("b", chat)
        desk.forgetSeen()
        screens.swap()
        desk.pass(1)
        XCTAssertEqual(desk.seen["a"], ["audience:room", "-", "mine:chat"])
        XCTAssertEqual(desk.seen["b"], ["mine:chat", "-", "audience:room"])
    }

    func testMineToAudienceAndBackOnOneDisplay() {
        open(["a"])
        press("a", chat)
        desk.forgetSeen()
        press("a", room)
        press("a", chat)
        XCTAssertEqual(desk.seen["a"], ["mine:chat", "-", "audience:room", "-", "mine:chat"])
    }

    /// With no picture yet, a display that was yours is plain ground, not the desktop.
    func testADisplayThatWasYoursIsGroundAtOnce() {
        open(["a"])
        press("a", chat)
        draws = false
        screens.show("a", room)
        desk.pass(0.05)
        XCTAssertEqual(desk.shows("a"), "ground")
    }

    func testADisplayGoneBetweenThePressAndTheApplyGetsNothing() {
        open(["a", "b"])
        screens.show("a", room)
        desk.plugged = ["b"]
        desk.pass(0)
        XCTAssertEqual(screens.applied.shows("a"), .nothing)
        XCTAssertNil(screens.applied.projector)
        XCTAssertFalse(desk.projector.isOpen)
        XCTAssertFalse(desk.ops.contains("audience a"))
    }

    func testTheSameLayoutOnAnotherDisplayNeedsNoNewPicture() {
        open(["a", "b"])
        press("a", room)
        let was = screens.pictureRevision
        press("b", room)
        XCTAssertEqual(screens.pictureRevision, was)
        press("a", .audience(layout: "recording"))
        XCTAssertGreaterThan(screens.pictureRevision, was)
    }

    /// The layout the picture already has: the room is told to say so.
    func testALayoutFollowedIsDrawnForItsOwnRevision() {
        open(["a"])
        press("a", room)
        screens.follow(layout: "recording")
        desk.pass(1)
        XCTAssertEqual(desk.drawn?.revision, screens.pictureRevision)
    }

    func testTheRevealRule() {
        var gate = RoomRevealGate(needed: 3, since: 10)
        XCTAssertEqual(gate.seen(drawn: nil, now: 10), .hidden)
        XCTAssertEqual(gate.seen(drawn: 2, now: 10.4), .hidden)
        XCTAssertEqual(gate.seen(drawn: 2, now: 10.5), .ground)
        XCTAssertEqual(gate.seen(drawn: 3, now: 10), .picture)
        gate.groundAtOnce = true
        XCTAssertEqual(gate.seen(drawn: nil, now: 10), .ground)
    }

    func testAnOldFrameIsNotGivenToANewWindow() throws {
        let feed = RoomAudienceFeed()
        feed.content = page("own:1")
        feed.stamp(2)
        feed.drew(try buffer(), revision: feed.snapshot.revision)
        XCTAssertNotNil(feed.lastFrame(atLeast: 2))
        XCTAssertNil(feed.lastFrame(atLeast: 3))
        feed.stamp(3)
        XCTAssertNil(feed.lastFrame(atLeast: 3), "stamped, not yet drawn")
        feed.content = nil
        XCTAssertNil(feed.lastFrame(atLeast: 1))
    }
}
