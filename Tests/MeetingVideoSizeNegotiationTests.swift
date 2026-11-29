import XCTest
@testable import GreenroomTests

/// Drives the machine the way the sender does: it schedules `.quietTimeout` at `quietDeadline`.
struct NegotiationDriver {
    typealias N = MeetingVideoSizeNegotiation
    typealias S = N.Size
    var machine: N
    var now: TimeInterval = 0
    var log: [N.Step] = []
    var warnings: [String] { log.compactMap(\.warning) }

    init(remembered: N.Offer? = nil) { machine = N(remembered: remembered) }

    /// Moves the clock to `t`, firing the quiet timeout when it falls due and a health look each whole second.
    mutating func advance(to t: TimeInterval) {
        while now < t {
            var next = min(t, now.rounded(.down) + 1)
            if let d = machine.quietDeadline, d > now, d < next { next = d }
            now = next
            if let d = machine.quietDeadline, d <= now { log.append(machine.handle(.quietTimeout, at: now)) }
            else if machine.sending, now == now.rounded() { log.append(machine.handle(.healthTick, at: now)) }
        }
    }

    @discardableResult
    mutating func send(_ e: N.Event, at t: TimeInterval) -> N.Step {
        advance(to: t)
        let step = machine.handle(e, at: t)
        log.append(step)
        return step
    }
    var size: S { machine.current }
}

final class MeetingVideoSizeNegotiationTests: XCTestCase {
    typealias N = MeetingVideoSizeNegotiation
    typealias S = N.Size
    static func s(_ w: Int, _ h: Int, _ f: Int = 25) -> S { S(width: w, height: h, fps: f) }
    let s320 = s(320, 180), s640 = s(640, 480), s720 = s(1280, 720), s1080 = s(1920, 1080)
    var hd: N.Offer { N.Offer(sizes: [s320, s640, s720, s1080], suggested: s1080) }
    var low: N.Offer { N.Offer(sizes: [s320, s640], suggested: s640) }
    /// What letterboxing 16:9 inside Zoom's 640x480 gives.
    var small: S { s640 }

    // Spec: meeting-video-size R1
    func testTheFirstMeetingTakesZoomsSetupOffer() {
        var d = NegotiationDriver()
        XCTAssertEqual(d.send(.setup(hd), at: 0).send, s1080)
    }

    // Spec: meeting-video-size R1
    func testALowerOfferFromAnEarlierMeetingStandsAtSetup() {
        var d = NegotiationDriver(remembered: low)
        XCTAssertEqual(d.send(.setup(hd), at: 0).send, small)
    }

    // Spec: meeting-video-size R1
    func testASmallerSetupOfferIsKeptOverALargerMemory() {
        var d = NegotiationDriver(remembered: hd)
        XCTAssertEqual(d.send(.setup(low), at: 0).send, small)
    }

    // Spec: meeting-video-size R1
    func testZoomsLaterOfferAlwaysWinsAndIsRemembered() {
        var d = NegotiationDriver(remembered: low)
        d.send(.setup(hd), at: 0)
        let step = d.send(.propertyChange(hd), at: 1)
        XCTAssertEqual(step.send, s1080)
        XCTAssertEqual(step.remember, hd)
        XCTAssertEqual(d.machine.remembered, hd)
    }

    // Spec: meeting-video-size R3
    func testTheUsualOrderLowersOnZoomsChange() {
        var d = NegotiationDriver()
        d.send(.setup(hd), at: 0)
        d.send(.startSend, at: 5)
        d.send(.stopSend, at: 5.01)
        d.send(.startSend, at: 5.02)
        let step = d.send(.propertyChange(low), at: 5.1)
        XCTAssertEqual(step.send, small)
        d.advance(to: 20)
        XCTAssertEqual(d.size, small)
        XCTAssertNil(d.machine.quietDeadline)
    }

    // Spec: meeting-video-size R3
    func testAChangeBeforeStartSendNeedsNoQuietWait() {
        var d = NegotiationDriver()
        d.send(.setup(hd), at: 0)
        d.send(.propertyChange(low), at: 3)
        d.send(.startSend, at: 5)
        XCTAssertNil(d.machine.quietDeadline)
        XCTAssertEqual(d.size, small)
        d.advance(to: 30)
        XCTAssertEqual(d.size, small)
    }

    // Spec: meeting-video-size R2
    func testSetupStartThenSilenceDropsTo640x480AfterTwoSeconds() {
        var d = NegotiationDriver()
        d.send(.setup(hd), at: 0)
        d.send(.startSend, at: 5)
        XCTAssertEqual(d.size, s1080)
        XCTAssertEqual(d.machine.quietDeadline, 7)
        d.advance(to: 6.9)
        XCTAssertEqual(d.size, s1080)
        d.advance(to: 7)
        XCTAssertEqual(d.size, small)
        XCTAssertTrue(d.log.contains { $0.reason.contains("no size change") || $0.reason.contains("sent no size change") })
    }

    // Spec: meeting-video-size R2
    func testSilenceAfterAMemoryStartStillDropsToTheUsualLimit() {
        // The memory (720p) was only a starting point; with Zoom silent the safe size is 640x480.
        var d = NegotiationDriver(remembered: N.Offer(sizes: [s320, s720], suggested: s720))
        d.send(.setup(hd), at: 0)
        XCTAssertEqual(d.size, s720)
        d.send(.startSend, at: 5)
        d.advance(to: 8)
        XCTAssertEqual(d.size, small)
    }

    // Spec: meeting-video-size R2
    func testSilenceUsesARememberedOfferSmallerThanTheCurrentSize() {
        // Reachable when memory is lower than what is being sent but setup did not use it.
        let r = N.offerAfterQuiet(current: s1080, offered: hd.sizes, remembered: low)
        XCTAssertEqual(r, low)
    }

    // Spec: meeting-video-size R3
    func testChangeDuringStopStartChurnStillWins() {
        var d = NegotiationDriver()
        d.send(.setup(hd), at: 0)
        d.send(.startSend, at: 5)
        d.send(.stopSend, at: 5.5)
        d.send(.startSend, at: 5.6)
        XCTAssertEqual(d.machine.quietDeadline, 7.6)
        d.send(.propertyChange(low), at: 6)
        XCTAssertNil(d.machine.quietDeadline)
        d.advance(to: 10)
        XCTAssertEqual(d.size, small)
    }

    // Spec: meeting-video-size R3
    func testStoppingCancelsTheWaitAndALateTimeoutDoesNothing() {
        var d = NegotiationDriver()
        d.send(.setup(hd), at: 0)
        d.send(.startSend, at: 5)
        d.send(.stopSend, at: 6)
        XCTAssertNil(d.machine.quietDeadline)
        let step = d.machine.handle(.quietTimeout, at: 7)
        XCTAssertEqual(step.send, s1080)
        XCTAssertFalse(step.changed)
    }

    // Spec: meeting-video-size R3
    func testVideoOffOnOffOnEndsSmallAndStaysSmall() {
        var d = NegotiationDriver()
        d.send(.setup(hd), at: 0)
        d.send(.startSend, at: 5)
        d.send(.videoTurnedOnByGreenroom, at: 5.1)
        d.advance(to: 7.5)
        XCTAssertEqual(d.size, small)
        d.send(.stopSend, at: 20)           // video off
        d.send(.videoTurnedOnByGreenroom, at: 30)
        d.send(.startSend, at: 30.1)        // video on
        XCTAssertEqual(d.size, small)
        d.send(.stopSend, at: 40)
        d.send(.startSend, at: 50)
        d.advance(to: 60)
        XCTAssertEqual(d.size, small)
        XCTAssertTrue(d.warnings.isEmpty)
    }

    // Spec: meeting-video-size R3
    func testVideoTurnedOnAfterTheWaitEndedRearmsItAndKeepsTheSmallSize() {
        var d = NegotiationDriver()
        d.send(.setup(hd), at: 0)
        d.send(.startSend, at: 5)
        d.advance(to: 7)
        XCTAssertEqual(d.size, small)
        XCTAssertNil(d.machine.quietDeadline)
        d.send(.videoTurnedOnByGreenroom, at: 10)
        XCTAssertEqual(d.machine.quietDeadline, 12)
        d.advance(to: 13)
        XCTAssertEqual(d.size, small)
    }

    // Spec: meeting-video-size R3
    func testReSetupAfterUninitializeStartsAfresh() {
        var d = NegotiationDriver()
        d.send(.setup(hd), at: 0)
        d.send(.startSend, at: 5)
        d.send(.propertyChange(low), at: 5.1)
        d.send(.stopSend, at: 50)
        d.send(.uninitialize, at: 50)
        // Next meeting: Zoom offers HD again; the remembered lower offer is used until Zoom speaks.
        XCTAssertEqual(d.send(.setup(hd), at: 100).send, small)
        XCTAssertFalse(d.machine.heardChange)
        d.send(.startSend, at: 105)
        XCTAssertEqual(d.machine.quietDeadline, 107)
        // ...and Zoom changing its mind to HD wins.
        d.send(.propertyChange(hd), at: 106)
        XCTAssertEqual(d.size, s1080)
        d.advance(to: 120)
        XCTAssertEqual(d.size, s1080)
    }

    // Spec: meeting-video-size R3
    func testSetupAfterUninitializeWithoutMemoryAndSilenceStillDrops() {
        var d = NegotiationDriver()
        d.send(.setup(hd), at: 0)
        d.send(.uninitialize, at: 1)
        d.send(.setup(hd), at: 10)
        d.send(.startSend, at: 15)
        d.advance(to: 17)
        XCTAssertEqual(d.size, small)
    }

    // Spec: meeting-video-size R3
    func testAChangeWithoutASuggestionIsIgnored() {
        var d = NegotiationDriver()
        d.send(.setup(hd), at: 0)
        d.send(.startSend, at: 1)
        let step = d.send(.propertyChange(N.Offer(sizes: [], suggested: nil)), at: 1.5)
        XCTAssertEqual(step.send, s1080)
        XCTAssertNil(step.remember)
        XCTAssertNotNil(d.machine.quietDeadline)
    }

    // Spec: meeting-video-size R3
    func testASmallPictureIsKeptWhenSilent() {
        var d = NegotiationDriver()
        d.send(.setup(low), at: 0)
        d.send(.startSend, at: 1)
        d.advance(to: 4)
        XCTAssertEqual(d.size, small)
        XCTAssertTrue(d.warnings.isEmpty)
        XCTAssertTrue(d.log.contains { $0.reason.contains("small enough") })
    }

    // Spec: meeting-video-size R3
    func testLetterboxingIsKeptForA4by3Suggestion() {
        var d = NegotiationDriver()
        let step = d.send(.setup(low), at: 0)
        XCTAssertEqual(step.send, S(width: 640, height: 480, fps: 25))
        XCTAssertTrue(step.reason.contains("letterboxed"))
    }

    // Spec: meeting-video-size R5
    func testAnOfferSurvivesBeingStoredAsText() throws {
        for offer in [hd, low, N.Offer(sizes: [], suggested: nil), N.Offer(sizes: [s320], suggested: nil)] {
            XCTAssertEqual(N.Offer(encoded: offer.encoded), offer)
        }
        XCTAssertEqual(low.encoded, "320x180@25,640x480@25;640x480@25")
        for junk in ["", "nonsense", "1x1@1", "a;b", "0x0@0;0x0@0", "320x180@25,bad;640x480@25"] {
            XCTAssertNil(N.Offer(encoded: junk), junk)
        }
    }

    // Spec: meeting-video-size R7
    func testNoWarningWhenTheQuietFallbackLowersInTime() {
        var d = NegotiationDriver()
        d.send(.setup(hd), at: 0)
        d.send(.startSend, at: 5)
        d.advance(to: 60)
        XCTAssertTrue(d.warnings.isEmpty)
    }

    // Spec: meeting-video-size R7
    func testWarnsOnceWhenALargePictureStaysWithNoOfferChange() {
        // Zoom's offer is HD and the quiet wait never fires (as if a bug lost it).
        var m = N()
        _ = m.handle(.setup(hd), at: 0)
        _ = m.handle(.startSend, at: 5)
        XCTAssertNil(m.handle(.healthTick, at: 7).warning)
        XCTAssertNil(m.handle(.healthTick, at: 8).warning)
        let w = m.handle(.healthTick, at: 8.1).warning
        XCTAssertNotNil(w)
        XCTAssertTrue(w?.contains("meeting-video-size R7") ?? false)
        XCTAssertNil(m.handle(.healthTick, at: 20).warning, "once")
    }

    // Spec: meeting-video-size R7
    func testNoWarningWhileNotSending() {
        var m = N()
        _ = m.handle(.setup(hd), at: 0)
        XCTAssertNil(m.handle(.healthTick, at: 100).warning)
    }
}
