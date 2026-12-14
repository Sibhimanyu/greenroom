import XCTest

// Spec: studio-recording R73. A scene has ONE representation: a design, optionally cast. One resolver serves the drawing, the
// recorded boxes, tile sameness, "live", the overlays and the director's share-ending rule. These tests pin the pictures the
// old named-case shots drew (their geometry written out here, not read back from the resolver) and the bugs the old split caused.
final class OneSceneTests: XCTestCase {
    private let full = CGRect(x: 0, y: 0, width: 1920, height: 1080)

    private func near(_ a: CGRect, _ b: CGRect, _ what: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.minX, b.minX, accuracy: 1e-6, what, file: file, line: line)
        XCTAssertEqual(a.minY, b.minY, accuracy: 1e-6, what, file: file, line: line)
        XCTAssertEqual(a.width, b.width, accuracy: 1e-6, what, file: file, line: line)
        XCTAssertEqual(a.height, b.height, accuracy: 1e-6, what, file: file, line: line)
    }

    private func edited(_ id: String, _ change: (inout ShotDesign) -> Void) -> ShotLibrary {
        var lib = ShotLibrary()
        var d = lib.design(id)!
        change(&d)
        lib.save(d)
        return lib
    }

    // MARK: The pictures of the old shots, reproduced by their built-in designs

    func testTheCornerCameraIsWhereTheOldShotPutIt() {
        let sharing = DirectorSources(people: [5], shareOn: true)
        for corner in Corner.allCases {
            for f in [0.1, 0.25, 0.5] {
                // The old rule, written out: a margin in from the corner on both sides, 16:9.
                let m = 0.02 * 1920.0, w = 1920 * f, h = w * 9 / 16
                let x = (corner == .topLeft || corner == .bottomLeft) ? m : 1920 - m - w
                let y = (corner == .topLeft || corner == .topRight) ? m : 1080 - m - h
                let cells = DirectorRules.layout(for: .shareAndCamera(personID: 5, corner: corner, widthFraction: f), sources: sharing)
                XCTAssertEqual(cells.map(\.source), [.share, .person(5)])
                near(cells[0].rect, full)
                near(cells[1].rect, CGRect(x: x, y: y, width: w, height: h), "\(corner) \(f)")
            }
        }
    }

    func testTheCornerCameraKeepsItsFrame() {
        // Rounded at the standard radius, with a border, the camera filling its box (the old framedStandard picture).
        let box = ShotBuiltIns.design(ShotBuiltIns.shareCameraID)!.boxes.first { $0.role == .sharer }!
        XCTAssertEqual(box.radius, ShotStandard.radius)
        XCTAssertTrue(box.border)
        XCTAssertEqual(box.fit, .fill)
        let share = ShotBuiltIns.design(ShotBuiltIns.shareCameraID)!.boxes.first { $0.role == .share }!
        XCTAssertEqual(share.rect, UnitRect(x: 0, y: 0, w: 1, h: 1))
        XCTAssertEqual(share.fit, .fit)
        XCTAssertEqual(share.radius, 0)
    }

    func testSideBySideIsTwoFullHeightHalves() {
        let cells = DirectorRules.layout(for: .sideBySide(1, 2), sources: .init(people: [1, 2]))
        // R85 (intended change: was two full-height halves): two 16:9 cells centred.
        XCTAssertEqual(cells.map(\.source), [.person(1), .person(2)])
        for c in cells { XCTAssertEqual(c.rect.width / c.rect.height, 16.0 / 9.0, accuracy: 1e-6) }
        XCTAssertEqual(cells[0].rect.midY, 540, accuracy: 1e-6)
        // Both are cast: nobody is "the speaker" here, and a person with no camera is still their half (a name card).
        XCTAssertEqual(DirectorRules.layout(for: .sideBySide(7, 8), sources: .init(people: [], speaker: 1)).map(\.source), [.person(7), .person(8)])
    }

    func testEveryoneIsTheGridOfCameras() {
        let four = DirectorRules.layout(for: .everyone, sources: .init(people: [1, 2, 3], ownerCameraOn: true))
        XCTAssertEqual(four.map(\.source), [.ownerCamera, .person(1), .person(2), .person(3)])
        for cell in four { XCTAssertEqual(cell.rect.size, CGSize(width: 960, height: 540)) }
        XCTAssertEqual(four.map(\.rect.origin), [CGPoint(x: 0, y: 0), CGPoint(x: 960, y: 0), CGPoint(x: 0, y: 540), CGPoint(x: 960, y: 540)])
        XCTAssertEqual(DirectorRules.layout(for: .everyone, sources: .init()), [ProgramCell(source: .stage, rect: full)])
    }

    func testActiveSpeakerKeepsTheNameCardWhenNobodyHasACamera() {
        // R30: the speaker's own card, never an empty scene.
        XCTAssertEqual(DirectorRules.layout(for: .activeSpeaker, sources: .init(speaker: 9)), [ProgramCell(source: .person(9), rect: full)])
        XCTAssertEqual(DirectorRules.layout(for: .activeSpeaker, sources: .init()), [ProgramCell(source: .stage, rect: full)])
    }

    func testTheRecordedBoxesOfAShareSceneKeepTheOldRoles() {
        let own = DirectorSources(ownerCameraOn: true, ownerScreenOn: true)
        let boxes = ShotBoxRules.boxes(shot: .shareAndCamera(personID: nil, corner: .bottomRight, widthFraction: 0.25), sources: own)
        XCTAssertEqual(boxes.map(\.role), ["share", "myCamera"], "the owner's camera is the one Edit mode can move")
        let guest = ShotBoxRules.boxes(shot: .shareAndCamera(personID: 7, corner: .bottomRight, widthFraction: 0.25),
                                       sources: .init(people: [7], shareOn: true))
        XCTAssertEqual(guest.map(\.role), ["share", "sharer"])
        XCTAssertEqual(guest.map(\.sources), [["share"], ["person(7)"]])
    }

    // MARK: Nobody sharing is Me, for a cast corner camera too

    func testACastShareSceneWithNothingSharedIsMe() {
        let s = Shot.shareAndCamera(personID: 7, corner: .bottomRight, widthFraction: 0.25)
        XCTAssertEqual(DirectorRules.layout(for: s, sources: .init(people: [7], ownerCameraOn: true)), [ProgramCell(source: .stage, rect: full)])
    }

    // MARK: One id <-> design mapping: the ones that used to disagree

    func testShareAndSideBySideAreLiveAndTheSameShotLikeEveryOtherScene() {
        let share = Shot.shareAndCamera(personID: 3, corner: .topLeft, widthFraction: 0.3)
        XCTAssertTrue(ShotLibrary.isLive(ShotBuiltIns.shareCameraID, live: share), "Share + camera card was never lit")
        XCTAssertTrue(ShotLibrary.isLive(ShotBuiltIns.activeSpeakerID, live: .onePerson(3)))
        XCTAssertTrue(ShotLibrary.isLive(ShotBuiltIns.sideBySideID, live: .sideBySide(1, 2)))
        XCTAssertTrue(ShotTileRules.sameShot(.sideBySide(1, 2), .sideBySide(2, 1)))
        XCTAssertFalse(ShotTileRules.sameShot(.sideBySide(1, 2), .sideBySide(1, 3)))
        XCTAssertTrue(ShotTileRules.sameShot(share, .shareAndCamera(personID: 3, corner: .bottomRight, widthFraction: 0.25)), "the corner is not who")
        XCTAssertFalse(ShotTileRules.sameShot(share, .shareAndCamera(personID: 4, corner: .topLeft, widthFraction: 0.3)))
        XCTAssertFalse(ShotTileRules.sameShot(.onePerson(3), .activeSpeaker))
        // An edited copy is the scene it replaces, uncast or cast.
        let lib = edited(ShotBuiltIns.shareCameraID) { $0.name = "Mine" }
        XCTAssertTrue(ShotTileRules.sameShot(.design(lib.design(ShotBuiltIns.shareCameraID)!), .shareAndCamera(personID: nil, corner: .bottomRight, widthFraction: 0.25)))
    }

    func testThePanelsPersonTilesAreTheLibrarysEditedScene() {
        var lib = edited(ShotBuiltIns.shareCameraID) { d in
            d.boxes[1].rect = UnitRect(x: 0.02, y: 0.02, w: 0.2, h: 0.2)
        }
        let tiles = ShotTileRules.tiles(others: [PanelPerson(id: 10, name: "Ana")], owner: PanelPerson(id: SpeakerDwell.owner, name: "Me"),
                                        share: .init(sharerID: 10), recentSpeakers: [], live: .myStage,
                                        corner: DirectorRules.defaultCorner, widthFraction: DirectorRules.defaultWidthFraction, library: lib)
        let ana = tiles.first { $0.id == "share-10" }!
        XCTAssertEqual(ana.shot.design, lib.design(ShotBuiltIns.shareCameraID), "Share + Ana is the edited scene")
        XCTAssertEqual(ana.shot.cast, ShotCast(sharer: 10))
        lib.reset(ShotBuiltIns.shareCameraID)
        let plain = ShotTileRules.tiles(others: [PanelPerson(id: 10, name: "Ana")], owner: PanelPerson(id: SpeakerDwell.owner, name: "Me"),
                                        share: .init(sharerID: 10), recentSpeakers: [], live: .myStage,
                                        corner: .topLeft, widthFraction: 0.3, library: lib)
        XCTAssertEqual(plain.first { $0.id == "share-10" }?.shot, .shareAndCamera(personID: 10, corner: .topLeft, widthFraction: 0.3),
                       "a corner chosen from the menu applies")
    }

    // MARK: The bugs the split caused

    func testAnEditedShareScenePutsOverlayRegionsOnTheRecording() {
        // An edited Active speaker with a chat box: One person (the same scene, cast) records the chat region too.
        let lib = edited(ShotBuiltIns.activeSpeakerID) { d in
            d.boxes[0].rect = UnitRect(x: 0, y: 0, w: 0.7, h: 1)
            d.boxes.append(ShotBox(role: .chat, rect: UnitRect(x: 0.7, y: 0, w: 0.3, h: 0.5)))
        }
        let one = Shot(lib.design(ShotBuiltIns.activeSpeakerID)!, cast: ShotCast(activeSpeaker: 3))
        let s = DirectorSources(people: [3], chatOn: true)
        let result = ShotBoxRules.result(shot: one, sources: s)
        XCTAssertEqual(result.chatRegion, CGRect(x: 1344, y: 0, width: 576, height: 540))
        XCTAssertEqual(result.boxes.first?.sources, ["person(3)"])
    }

    func testAnEditedShareSceneCutsAwayWhenTheShareEnds() {
        // It used to cut away only for the unedited legacy shot.
        let lib = edited(ShotBuiltIns.shareCameraID) { $0.boxes[1].rect = UnitRect(x: 0.05, y: 0.05, w: 0.2, h: 0.2) }
        var d = ProgramDirector()
        _ = d.handle(.libraryChanged(lib))
        _ = d.handle(.programStarted)
        _ = d.handle(.sessionChanged(meetingLive: true))
        _ = d.handle(.cutRequested(.refine(.design(lib.design(ShotBuiltIns.shareCameraID)!)), now: 1))
        let cut = d.handle(.shareEnded(otherPeople: 2, now: 2))
        XCTAssertEqual(cut?.shot.design.id, ShotBuiltIns.activeSpeakerID)
        XCTAssertEqual(cut?.reason, ShareEndRules.timelineReason)
    }

    func testShareEndedCutsToTheLibrarysCopyOfActiveSpeaker() {
        let lib = edited(ShotBuiltIns.activeSpeakerID) { $0.name = "Speaker, mine" }
        var d = ProgramDirector()
        _ = d.handle(.libraryChanged(lib))
        _ = d.handle(.programStarted)
        _ = d.handle(.sessionChanged(meetingLive: true))
        _ = d.handle(.cutRequested(.refine(.shareAndCamera(personID: nil, corner: .bottomRight, widthFraction: 0.25)), now: 1))
        XCTAssertEqual(d.handle(.shareEnded(otherPeople: 2, now: 2))?.shot.design.name, "Speaker, mine")
    }

    func testTheSwitcherRecognisesAnEditedShareSceneAsAShare() {
        let lib = edited(ShotBuiltIns.shareCameraID) { $0.name = "Mine" }
        let live = Shot.design(lib.design(ShotBuiltIns.shareCameraID)!)
        // A new sharer's shot is not lined up over a share already on air; Next that needs a share clears when it ends.
        let state = SwitcherRules.observeShare(sharer: 10, name: "Ana", shot: .shareAndCamera(personID: 10, corner: .bottomRight, widthFraction: 0.25),
                                               in: SwitcherState(), live: live, now: 0)
        XCTAssertNil(state.next)
        XCTAssertEqual(SwitcherRules.lostSource(live, state: SwitcherState(), others: [], shareExists: false), "The share ended \u{00B7} Next cleared")
    }

    func testTheOnAirOnePersonFollowsTheEditsOfTheSceneItCameFrom() {
        // The arranger edits Active speaker while One person is on air: the edit is on the recording.
        let lib0 = ShotLibrary()
        let one = Shot.onePerson(3)
        let scene = MeetingArrangeRules.editedScene(session: .meeting, scenesOn: true, liveShot: one, startingSceneID: ShotBuiltIns.myStageID, library: lib0)
        XCTAssertEqual(scene?.id, ShotBuiltIns.activeSpeakerID)
        let box = scene!.boxes[0].id
        let lib1 = MeetingArrangeRules.library(lib0, afterMoving: box, to: UnitRect(x: 0.1, y: 0.1, w: 0.5, h: 0.5), inSceneID: ShotBuiltIns.activeSpeakerID)
        let after = StudioSwitchRules.shotAfterReplacing(live: one, in: lib1)
        XCTAssertEqual(after.cast, ShotCast(activeSpeaker: 3), "still that person")
        XCTAssertEqual(after.design.boxes[0].rect, UnitRect(x: 0.1, y: 0.1, w: 0.5, h: 0.5))
    }

    // MARK: The live shot after the library changes

    func testShotAfterReplacingKeepsCastAndCornerAndFallsBackToMe() {
        let share = Shot.shareAndCamera(personID: 4, corner: .topLeft, widthFraction: 0.3)
        XCTAssertEqual(StudioSwitchRules.shotAfterReplacing(live: share, in: ShotLibrary()), share, "an unedited scene keeps the chosen corner")
        let lib = edited(ShotBuiltIns.shareCameraID) { $0.boxes[1].rect = UnitRect(x: 0.5, y: 0.5, w: 0.25, h: 0.25) }
        let next = StudioSwitchRules.shotAfterReplacing(live: share, in: lib)
        XCTAssertEqual(next.cast.sharer, 4)
        XCTAssertEqual(next.design.boxes[1].rect, UnitRect(x: 0.5, y: 0.5, w: 0.25, h: 0.25))
        let gone = ShotDesign(id: "custom-gone", name: "G", boxes: [ShotBox(role: .myCamera, rect: UnitRect(x: 0, y: 0, w: 1, h: 1))])
        XCTAssertEqual(StudioSwitchRules.shotAfterReplacing(live: .design(gone), in: ShotLibrary()), .myStage)
        // The edit undone: the live shot goes back to the built-in.
        XCTAssertEqual(StudioSwitchRules.shotAfterReplacing(live: next, in: ShotLibrary()).design, ShotBuiltIns.design(ShotBuiltIns.shareCameraID))
    }

    // MARK: Old values still read

    func testAShotRoundTripsAndTheStartingSceneIsItsDesign() throws {
        for shot in [Shot.myStage, .onePerson(4), .sideBySide(1, 2), .shareAndCamera(personID: 5, corner: .topRight, widthFraction: 0.2)] {
            XCTAssertEqual(try JSONDecoder().decode(Shot.self, from: JSONEncoder().encode(shot)), shot)
        }
        XCTAssertEqual(StartingScene.shot(ShotBuiltIns.shareCameraID, library: ShotLibrary()).design, ShotBuiltIns.design(ShotBuiltIns.shareCameraID))
    }
}
