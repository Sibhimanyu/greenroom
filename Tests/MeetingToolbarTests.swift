import XCTest
import CoreGraphics
import AppKit

final class MeetingToolbarLayoutTests: XCTestCase {
    private typealias L = MeetingToolbarLayout

    private func specs(host: Bool) -> [ToolbarItemSpec] {
        L.specs(showsSecurity: host)
    }

    private func fit(host: Bool = true, _ width: CGFloat) -> L.Fit {
        L.fit(specs: specs(host: host), width: width)
    }

    func testEverythingFitsWhenThereIsRoom() {
        let wide = fit(1600)
        XCTAssertEqual(wide.visible, [.mute, .video, .security, .people, .chat, .react, .share, .draw, .notes, .record, .shots])
        XCTAssertTrue(wide.overflow.isEmpty)
        XCTAssertTrue(wide.showsClock)
    }

    func testSecurityIsForHostsOnly() {
        XCTAssertFalse(fit(host: false, 1600).visible.contains(.security))
        XCTAssertTrue(fit(host: true, 1600).visible.contains(.security))
    }

    func testGroupsReadLikeTheBar_you_class_teaching_recording() {
        XCTAssertEqual(specs(host: true).map(\.id),
                       [.mute, .video, .security, .people, .chat, .react, .share, .draw, .notes, .record, .shots])
        XCTAssertEqual(specs(host: true).map(\.group), [0, 0, 1, 1, 1, 1, 2, 2, 2, 3, 3])
    }

    func testDrawIsOnTheToolbarAndGoesBeforeTheClock() {
        XCTAssertTrue(fit(1600).visible.contains(.draw))
        let all = specs(host: true)
        let core = all.filter { ![.notes, .record, .react, .shots].contains($0.id) }
        XCTAssertTrue(core.contains { $0.id == .draw })
        // One short of the core: Draw leaves first, the clock still shows.
        let f = fit(L.required(items: core, showsClock: true) - 1)
        XCTAssertEqual(f.overflow, [.react, .draw, .notes, .record, .shots])
        XCTAssertTrue(f.showsClock)
    }

    // Spec: studio-recording R92.1
    func testDrawIsAbsentNotGreyedWhenThereIsNothingShared() {
        let without = L.specs(showsSecurity: true, showsDraw: false)
        XCTAssertFalse(without.contains { $0.id == .draw })
        XCTAssertEqual(without.map(\.id), [.mute, .video, .security, .people, .chat, .react, .share, .notes, .record, .shots])
        let f = L.fit(specs: without, width: 1600)
        XCTAssertFalse(f.visible.contains(.draw))
        XCTAssertFalse(f.overflow.contains(.draw), "an absent Draw is not listed in More either")
        XCTAssertEqual(L.specs(showsSecurity: true, showsDraw: true), L.specs(showsSecurity: true))
    }

    // Spec: studio-recording R92.1
    func testNoDrawNeverOverflowsAndNeverListsDrawAtAnyWidth() {
        for host in [true, false] {
            let all = L.specs(showsSecurity: host, showsDraw: false)
            for width in stride(from: CGFloat(760), through: 1600, by: 4) {
                for end in [L.end, L.endArmed] {
                    let f = L.fit(specs: all, width: width, endWidth: end)
                    XCTAssertFalse((f.visible + f.overflow).contains(.draw))
                    XCTAssertEqual(Set(f.visible + f.overflow), Set(all.map(\.id)))
                    let kept = all.filter { f.visible.contains($0.id) }
                    XCTAssertLessThanOrEqual(L.required(items: kept, showsClock: f.showsClock, endWidth: end), width)
                }
            }
        }
    }

    // Spec: studio-recording R92.1
    func testWithoutDrawTheRowIsOneCellNarrower() {
        let with = L.required(items: L.specs(showsSecurity: true, showsDraw: true), showsClock: true)
        let without = L.required(items: L.specs(showsSecurity: true, showsDraw: false), showsClock: true)
        XCTAssertEqual(with - without, L.cell + L.gap)
    }

    // Spec: studio-recording R92.2
    func testDrawShowsWhileDrawingSoItCanBeClosed() {
        XCTAssertTrue(ShareStopRules.showsDraw(canDraw: true, drawing: false))
        XCTAssertTrue(ShareStopRules.showsDraw(canDraw: false, drawing: true))
        XCTAssertFalse(ShareStopRules.showsDraw(canDraw: false, drawing: false))
        var snap = MeetingBarSnapshot()
        snap.canDraw = false
        XCTAssertFalse(snap.showsDraw)
        snap.drawing = true
        XCTAssertTrue(snap.showsDraw)
    }

    func testSpacingIsOneGapInAGroupAndAWiderOneBetweenGroups() {
        XCTAssertGreaterThan(L.divider + 2 * L.gap, 4 * L.gap)
        // Adding a control to a group costs its width plus one gap, nothing more.
        let two = L.required(items: Array(specs(host: true).prefix(2)), showsClock: true)
        let three = L.required(items: Array(specs(host: true).prefix(3)), showsClock: true)
        // The third item is Security, which starts group 1: a divider and a gap more.
        XCTAssertEqual(three - two, specs(host: true)[2].width + 2 * L.gap + L.divider)
    }

    func testTheWidestFitIsTheExactRequirement() {
        let all = specs(host: true)
        let need = L.required(items: all, showsClock: true)
        XCTAssertTrue(fit(need).overflow.isEmpty)
        XCTAssertFalse(fit(need - 1).overflow.isEmpty && fit(need - 1).showsClock,
                       "one point short must give something up")
    }

    // The recording panel's button is the first thing More takes: it never costs another control its place.
    func testShotsGoBeforeEverythingElse() {
        let all = specs(host: true)
        let need = L.required(items: all, showsClock: true)
        XCTAssertEqual(fit(need - 1).overflow, [.shots])
        XCTAssertTrue(fit(need - 1).visible.contains(.notes))
        // And with it gone, the bar is exactly what it was before the button existed.
        let before = all.filter { $0.id != .shots }
        XCTAssertEqual(fit(L.required(items: before, showsClock: true)).overflow, [.shots])
    }

    func testNotesGoFirstThenRecordThenReact() {
        // Without the Studio button, which has its own test above.
        let all = specs(host: true).filter { $0.id != .shots }
        func overflow(_ items: [ToolbarItemSpec]) -> [ToolbarItemID] {
            L.fit(specs: all, width: L.required(items: items, showsClock: true) - 1).overflow
        }
        XCTAssertEqual(overflow(all), [.notes])
        let withoutNotes = all.filter { $0.id != .notes }
        XCTAssertEqual(overflow(withoutNotes), [.notes, .record])
        let without2 = withoutNotes.filter { $0.id != .record }
        XCTAssertEqual(overflow(without2), [.react, .notes, .record])
    }

    func testTheClockGoesBeforeSecurityAndChat() {
        let all = specs(host: true)
        let core = all.filter { ![.notes, .record, .react, .draw, .shots].contains($0.id) }
        let narrow = fit(L.required(items: core, showsClock: true) - 1)
        XCTAssertFalse(narrow.showsClock)
        XCTAssertEqual(narrow.overflow, [.react, .draw, .notes, .record, .shots])
        XCTAssertTrue(narrow.visible.contains(.security) && narrow.visible.contains(.chat))
    }

    func testMuteIsNeverDropped() {
        for width in stride(from: CGFloat(0), through: 1600, by: 20) {
            XCTAssertTrue(fit(width).visible.contains(.mute), "mute missing at \(width)")
        }
    }

    func testVisiblePlusOverflowIsAlwaysEverything() {
        for width in stride(from: CGFloat(100), through: 1700, by: 7) {
            let f = fit(width)
            XCTAssertEqual(Set(f.visible + f.overflow), Set(specs(host: true).map(\.id)))
            XCTAssertEqual(f.visible.count + f.overflow.count, 11)
        }
    }

    func testNarrowerNeverShowsMore() {
        var previous = Int.max
        for width in stride(from: CGFloat(1700), through: 100, by: -5) {
            let count = fit(width).visible.count
            XCTAssertLessThanOrEqual(count, previous)
            previous = count
        }
    }

    func testWhatFitsNeverNeedsMoreThanTheWidth() {
        // The row draws a balancing pad and two spacers; counting them is what
        // keeps Mute and End from clipping before a cell moves into More.
        for host in [true, false] {
            for width in stride(from: CGFloat(700), through: 1600, by: 4) {
                let f = L.fit(specs: specs(host: host), width: width)
                let kept = specs(host: host).filter { f.visible.contains($0.id) }
                XCTAssertLessThanOrEqual(L.required(items: kept, showsClock: f.showsClock), width,
                                         "overflows at \(width), host \(host)")
            }
        }
    }

    // The armed End (Keep going + End for everyone) is wider than End. `endArmed` is measured
    // against the real words at the buttons' 12pt, so a longer word fails here, not on screen.
    func testArmedEndWidthCoversBothButtons() {
        let medium = NSFont.systemFont(ofSize: 12, weight: .medium)
        let semibold = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let keep = ceil(("Keep going" as NSString).size(withAttributes: [.font: medium]).width) + 24
        let confirm = ceil(("End for everyone" as NSString).size(withAttributes: [.font: semibold]).width) + 24
        XCTAssertLessThanOrEqual(keep + L.endArmedGap + confirm, L.endArmed)
    }

    func testArmedEndKeepsTheEssentialsAtTheMinimumWidth() {
        // At 760pt the armed pair (224pt against End's 60) costs People and Chat for the 6 s ask,
        // as the old in-place confirm did: they move into More, never off the window.
        let f = L.fit(specs: specs(host: true), width: 760, endWidth: L.endArmed)
        XCTAssertTrue(f.visible.starts(with: [.mute, .video]))
        XCTAssertTrue(f.visible.contains(.share))
        XCTAssertEqual(Set(f.visible + f.overflow), Set(specs(host: true).map(\.id)))
        let kept = specs(host: true).filter { f.visible.contains($0.id) }
        XCTAssertLessThanOrEqual(L.required(items: kept, showsClock: f.showsClock, endWidth: L.endArmed), 760)
    }

    func testArmedEndNeverOverflowsAtAnyWidth() {
        for width in stride(from: CGFloat(760), through: 1600, by: 4) {
            let f = L.fit(specs: specs(host: true), width: width, endWidth: L.endArmed)
            let kept = specs(host: true).filter { f.visible.contains($0.id) }
            XCTAssertLessThanOrEqual(L.required(items: kept, showsClock: f.showsClock, endWidth: L.endArmed), width)
        }
    }

    func testTheWindowsMinimumWidthStillHasTheEssentials() {
        // The meeting window's minimum is 760pt.
        let f = fit(760)
        XCTAssertTrue(f.visible.starts(with: [.mute, .video]))
        XCTAssertTrue(f.visible.contains(.people) && f.visible.contains(.chat) && f.visible.contains(.share))
    }

    // 1.10.0 cut "Everyone & me" to "Everyone &\u{2026}" at the 68pt cell. Every caption the camera
    // cell can wear (R30.1: "Stop video", or "Start video" while it is off) shows whole, at full
    // size, with a little air either side (the text's shrink-to-fit is not counted on).
    func testEveryCameraCaptionShowsWhole() {
        let video = L.specs(showsSecurity: true).first { $0.id == .video }!
        let glyphWidth = video.width - L.caret
        let font = NSFont.systemFont(ofSize: L.captionSize)
        var captions: [String] = []
        for state in CameraState.allCases {
            for stopped in [false, true] { captions.append(StopVideoRules.caption(state: state, videoStopped: stopped)) }
        }
        XCTAssertTrue(captions.contains("Stop video") && captions.contains("Start video"))
        for caption in Set(captions) {
            let width = ceil((caption as NSString).size(withAttributes: [.font: font]).width)
            XCTAssertLessThanOrEqual(width + 4, glyphWidth, "\"\(caption)\" needs \(width)pt + 4 in a \(glyphWidth)pt cell")
        }
    }

    // R6, R17: one camera control; the second (bubble) cell is gone.
    func testThereIsOneCameraControlAndNoBubbleCell() {
        let all = L.specs(showsSecurity: true)
        XCTAssertEqual(all.prefix(2).map(\.id), [.mute, .video])
        XCTAssertEqual(all.map(\.id.rawValue).filter { $0 == "bubble" }, [])
    }
}

final class MeetingShareRuleTests: XCTestCase {

    func testSdkValuesMapToTheTwoChoices() {
        // ZoomSDKErrors.h:1178-1186
        XCTAssertEqual(ShareRule(sdkRaw: 0), ShareRule(who: .everyone, concurrent: .one))
        XCTAssertEqual(ShareRule(sdkRaw: 1)?.who, .hostOnly)
        XCTAssertEqual(ShareRule(sdkRaw: 2), ShareRule(who: .everyone, concurrent: .one))
        XCTAssertEqual(ShareRule(sdkRaw: 3), ShareRule(who: .everyone, concurrent: .multiple))
        XCTAssertNil(ShareRule(sdkRaw: 4))
        XCTAssertNil(ShareRule(sdkRaw: 99))
    }

    func testChoicesMapBackToTheSdk() {
        XCTAssertEqual(ShareRule(who: .hostOnly, concurrent: .one).sdkRaw, 1)
        XCTAssertEqual(ShareRule(who: .hostOnly, concurrent: .multiple).sdkRaw, 1)
        XCTAssertEqual(ShareRule(who: .everyone, concurrent: .one).sdkRaw, 0)
        XCTAssertEqual(ShareRule(who: .everyone, concurrent: .multiple).sdkRaw, 3)
    }

    func testHostOnlyRemembersTheConcurrencyChoice() {
        XCTAssertEqual(ShareRule(sdkRaw: 1, remembering: .multiple)?.concurrent, .multiple)
        let back = ShareRule(sdkRaw: 1, remembering: .multiple)?.setting(who: .everyone)
        XCTAssertEqual(back?.sdkRaw, 3)
    }

    func testChatPrivilegeMapping() {
        // ZoomSDKErrors.h:1383-1395
        XCTAssertEqual(ChatWho.nobody.sdkRaw, 3)
        XCTAssertEqual(ChatWho.hostOnly.sdkRaw, 2)
        XCTAssertEqual(ChatWho.everyonePublicly.sdkRaw, 4)
        XCTAssertEqual(ChatWho.everyone.sdkRaw, 0)
        XCTAssertNil(ChatWho(sdkRaw: 1), "to-panelist is a webinar value")
        for who in ChatWho.allCases { XCTAssertEqual(ChatWho(sdkRaw: who.sdkRaw), who) }
    }

    // MARK: Which share is on the stage

    func testTheNewestSharerWins() {
        var s = ShareStageSelection()
        s.began(10)
        XCTAssertEqual(s.current, 10)
        s.began(20)
        XCTAssertEqual(s.current, 20)
        XCTAssertTrue(s.hasChoice)
    }

    func testAPickHoldsUntilSomeoneNewerStarts() {
        var s = ShareStageSelection()
        s.began(10); s.began(20)
        s.pick(10)
        XCTAssertEqual(s.current, 10)
        s.began(30)
        XCTAssertEqual(s.current, 30, "newest wins again")
    }

    func testWhenTheCurrentShareEndsTheNextNewestTakesOver() {
        var s = ShareStageSelection()
        s.began(10); s.began(20)
        s.ended(20)
        XCTAssertEqual(s.current, 10)
        s.ended(10)
        XCTAssertNil(s.current)
        XCTAssertFalse(s.hasChoice)
    }

    func testAPickedShareThatEndsFallsBackToNewest() {
        var s = ShareStageSelection()
        s.began(10); s.began(20); s.began(30)
        s.pick(10)
        s.ended(10)
        XCTAssertEqual(s.current, 30)
    }

    func testPickingAnUnknownSourceDoesNothing() {
        var s = ShareStageSelection()
        s.began(10)
        s.pick(99)
        XCTAssertEqual(s.current, 10)
    }

    func testTheSameSourceStartingAgainMovesToTheFront() {
        var s = ShareStageSelection()
        s.began(10); s.began(20); s.began(10)
        XCTAssertEqual(s.order, [20, 10])
        XCTAssertEqual(s.current, 10)
    }

    // MARK: The Zoom-app link

    func testZoomAppLinkFromAJoinURL() {
        let url = ZoomAppLink.make(joinURL: "https://us02web.zoom.us/j/82916390348?pwd=abcDEF123",
                                   number: "829 1639 0348", passcode: "plain")
        XCTAssertEqual(url?.absoluteString, "zoommtg://us02web.zoom.us/join?confno=82916390348&pwd=abcDEF123")
    }

    func testZoomAppLinkFallsBackToTheNumberAndPasscode() {
        let url = ZoomAppLink.make(joinURL: "", number: "829 1639 0348", passcode: "pass1")
        XCTAssertEqual(url?.absoluteString, "zoommtg://zoom.us/join?confno=82916390348&pwd=pass1")
        XCTAssertEqual(ZoomAppLink.make(joinURL: "", number: "829 1639 0348", passcode: "")?.absoluteString,
                       "zoommtg://zoom.us/join?confno=82916390348")
        XCTAssertNil(ZoomAppLink.make(joinURL: "", number: "", passcode: "x"))
    }
}

final class MeetingRoomLedgerTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000)

    func testWaitingRoomIsLongestWaitingFirst() {
        var ledger = WaitingRoomLedger()
        ledger.arrived(3, at: t0.addingTimeInterval(10))
        ledger.arrived(1, at: t0.addingTimeInterval(30))
        ledger.arrived(2, at: t0.addingTimeInterval(20))
        let ordered = ledger.ordered([.init(id: 1, name: "Ana"), .init(id: 2, name: "Bo"), .init(id: 3, name: "Cy")])
        XCTAssertEqual(ordered.map(\.id), [3, 2, 1])
    }

    func testAnArrivalIsStampedOnceSoARepeatDoesNotMoveThemBack() {
        var ledger = WaitingRoomLedger()
        ledger.arrived(1, at: t0)
        ledger.arrived(2, at: t0.addingTimeInterval(5))
        ledger.arrived(1, at: t0.addingTimeInterval(60))
        XCTAssertEqual(ledger.ordered([.init(id: 2, name: "B"), .init(id: 1, name: "A")]).map(\.id), [1, 2])
    }

    func testPeopleThereBeforeWeWatchedGoFirstThenByNameThenId() {
        var ledger = WaitingRoomLedger()
        ledger.arrived(9, at: t0)
        let ordered = ledger.ordered([.init(id: 9, name: "Zed"), .init(id: 5, name: "bea"),
                                      .init(id: 4, name: "Ann"), .init(id: 6, name: "Ann")])
        XCTAssertEqual(ordered.map(\.id), [4, 6, 5, 9])
    }

    func testTheOrderDoesNotDependOnTheInputOrder() {
        var ledger = WaitingRoomLedger()
        ledger.arrived(1, at: t0); ledger.arrived(2, at: t0.addingTimeInterval(1))
        let people: [WaitingPerson] = [.init(id: 1, name: "A"), .init(id: 2, name: "B")]
        XCTAssertEqual(ledger.ordered(people), ledger.ordered(people.reversed()))
    }

    func testLeavingForgetsThem() {
        var ledger = WaitingRoomLedger()
        ledger.arrived(1, at: t0); ledger.arrived(2, at: t0.addingTimeInterval(5))
        ledger.left(1)
        ledger.arrived(1, at: t0.addingTimeInterval(99))
        XCTAssertEqual(ledger.ordered([.init(id: 1, name: "A"), .init(id: 2, name: "B")]).map(\.id), [2, 1])
        ledger.keep(only: [1])
        XCTAssertEqual(ledger.ordered([.init(id: 1, name: "A"), .init(id: 2, name: "B")]).map(\.id), [2, 1],
                       "2 is unstamped again, so it goes first")
    }

    func testReactionsLastThreeSecondsAndFeedbackStays() {
        var ledger = ReactionLedger()
        ledger.reacted(7, glyph: "\u{1F44D}", at: t0)
        ledger.gaveFeedback(7, label: "Slow down")
        XCTAssertEqual(ledger.reaction(for: 7, now: t0.addingTimeInterval(2.9)), "\u{1F44D}")
        XCTAssertNil(ledger.reaction(for: 7, now: t0.addingTimeInterval(3)))
        XCTAssertEqual(ledger.feedbackLabel(for: 7), "Slow down")
        ledger.canceledFeedback(7)
        XCTAssertNil(ledger.feedbackLabel(for: 7))
    }

    func testANewReactionRestartsTheClockAndPruneDropsTheGone() {
        var ledger = ReactionLedger()
        ledger.reacted(1, glyph: "a", at: t0)
        ledger.reacted(1, glyph: "b", at: t0.addingTimeInterval(2))
        XCTAssertEqual(ledger.reaction(for: 1, now: t0.addingTimeInterval(4)), "b")
        XCTAssertTrue(ledger.hasLiveReaction(now: t0.addingTimeInterval(4)))
        ledger.gaveFeedback(2, label: "Yes")
        ledger.prune(now: t0.addingTimeInterval(4), present: [2])
        XCTAssertNil(ledger.reaction(for: 1, now: t0.addingTimeInterval(4)))
        XCTAssertEqual(ledger.feedbackLabel(for: 2), "Yes")
    }

    func testSdkReactionAndFeedbackValuesBecomeWords() {
        XCTAssertNotNil(ReactionWords.glyph(reactionRaw: 1))
        XCTAssertNil(ReactionWords.glyph(reactionRaw: 0))
        XCTAssertEqual(ReactionWords.label(feedbackRaw: 3), "Speed up")
        XCTAssertEqual(ReactionWords.label(feedbackRaw: 4), "Slow down")
        XCTAssertNil(ReactionWords.label(feedbackRaw: 0))
    }

    func testWaitingToastWords() {
        XCTAssertEqual(WaitingRoomWords.joined("Ana", total: 1).title, "Ana is waiting to join")
        XCTAssertEqual(WaitingRoomWords.joined("", total: 3).title, "Someone is waiting to join")
        XCTAssertTrue(WaitingRoomWords.joined("Ana", total: 3).detail.contains("3 people"))
    }
}

final class MeetingMenuSpecTests: XCTestCase {

    private func entries(_ s: SecurityMenuState = .init(), _ a: SecurityMenuActions = .init()) -> [MenuEntry] {
        MeetingMenus.security(s, a)
    }

    func testSecurityHasEveryItemTheOwnerAskedFor() {
        let titles = entries(.init(canSuspend: true)).flatTitles
        for wanted in ["Lock meeting", "Enable waiting room", "Allow participants to", "Share screen", "Chat",
                       "Rename themselves", "Unmute themselves", "Start video",
                       "Suspend participant activities\u{2026}"] {
            XCTAssertTrue(titles.contains(wanted), "missing \(wanted)")
        }
    }

    func testSuspendOnlyWhenTheSdkOffersIt() {
        XCTAssertNil(entries(.init(canSuspend: false)).entry(titled: "Suspend participant activities\u{2026}"))
    }

    func testWaitingRoomOnlyWhenSupportedAndLockedWhenTheAccountPinsIt() {
        XCTAssertNil(entries(.init(waitingRoomSupported: false)).entry(titled: "Enable waiting room"))
        let pinned = entries(.init(waitingRoomOn: true, waitingRoomLocked: true)).entry(titled: "Enable waiting room")
        XCTAssertEqual(pinned?.enabled, false)
        XCTAssertEqual(pinned?.checked, true)
    }

    func testChecksReflectTheLiveState() {
        let on = entries(.init(locked: true, waitingRoomOn: true, shareRule: ShareRule(sdkRaw: 0),
                               chat: .hostOnly, rename: true, unmuteSelf: false, startVideo: true))
        XCTAssertEqual(on.entry(titled: "Lock meeting")?.checked, true)
        XCTAssertEqual(on.entry(titled: "Enable waiting room")?.checked, true)
        XCTAssertEqual(on.entry(titled: "Share screen")?.checked, true)
        XCTAssertEqual(on.entry(titled: "Rename themselves")?.checked, true)
        XCTAssertEqual(on.entry(titled: "Unmute themselves")?.checked, false)
        XCTAssertEqual(on.entry(titled: "Host only")?.checked, true)
        XCTAssertEqual(on.entry(titled: "No one")?.checked, false)

        let off = entries(.init(shareRule: ShareRule(sdkRaw: 1), chat: .nobody, rename: false, startVideo: false))
        XCTAssertEqual(off.entry(titled: "Share screen")?.checked, false)
        XCTAssertEqual(off.entry(titled: "Rename themselves")?.checked, false)
        XCTAssertEqual(off.entry(titled: "Start video")?.checked, false)
        XCTAssertEqual(off.entry(titled: "No one")?.checked, true)
    }

    func testChoosingAnItemFlipsIt() {
        var got: [String] = []
        var actions = SecurityMenuActions()
        actions.setLocked = { got.append("lock=\($0)") }
        actions.setWaitingRoom = { got.append("wait=\($0)") }
        actions.setRename = { got.append("rename=\($0)") }
        actions.setUnmuteSelf = { got.append("unmute=\($0)") }
        actions.setStartVideo = { got.append("video=\($0)") }
        actions.setChat = { got.append("chat=\($0.title)") }
        actions.setShareRule = { got.append("share=\($0.sdkRaw)") }
        let menu = entries(.init(locked: false, waitingRoomOn: true, shareRule: ShareRule(sdkRaw: 3),
                                 rename: true, unmuteSelf: false, startVideo: true), actions)
        for title in ["Lock meeting", "Enable waiting room", "Rename themselves", "Unmute themselves",
                      "Start video", "Share screen", "Host only"] {
            menu.entry(titled: title)?.action?()
        }
        XCTAssertEqual(got, ["lock=true", "wait=false", "rename=false", "unmute=true", "video=false",
                             "share=1", "chat=Host only"])
    }

    func testSharingAgainAfterHostOnlyRestoresTheLastConcurrency() {
        var got: [Int] = []
        var actions = SecurityMenuActions()
        actions.setShareRule = { got.append($0.sdkRaw) }
        MeetingMenus.security(.init(shareRule: ShareRule(sdkRaw: 1, remembering: .multiple)), actions)
            .entry(titled: "Share screen")?.action?()
        XCTAssertEqual(got, [3])
    }

    // MARK: Share menu

    private func share(_ s: MeetingMenus.ShareMenuState) -> [MenuEntry] {
        MeetingMenus.share(s, .init())
    }

    func testAGuestSeesOnlyTheirOwnShareItems() {
        let titles = share(.init(displays: [(1, "Display 1")], isHost: false)).flatMap(\.flatTitles)
        XCTAssertTrue(titles.contains("Display 1"))
        XCTAssertFalse(titles.contains("Who can share"))
    }

    func testTheHostSeesBothShareRules() {
        let menu = share(.init(displays: [(1, "Display 1")], isHost: true, rule: ShareRule(sdkRaw: 0)))
        XCTAssertEqual(menu.entry(titled: "All participants")?.checked, true)
        XCTAssertEqual(menu.entry(titled: "Only host")?.checked, false)
        XCTAssertEqual(menu.entry(titled: "One participant can share at a time")?.checked, true)
        XCTAssertEqual(menu.entry(titled: "Multiple participants can share simultaneously")?.checked, false)
        let multi = share(.init(isHost: true, rule: ShareRule(sdkRaw: 3)))
        XCTAssertEqual(multi.entry(titled: "Multiple participants can share simultaneously")?.checked, true)
    }

    func testHostOnlyDisablesTheConcurrencyChoice() {
        let menu = share(.init(isHost: true, rule: ShareRule(sdkRaw: 1)))
        XCTAssertEqual(menu.entry(titled: "Only host")?.checked, true)
        XCTAssertEqual(menu.entry(titled: "One participant can share at a time")?.enabled, false)
        XCTAssertEqual(menu.entry(titled: "One participant can share at a time")?.checked, false)
    }

    func testShareRuleItemsHandTheRightValueToTheSdk() {
        var got: [Int] = []
        var actions = MeetingMenus.ShareMenuActions()
        actions.setRule = { got.append($0.sdkRaw) }
        let menu = MeetingMenus.share(.init(isHost: true, rule: ShareRule(sdkRaw: 0)), actions)
        menu.entry(titled: "Only host")?.action?()
        menu.entry(titled: "Multiple participants can share simultaneously")?.action?()
        menu.entry(titled: "One participant can share at a time")?.action?()
        XCTAssertEqual(got, [1, 3, 0])
    }

    func testWhileSharingTheMenuOffersStopAndNotAnotherShare() {
        let menu = share(.init(sharing: true, displays: [(1, "Display 1")]))
        XCTAssertNotNil(menu.entry(titled: "Stop Share"))
        XCTAssertNil(menu.entry(titled: "Display 1"))
    }

    // Spec: studio-recording R100.2
    func testWhileSharingTheShareMenuHasOneStopAndItIsStopSharing() {
        var s = PresentMenu.State()
        s.kind = .display
        let present = PresentMenu.entries(s, PresentMenu.Actions())
        let menu = MeetingMenus.share(.init(sharing: true, displays: [(1, "Display 1")]), .init(), present: present)
        let titles = menu.flatMap(\.flatTitles)
        XCTAssertEqual(titles.filter { $0 == "Stop sharing" || $0 == "Stop Share" }, ["Stop sharing"])
        // Without the Present entries (the Meeting menu's Sharing submenu) the display share still has its Stop.
        XCTAssertNotNil(MeetingMenus.share(.init(sharing: true), .init()).entry(titled: "Stop Share"))
    }

    func testShareItemsAreOffWithAReasonWhenSharingIsNotAllowed() {
        let menu = share(.init(displays: [(1, "Display 1")], cannotShare: "The host has locked sharing"))
        XCTAssertEqual(menu.entry(titled: "Display 1")?.enabled, false)
        XCTAssertEqual(menu.entry(titled: "Display 1")?.note, "The host has locked sharing")
    }

    func testTheZoomDisplayShareIsWordedAsTheSecondSeparateOption() {
        let menu = share(.init(displays: [(1, "Display 1")]))
        XCTAssertTrue(menu.flatTitles.contains("Also share a display on its own"))
    }

    func testPresentEntriesComeFirstThenAHairlineThenZoomShareThenWhoCanShare() {
        let present = PresentMenu.entries(.init(), .init())
        let menu = MeetingMenus.share(.init(displays: [(1, "Display 1")], isHost: true, rule: ShareRule(sdkRaw: 0)),
                                      .init(), present: present)
        XCTAssertEqual(menu.first?.title, "What everyone sees")
        XCTAssertEqual(menu[present.count].kind, .separator)
        XCTAssertEqual(menu[present.count + 1].title, "Also share a display on its own")
        let titles = menu.flatTitles
        XCTAssertLessThan(titles.firstIndex(of: "Stop sharing")!, titles.firstIndex(of: "Also share a display on its own")!)
        XCTAssertLessThan(titles.firstIndex(of: "Also share a display on its own")!,
                          titles.firstIndex(of: "Who can share")!)
    }

    func testSharingSubmenuHasNoPresentEntries() {
        let menu = share(.init(displays: [(1, "Display 1")], isHost: true, rule: ShareRule(sdkRaw: 0)))
        for title in ["What everyone sees", "Whole screen", "One window", "Whiteboard", "Just my camera", "Look", "Layout"] {
            XCTAssertNil(menu.entry(titled: title), title)
        }
        XCTAssertEqual(menu.first?.title, "Also share a display on its own")
    }

    func testGreyWhenSomeoneIsSharingRowsSayWhy() {
        let menu = share(.init(isHost: true, rule: ShareRule(who: .hostOnly, concurrent: .one)))
        let row = menu.entry(titled: "One participant can share at a time")
        XCTAssertEqual(row?.enabled, false)
        XCTAssertEqual(row?.note, MeetingMenus.whenSharingNote)
    }

    func testPresentPartStaysEnabledWhenZoomSharingIsNot() {
        let present = PresentMenu.entries(.init(), .init())
        let menu = MeetingMenus.share(.init(inMeeting: false, displays: [(1, "Display 1")]), .init(), present: present)
        XCTAssertEqual(menu.entry(titled: "Whole screen")?.enabled, true)
        XCTAssertEqual(menu.entry(titled: "Display 1")?.enabled, false)
    }

    // MARK: More

    func testMoreListsOverflowThenMeetingInfoThenTheZoomApp() {
        let facts = MeetingMenus.MeetingFacts(number: "82916390348", passcode: "abc", joinURL: "https://zoom.us/j/1")
        let more = MeetingMenus.more(overflow: [.item("Notes") {}], facts: facts, .init())
        XCTAssertEqual(more.map(\.title).filter { !$0.isEmpty }, ["Notes", "Meeting info", "Open this meeting in the Zoom app\u{2026}"])
        let info = more.entry(titled: "Meeting info")?.children.map(\.title) ?? []
        XCTAssertTrue(info.contains("Meeting ID: 829 1639 0348"))
        XCTAssertTrue(info.contains("Passcode: abc"))
        XCTAssertTrue(info.contains("Copy invite link"))
    }

    func testMeetingInfoLinesCopyTheirRawValue() {
        var copied: [String] = []
        var actions = MeetingMenus.MoreMenuActions()
        actions.copy = { text, _ in copied.append(text) }
        let facts = MeetingMenus.MeetingFacts(number: "82916390348", passcode: "abc", joinURL: "https://zoom.us/j/82916390348?pwd=x")
        let more = MeetingMenus.more(overflow: [], facts: facts, actions)
        more.entry(titled: "Meeting ID: 829 1639 0348")?.action?()
        more.entry(titled: "Passcode: abc")?.action?()
        more.entry(titled: "Copy invite link")?.action?()
        XCTAssertEqual(copied, ["82916390348", "abc", "https://zoom.us/j/82916390348?pwd=x"])
    }

    func testMoreIsOffWithoutAnInvite() {
        let more = MeetingMenus.more(overflow: [], facts: .init(), .init())
        XCTAssertEqual(more.entry(titled: "Meeting info")?.enabled, false)
        XCTAssertEqual(more.entry(titled: "Open this meeting in the Zoom app\u{2026}")?.enabled, false)
    }

    func testAudioMenuOffersJoinAudioOnlyWhenNotOnAudio() {
        let mics = [MeetingMenus.Device(id: "m1", name: "Built-in Mic")]
        let spk = [MeetingMenus.Device(id: "s1", name: "Speakers"), .init(id: "s2", name: "Headphones")]
        let off = MeetingMenus.audio(hasAudio: false, mics: mics, micSelected: "m1", speakers: spk,
                                     speakerSelected: "s2", joinAudio: {}, pickMic: { _ in }, pickSpeaker: { _ in })
        XCTAssertEqual(off.first?.title, "Join audio")
        XCTAssertEqual(off.entry(titled: "Headphones")?.checked, true)
        XCTAssertEqual(off.entry(titled: "Speakers")?.checked, false)
        let on = MeetingMenus.audio(hasAudio: true, mics: mics, micSelected: "m1", speakers: spk,
                                    speakerSelected: "s1", joinAudio: {}, pickMic: { _ in }, pickSpeaker: { _ in })
        XCTAssertNil(on.entry(titled: "Join audio"))
        XCTAssertEqual(on.entry(titled: "Built-in Mic")?.checked, true)
    }
}

// MARK: - The meeting window and the bar morphing into each other

final class MeetingMorphTests: XCTestCase {
    private typealias M = MeetingMorph
    private let window = CGRect(x: 100, y: 100, width: 1200, height: 800)
    private let bar = CGRect(x: 600, y: 16, width: 532, height: 44)

    func testTheEndsAreTheWindowAndTheBar() {
        let atWindow = M.keyframe(window: window, bar: bar, windowness: 1, reduceMotion: false)
        XCTAssertEqual(atWindow.frame, window)
        XCTAssertEqual(atWindow.snapshotAlpha, 1)
        XCTAssertEqual(atWindow.barAlpha, 0)
        let atBar = M.keyframe(window: window, bar: bar, windowness: 0, reduceMotion: false)
        XCTAssertEqual(atBar.frame, bar)
        XCTAssertEqual(atBar.snapshotAlpha, 0)
        XCTAssertEqual(atBar.barAlpha, 1)
    }

    func testTheMiddleIsHalfwayAndTheFadesCross() {
        let mid = M.keyframe(window: window, bar: bar, windowness: 0.5, reduceMotion: false)
        XCTAssertEqual(mid.frame.midX, (window.midX + bar.midX) / 2, accuracy: 0.001)
        XCTAssertEqual(mid.frame.width, (window.width + bar.width) / 2, accuracy: 0.001)
        XCTAssertEqual(mid.snapshotAlpha + mid.barAlpha, 1, accuracy: 0.001)
    }

    func testOutOfRangeIsClamped() {
        XCTAssertEqual(M.keyframe(window: window, bar: bar, windowness: 7, reduceMotion: false).frame, window)
        XCTAssertEqual(M.keyframe(window: window, bar: bar, windowness: -3, reduceMotion: false).frame, bar)
    }

    func testReduceMotionNeverMovesTheSnapshotButStillCrossfades() {
        for t in stride(from: CGFloat(0), through: 1, by: 0.25) {
            let k = M.keyframe(window: window, bar: bar, windowness: t, reduceMotion: true)
            XCTAssertEqual(k.frame, window)
            XCTAssertEqual(k.snapshotAlpha, t, accuracy: 0.001)
            XCTAssertEqual(k.barAlpha, 1 - t, accuracy: 0.001)
        }
    }

    func testEaseIsMonotoneAndPinnedAtTheEnds() {
        XCTAssertEqual(M.ease(0), 0)
        XCTAssertEqual(M.ease(1), 1)
        XCTAssertEqual(M.ease(0.5), 0.5, accuracy: 0.0001)
        var last: CGFloat = -1
        for t in stride(from: CGFloat(0), through: 1, by: 0.05) {
            XCTAssertGreaterThanOrEqual(M.ease(t), last)
            last = M.ease(t)
        }
        XCTAssertLessThan(M.ease(0.1), 0.1, "slow start")
        XCTAssertGreaterThan(M.ease(0.9), 0.9, "slow finish")
    }

    func testAShrinkRunsFromWindowToBar() {
        let leg = M.Timeline.start(from: 1, to: 0, at: 10)
        XCTAssertEqual(leg.windowness(at: 10), 1, accuracy: 0.0001)
        XCTAssertEqual(leg.windowness(at: 10 + M.duration / 2), 0.5, accuracy: 0.0001)
        XCTAssertEqual(leg.windowness(at: 10 + M.duration), 0, accuracy: 0.0001)
        XCTAssertFalse(leg.isDone(at: 10.1))
        XCTAssertTrue(leg.isDone(at: 10 + M.duration + 0.001))
    }

    func testClickingAgainMidwayReversesFromWhereItIs() {
        let shrink = M.Timeline.start(from: 1, to: 0, at: 0)
        let now = M.duration * 0.25
        let here = shrink.windowness(at: now)
        let back = M.retarget(shrink, toward: 1, at: now)
        XCTAssertNotNil(back)
        XCTAssertEqual(back?.windowness(at: now) ?? -1, here, accuracy: 0.0001, "no jump on reversal")
        XCTAssertEqual(back?.windowness(at: now + M.duration) ?? -1, 1, accuracy: 0.0001)
        XCTAssertLessThan(back?.length ?? 9, M.duration, "a short way back is quick")
    }

    func testAskingForTheTargetAlreadyHeadedToIsIgnored() {
        let shrink = M.Timeline.start(from: 1, to: 0, at: 0)
        XCTAssertNil(M.retarget(shrink, toward: 0, at: 0.1))
    }

    func testReversalIsContinuousAtEveryPoint() {
        for fraction in stride(from: 0.05, through: 0.95, by: 0.1) {
            let leg = M.Timeline.start(from: 0, to: 1, at: 0)
            let now = M.duration * fraction
            let back = M.retarget(leg, toward: 0, at: now)
            XCTAssertEqual(back?.windowness(at: now) ?? -1, leg.windowness(at: now), accuracy: 0.0001)
        }
    }

    func testAZeroLengthLegDoesNotDivideByZero() {
        let leg = M.Timeline.start(from: 1, to: 1, at: 0)
        XCTAssertTrue(leg.isDone(at: 0.01))
        XCTAssertEqual(leg.windowness(at: 0.01), 1, accuracy: 0.0001)
    }
}
