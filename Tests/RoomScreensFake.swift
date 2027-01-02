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
    var raised = false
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
        let frames = Dictionary(uniqueKeysWithValues: present.enumerated().map { at, id in
            (id, CGRect(x: CGFloat(at) * 1920, y: 0, width: 1920, height: 1080))
        })
        return RoomDesk(screens: seen, window: present.contains(window) ? window : present.first, bar: nil,
                        builtIn: lidOpen ? "lap" : nil, mirrored: mirrored.intersection(present), mirrors: mirrors,
                        frames: frames, roomRaised: raised)
    }

    /// What each external display showed, one entry a change.
    private(set) var seen: [String: [String]] = [:]
    /// The draws and the audience window\u{2019}s openings and closings, in order.
    var ops: [String] = []
    /// The picture on the feed, as the room last made it.
    private(set) var drawn: (revision: Int, layout: String)?
    /// The audience windows\u{2019} gates, by display.
    private var gates: [String: RoomRevealGate] = [:]

    func draw(_ revision: Int, _ layout: String) {
        drawn = (revision, layout)
        ops.append("draw")
        note()
    }

    /// What the display shows now: nothing ("-", a window out of sight too), the plain ground, a picture, or yours.
    func shows(_ id: String) -> String {
        if projector.screen == id || copies.contains(id), let gate = gates[id] {
            switch gate.seen(drawn: drawn?.revision, now: now) {
            case .hidden: return "-"
            case .ground: return "ground"
            case .picture: return "audience:\(drawn?.layout ?? "?")"
            }
        }
        if let display = mine.first(where: { $0.id == id }) { return "mine:\(display.pieces.map(\.rawValue).joined(separator: ","))" }
        return "-"
    }

    private func note() {
        for id in Self.externals where present.contains(id) {
            let now = shows(id)
            if seen[id]?.last ?? "-" != now { seen[id, default: []].append(now) }
        }
    }

    func forgetSeen() {
        seen = [:]
        for id in Self.externals where present.contains(id) && shows(id) != "-" { seen[id] = [shows(id)] }
    }

    func openProjector(on id: String, revision: Int, groundAtOnce: Bool) {
        ops.append("audience \(id)")
        gates[id] = RoomRevealGate(needed: revision, since: now, groundAtOnce: groundAtOnce)
        projector = RoomProjectorWindow(isOpen: true, screen: id, isFullScreen: true)
        note()
    }
    func closeProjector() {
        if let id = projector.screen { ops.append("no audience \(id)") }
        projector = RoomProjectorWindow()
        note()
    }
    func showCopies(on ids: [String], revision: Int, groundAtOnce: Set<String>) {
        for id in ids where !copies.contains(id) {
            gates[id] = RoomRevealGate(needed: revision, since: now, groundAtOnce: groundAtOnce.contains(id))
        }
        copies = ids.filter(present.contains)
        note()
    }
    func showPeople(_ displays: [RoomMineDisplay]) {
        mine = displays.filter { present.contains($0.id) }
        people = mine.first?.id
        note()
    }
    func showNumbers(_ numbers: [String: Int], names: [String: String], asked: String?) { self.numbers = numbers }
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
