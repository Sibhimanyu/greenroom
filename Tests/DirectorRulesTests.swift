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
        XCTAssertEqual(Shot.myStage.label, "Me")
    }

    // Spec: studio-recording R73: there is one representation of a scene, a design, optionally cast.
    func testEveryShotIsABuiltInDesignPlusACast() {
        XCTAssertEqual(Shot.activeSpeaker.design, ShotBuiltIns.design(ShotBuiltIns.activeSpeakerID))
        XCTAssertTrue(Shot.activeSpeaker.cast.isEmpty)
        XCTAssertEqual(Shot.onePerson(7).design.id, ShotBuiltIns.activeSpeakerID)
        XCTAssertEqual(Shot.onePerson(7).cast, ShotCast(activeSpeaker: 7))
        XCTAssertEqual(Shot.sideBySide(1, 2).design.id, ShotBuiltIns.sideBySideID)
        XCTAssertEqual(Shot.sideBySide(1, 2).cast, ShotCast(activeSpeaker: 1, secondSpeaker: 2))
        let share = Shot.shareAndCamera(personID: 4, corner: .bottomRight, widthFraction: 0.25)
        XCTAssertEqual(share.design.id, ShotBuiltIns.shareCameraID)
        XCTAssertEqual(share.cast, ShotCast(sharer: 4))
        XCTAssertTrue(share.isShareScene)
        XCTAssertFalse(Shot.everyone.isShareScene)
    }

    func testTheCornerCameraIsTheScenesSharerBox() {
        for corner in Corner.allCases {
            for f in [0.1, 0.25, 0.4] {
                let place = Shot.shareAndCamera(personID: nil, corner: corner, widthFraction: f).cornerCamera
                XCTAssertEqual(place?.corner, corner)
                XCTAssertEqual(place?.widthFraction ?? 0, f, accuracy: 1e-9)
            }
        }
        // The default corner is the one standard corner camera.
        let box = Shot.shareAndCamera(personID: nil, corner: .bottomRight, widthFraction: 0.25).design.boxes.first { $0.role == .sharer }
        XCTAssertEqual(box?.rect, ShotStandard.cornerCamera)
        XCTAssertNil(Shot.myStage.cornerCamera)
        XCTAssertEqual(Shot.myStage.movingCorner(to: .topLeft, widthFraction: 0.3), .myStage, "only Share + camera has a corner")
    }

    // The label of a shot cast with one person stays "One person".
    func testCastShotsKeepTheirPanelNames() {
        XCTAssertEqual(Shot.onePerson(1).label, "One person")
        XCTAssertEqual(Shot.sideBySide(1, 2).label, "Side by side")
    }

    func testWhoFollowsTheSpeakerAndWhoIsNamed() {
        XCTAssertTrue(Shot.activeSpeaker.followsSpeaker)
        XCTAssertFalse(Shot.onePerson(3).followsSpeaker, "its one box is cast")
        XCTAssertFalse(Shot.sideBySide(1, 2).followsSpeaker)
        XCTAssertTrue(ShotCast(activeSpeaker: 1).people == [1])
        XCTAssertEqual(Shot.sideBySide(3, 4).people, [3, 4])
        XCTAssertEqual(Shot.shareAndCamera(personID: nil, corner: .topLeft, widthFraction: 0.25).people, [])
    }

    // MARK: Cast shots draw the pictures the old shots drew (R73)

    func testACastRoleShowsThatPersonWhetherOrNotTheirCameraIsOn() {
        // One person: the person full frame even with no camera (a name card), never the speaker, never Me.
        XCTAssertEqual(DirectorRules.layout(for: .onePerson(3), sources: .init(people: [], speaker: 9)),
                       [ProgramCell(source: .person(3), rect: full)])
        XCTAssertEqual(DirectorRules.layout(for: .onePerson(SpeakerDwell.owner), sources: .init()),
                       [ProgramCell(source: .ownerCamera, rect: full)])
        // Share + camera cast with a person whose camera is off: the corner still shows them (their name card).
        let s = DirectorSources(people: [], ownerCameraOn: false, shareOn: true)
        XCTAssertEqual(DirectorRules.layout(for: .shareAndCamera(personID: 5, corner: .bottomRight, widthFraction: 0.25), sources: s).map(\.source),
                       [.share, .person(5)])
        // ... but nobody sharing is Me, never a corner camera over nothing.
        XCTAssertEqual(DirectorRules.layout(for: .shareAndCamera(personID: 5, corner: .bottomRight, widthFraction: 0.25),
                                            sources: .init(people: [5])), [ProgramCell(source: .stage, rect: full)])
    }

    // MARK: Old Shot values still decode (saved or sent by any earlier build)

    func testOldEnumEncodedShotsStillDecode() throws {
        func decode(_ json: String) throws -> Shot { try JSONDecoder().decode(Shot.self, from: Data(json.utf8)) }
        XCTAssertEqual(try decode(#"{"activeSpeaker":{}}"#), .activeSpeaker)
        XCTAssertEqual(try decode(#"{"everyone":{}}"#), .everyone)
        XCTAssertEqual(try decode(#"{"myStage":{}}"#), .myStage)
        XCTAssertEqual(try decode(#"{"onePerson":{"_0":7}}"#), .onePerson(7))
        XCTAssertEqual(try decode(#"{"sideBySide":{"_0":3,"_1":4}}"#), .sideBySide(3, 4))
        XCTAssertEqual(try decode(#"{"shareAndCamera":{"personID":9,"corner":"topLeft","widthFraction":0.3}}"#),
                       .shareAndCamera(personID: 9, corner: .topLeft, widthFraction: 0.3))
        XCTAssertEqual(try decode(#"{"shareAndCamera":{"corner":"bottomRight","widthFraction":0.25}}"#),
                       .shareAndCamera(personID: nil, corner: .bottomRight, widthFraction: 0.25))
        let design = ShotDesign(id: "custom-x", name: "X", boxes: [ShotBox(id: "b", role: .share, rect: UnitRect(x: 0, y: 0, w: 1, h: 1))])
        let old = try JSONEncoder().encode(OldDesignShot(design: .init(_0: design)))
        XCTAssertEqual(try JSONDecoder().decode(Shot.self, from: old), .design(design))
        XCTAssertThrowsError(try decode(#"{"nonsense":{}}"#))
    }

    private struct OldDesignShot: Encodable {
        struct Wrapped: Encodable { var _0: ShotDesign }
        var design: Wrapped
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
        // R85 (intended change: was two full-height halves): two 16:9 cells centred, like the Everyone grid.
        let pair = ShotStandard.row(count: 2).map { CGRect(x: $0.x * 1920, y: $0.y * 1080, width: $0.w * 1920, height: $0.h * 1080) }
        near(cells[0].rect, pair[0])
        XCTAssertEqual(cells[1].source, .person(2))
        near(cells[1].rect, pair[1])
        XCTAssertEqual(cells[0].rect.width / cells[0].rect.height, 16.0 / 9.0, accuracy: 1e-6)
    }

    private func near(_ a: CGRect, _ b: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.minX, b.minX, accuracy: 1e-6, file: file, line: line)
        XCTAssertEqual(a.minY, b.minY, accuracy: 1e-6, file: file, line: line)
        XCTAssertEqual(a.width, b.width, accuracy: 1e-6, file: file, line: line)
        XCTAssertEqual(a.height, b.height, accuracy: 1e-6, file: file, line: line)
    }

    // Spec: studio-recording R73: the built-in design reproduces the old corner camera exactly (place, size, 16:9).
    func testShareAndCameraCornerWithMargin() {
        // Spec: studio-recording R13.1
        let s = DirectorSources(people: [5], shareOn: true)
        let m = DirectorRules.margin
        let w = 1920 * 0.25
        let h = w * 9 / 16
        let br = DirectorRules.layout(for: .shareAndCamera(personID: 5, corner: .bottomRight, widthFraction: 0.25), sources: s)
        XCTAssertEqual(br[0], ProgramCell(source: .share, rect: full))
        XCTAssertEqual(br[1].source, .person(5))
        near(br[1].rect, CGRect(x: 1920 - m - w, y: 1080 - m - h, width: w, height: h))
        let tl = DirectorRules.layout(for: .shareAndCamera(personID: 5, corner: .topLeft, widthFraction: 0.25), sources: s)
        near(tl[1].rect, CGRect(x: m, y: m, width: w, height: h))
        let tr = DirectorRules.layout(for: .shareAndCamera(personID: 5, corner: .topRight, widthFraction: 0.25), sources: s)
        near(tr[1].rect, CGRect(x: 1920 - m - w, y: m, width: w, height: h))
        let bl = DirectorRules.layout(for: .shareAndCamera(personID: 5, corner: .bottomLeft, widthFraction: 0.25), sources: s)
        near(bl[1].rect, CGRect(x: m, y: 1080 - m - h, width: w, height: h))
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
        // A full frame keeps the 1, 2, 4, 6 and 9 grids (columns).
        let full = CGSize(width: 1920, height: 1080)
        XCTAssertEqual((1...9).map { DirectorRules.gridColumns(for: $0, in: full) }, [1, 2, 2, 2, 3, 3, 3, 3, 3])
        XCTAssertEqual(DirectorRules.gridColumns(for: 0, in: full), 1)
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
        // Spec: studio-recording R35.4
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

    func testEverySceneShotHasItsOwnDesignID() {
        // Spec: studio-recording R15.1, R73: the take's timeline names a shot by its design id.
        XCTAssertEqual(Shot.myStage.design.id, "myStage")
        XCTAssertEqual(Shot.sideBySide(3, 4).design.id, "sideBySide")
        XCTAssertEqual(Shot.onePerson(7).people, [7])
        XCTAssertEqual(Set(Shot.allShotsForTest.map(\.design.id)).count, 5, "One person is the Active speaker scene, cast")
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

    // Spec: studio-recording R137 (owner, 2026-12-22: a tall Everyone box put two people side by side, tiny)
    func testTheGridSuitsTheShapeOfItsBox() {
        let tall = CGRect(x: 960, y: 80, width: 895, height: 945)
        let two = DirectorRules.gridCells(of: [.ownerCamera, .person(1)], in: tall)
        XCTAssertEqual(two[0].rect.midX, two[1].rect.midX, accuracy: 0.5, "stacked")
        XCTAssertGreaterThan(two[0].rect.width, 800)
        XCTAssertEqual(DirectorRules.gridColumns(for: 2, in: CGSize(width: 900, height: 300)), 2, "a wide box: side by side")
        for n in 1...9 {
            let cells = DirectorRules.gridCells(of: (0..<n).map { .person(UInt32($0)) }, in: tall)
            XCTAssertEqual(cells.count, n)
            for (i, c) in cells.enumerated() {
                XCTAssertTrue(tall.insetBy(dx: -0.5, dy: -0.5).contains(c.rect), "\(n) people: inside the box")
                XCTAssertEqual(c.rect.width / c.rect.height, 16.0 / 9.0, accuracy: 0.01)
                for other in cells[(i + 1)...] { XCTAssertTrue(c.rect.insetBy(dx: 0.5, dy: 0.5).intersection(other.rect).isEmpty, "\(n): no overlap") }
            }
        }
    }
}
