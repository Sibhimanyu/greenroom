//  Mute while the shared sound rides in your microphone (meeting-audio R11.12): your voice never goes out while muted.

import XCTest

final class RoomSoundMuteTests: XCTestCase {

    /// The call, the room and the app's glue (`followRoomCallMute`, `syncSharedSound`, `releaseSharedSoundMicrophone`,
    /// `holdMyMicrophone`), a look at a time. A command reaches the call, in order, within a second.
    private struct World {
        /// What the SDK is really sending.
        enum Mic { case own, silent, ours }
        var keeper = RoomMicKeeper()
        var mute = RoomSoundMute()
        var retry = RoomRetry()
        let core = OwnSoundMicCore()
        var time = Date(timeIntervalSince1970: 0)
        var roomMuted = false
        var callMuted = false
        var hostMuted = false
        var onAudio = true
        var mic = Mic.own
        /// We think ours is in the SDK's place.
        var installed = false
        /// The SDK has really set ours up.
        var taken = false
        var silentIn = false
        var sending = false
        var held = false
        var shareOn = false
        /// The reading is really delivering.
        var alive = false
        var retryAt: Date?
        var pending: [(muted: Bool, at: Date)] = []
        var faults: [String] = []
        var unmutedByUs = 0

        var riding: Bool { mute.riding(installed: installed, taken: taken) }
        /// The call, unmuted, hears you.
        private var voiceOpen: Bool { mic == .own || (mic == .ours && !held) }

        private mutating func ask(_ muted: Bool) { pending.append((muted, time)) }

        /// The call hears a command: the oldest one.
        mutating func deliver() {
            guard !pending.isEmpty else { return }
            let muted = pending.removeFirst().muted
            guard onAudio else { return }
            if !muted && hostMuted { return }
            let was = callMuted
            callMuted = muted
            if mic == .ours { sending = !muted }
            if was && !muted && roomMuted && voiceOpen { faults.append("unmuted in the call while the room shows muted") }
        }

        private mutating func wentOut() {
            guard retryAt == nil else { return }
            retryAt = time + retry.failed(at: time.timeIntervalSince1970)
        }

        private mutating func startReading() {
            if case .begin(let generation) = core.start(completion: { _ in }) { _ = core.finish(generation: generation, ok: true) }
        }

        mutating func sync() {
            guard shareOn else { return release() }
            if mute.leaving {
                mute.keep()
                if core.phase == .idle { startReading(); alive = true }
            }
            guard !installed, retryAt == nil else { return }
            core.stop()
            startReading()
            alive = true
            installed = true
            silentIn = false
            mute.taken()
            retry.worked(at: time.timeIntervalSince1970)
        }

        private mutating func letGo(to next: Mic) {
            installed = false
            taken = false
            sending = false
            alive = false
            core.stop()
            mic = next
        }

        mutating func release() {
            guard installed else { return }
            switch mute.release(voiceHeld: held, callOver: false, callMuted: onAudio && callMuted,
                                hostMuted: onAudio && hostMuted, now: time) {
            case .muteCallFirst: ask(true)
            case .swapForSilence:
                ask(true)
                silentIn = true
                mute.keep()
                letGo(to: .silent)
                wentOut()
            case .now:
                letGo(to: .own)
                // The call's own microphone is back: it must not be able to hear you while you are muted.
                if roomMuted && onAudio && !callMuted { faults.append("let our microphone go with the call unmuted") }
            }
        }

        private mutating func holdMyMicrophone(_ hold: Bool) {
            if installed {
                if !hold || mute.oursHolds(installed: true, taken: taken) { return }
            } else if hold == silentIn {
                return
            }
            silentIn = hold
            if installed {
                mute.keep()
                letGo(to: .silent)
                wentOut()
            } else {
                mic = hold ? .silent : .own
            }
        }

        mutating func look(after: TimeInterval = 0.5) {
            while let first = pending.first, (time + after).timeIntervalSince(first.at) > 1 { deliver() }
            time += after
            if let at = retryAt, time >= at { retryAt = nil; sync() }
            if mute.leaving { release() }
            let first = keeper.seen == nil
            let heard = onAudio && mute.trusted(callMuted: callMuted, hostMuted: hostMuted, now: time)
            let step = keeper.look(roomMuted: roomMuted, inCall: true, onAudio: onAudio, callMuted: heard,
                                   silentIn: false, riding: riding, doubtful: mute.doubtful, now: time)
            roomMuted = step.muted
            holdMyMicrophone(step.hold)
            held = step.muted
            switch mute.look(roomMuted: step.muted, callMuted: onAudio && callMuted, hostMuted: onAudio && hostMuted,
                             riding: onAudio && riding, sending: sending, firstLook: onAudio && first, now: time) {
            case .none: break
            case .unmuteCall:
                if hostMuted { faults.append("lifted a host mute") }
                if !(mic == .ours && held) { faults.append("unmuted without our microphone holding the voice") }
                unmutedByUs += 1
                ask(false)
            case .muteCall: ask(true)
            }
            if step.ask { mute.asked(); ask(true) }
            if step.hold && onAudio && mic == .own { faults.append("held, they said, and your own microphone still in") }
        }

        mutating func press(muted: Bool) {
            roomMuted = muted
            if !muted {
                holdMyMicrophone(false)
                if onAudio {
                    keeper.seen = callMuted
                    if !hostMuted {
                        ask(false)
                        mute.lifted(at: time)
                    } else if callMuted {
                        roomMuted = true
                    }
                }
            }
            look(after: 0.01)
        }

        mutating func shareStarts() { shareOn = true; sync() }
        mutating func shareStops() { shareOn = false; retryAt = nil; retry = RoomRetry(); release() }

        mutating func hostMutes() {
            hostMuted = true
            pending.removeAll { !$0.muted }
            if onAudio { callMuted = true; sending = false }
        }

        mutating func sdkTakesOurs() {
            guard installed, !taken, onAudio else { return }
            taken = true
            mic = .ours
            mute.taken()
            sending = !callMuted
        }

        /// The SDK goes back to your own microphone, and says so (`onMicUninitialized`).
        mutating func sdkDropsOurs() {
            guard installed, taken else { return }
            taken = false
            sending = false
            mic = .own
            if held { mute.asked(); ask(true); holdMyMicrophone(true) }
        }

        /// The microphone is unplugged, or the voice engine gives up.
        mutating func readerDies() {
            guard installed, alive else { return }
            alive = false
            core.readerLost()
            release()
            wentOut()
        }

        mutating func routeFails() {
            guard shareOn, !installed else { return }
            wentOut()
        }

        /// The connection drops: the SDK has let go of ours without saying.
        mutating func reconnect() {
            guard onAudio else { return }
            onAudio = false
            taken = false
            sending = false
            if mic == .ours { mic = .own }
            pending = []
            release()
        }

        mutating func rejoin() {
            guard !onAudio else { return }
            onAudio = true
            callMuted = roomMuted || hostMuted
            sync()
        }

        /// What must hold after anything at all.
        mutating func check() {
            if roomMuted && mic == .ours && !held { faults.append("muted, and ours sends the voice") }
        }
    }

    private struct Seeded {
        var state: UInt64
        mutating func next(_ n: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(n))
        }
    }

    func testTheVoiceNeverGoesOutWhileMutedAndWhatIsLostComesBack() {
        var lifted = 0
        for seed in 1...600 {
            var w = World()
            var dice = Seeded(state: UInt64(seed))
            var history: [Int] = []
            for _ in 0..<300 {
                let what = dice.next(18)
                history.append(what)
                switch what {
                case 0: w.shareStarts()
                case 1: if dice.next(3) == 0 { w.shareStops() }
                case 2: w.press(muted: true)
                case 3: w.press(muted: false)
                case 4: if dice.next(3) == 0 { w.hostMutes() }
                case 5: w.hostMuted = false
                case 6: w.readerDies()
                case 7: w.reconnect()
                case 8: w.rejoin()
                case 9: w.sdkTakesOurs()
                case 10, 11: w.deliver()
                case 12: w.sdkDropsOurs()
                case 13: w.routeFails()
                default: w.look(after: Double(dice.next(8)) / 10)
                }
                w.check()
                if !w.faults.isEmpty { return XCTFail("seed \(seed): \(w.faults[0]) after \(history.suffix(14))") }
            }
            // Nothing more goes wrong: a share that is on gets its sound back by itself.
            w.hostMuted = false
            w.rejoin()
            for _ in 0..<200 {
                w.look()
                w.deliver()
                w.sdkTakesOurs()
            }
            if w.shareOn && !(w.installed && w.alive) {
                return XCTFail("seed \(seed): the shared sound never came back after \(history.suffix(14))")
            }
            XCTAssertEqual(w.faults, [], "seed \(seed)")
            lifted += w.unmutedByUs
        }
        XCTAssertGreaterThan(lifted, 100, "the walk reaches the case it is about")
    }

    private func sharing(_ w: inout World) {
        w.look()
        w.shareStarts()
        w.sdkTakesOurs()
    }

    func testMutingWhileSharingLeavesTheCallUnmuted() {
        var w = World()
        sharing(&w)
        w.press(muted: true)
        XCTAssertTrue(w.held)
        XCTAssertTrue(w.pending.isEmpty, "nothing is asked of the call")
        w.look()
        XCTAssertFalse(w.callMuted)
        XCTAssertTrue(w.roomMuted)
    }

    func testAMuteFromBeforeTheShareIsLiftedOnceOursIsIn() {
        var w = World()
        w.look()
        w.press(muted: true)
        w.deliver()
        XCTAssertTrue(w.callMuted)
        w.shareStarts()
        w.look()
        XCTAssertTrue(w.callMuted, "not until the call has taken ours")
        w.sdkTakesOurs()
        w.look()
        w.deliver()
        XCTAssertFalse(w.callMuted)
        XCTAssertTrue(w.held)
    }

    func testOursIsKeptWhileTheUnmuteIsStillOnItsWay() {
        var w = World()
        w.look()
        w.press(muted: true)
        w.deliver()
        w.shareStarts()
        w.sdkTakesOurs()
        w.look()   // the unmute is asked; the call still says muted
        w.shareStops()
        XCTAssertTrue(w.installed)
        w.deliver()   // the unmute lands
        XCTAssertEqual(w.faults, [])
        for _ in 0..<12 { w.look(); w.deliver() }
        XCTAssertFalse(w.installed)
        XCTAssertTrue(w.callMuted)
        XCTAssertEqual(w.faults, [])
    }

    func testTheHostsMuteIsNotLifted() {
        var w = World()
        sharing(&w)
        w.look()
        w.hostMutes()
        w.look(); w.look()
        XCTAssertTrue(w.roomMuted)
        XCTAssertEqual(w.unmutedByUs, 0)
    }

    func testTheShareEndingMutesTheCallBeforeOursIsLetGo() {
        var w = World()
        sharing(&w)
        w.press(muted: true)
        w.shareStops()
        XCTAssertTrue(w.installed)
        XCTAssertTrue(w.held)
        w.look()
        XCTAssertTrue(w.installed, "still waiting for the call")
        w.deliver()
        w.look()
        XCTAssertFalse(w.installed)
        XCTAssertTrue(w.callMuted)
        XCTAssertEqual(w.faults, [])
    }

    func testACallThatNeverSaysMutedGetsASilentMicrophoneSoTheWaitEnds() {
        var w = World()
        sharing(&w)
        w.press(muted: true)
        w.shareStops()
        for _ in 0..<10 { w.look(); w.pending = [] }
        XCTAssertFalse(w.installed)
        XCTAssertEqual(w.mic, .silent)
    }

    // MARK: The call's own mute

    private let start = Date(timeIntervalSince1970: 0)

    /// Also what a Mac that left the call\u{2019}s sound counts as: no mute to wait for.
    func testWithNoCallLeftOursGoesAtOnce() {
        var m = RoomSoundMute()
        XCTAssertEqual(m.release(voiceHeld: true, callOver: true, callMuted: false, hostMuted: false, now: Date()), .now)
        XCTAssertFalse(m.leaving)
    }

    private func look(_ m: inout RoomSoundMute, _ callMuted: Bool, _ at: TimeInterval, sending: Bool = false) -> RoomSoundMute.Step {
        m.look(roomMuted: true, callMuted: callMuted, hostMuted: false, riding: !m.distrusted, sending: sending,
               firstLook: false, now: start + at)
    }

    func testACallThatNeverAsksForOursIsMutedAgain() {
        var m = RoomSoundMute()
        m.asked()
        XCTAssertEqual(look(&m, true, 0), .unmuteCall)
        XCTAssertEqual(look(&m, false, 0.5), .none)
        XCTAssertEqual(look(&m, false, 1.5), .muteCall)
        XCTAssertFalse(m.riding(installed: true, taken: true))
        m.taken()
        XCTAssertTrue(m.riding(installed: true, taken: true))
    }

    func testASlowUnmuteIsNotTakenForNoAnswer() {
        var m = RoomSoundMute()
        m.asked()
        XCTAssertEqual(look(&m, true, 0), .unmuteCall)
        XCTAssertEqual(look(&m, true, 4), .none)
        XCTAssertEqual(look(&m, false, 5), .none, "the second starts when it shows unmuted")
        XCTAssertEqual(look(&m, false, 5.5, sending: true), .none)
        XCTAssertFalse(m.distrusted)
    }

    func testACallThatAsksLateIsTrustedAgain() {
        var m = RoomSoundMute()
        m.asked()
        _ = look(&m, true, 0); _ = look(&m, false, 1)
        XCTAssertEqual(look(&m, false, 2.5), .muteCall)
        _ = look(&m, false, 3, sending: true)
        XCTAssertFalse(m.distrusted)
    }

    func testWaitsForWhatWasLostGrowAndStartOverAfterASteadyRun() {
        var r = RoomRetry()
        XCTAssertEqual(r.failed(at: 0), 1)
        XCTAssertFalse(r.out)
        XCTAssertEqual(r.failed(at: 1), 2)
        XCTAssertTrue(r.out)
        r.worked(at: 3)
        XCTAssertFalse(r.out)
        XCTAssertEqual(r.failed(at: 4), 4, "lost again at once")
        r.worked(at: 8)
        XCTAssertEqual(r.failed(at: 100), 1)
        for _ in 0..<9 { _ = r.failed(at: 100) }
        XCTAssertEqual(r.failed(at: 100), 30)
    }

    func testThreeTriesAndTheLineOnlyFromTheSecondFailure() {
        var t = RoomSoundTries()
        XCTAssertEqual(t.number, 1)
        XCTAssertEqual(t.terms, .init(settle: 1.5, unaskedLimit: 3, tryNumber: 1))
        t.noVoice()
        XCTAssertFalse(t.out, "not said after the first")
        XCTAssertFalse(t.usedUp)
        XCTAssertEqual(t.terms, .init(settle: 1.5, unaskedLimit: 1.5, tryNumber: 2))
        t.noVoice()
        XCTAssertTrue(t.out)
        XCTAssertFalse(t.usedUp)
        t.noVoice()
        XCTAssertTrue(t.usedUp)
        XCTAssertTrue(t.out)
        XCTAssertEqual(t.number, 3)
    }

    func testTheLineLeavesOnceTheCallAsksAndTheTriesStaySpent() {
        var t = RoomSoundTries()
        t.noVoice(); t.noVoice()
        t.asked()
        XCTAssertFalse(t.out)
        t.noVoice()
        XCTAssertTrue(t.out)
        XCTAssertTrue(t.usedUp, "three in one share")
    }

    // MARK: One voice-processing engine

    private final class Engine: VoiceEngine {
        var onVoice: ([Int16]) -> Void = { _ in }
        var onLost: () -> Void = {}
        var running = false
        var played = 0
        var fails = false
        func start() throws { if fails { throw NoMicrophone() }; running = true }
        func stop() { running = false }
        func play(_ block: [Int16]) { played += 1 }
    }

    func testTwoUsersShareOneEngine() throws {
        var made: [(String, Engine)] = []
        let hub = VoiceHub { uid in let e = Engine(); made.append((uid, e)); return e }
        let guests = hub.seat(microphone: "a"), call = hub.seat(microphone: "a")
        var heard = 0
        call.onVoice = { heard += $0.count }
        try guests.start()
        try call.start()
        XCTAssertEqual(made.count, 1)
        made[0].1.onVoice([Int16](repeating: 1, count: GuestLinkRules.blockSamples))
        XCTAssertEqual(heard, GuestLinkRules.blockSamples)
        XCTAssertEqual(guests.voice().count, GuestLinkRules.blockSamples)
        guests.stop()
        hub.settle()
        XCTAssertTrue(made[0].1.running)
        call.stop()
        hub.settle()
        XCTAssertFalse(made[0].1.running)

        try guests.start()
        let other = hub.seat(microphone: "b")
        try other.start()
        XCTAssertEqual(made.map(\.0), ["a", "a", "b"])
        XCTAssertFalse(made[1].1.running, "never two at once")
    }

    private struct NoMicrophone: Error {}

    /// A slow engine, as Apple’s voice processing is: the main thread does not wait for it (day 29, Share).
    private final class SlowEngine: VoiceEngine {
        var onVoice: ([Int16]) -> Void = { _ in }
        var onLost: () -> Void = {}
        var running = false
        func start() throws { Thread.sleep(forTimeInterval: 0.5); running = true }
        func stop() { running = false }
        func play(_ block: [Int16]) {}
    }

    func testStartingTheVoiceEngineDoesNotHoldTheMainThread() {
        let engine = SlowEngine()
        let hub = VoiceHub { _ in engine }
        let seat = hub.seat(microphone: "a")
        let up = expectation(description: "started")
        let from = Date()
        seat.start { error in
            XCTAssertNil(error)
            XCTAssertTrue(Thread.isMainThread)
            up.fulfill()
        }
        XCTAssertLessThan(Date().timeIntervalSince(from), 0.1)
        wait(for: [up], timeout: 5)
        XCTAssertTrue(engine.running)
        seat.stop()
        hub.settle()
        XCTAssertFalse(engine.running)
    }

    /// Stopped while it was still starting: the engine does not stay running.
    func testAStopDuringTheStartStillStopsTheEngine() {
        let engine = SlowEngine()
        let hub = VoiceHub { _ in engine }
        let seat = hub.seat(microphone: "a")
        seat.start { _ in }
        seat.stop()
        hub.settle()
        XCTAssertFalse(engine.running)
    }

    func testAMicrophoneThatWillNotStartLeavesThoseHereOnTheOldOne() throws {
        var bad: Set<String> = ["b"]
        var made: [Engine] = []
        let hub = VoiceHub { uid in let e = Engine(); e.fails = bad.contains(uid); made.append(e); return e }
        let guests = hub.seat(microphone: "a")
        var gone = 0
        guests.whenLost { gone += 1 }
        try guests.start()
        XCTAssertThrowsError(try hub.seat(microphone: "b").start())
        XCTAssertTrue(made.last!.running, "the old one again")
        XCTAssertEqual(gone, 0)
        bad = ["a", "b"]
        XCTAssertThrowsError(try hub.seat(microphone: "b").start())
        XCTAssertEqual(gone, 1, "told, not left in silence")
    }

    private final class Stand: GuestHostAudio {
        var fails = false
        var lost: () -> Void = {}
        func start() throws { if fails { throw NoMicrophone() } }
        func stop() {}
        func voice() -> [Int16] { [Int16](repeating: 300, count: GuestLinkRules.blockSamples) }
        func play(_ block: [Int16]) {}
        func whenLost(_ handler: @escaping () -> Void) { lost = handler }
    }

    func testGuestsGetThePlainMicrophoneOrTheRoomSaysSo() {
        let sound = GuestSound()
        var cleanedFails = true, plainFails = false
        var said: [Bool] = []
        var waiting: (() -> Void)?
        sound.make = { _ in let s = Stand(); s.fails = cleanedFails; return s }
        sound.makePlain = { _ in let s = Stand(); s.fails = plainFails; return s }
        sound.sharedSound = { [] }
        sound.cannotHear = { said.append($0) }
        sound.later = { _, work in waiting = work }
        sound.start()
        defer { sound.stop() }
        sound.beat(at: 1)
        XCTAssertEqual(sound.mix(for: 1).first, 300, "the plain microphone")
        XCTAssertEqual(said, [false])
        plainFails = true
        sound.follow(microphone: "lapel")
        XCTAssertEqual(said.last, true)
        cleanedFails = false
        waiting?()
        XCTAssertEqual(said.last, false)
    }

    // MARK: Guests who came by link

    private final class Quiet: GuestHostAudio {
        var played: [[Int16]] = []
        func start() throws {}
        func stop() {}
        func voice() -> [Int16] { [] }
        func play(_ block: [Int16]) { played.append(block) }
    }

    func testGuestsHearTheSharedSoundAndNothingElseDoes() throws {
        let sound = GuestSound()
        let mac = Quiet()
        sound.make = { _ in mac }
        sound.sharedSound = { [Int16](repeating: 700, count: GuestLinkRules.blockSamples) }
        var recorded = 0
        sound.recordMix = { _, _ in recorded += 1 }
        sound.setMuted(true)
        try sound.start()
        defer { sound.stop() }
        sound.beat(at: 1)
        XCTAssertEqual(sound.mix(for: 1).first, 700)
        XCTAssertEqual(mac.played.count, 0)
        XCTAssertEqual(recorded, 0)
    }
}
