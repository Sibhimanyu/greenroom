//  Off means off: the room's Mute against a stand-in call that refuses, answers late or forgets.

import XCTest

final class RoomOffTests: XCTestCase {

    /// The call as the room sees it, driven a look at a time.
    private struct Call {
        var inCall = true
        var onAudio = true
        var muted = false
        /// The call refuses to mute.
        var refuses = false
        /// Looks before a mute asked for shows.
        var late = 0
        private var due: Int?
        /// The silent microphone is in; a call that never gives its own back keeps it there.
        var silentIn = false
        var neverGivesBack = false
        var swaps = 0
        /// The SDK's "mute my microphone when joining", and whether the SDK goes by it.
        var joinSetting = false
        var goesBySetting = true

        mutating func join() {
            onAudio = true
            muted = goesBySetting && joinSetting
        }

        mutating func microphone(hold: Bool) {
            if hold && !silentIn { silentIn = true; swaps += 1 }
            if !hold && !neverGivesBack { silentIn = false }
        }

        mutating func askToMute() {
            guard !refuses, due == nil else { return }
            due = late
        }
        mutating func beat() {
            guard let left = due else { return }
            if left == 0 { muted = true; due = nil } else { due = left - 1 }
        }
    }

    private var keeper = RoomMicKeeper()
    private var call = Call()
    private var muted = false
    private var time = Date(timeIntervalSince1970: 0)

    @discardableResult
    private func look(after: TimeInterval = 0.5) -> RoomMicKeeper.Step {
        time += after
        call.beat()
        let step = keeper.look(roomMuted: muted, inCall: call.inCall, onAudio: call.onAudio, callMuted: call.muted,
                               silentIn: call.silentIn, now: time)
        muted = step.muted
        call.joinSetting = step.muted
        call.microphone(hold: step.hold)
        if step.ask { call.askToMute() }
        return step
    }

    func testACallThatAnswersAtOnceNeverHasItsMicrophoneSwapped() {
        look()
        muted = true
        XCTAssertFalse(look(after: 0).hold, "the call is asked first")
        let step = look(after: 0.35)
        XCTAssertEqual(step.state, .settled)
        XCTAssertFalse(step.hold)
        XCTAssertEqual(call.swaps, 0)
    }

    func testACallThatRefusesIsSwappedAskedAgainAndSaid() {
        look()
        muted = true
        call.refuses = true
        XCTAssertFalse(look(after: 0).hold)
        XCTAssertFalse(look(after: 0.2).hold)
        XCTAssertTrue(look(after: 0.15).hold, "swapped once it has not answered for 0.3 s")
        var states: [RoomOffState] = []
        for _ in 0..<6 {
            let step = look()
            XCTAssertTrue(step.muted)
            XCTAssertTrue(step.ask)
            XCTAssertTrue(step.hold)
            states.append(step.state)
        }
        XCTAssertEqual(states.first, .turningOff)
        XCTAssertEqual(states.last, .unconfirmed)

        keeper.retry()
        XCTAssertEqual(look().state, .turningOff)
        call.refuses = false
        look(); look()
        let step = look()
        XCTAssertEqual(step.state, .settled)
        XCTAssertFalse(step.hold)
        XCTAssertFalse(call.silentIn)
    }

    func testALateAnswerIsWaitedFor() {
        look()
        muted = true
        call.late = 2
        XCTAssertEqual(look(after: 0).state, .turningOff)
        XCTAssertEqual(look().state, .turningOff)
        XCTAssertTrue(call.silentIn)
        look()
        let step = look()
        XCTAssertEqual(step.state, .settled)
        XCTAssertTrue(step.muted)
        XCTAssertFalse(call.silentIn)
    }

    func testAMicrophoneTheCallNeverGivesBackIsSaid() {
        look()
        muted = true
        call.refuses = true
        call.neverGivesBack = true
        look(after: 0); look()
        XCTAssertTrue(call.silentIn)
        muted = false
        keeper.seen = false
        var step = look(after: 0)
        XCTAssertFalse(step.hold)
        XCTAssertEqual(step.back, .turningOff)
        for _ in 0..<5 { step = look() }
        XCTAssertEqual(step.back, .unconfirmed)
        XCTAssertFalse(step.muted)
        keeper.retry()
        XCTAssertEqual(look().back, .turningOff)
        call.neverGivesBack = false
        look()
        XCTAssertEqual(look().back, .settled)
    }

    func testAMuteForgottenWhenSoundReconnectsIsAskedAgain() {
        muted = true
        look(); look()
        XCTAssertTrue(call.muted)
        call.onAudio = false
        look()
        call.onAudio = true
        call.muted = false
        let step = look()
        XCTAssertTrue(step.muted)
        XCTAssertTrue(step.ask)
        look()
        XCTAssertTrue(call.muted)
    }

    func testAMuteForgottenWithoutDroppingIsAskedAgainToo() {
        muted = true
        look(); look()
        call.muted = false
        let step = look()
        XCTAssertTrue(step.muted)
        XCTAssertTrue(step.ask)
    }

    func testAMutedRoomJoinsTheCallsSoundAlreadyMuted() {
        muted = true
        call.onAudio = false
        look()
        call.join()
        XCTAssertTrue(call.muted, "muted before anything could be heard")
        let step = look()
        XCTAssertEqual(step.state, .settled)
        XCTAssertFalse(step.ask)
        XCTAssertFalse(step.hold)
        XCTAssertEqual(call.swaps, 0)
    }

    func testASettingTheCallIgnoresIsStillAskedAndSwapped() {
        muted = true
        call.onAudio = false
        call.goesBySetting = false
        call.refuses = true
        look()
        call.join()
        XCTAssertTrue(look().ask)
        XCTAssertTrue(look().hold)
    }

    func testTheXStandsForOKWhenRecordingDidntStart() {
        var m = RoomModel(room: SavedRoom(name: "A"))
        m.problem = RoomProblem(kind: .recordFailed, text: "Recording didn\u{2019}t start.", button: "Try again", second: "OK")
        XCTAssertEqual(RoomIslandRules.standing(m).first?.buttons.map(\.label), ["Try again"])
        XCTAssertEqual(RoomIslandRules.standing(m).first?.close, .run(.dismissProblem))
    }

    func testTheHostsMuteIsFollowedAndAnUnmuteOnItsWayIsNotUndone() {
        look()
        call.muted = true
        XCTAssertTrue(look().muted)
        muted = false          // a press in the room: the call still says muted
        keeper.seen = true
        let step = look()
        XCTAssertFalse(step.muted)
        XCTAssertFalse(step.ask)
    }

    func testTheLineOutranksEveryOther() {
        var lines = RoomLines()
        lines.stopped = RoomProblem(kind: .recordFailed, text: "stopped", button: "OK")
        lines.stillLive = RoomProblem(kind: .stillHeard, text: "Participants may still hear you.", button: "Try again")
        XCTAssertEqual(lines.first?.kind, .stillHeard)
    }

    private final class Silence: GuestHostAudio {
        func start() throws {}
        func stop() {}
        func voice() -> [Int16] { [Int16](repeating: 900, count: GuestLinkRules.blockSamples) }
        func play(_ block: [Int16]) {}
    }

    func testAMutedRoomSendsADirectGuestNothingOfTheHost() throws {
        let sound = GuestSound()
        sound.make = { _ in Silence() }
        sound.setMuted(true)
        try sound.start()
        defer { sound.stop() }
        sound.beat(at: 1)
        XCTAssertTrue(sound.mix(for: 1).allSatisfy { $0 == 0 })
    }

    func testAGuestTheHostMutedIsNotHeardWhateverTheirPageDoes() {
        let sound = GuestSound()
        var recorded = 0
        sound.recordGuest = { _, _, _ in recorded += 1 }
        sound.silence(7, true)
        sound.heard(7, [Int16](repeating: 500, count: GuestLinkRules.blockSamples))
        sound.beat(at: 1)
        XCTAssertEqual(recorded, 0)
        XCTAssertTrue(sound.mix(for: 8).allSatisfy { $0 == 0 })
        sound.silence(7, false)
        sound.heard(7, [Int16](repeating: 500, count: GuestLinkRules.blockSamples))
        sound.beat(at: 1.01)
        XCTAssertEqual(recorded, 1)
    }

    func testRecordingDidntStartCanBePutAway() {
        let line = RoomProblem(kind: .recordFailed, text: "Recording didn\u{2019}t start.", button: "Try again", second: "OK")
        XCTAssertEqual(RoomLines.dismissal(of: line, stopped: nil, folder: nil, wake: nil), .takeFailed)
    }

    func testDirectGuestsAreSaidToBeRecordedWithNoCall() {
        XCTAssertTrue(RoomRecordingRules.guestsRecorded(inCall: 0, callSoundTaken: false))
        XCTAssertFalse(RoomRecordingRules.guestsRecorded(inCall: 2, callSoundTaken: false))
        XCTAssertTrue(RoomRecordingRules.guestsRecorded(inCall: 2, callSoundTaken: true))
    }
}
