import CoreGraphics
import XCTest

/// The recording director's pure rules: shots, geometry, speaker dwell,
/// fades, routing, the Nothing-share surface.
final class DirectorRulesTests: XCTestCase {
    private let full = CGRect(x: 0, y: 0, width: 1920, height: 1080)

    // MARK: Shots

    func testShotLabelsAndKeys() {
        // Spec: studio-recording R14.2, R14.3
        XCTAssertEqual(Shot.activeSpeaker.label, "Active speaker")
        XCTAssertEqual(Shot.onePerson(1).label, "One person")
        XCTAssertEqual(Shot.shareAndCamera(personID: nil, corner: .bottomRight, widthFraction: 0.25).label, "Share + camera")
        XCTAssertEqual(Shot.sideBySide(1, 2).label, "Side by side")
        XCTAssertEqual(Shot.everyone.label, "Everyone")
        XCTAssertEqual(Shot.myStage.label, "My stage")
        XCTAssertEqual(Shot.activeSpeaker.key, 1)
        XCTAssertEqual(Shot.myStage.key, 6)
    }

    func testForKeyUsesCurrentChoices() {
        // Spec: studio-recording R14.3
        let c = ShotChoices(person: 7, second: 9, corner: .topLeft, widthFraction: 0.3)
        XCTAssertEqual(Shot.forKey(1, choices: c), .activeSpeaker)
        XCTAssertEqual(Shot.forKey(2, choices: c), .onePerson(7))
        XCTAssertEqual(Shot.forKey(3, choices: c), .shareAndCamera(personID: 7, corner: .topLeft, widthFraction: 0.3))
        XCTAssertEqual(Shot.forKey(4, choices: c), .sideBySide(7, 9))
        XCTAssertEqual(Shot.forKey(5, choices: c), .everyone)
        XCTAssertEqual(Shot.forKey(6, choices: c), .myStage)
        XCTAssertNil(Shot.forKey(0, choices: c))
        XCTAssertNil(Shot.forKey(7, choices: c))
    }

    func testForKeyNeedingAPersonFallsBackToNilWithoutOne() {
        // Spec: studio-recording R14.3
        let c = ShotChoices(person: nil, second: nil, corner: .bottomRight, widthFraction: 0.25)
        XCTAssertNil(Shot.forKey(2, choices: c))
        XCTAssertNil(Shot.forKey(4, choices: c))
        XCTAssertEqual(Shot.forKey(3, choices: c), .shareAndCamera(personID: nil, corner: .bottomRight, widthFraction: 0.25))
    }

    func testShotIsCodable() throws {
        // Spec: studio-recording R15.1
        let s = Shot.shareAndCamera(personID: 4, corner: .topRight, widthFraction: 0.2)
        let back = try JSONDecoder().decode(Shot.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back, s)
    }

    func testDefaults() {
        // Spec: studio-recording R12.3, R13.1, R13.3, R13.4
        XCTAssertEqual(DirectorRules.programSize, CGSize(width: 1920, height: 1080))
        XCTAssertEqual(DirectorRules.speakerDwell, 2.0)
        XCTAssertEqual(DirectorRules.fadeSeconds, 0.3)
        XCTAssertEqual(DirectorRules.defaultCorner, .bottomRight)
        XCTAssertEqual(DirectorRules.defaultWidthFraction, 0.25)
    }

    // MARK: Geometry

    func testOnePersonIsFullFrame() {
        // Spec: studio-recording R13.1
        let cells = DirectorRules.layout(for: .onePerson(3), sources: .init(people: [3, 4]))
        XCTAssertEqual(cells, [ProgramCell(source: .person(3), rect: full)])
    }

    func testActiveSpeakerShowsTheSpeakerFullFrame() {
        // Spec: studio-recording R13.1
        let s = DirectorSources(people: [3, 4], speaker: 4)
        XCTAssertEqual(DirectorRules.layout(for: .activeSpeaker, sources: s), [ProgramCell(source: .person(4), rect: full)])
    }

    func testActiveSpeakerOwnerSpeaking() {
        // Spec: studio-recording R13.3
        let s = DirectorSources(people: [3], ownerCameraOn: true, speaker: SpeakerDwell.owner)
        XCTAssertEqual(DirectorRules.layout(for: .activeSpeaker, sources: s), [ProgramCell(source: .ownerCamera, rect: full)])
    }

    func testMyStageIsTheStageFullFrame() {
        // Spec: studio-recording R13.1
        XCTAssertEqual(DirectorRules.layout(for: .myStage, sources: .init()), [ProgramCell(source: .stage, rect: full)])
    }

    func testSideBySideIsHalves() {
        // Spec: studio-recording R13.1
        let cells = DirectorRules.layout(for: .sideBySide(1, 2), sources: .init(people: [1, 2]))
        XCTAssertEqual(cells.count, 2)
        XCTAssertEqual(cells[0].source, .person(1))
        XCTAssertEqual(cells[0].rect, CGRect(x: 0, y: 0, width: 960, height: 1080))
        XCTAssertEqual(cells[1].source, .person(2))
        XCTAssertEqual(cells[1].rect, CGRect(x: 960, y: 0, width: 960, height: 1080))
    }

    func testShareAndCameraCornerWithMargin() {
        // Spec: studio-recording R13.1
        let s = DirectorSources(people: [5], shareOn: true)
        let m = DirectorRules.margin
        let w = 1920 * 0.25
        let h = w * 9 / 16
        let br = DirectorRules.layout(for: .shareAndCamera(personID: 5, corner: .bottomRight, widthFraction: 0.25), sources: s)
        XCTAssertEqual(br[0], ProgramCell(source: .share, rect: full))
        XCTAssertEqual(br[1].source, .person(5))
        XCTAssertEqual(br[1].rect, CGRect(x: 1920 - m - w, y: 1080 - m - h, width: w, height: h))
        let tl = DirectorRules.layout(for: .shareAndCamera(personID: 5, corner: .topLeft, widthFraction: 0.25), sources: s)
        XCTAssertEqual(tl[1].rect, CGRect(x: m, y: m, width: w, height: h))
        let tr = DirectorRules.layout(for: .shareAndCamera(personID: 5, corner: .topRight, widthFraction: 0.25), sources: s)
        XCTAssertEqual(tr[1].rect.origin, CGPoint(x: 1920 - m - w, y: m))
        let bl = DirectorRules.layout(for: .shareAndCamera(personID: 5, corner: .bottomLeft, widthFraction: 0.25), sources: s)
        XCTAssertEqual(bl[1].rect.origin, CGPoint(x: m, y: 1080 - m - h))
    }

    func testShareAndCameraWithOwnersScreenAndNoPersonUsesOwnerCamera() {
        // Spec: studio-recording R13.1
        let s = DirectorSources(people: [], ownerCameraOn: true, ownerScreenOn: true)
        let cells = DirectorRules.layout(for: .shareAndCamera(personID: nil, corner: .bottomRight, widthFraction: 0.25), sources: s)
        XCTAssertEqual(cells.map(\.source), [.ownerScreen, .ownerCamera])
    }

    func testShareAndCameraWidthIsClamped() {
        // Spec: studio-recording R13.1
        let s = DirectorSources(people: [5], shareOn: true)
        let cells = DirectorRules.layout(for: .shareAndCamera(personID: 5, corner: .bottomRight, widthFraction: 5), sources: s)
        XCTAssertLessThanOrEqual(cells[1].rect.width, 1920 * 0.5)
    }

    func testGridSizes() {
        // Spec: studio-recording R13.1
        XCTAssertEqual(DirectorRules.gridCells(for: 0), 1)
        XCTAssertEqual(DirectorRules.gridCells(for: 1), 1)
        XCTAssertEqual(DirectorRules.gridCells(for: 2), 2)
        XCTAssertEqual(DirectorRules.gridCells(for: 3), 4)
        XCTAssertEqual(DirectorRules.gridCells(for: 4), 4)
        XCTAssertEqual(DirectorRules.gridCells(for: 5), 6)
        XCTAssertEqual(DirectorRules.gridCells(for: 6), 6)
        XCTAssertEqual(DirectorRules.gridCells(for: 7), 9)
        XCTAssertEqual(DirectorRules.gridCells(for: 9), 9)
        XCTAssertEqual(DirectorRules.gridCells(for: 20), 9)
    }

    func testEveryoneCellsAreSixteenByNineInsideTheFrame() {
        // Spec: studio-recording R13.1
        for n in [1, 2, 3, 4, 5, 6, 7, 9, 12] {
            let s = DirectorSources(people: (1...UInt32(n)).map { $0 })
            let cells = DirectorRules.layout(for: .everyone, sources: s)
            XCTAssertEqual(cells.count, min(n, 9), "n=\(n)")
            for c in cells {
                XCTAssertTrue(full.contains(c.rect), "n=\(n) \(c.rect)")
                XCTAssertEqual(c.rect.width / c.rect.height, 16.0 / 9.0, accuracy: 0.01, "n=\(n)")
            }
            for (i, a) in cells.enumerated() {
                for b in cells[(i + 1)...] {
                    XCTAssertFalse(a.rect.intersects(b.rect), "n=\(n) overlap")
                }
            }
        }
    }

    func testEveryoneFirstCellsStartTopLeftAndAreCentred() {
        // Spec: studio-recording R13.1
        let one = DirectorRules.layout(for: .everyone, sources: .init(people: [1]))
        XCTAssertEqual(one[0].rect, full)
        let two = DirectorRules.layout(for: .everyone, sources: .init(people: [1, 2]))
        XCTAssertEqual(two[0].rect.minX, 0)
        XCTAssertEqual(two[1].rect.maxX, 1920, accuracy: 0.01)
        XCTAssertEqual(two[0].rect.midY, 540, accuracy: 0.01)
    }

    func testEveryoneIncludesOwnerCameraAndKeepsSpeakerOrder() {
        // Spec: studio-recording R13.1
        let s = DirectorSources(people: [8, 3, 5], ownerCameraOn: true)
        let cells = DirectorRules.layout(for: .everyone, sources: s)
        XCTAssertEqual(cells.map(\.source), [.ownerCamera, .person(8), .person(3), .person(5)])
    }

    func testEveryoneTakesTheFirstNineByRecency() {
        // Spec: studio-recording R13.1
        let s = DirectorSources(people: Array(1...12))
        let cells = DirectorRules.layout(for: .everyone, sources: s)
        XCTAssertEqual(cells.map(\.source), (1...9).map { ProgramSource.person(UInt32($0)) })
    }

    func testEveryoneWithNobodyShowsTheStage() {
        // Spec: studio-recording R13.2
        XCTAssertEqual(DirectorRules.layout(for: .everyone, sources: .init()), [ProgramCell(source: .stage, rect: full)])
    }

    // MARK: Name cards

    func testNeedsCard() {
        // Spec: studio-recording R13.2
        XCTAssertTrue(DirectorRules.needsCard(source: .person(1), hasPicture: false))
        XCTAssertFalse(DirectorRules.needsCard(source: .person(1), hasPicture: true))
        XCTAssertTrue(DirectorRules.needsCard(source: .share, hasPicture: false))
        XCTAssertTrue(DirectorRules.needsCard(source: .ownerCamera, hasPicture: false))
        XCTAssertFalse(DirectorRules.needsCard(source: .stage, hasPicture: false))
    }

    // MARK: Speaker dwell

    func testDwellHoldsUntilTwoSeconds() {
        // Spec: studio-recording R13.3
        var d = SpeakerDwell()
        XCTAssertEqual(d.feed(speaker: 1, at: 0), 1)
        XCTAssertEqual(d.feed(speaker: 2, at: 0.5), 1)
        XCTAssertEqual(d.feed(speaker: 2, at: 1.9), 1)
        XCTAssertEqual(d.feed(speaker: 2, at: 2.0), 2)
    }

    func testDwellCoughDoesNotCut() {
        // Spec: studio-recording R13.3
        var d = SpeakerDwell()
        _ = d.feed(speaker: 1, at: 0)
        XCTAssertEqual(d.feed(speaker: 2, at: 3), 2)  // 1 held since 0, 2 wins
        XCTAssertEqual(d.feed(speaker: 1, at: 3.2), 2)  // a cough from 1
        XCTAssertEqual(d.feed(speaker: 2, at: 3.4), 2)
        XCTAssertEqual(d.feed(speaker: 1, at: 4.0), 2)
        XCTAssertEqual(d.feed(speaker: 1, at: 6.1), 1)
    }

    func testDwellNilKeepsTheShownSpeaker() {
        // Spec: studio-recording R13.3
        var d = SpeakerDwell()
        _ = d.feed(speaker: 1, at: 0)
        XCTAssertEqual(d.feed(speaker: nil, at: 10), 1)
    }

    func testDwellOwnerVoiceCounts() {
        // Spec: studio-recording R13.3
        var d = SpeakerDwell()
        _ = d.feed(speaker: 1, at: 0)
        XCTAssertEqual(d.feed(speaker: SpeakerDwell.owner, at: 1), 1)
        XCTAssertEqual(d.feed(speaker: SpeakerDwell.owner, at: 3.1), SpeakerDwell.owner)
    }

    // MARK: Fade

    func testFadeMix() {
        // Spec: studio-recording R13.4
        XCTAssertEqual(ShotFade.mix(cutAt: 10, now: 10, fadesOn: true), 0, accuracy: 0.0001)
        XCTAssertEqual(ShotFade.mix(cutAt: 10, now: 10.15, fadesOn: true), 0.5, accuracy: 0.0001)
        XCTAssertEqual(ShotFade.mix(cutAt: 10, now: 10.3, fadesOn: true), 1, accuracy: 0.0001)
        XCTAssertEqual(ShotFade.mix(cutAt: 10, now: 20, fadesOn: true), 1)
        XCTAssertEqual(ShotFade.mix(cutAt: 10, now: 9, fadesOn: true), 0)
    }

    func testFadeButtonIsHalfASecond() {
        // Spec: studio-recording R34.4
        XCTAssertEqual(SwitcherRules.fadeSeconds, 0.5)
        XCTAssertEqual(ShotFade.mix(cutAt: 10, now: 10.25, fadesOn: true, duration: 0.5), 0.5, accuracy: 0.0001)
        XCTAssertEqual(ShotFade.mix(cutAt: 10, now: 10.5, fadesOn: true, duration: 0.5), 1, accuracy: 0.0001)
        XCTAssertEqual(ShotFade.mix(cutAt: 10, now: 10, fadesOn: true, duration: 0), 1, "a zero duration is a cut")
    }

    func testFadesOffIsInstant() {
        // Spec: studio-recording R13.4
        XCTAssertEqual(ShotFade.mix(cutAt: 10, now: 10, fadesOn: false), 1)
    }

    // MARK: Routing

    func testRecorderAlwaysTakesTheProgram() {
        // Spec: studio-recording R12.2
        XCTAssertEqual(DirectorRules.recorderSource, .program)
    }

    func testNeedsPeopleFeed() {
        // Spec: studio-recording R12.1, R14.5
        XCTAssertFalse(DirectorRules.needsPeopleFeed(shot: .myStage, panelOpen: false, backupOn: false))
        XCTAssertTrue(DirectorRules.needsPeopleFeed(shot: .myStage, panelOpen: true, backupOn: false))
        XCTAssertTrue(DirectorRules.needsPeopleFeed(shot: .myStage, panelOpen: false, backupOn: true))
        XCTAssertTrue(DirectorRules.needsPeopleFeed(shot: .activeSpeaker, panelOpen: false, backupOn: false))
        XCTAssertTrue(DirectorRules.needsPeopleFeed(shot: .onePerson(1), panelOpen: false, backupOn: false))
        XCTAssertTrue(DirectorRules.needsPeopleFeed(shot: .everyone, panelOpen: false, backupOn: false))
        XCTAssertTrue(DirectorRules.needsPeopleFeed(shot: .sideBySide(1, 2), panelOpen: false, backupOn: false))
        XCTAssertTrue(DirectorRules.needsPeopleFeed(shot: .shareAndCamera(personID: nil, corner: .bottomRight, widthFraction: 0.25), panelOpen: false, backupOn: false))
    }

    // MARK: P6 helpers

    func testI420PackingCheck() {
        // Spec: studio-recording R2 (the P2 copy assumes rows are tightly packed)
        XCTAssertTrue(DirectorRules.i420IsTightlyPacked(width: 640, height: 360, bufferLength: 640 * 360 * 3 / 2))
        // Odd sizes round the chroma up: 5x3 is 15 + 2 * (3 * 2).
        XCTAssertTrue(DirectorRules.i420IsTightlyPacked(width: 5, height: 3, bufferLength: 27))
        XCTAssertFalse(DirectorRules.i420IsTightlyPacked(width: 5, height: 3, bufferLength: 22))
        // A padded buffer is refused, an unreported length (0) is trusted.
        XCTAssertFalse(DirectorRules.i420IsTightlyPacked(width: 640, height: 360, bufferLength: 704 * 360 * 3 / 2))
        XCTAssertTrue(DirectorRules.i420IsTightlyPacked(width: 640, height: 360, bufferLength: 0))
    }

    func testPeopleOrderPutsRecentSpeakersFirst() {
        // Spec: studio-recording R13.1 (people most recent speaker first)
        XCTAssertEqual(DirectorRules.peopleOrder(onCamera: [1, 2, 3, 4], recentSpeakers: [3, 9, 2]), [3, 2, 1, 4])
        XCTAssertEqual(DirectorRules.peopleOrder(onCamera: [4, 1], recentSpeakers: []), [4, 1])
        XCTAssertEqual(DirectorRules.peopleOrder(onCamera: [], recentSpeakers: [1]), [])
        XCTAssertEqual(DirectorRules.peopleOrder(onCamera: [1, 2], recentSpeakers: [2, 2, 1]), [2, 1])
    }

    func testShotTimelineNamesAndPeople() {
        // Spec: studio-recording R15.1
        XCTAssertEqual(Shot.myStage.timelineName, "myStage")
        XCTAssertEqual(Shot.sideBySide(3, 4).timelineName, "sideBySide")
        XCTAssertEqual(Shot.sideBySide(3, 4).people, [3, 4])
        XCTAssertEqual(Shot.shareAndCamera(personID: nil, corner: .topLeft, widthFraction: 0.25).people, [])
        XCTAssertEqual(Shot.onePerson(7).people, [7])
        XCTAssertEqual(Set(Shot.allShotsForTest.map(\.timelineName)).count, 6)
    }

    // MARK: P6 review fixes

    func testShotEventsStaySilentOnTheDefaultPath() {
        // Spec: studio-recording R12.2 (My stage: the layer timeline is exactly as before)
        typealias C = DirectorRules.ShotEventCause
        XCTAssertFalse(DirectorRules.notesShotEvent(.speakerChanged, shot: .myStage))
        XCTAssertFalse(DirectorRules.notesShotEvent(.takeStart, shot: .myStage))
        XCTAssertTrue(DirectorRules.notesShotEvent(.shotChanged, shot: .myStage))
        XCTAssertTrue(DirectorRules.notesShotEvent(.speakerChanged, shot: .activeSpeaker))
        XCTAssertFalse(DirectorRules.notesShotEvent(.speakerChanged, shot: .everyone))
        XCTAssertFalse(DirectorRules.notesShotEvent(.speakerChanged, shot: .onePerson(3)))
        XCTAssertTrue(DirectorRules.notesShotEvent(.takeStart, shot: .everyone))
        XCTAssertTrue(DirectorRules.notesShotEvent(.takeStart, shot: .activeSpeaker))
    }

    func testRenderBacklogCountsOnlyFramesLost() {
        // Spec: studio-recording R12.3 (the program never blocks the Stage; what it skips is counted)
        var b = RenderBacklog()
        XCTAssertFalse(b.isBusy)
        XCTAssertEqual(b.arrive(), .render)
        XCTAssertTrue(b.isBusy)
        XCTAssertEqual(b.arrive(), .waitsForNext)   // kept for the next pass: not lost
        XCTAssertEqual(b.merged, 0)
        XCTAssertEqual(b.arrive(), .replacesWaiting) // the waiting one is never drawn: lost
        XCTAssertEqual(b.arrive(), .replacesWaiting)
        XCTAssertEqual(b.merged, 2)
        XCTAssertTrue(b.finished())                  // one more pass for the newest
        XCTAssertTrue(b.isBusy)
        XCTAssertFalse(b.finished())
        XCTAssertFalse(b.isBusy)
        XCTAssertEqual(b.arrive(), .render)
        XCTAssertEqual(b.merged, 2)
    }

    func testLayersFollowTheirOwnPictureOnDrawnShots() {
        // Spec: studio-recording R12.2 (My stage keeps today's order), R15 (a layer never beats its picture)
        XCTAssertEqual(DirectorRules.layerRelay(tickWasDrawn: false), .now)
        XCTAssertEqual(DirectorRules.layerRelay(tickWasDrawn: true), .afterProgramFrame)
    }

    func testDropWordsIncludeTheProgram() {
        // Spec: studio-recording R12.3
        XCTAssertEqual(DirectorRules.dropReasons(busy: 0, programBusy: 0, notReady: 0), [])
        XCTAssertEqual(DirectorRules.dropReasons(busy: 2, programBusy: 0, notReady: 1),
                       ["2 because the picture arrived faster than it could be handed over", "1 because the encoder was not ready"])
        XCTAssertEqual(DirectorRules.dropReasons(busy: 0, programBusy: 3, notReady: 0),
                       ["3 because the program picture was still being drawn"])
    }

    func testListenerBookStartsOnFirstStopsOnLast() {
        // Spec: studio-recording P2/P6 (the probe and the director share one feed)
        var book = ListenerBook<String>()
        let a = book.add("director")
        XCTAssertTrue(a.isFirst)
        let b = book.add("probe")
        XCTAssertFalse(b.isFirst)
        XCTAssertNotEqual(a.token, b.token)
        XCTAssertEqual(book.values.sorted(), ["director", "probe"])
        XCTAssertFalse(book.remove(a.token))
        XCTAssertFalse(book.contains(a.token))
        XCTAssertTrue(book.contains(b.token))
        XCTAssertFalse(book.remove(a.token))   // already gone: nothing changes
        XCTAssertTrue(book.remove(b.token))
        XCTAssertTrue(book.isEmpty)
        XCTAssertTrue(book.add("again").isFirst)
    }

    func testNothingShareNeverCollapses() {
        // Spec: studio-recording R11.2
        XCTAssertFalse(MeetingSurface.mayCollapse(sharesNothing: true))
        XCTAssertTrue(MeetingSurface.mayCollapse(sharesNothing: false))
    }

    // MARK: Surface

    func testNothingShareKeepsTheMeetingWindow() {
        // Spec: studio-recording R11.2
        XCTAssertEqual(MeetingSurface.wentLive(layoutPlacesMeeting: false, sharesNothing: true), .wentLiveOnWindow)
        XCTAssertEqual(MeetingSurface.wentLive(layoutPlacesMeeting: false, sharesNothing: false), .wentLiveOnBar)
        XCTAssertEqual(MeetingSurface.wentLive(layoutPlacesMeeting: true, sharesNothing: false), .wentLiveOnWindow)
        XCTAssertEqual(MeetingSurface.resolvedSurface(MeetingSurface.Surface.bar, sharesNothing: true), .window)
        XCTAssertEqual(MeetingSurface.resolvedSurface(MeetingSurface.Surface.bar, sharesNothing: false), .bar)
        XCTAssertNil(MeetingSurface.resolvedSurface(nil, sharesNothing: true))
    }
}

private extension Shot {
    static var allShotsForTest: [Shot] {
        [.activeSpeaker, .onePerson(1), .shareAndCamera(personID: nil, corner: .bottomRight, widthFraction: 0.25),
         .sideBySide(1, 2), .everyone, .myStage]
    }
}
