import XCTest

/// Random walks over `RoomAudienceScreens` on a made-up desk: plugs, pulls, two alike, the lid, mirroring, sleep,
/// presses, settings, a laptop, rooms closed and others opened. A failure prints its seed and the fewest steps that
/// still fail. By hand, more of them: `ROOM_SCREEN_WALKS=20000 bash scripts/rooms-test.sh RoomScreensWalkTests`.
@MainActor final class RoomScreensWalkTests: XCTestCase {
    private struct Step: CustomStringConvertible {
        var kind: Int, a: Int, b: Int
        static let names = ["plug/pull", "flicker", "open/close room", "lid", "mirror", "sleep", "wake", "window",
                            "turn off", "turn on", "settings uses", "swap", "answer", "dismiss", "second display",
                            "laptop", "reopen as call", "wait", "card"]
        var description: String { "\(Self.names[kind]) a=\(a) b=\(b)" }
    }

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &+ 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }

    @MainActor private final class World {
        let desk = FakeDesk()
        lazy var screens: RoomAudienceScreens = {
            let made = RoomAudienceScreens(desk: desk)
            made.keep = { [unowned self] id, change in change(&rooms[id]!) }
            desk.audience = { [unowned made] in made.audienceScreens }
            return made
        }()
        /// Each room's setup as kept.
        var rooms: [UUID: RoomSetup] = [:]
        let ids = [UUID(), UUID(), UUID()]
        var openID: UUID?
        var up = false
        /// What was turned off by the person and not asked for since.
        var off: Set<ScreenUse> = []
        var held = false
        /// The screens turned off: nothing takes them over until they are asked for.
        var dark: Set<String> = []

        init() {
            rooms[ids[0]] = RoomSetup()
            var told = RoomSetup(); told.uses = RoomScreenUses(audience: true)
            rooms[ids[1]] = told
            told.uses = RoomScreenUses(audience: true, second: true)
            rooms[ids[2]] = told
        }

        var rules: RoomScreens { screens.rules }

        func take(_ step: Step) -> String? {
            let external = FakeDesk.externals[step.a % 4]
            let others = rooms.filter { $0.key != openID }
            // Some changes come with no notice, and are found by the two-second look.
            var notice = step.b % 4 != 0
            switch step.kind {
            case 0: desk.plugged.formSymmetricDifference([external])
            case 1:
                guard desk.plugged.contains(external) else { return nil }
                desk.plugged.remove(external)
                if notice { screens.screensMoved() }
                desk.pass(Double(step.a % 3) * 0.5)
                desk.plugged.insert(external)
            case 2:
                if openID != nil {
                    screens.close()
                    openID = nil; up = false; off = []; dark = []; held = false
                    desk.roomIsOpen = false
                    desk.pass(1)
                    if desk.projector.isOpen || desk.people != nil || !desk.numbers.isEmpty { return "something left up after closing" }
                    if rules != RoomScreens() || screens.roomID != nil { return "kept after closing" }
                    return nil
                }
                let id = ids[step.a % 3]
                openID = id
                desk.roomIsOpen = true
                let kept = rooms[id]!
                screens.open(id, setup: kept)
                if rules.uses != kept.uses || rules.answers != kept.screens { return "opened with something not its own" }
                screens.follow(up: true); up = true
            case 3:
                desk.lidOpen.toggle()
                if desk.present.isEmpty { desk.lidOpen = true }
            case 4: desk.mirrored.formSymmetricDifference([external])
            case 5:
                desk.mainDisplayAsleep = true
                screens.sleep()
                notice = false
            case 6:
                desk.mainDisplayAsleep = false
                if notice { screens.wake() }
            case 7:
                guard !desk.present.isEmpty else { return nil }
                desk.window = desk.present[step.a % desk.present.count]
            case 8:
                guard openID != nil else { return nil }
                let second = step.a % 2 == 1
                // The notice and the card offer it only while it is on.
                guard let turned = second ? rules.peopleOn : rules.on else { return nil }
                dark.insert(turned)
                off.insert(second ? .people : .audience)
                screens.turnOff(second: second)
                notice = false
            case 9:
                guard openID != nil, !rules.screens.isEmpty else { return nil }
                let id = rules.screens[step.a % rules.screens.count].id
                var a = RoomAudienceActions(); screens.wire(&a)
                dark.remove(id)
                if step.b % 2 == 0 { off.remove(.audience); a.turnOn(id) } else { off.remove(.people); a.showOn(id, .mine(SecondPiece.first, own: nil)) }
                notice = false
            case 10:
                guard let openID else { return nil }
                var uses = rooms[openID]!.uses ?? RoomScreenUses()
                if step.a % 2 == 0 { uses.audience.toggle(); off.remove(.audience) } else { uses.second.toggle(); off.remove(.people) }
                rooms[openID]!.uses = uses
                dark = []
                screens.apply(rooms[openID]!, swapped: false)
                notice = false
            case 11:
                guard let openID else { return nil }
                if step.a % 2 == 0, RoomSetupRules.canSwap(rooms[openID]!) { screens.apply(rooms[openID]!, swapped: true); dark = [] }
                else if rules.on != nil, rules.peopleOn != nil { screens.swap(); dark = [] }
                else { return nil }
                notice = false
            case 12:
                guard rules.question != nil else { return nil }
                var a = RoomAudienceActions(); screens.wire(&a)
                dark.remove(rules.question!)
                if step.a % 2 == 0 { off.remove(.audience); a.turnOn(rules.question!) }
                else { off.remove(.people); a.showOn(rules.question!, .mine([.chat], own: nil)) }
                notice = false
            case 13:
                var a = RoomAudienceActions(); screens.wire(&a)
                a.dismissQuestion()
                notice = false
            case 14:
                guard rules.peopleOn != nil else { return nil }
                var a = RoomAudienceActions(); screens.wire(&a)
                dark.remove(rules.peopleOn!)
                a.showOn(rules.peopleOn!, .mine(step.a % 2 == 0 ? [] : [.everyone], own: nil))
                notice = false
            case 15:
                guard openID != nil, up else { return nil }
                held = step.a % 2 == 0
                screens.laptop(holdsMyScreen: held, live: held)
                notice = false
            case 16:
                guard openID != nil else { return nil }
                up.toggle()
                screens.follow(up: up)
                notice = false
            case 17: desk.pass(Double(step.a % 2 == 0 ? 10 : 70)); notice = false
            case 18:
                guard openID != nil else { return nil }
                if step.a % 3 == 0 { screens.openFromMore() } else if step.a % 3 == 1 { screens.openCard() } else { screens.closeCard() }
                notice = false
            default: return nil
            }
            if notice { screens.screensMoved() }
            desk.pass(0.1)
            if let why = windows() { return why }
            for (id, setup) in others where rooms[id] != setup { return "another room\u{2019}s setup changed" }
            if step.b % 3 == 0 { return nil }   // the next step may come before anything has settled
            return settled()
        }

        /// True at any moment.
        private func windows() -> String? {
            let mine = Set(desk.mine.map(\.id))
            if let on = desk.projector.screen, mine.contains(on) { return "two windows on \(on)" }
            if !mine.isDisjoint(with: desk.copies) { return "a copy over a private display" }
            if !mine.isDisjoint(with: rules.audienceOn) { return "both uses on one display" }
            if openID == nil && (desk.projector.isOpen || desk.people != nil || !desk.numbers.isEmpty) { return "left up with no room" }
            return nil
        }

        /// What must hold once the screens have stopped moving and the two-second look has been.
        private func settled() -> String? {
            guard openID != nil, up, !desk.mainDisplayAsleep else { return nil }
            for _ in 0..<4 { desk.pass(2); screens.poll() }
            desk.pass(2)
            if let why = windows() { return why }
            let present = Set(desk.present)
            let used = screens.usedScreens
            if let room = rules.held?.roomScreen, used.contains(room) { return "on the room\u{2019}s own screen" }
            for id in used where id == "lap" || !present.contains(id) || desk.mirrored.contains(id) { return "a picture on \(id)" }
            if desk.mine != rules.mine { return "a private display\u{2019}s window is wrong" }
            if desk.copies != (held ? [] : Array(rules.audienceOn.dropFirst())) { return "the audience\u{2019}s copies are wrong" }
            let wanted = held ? nil : rules.on
            if desk.projector.screen != wanted { return "the window is on \(desk.projector.screen ?? "nothing"), not \(wanted ?? "nothing")" }
            var audience = RoomAudience()
            screens.write(into: &audience)
            let shown = Set(audience.displays.map(\.id))
            if !shown.isSubset(of: present) { return "a screen that is not here is offered" }
            for id in [audience.ask?.id, audience.peopleDisplayID, audience.displayID.isEmpty ? nil : audience.displayID]
                .compactMap({ $0 }) where !shown.contains(id) { return "\(id) is shown as a choice and is not here" }
            if audience.isOn && audience.displayID != rules.on { return "the card names another screen" }
            return nil
        }
    }

    private func walk(_ steps: [Step]) -> (at: Int, why: String)? {
        let world = World()
        for (at, step) in steps.enumerated() {
            if let why = world.take(step) { return (at, why) }
        }
        return nil
    }

    func testRandomWalksOverTheScreens() {
        let environment = ProcessInfo.processInfo.environment
        let walks = environment["ROOM_SCREEN_WALKS"].flatMap(Int.init) ?? 300
        for seed in 1...UInt64(walks) {
            var random = Seeded(state: seed)
            var steps = [Step(kind: 2, a: Int(seed % 3), b: 1)]
            steps += (0..<60).map { _ in
                Step(kind: .random(in: 0..<Step.names.count, using: &random), a: .random(in: 0..<60, using: &random),
                     b: .random(in: 0..<60, using: &random))
            }
            guard let failure = walk(steps) else { continue }
            var short = Array(steps[...failure.at])
            var at = short.count - 1
            while at >= 0 {
                var fewer = short
                fewer.remove(at: at)
                if walk(fewer)?.why == failure.why { short = fewer }
                at -= 1
            }
            XCTFail("seed \(seed): \(failure.why)\n" + short.map(\.description).joined(separator: "\n"))
            return
        }
    }
}
