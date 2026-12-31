import XCTest

extension ScreenAnswer {
    /// The answer as the tests say it: what it was for.
    init(identity: ScreenIdentity, use: ScreenUse, pieces: [SecondPiece]? = nil) {
        self.init(identity: identity, show: use == .audience ? .audience(layout: "room")
                    : use == .people ? .mine(pieces ?? SecondPiece.first, own: nil) : .nothing)
    }
}

/// A made-up Mac for `RoomAudienceScreens`: displays, the windows on them, and a clock that runs what was put off.
@MainActor final class FakeDesk: RoomScreenDesk {
    static let externals = ["a", "b", "c", "d"]
    static func identity(_ id: String) -> ScreenIdentity {
        switch id {
        case "lap": return ScreenIdentity(uuid: id, name: "Built-in", vendor: 9, serial: 9)
        case "c", "d": return ScreenIdentity(uuid: id, name: "Twin", vendor: 2, model: 2, serial: 0)
        default: return ScreenIdentity(uuid: id, name: id, vendor: 1, serial: id == "a" ? 11 : 12)
        }
    }

    var plugged: Set<String> = []
    var mirrored: Set<String> = []
    var mirrors: [ScreenMirror] = []
    var lidOpen = true
    var window = "lap"
    var roomIsOpen = false
    var now: TimeInterval = 100
    var mainDisplayAsleep = false
    var projector = RoomProjectorWindow()
    /// The first private display\u{2019}s window.
    var people: String?
    var mine: [RoomMineDisplay] = []
    var copies: [String] = []
    var numbers: [String: Int] = [:]
    var attention = 0
    private var waiting: [(at: TimeInterval, order: Int, work: @MainActor () -> Void)] = []
    private var made = 0
    private var calledOff: Set<Int> = []
    /// The audience's screens, as the object says them.
    var audience: () -> [String] = { [] }

    var present: [String] { (lidOpen ? ["lap"] : []) + Self.externals.filter(plugged.contains) }

    func read() -> RoomDesk {
        let seen = present.enumerated().map { at, id in
            ScreenSeen(identity: Self.identity(id), x: Double(at) * 1920, size: id == "b" ? 200 : 100)
        }
        return RoomDesk(screens: seen, window: present.contains(window) ? window : present.first, bar: nil,
                        builtIn: lidOpen ? "lap" : nil, mirrored: mirrored.intersection(present), mirrors: mirrors)
    }

    func isThere(_ id: String) -> Bool { present.contains(id) }
    func openProjector(on id: String) { projector = RoomProjectorWindow(isOpen: true, screen: id, isFullScreen: true) }
    func closeProjector() { projector = RoomProjectorWindow() }
    func showCopies(on ids: [String]) { copies = ids.filter(present.contains) }
    func showPeople(_ displays: [RoomMineDisplay]) {
        mine = displays.filter { present.contains($0.id) }
        people = mine.first?.id
    }
    func showNumbers(_ numbers: [String: Int], asked: String?) { self.numbers = numbers }
    func keepRoomInSight() {
        guard audience().contains(window), let free = present.first(where: { !audience().contains($0) }) else { return }
        window = free
    }
    func callAttention() { attention += 1 }
    func log(_ line: String) {}

    @discardableResult func later(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> () -> Void {
        made += 1
        let order = made
        waiting.append((now + delay, order, work))
        return { [weak self] in self?.calledOff.insert(order) }
    }

    /// Time passes: everything due runs, in order.
    func pass(_ seconds: TimeInterval) {
        let end = now + seconds
        while let next = waiting.filter({ $0.at <= end }).min(by: { ($0.at, $0.order) < ($1.at, $1.order) }) {
            waiting.removeAll { $0.order == next.order }
            guard !calledOff.contains(next.order) else { continue }
            now = max(now, next.at)
            next.work()
        }
        now = end
    }
}
