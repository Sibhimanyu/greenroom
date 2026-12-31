import XCTest

/// Long random runs over the room's screen rules with made-up displays, driven the way `LiveRoomAudience` drives
/// them: a notice (or none), then the 2-second look, then the windows put where they belong. A failure prints the
/// seed and the shortest run of steps that still fails. `ROOM_SCREEN_RUNS` sets how many (300 by default).
final class RoomScreensRunTests: XCTestCase {
    private struct Op: CustomStringConvertible {
        var kind: Int, a: Int, b: Int
        static let names = ["plug/unplug", "flicker", "sleep", "wake", "mirror", "rearrange", "lid", "resolution",
                            "drag window", "close/open room", "page", "answer", "dismiss", "ask again",
                            "card control", "share start/stop", "front/behind", "minimise", "wait"]
        var description: String { "\(Self.names[kind]) a=\(a) b=\(b)" }
    }

    private static let externals = ["a", "b", "c", "d"]
    private static let shows: [DisplayShow] = [.audience(layout: "room"), .mine([.chat], own: nil), .nothing]
    private static func identity(_ id: String) -> ScreenIdentity {
        switch id {
        case "lap": return ScreenIdentity(uuid: id, name: "Built-in", vendor: 9, serial: 9)
        case "c", "d": return ScreenIdentity(uuid: id, name: "Twin", vendor: 2, model: 2, serial: 0)
        default: return ScreenIdentity(uuid: id, name: id, vendor: 1, serial: id == "a" ? 11 : 12)
        }
    }

    private struct Desk {
        var plugged: Set<String> = []
        var mirrored: Set<String> = []
        var lidOpen = true
        var order = ["lap", "a", "b", "c", "d"]
        var small: Set<String> = []
        var window = "lap"
        var minimised = false
        var folded = false
        var barPoint: CGPoint?
        var bar: String?
        var clock = 0.0
        var lit = true
        var rules = RoomScreens()
        var stored: [ScreenAnswer] = []
        var storedUses: RoomScreenUses?
        /// When each screen was last an extra one, at any look: the check sees only the end of a step.
        var lastHere: [String: Double] = [:]
        /// When each left, and those gone long enough that their answer is no longer this visit's.
        var leftAt: [String: Double] = [:]
        var expired: Set<String> = []

        var present: [String] { order.filter { $0 == "lap" ? lidOpen : plugged.contains($0) } }
        var used: [String] { rules.audienceOn + rules.mine.map(\.id) }
        /// Only the audience's screen is kept clear of our windows: any may be on your second display.
        var kept: [String] { rules.audienceOn }

        func frames() -> [(String, CGRect)] {
            var x = 0.0
            return present.map { id in
                let width = small.contains(id) ? 1280.0 : 1920.0
                defer { x += width }
                return (id, CGRect(x: x, y: 0, width: width, height: width * 9 / 16))
            }
        }

        func world() -> ScreenWorld {
            let builtIn = lidOpen ? "lap" : nil
            let seen = frames().map { ScreenSeen(identity: RoomScreensRunTests.identity($0.0), x: $0.1.minX) }
            let visible = !minimised && !folded
            let room = RoomScreenFeed.roomScreen(window: visible ? window : nil, bar: folded ? bar : nil,
                                                 last: rules.held?.roomScreen, builtIn: builtIn,
                                                 present: present, used: kept)
            return RoomScreenFeed.world(seen, roomScreen: room, builtIn: builtIn, mirrored: mirrored.intersection(present))
        }

        mutating func look() {
            guard rules.isOpen else { return }
            for screen in rules.screens { lastHere[screen.id] = clock }
            let before = Set(rules.screens.map(\.id))
            let applies = !rules.asleep
            if applies {
                for (id, left) in leftAt where clock - left > RoomScreens.flicker { expired.insert(id); leftAt[id] = nil }
            }
            rules.handle(.world(world(), at: clock))
            if applies {
                let now = Set(rules.screens.map(\.id))
                for id in before.subtracting(now) { leftAt[id] = clock }
                for id in now { leftAt[id] = nil }
            }
            for screen in rules.screens { lastHere[screen.id] = clock }
            windows()
        }

        /// What `reconcile` does with the room's window and the bar.
        mutating func windows() {
            if !present.contains(window) { window = present.first ?? window }
            let number = Dictionary(uniqueKeysWithValues: (["lap"] + RoomScreensRunTests.externals).enumerated()
                .map { ($1, UInt32($0 + 1)) })
            let screens = frames().map { RoomBarScreen(id: number[$0.0]!, frame: $0.1, visible: $0.1) }
            let taken = Set(kept.compactMap { number[$0] })
            let people: UInt32? = nil
            let laptop = lidOpen ? number["lap"] : nil
            if folded {
                let settled = RoomBarPlacement.settle(
                    at: barPoint, screens: screens, roomOn: number[window] ?? 0, laptop: laptop, used: taken,
                    places: [:], bar: CGSize(width: 520, height: 64), people: people)
                barPoint = settled?.point
                bar = settled.flatMap { at in number.first { $0.value == at.display }?.key }
            } else if !minimised, let here = screens.first(where: { $0.id == number[window] }) {
                let frame = here.frame.insetBy(dx: 100, dy: 50)
                if case .move(let to) = RoomWindowKeep.decide(window: frame, screens: screens, used: taken,
                                                               laptop: laptop, dragging: false, people: people),
                   let onto = screens.first(where: { $0.frame.contains(CGPoint(x: to.midX, y: to.midY)) }) {
                    window = number.first { $0.value == onto.id }?.key ?? window
                }
            }
        }
    }

    private struct Run {
        var desk = Desk()
        /// Answered or closed since the room opened, so not to be asked again.
        var answered: Set<String> = []
        var closed: Set<String> = []
        var everClosed: Set<String> = []

        mutating func opened() {
            desk.stored = desk.stored.isEmpty ? desk.rules.answers : desk.stored
            desk.storedUses = desk.storedUses ?? desk.rules.uses
            desk.rules.handle(.open(desk.stored, uses: desk.storedUses))
            answered = []; closed = []; everClosed = []; desk.lastHere = [:]; desk.leftAt = [:]; desk.expired = []
        }

        mutating func apply(_ op: Op) {
            let external = RoomScreensRunTests.externals[op.a % 4]
            let notice = op.b % 4 != 0
            desk.clock += Double(1 + op.b % 3)
            var changed = false
            switch op.kind {
            case 0: desk.plugged.formSymmetricDifference([external]); changed = true
            case 1:
                guard desk.plugged.contains(external) else { return }
                desk.plugged.remove(external)
                if notice { desk.look() }
                desk.clock += Double(op.a % 8)
                desk.plugged.insert(external); changed = true
            case 2: desk.lit = false; desk.rules.handle(.sleep)
            case 3:
                desk.lit = true
                if notice { desk.rules.handle(.wake); changed = true }
            case 4: desk.mirrored.formSymmetricDifference([external]); changed = true
            case 5: desk.order.swapAt(op.a % 5, op.b % 5); changed = true
            case 6: desk.lidOpen.toggle(); changed = true
            case 7: desk.small.formSymmetricDifference([external]); changed = true
            case 8:
                guard !desk.folded, !desk.present.isEmpty else { return }
                desk.window = desk.present[op.a % desk.present.count]
                desk.minimised = false; changed = true
            case 9:
                if desk.rules.isOpen {
                    desk.stored = desk.rules.answers
                    desk.storedUses = desk.rules.uses
                    desk.rules.handle(.close)
                    desk.folded = false; desk.barPoint = nil; desk.bar = nil
                } else { opened(); changed = true }
            case 11:
                guard let question = desk.rules.question else { return }
                answered.insert(question)
                if op.a % 4 == 0 { desk.rules.handle(.notNow(question)) }
                else { desk.rules.handle(.show(question, RoomScreensRunTests.shows[op.b % 3])) }
            case 12:
                if let question = desk.rules.question { closed.insert(question); everClosed.insert(question) }
                desk.rules.handle(.later)
            case 13: closed = []; desk.rules.handle(.askAgain)
            case 14:
                let id = RoomScreensRunTests.externals[op.b % 4]
                let here = desk.rules.screens.contains { $0.id == id }
                switch op.a % 6 {
                case 1: desk.rules.handle(.turnOff(.audience))
                case 3: desk.rules.handle(.turnOff(.people))
                // A remembered one forgotten while here is left alone; while away it is new again.
                case 4: answered.remove(id); closed.remove(id); desk.rules.handle(.forget(id))
                default:
                    if here { answered.insert(id) }
                    desk.rules.handle(.show(id, RoomScreensRunTests.shows[op.b / 4 % 3]))
                }
            case 15:
                guard desk.rules.isOpen else { return }
                desk.folded.toggle(); desk.minimised = false; desk.barPoint = nil; changed = true
            case 17: desk.minimised.toggle(); changed = true
            case 18: desk.clock += 10
            default: break   // the page, and the app in front or behind: the rules never hear of them
            }
            // Neither screen nor lid: the Mac has no display, which is sleep.
            if desk.present.isEmpty { desk.lidOpen = true }
            if !desk.present.contains(desk.window) { desk.window = desk.present[op.b % desk.present.count] }
            if changed && notice { desk.look() } else { desk.windows() }
        }

        /// The 2-second look, then everything that must hold.
        mutating func check() -> String? {
            var rules = desk.rules
            if !rules.isOpen {
                let clear = rules.on == nil && rules.peopleOn == nil && rules.question == nil && rules.numbers.isEmpty
                    && !rules.hasNewScreen
                return clear ? nil : "something left after the room closed"
            }
            if desk.lit {
                if RoomScreenFeed.missedWake(asleep: rules.asleep, mainDisplayAsleep: false) { desk.rules.handle(.wake) }
                let before = Set(desk.rules.screens.map(\.id))
                let lastHere = desk.lastHere
                var looks = 0
                while desk.world() != desk.rules.held {
                    desk.look()
                    looks += 1
                    if looks > 4 { return "the screens never settle: \(desk.world()) and \(String(describing: desk.rules.held))" }
                }
                desk.windows()
                rules = desk.rules
                // Gone for more than a minute: a new visit, asked about again.
                answered.subtract(desk.expired); closed.subtract(desk.expired); desk.expired = []
                for screen in rules.screens {
                    let fresh = !before.contains(screen.id)
                        && desk.clock - (lastHere[screen.id] ?? -100) > RoomScreens.flicker + 5
                    if fresh, rules.shown[screen.id] != nil { return "\(screen.id) was used without a press" }
                }
            }
            let extras = rules.screens.map(\.id)
            for id in extras { desk.lastHere[id] = desk.clock }
            closed.formIntersection(extras)
            if let question = rules.question {
                if !extras.contains(question) { return "asked about \(question), not an extra screen" }
                if answered.contains(question) && rules.shown[question] != nil { return "asked about \(question), which shows something" }
                if closed.contains(question) { return "asked again after it was closed: \(question)" }
            }
            let private_ = rules.mine.map(\.id)
            if !Set(private_).isDisjoint(with: rules.audienceOn) { return "both pictures on one display" }
            for picture in rules.audienceOn + private_ {
                if picture == "lap" { return "a picture on the laptop" }
                if !extras.contains(picture) { return "a picture on \(picture), not an extra screen" }
            }
            guard desk.lit else { return nil }
            for id in desk.used + Array(rules.numbers.keys) where !desk.present.contains(id) || desk.mirrored.contains(id) {
                return "something left on \(id), which is gone or mirrored"
            }
            for id in desk.present where id != "lap" && !desk.mirrored.contains(id) && id != rules.held?.roomScreen {
                if !extras.contains(id) { return "\(id) is plugged in and unseen" }
            }
            let free = desk.present.contains { !desk.kept.contains($0) }
            if desk.folded {
                guard let bar = desk.bar, desk.present.contains(bar) else { return "the bar is on no screen" }
                if free && desk.kept.contains(bar) { return "the bar is under a picture on \(bar)" }
                if !free && rules.audienceOn.contains(bar) { return "the bar is on the audience screen" }
            } else if !desk.minimised {
                if !desk.present.contains(desk.window) { return "the room is on no screen" }
                if free && desk.kept.contains(desk.window) { return "the room is under a picture on \(desk.window)" }
                if !free && rules.audienceOn.contains(desk.window) { return "the room is on the audience screen" }
            }
            return nil
        }
    }

    private func failure(_ ops: [Op]) -> (step: Int, what: String)? {
        var run = Run()
        run.opened()
        for (step, op) in ops.enumerated() {
            run.apply(op)
            if let what = run.check() { return (step, what) }
        }
        return nil
    }

    /// The steps, each with where things stood after it.
    private func trace(_ ops: [Op]) -> [String] {
        var run = Run()
        run.opened()
        return ops.map { op in
            run.apply(op)
            _ = run.check()
            let desk = run.desk, rules = run.desk.rules
            return "a=\(op.a) b=\(op.b) \(Op.names[op.kind]) | t \(Int(desk.clock)) plugged \(desk.present) extra \(rules.screens.map(\.id)) "
                + "on \(rules.on ?? "-") people \(rules.peopleOn ?? "-") asks \(rules.question ?? "-") window \(desk.window)"
                + (desk.lit ? "" : " asleep") + (rules.isOpen ? "" : " closed")
        }
    }

    private func shortest(_ ops: [Op]) -> [Op] {
        var ops = ops
        var size = ops.count / 2
        while size > 0 {
            var at = 0
            while at < ops.count {
                var fewer = ops
                fewer.removeSubrange(at..<min(at + size, ops.count))
                if failure(fewer) != nil { ops = fewer } else { at += size }
            }
            size /= 2
        }
        return ops
    }

    func testLongRandomRuns() {
        let runs = ProcessInfo.processInfo.environment["ROOM_SCREEN_RUNS"].flatMap(Int.init) ?? 300
        for run in 0..<runs {
            let seed = UInt64(run) &* 0x9E37_79B9_7F4A_7C15 &+ 20_261_225
            var state = seed
            func roll(_ n: Int) -> Int {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return Int((state >> 33) % UInt64(n))
            }
            // Plugging, answering and closing come up more than the rest.
            let kinds = Array(0..<Op.names.count) + [0, 0, 0, 0, 11, 11, 12, 15]
            let ops = (0..<80).map { _ in Op(kind: kinds[roll(kinds.count)], a: roll(1000), b: roll(1000)) }
            guard let found = failure(ops) else { continue }
            let short = shortest(Array(ops[...found.step]))
            let what = failure(short)?.what ?? found.what
            return XCTFail("seed \(seed) (run \(run)): \(what)\n" + trace(short).joined(separator: "\n"))
        }
        print("ROOM_SCREEN_RUNS done: \(runs) runs of 80 steps")
    }
}
