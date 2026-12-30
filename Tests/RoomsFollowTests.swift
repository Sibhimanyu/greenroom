import Combine
import XCTest

/// The rooms window draws again only when a value it reads from the engine is different (`RoomsFollow`).
@MainActor final class RoomsFollowTests: XCTestCase {
    private typealias Shown = RoomsEngineShown<String>

    private final class Engine {
        var shown = Shown(page: "home")
        let publishes = PassthroughSubject<Void, Never>()
    }

    private func turn() {
        let done = expectation(description: "a turn of the main queue")
        DispatchQueue.main.async { done.fulfill() }
        wait(for: [done], timeout: 2)
    }

    private func follow(_ engine: Engine) -> (RoomsFollow<Shown>, () -> Int, AnyCancellable) {
        let follow = RoomsFollow(engine.publishes.eraseToAnyPublisher()) { engine.shown }
        var count = 0
        let watch = follow.objectWillChange.sink { count += 1 }
        return (follow, { count }, watch)
    }

    func testAnUnrelatedPublishChangesNothing() {
        let engine = Engine()
        let (follow, changes, watch) = follow(engine)
        for _ in 0..<5 { engine.publishes.send() }
        turn()
        XCTAssertEqual(changes(), 0)
        XCTAssertEqual(follow.value, Shown(page: "home"))
        watch.cancel()
    }

    func testEachUsedValueChangesItOnce() {
        let engine = Engine()
        let (follow, changes, watch) = follow(engine)
        let edits: [(String, (inout Shown) -> Void)] = [
            ("roomIsOpen", { $0.roomIsOpen = true }), ("showOnboarding", { $0.showOnboarding = true }),
            ("page", { $0.page = "sessions" }), ("isRecording", { $0.isRecording = true }),
            ("isSaving", { $0.isSaving = true }), ("takeBusy", { $0.takeBusy = true }),
            ("countingDown", { $0.countingDown = true }), ("sessionPath", { $0.sessionPath = "/a" }),
            ("uploading", { $0.uploading = true }), ("unreadable", { $0.unreadable = 1 }),
        ]
        XCTAssertEqual(edits.count, Mirror(reflecting: engine.shown).children.count, "a value without a case here")
        for (index, (name, edit)) in edits.enumerated() {
            edit(&engine.shown)
            // As `objectWillChange`: said before the value is there, and often more than once.
            engine.publishes.send()
            engine.publishes.send()
            turn()
            XCTAssertEqual(changes(), index + 1, name)
            XCTAssertEqual(follow.value, engine.shown, name)
        }
        watch.cancel()
    }

    /// The Room menu follows only whether a room is open: a recording's beat changes nothing.
    func testAChangingRoomTurnsNothingOverUntilItClosesOrOpens() {
        var current: Int? = nil
        let publishes = PassthroughSubject<Void, Never>()
        let open = RoomsFollow(publishes.eraseToAnyPublisher()) { current != nil }
        var count = 0
        let watch = open.objectWillChange.sink { count += 1 }
        for (value, changes) in [(1, 1), (2, 1), (3, 1), (nil, 2), (nil, 2), (4, 3)] as [(Int?, Int)] {
            current = value
            publishes.send()
            turn()
            XCTAssertEqual(count, changes, "\(String(describing: value))")
            XCTAssertEqual(open.value, value != nil)
        }
        watch.cancel()
    }

    func testSomeoneSharingInTheCallReachesTheModel() {
        var facts = RoomScreenFacts()
        var memory = RoomModelMemory()
        func made() -> RoomModel {
            RoomModel.make(SavedRoom(id: UUID(), name: "Monday"), facts: facts, visit: RoomVisitState(), page: .room,
                           hides: [], memory: &memory)
        }
        XCTAssertFalse(made().someoneShares)
        facts.someoneShares = true
        XCTAssertTrue(made().someoneShares)
    }
}
