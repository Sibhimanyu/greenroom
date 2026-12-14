import XCTest

// Spec: studio-recording R64.1, R64.3. The take records the boxes the program draws for EVERY shot, built-in or designed.
final class ShotBoxRulesTests: XCTestCase {
    private func src(people: [UInt32] = [], cam: Bool = true, screen: Bool = false, share: Bool = false, speaker: UInt32? = nil,
                     sharer: UInt32? = nil) -> DirectorSources {
        DirectorSources(people: people, ownerCameraOn: cam, ownerScreenOn: screen, shareOn: share, speaker: speaker, recent: people, sharer: sharer)
    }

    private var scenarios: [(String, Shot, DirectorSources)] {
        let corner = Shot.shareAndCamera(personID: nil, corner: .topLeft, widthFraction: 0.3)
        return [
            ("me", .myStage, src()),
            ("me no camera", .myStage, src(cam: false)),
            ("active speaker guest", .activeSpeaker, src(people: [7, 9], speaker: 9)),
            ("active speaker owner", .activeSpeaker, src(speaker: SpeakerDwell.owner)),
            ("active speaker nobody", .activeSpeaker, src(cam: false)),
            ("one person", .onePerson(7), src(people: [7])),
            ("side by side", .sideBySide(7, 9), src(people: [7, 9])),
            ("everyone 1", .everyone, src()),
            ("everyone 3", .everyone, src(people: [7, 9])),
            ("everyone 7", .everyone, src(people: [1, 2, 3, 4, 5, 6])),
            ("everyone empty", .everyone, src(cam: false)),
            ("share+cam own screen", corner, src(screen: true)),
            ("share+cam zoom share", corner, src(share: true, sharer: 7)),
            ("share+cam guest camera", .shareAndCamera(personID: 7, corner: .bottomRight, widthFraction: 0.25), src(people: [7], share: true)),
            ("share only", corner, src(cam: false, screen: true)),
            ("share+cam nobody sharing (Me)", corner, src()),
        ]
    }

    func testEveryBuiltInRecordsTheCellsTheProgramDraws() {
        for (name, shot, sources) in scenarios {
            let boxes = ShotBoxRules.boxes(shot: shot, sources: sources)
            XCTAssertFalse(boxes.isEmpty, name)
            XCTAssertEqual(ShotBoxRules.cells(of: boxes), DirectorRules.layout(for: shot, sources: sources), name)
        }
    }

    func testADesignedShotRecordsWhatTheProgramDraws() {
        let design = ShotDesign(name: "d", boxes: [ShotBox(role: .share, rect: UnitRect(x: 0, y: 0, w: 1, h: 1)),
                                                   ShotBox(role: .myCamera, rect: UnitRect(x: 0.7, y: 0.7, w: 0.25, h: 0.25)),
                                                   ShotBox(role: .chat, rect: UnitRect(x: 0, y: 0, w: 0.2, h: 0.3))])
        let sources = DirectorSources(people: [], ownerCameraOn: true, ownerScreenOn: true, chatOn: true)
        let r = ShotBoxRules.result(shot: .design(design), sources: sources)
        XCTAssertEqual(ShotBoxRules.cells(of: r.boxes), DirectorRules.layout(for: .design(design), sources: sources))
        XCTAssertEqual(r.chatRegion, ShotDesignRules.overlayRegions(.design(design), sources).chat)
    }

    func testShareAndCameraKeepsItsCornerAndWidth() {
        let shot = Shot.shareAndCamera(personID: nil, corner: .topLeft, widthFraction: 0.3)
        let boxes = ShotBoxRules.boxes(shot: shot, sources: src(screen: true))
        XCTAssertEqual(boxes.map(\.role), ["share", "myCamera"])
        XCTAssertEqual(boxes.map(\.sources), [["ownerScreen"], ["ownerCamera"]])
        let r = DirectorRules.cornerCameraRect(corner: .topLeft, widthFraction: 0.3)
        XCTAssertEqual(boxes[1].rect, LayerRect(r))
        XCTAssertTrue(boxes[1].border)
    }

    // Spec: studio-recording R71.2: a legacy corner box records the standard radius as a 0...1 fraction (it was 14, which clamped
    // to a pill when the take was edited from its layers), and the legacy corner is the one corner camera place.
    func testTheLegacyCornerBoxRecordsTheStandardRadiusFraction() {
        let shot = Shot.shareAndCamera(personID: nil, corner: .bottomRight, widthFraction: 0.25)
        let corner = ShotBoxRules.boxes(shot: shot, sources: src(screen: true))[1]
        XCTAssertEqual(corner.radius, ShotStandard.radius)
        XCTAssertTrue(corner.border)
        XCTAssertLessThanOrEqual(corner.radius, 1)
        let r = DirectorRules.cornerCameraRect(corner: .bottomRight, widthFraction: 0.25)
        let u = PictureLook.cornerCamera, p = DirectorRules.programSize
        XCTAssertEqual(r.minX / p.width, u.x, accuracy: 1e-9)
        XCTAssertEqual(r.minY / p.height, u.y, accuracy: 1e-9)
    }

    func testRolesAndSourcesOfTheOtherBuiltIns() {
        XCTAssertEqual(ShotBoxRules.boxes(shot: .myStage, sources: src()).map(\.role), ["myScreen"])
        XCTAssertEqual(ShotBoxRules.boxes(shot: .activeSpeaker, sources: src(people: [7], speaker: 7)).map(\.sources), [["person(7)"]])
        XCTAssertEqual(ShotBoxRules.boxes(shot: .sideBySide(7, 9), sources: src(people: [7, 9])).map(\.role), ["activeSpeaker", "secondSpeaker"])
        let everyone = ShotBoxRules.boxes(shot: .everyone, sources: src(people: [7]))
        XCTAssertEqual(everyone.map(\.role), ["everyoneGrid"])
        XCTAssertEqual(everyone[0].sources, ["ownerCamera", "person(7)"])
        // A Zoom share is a picture that is only in the recording.
        XCTAssertEqual(ShotBoxRules.boxes(shot: .shareAndCamera(personID: nil, corner: .bottomRight, widthFraction: 0.25),
                                          sources: src(share: true, sharer: 7)).first?.sources, ["share"])
    }

    // R60.8: nobody sharing, no camera: the Me picture, never an empty scene.
    func testTheFallbacksToMeAreRecordedAsMe() {
        let corner = Shot.shareAndCamera(personID: nil, corner: .bottomRight, widthFraction: 0.25)
        for (shot, s) in [(corner, src()), (Shot.everyone, src(cam: false))] {
            let boxes = ShotBoxRules.boxes(shot: shot, sources: s)
            XCTAssertEqual(boxes.map(\.role), ["myScreen"])
            XCTAssertEqual(boxes.map(\.sources), [["stage"]])
            XCTAssertEqual(boxes[0].rect, LayerRect(CGRect(origin: .zero, size: DirectorRules.programSize)))
        }
    }

    func testABuiltInOnlyTakeComposesAndKeepsWhatWasOnAir() {
        func snap(_ shot: Shot, _ s: DirectorSources) -> ProgramLayoutSnapshot {
            ProgramLayoutSnapshot(shot: shot.label, cameraShape: "rounded", chatOn: false, reactionsOn: false,
                                  boxes: ShotBoxRules.boxes(shot: shot, sources: s))
        }
        var doc = LayerDocument(take: "T.mp4", canvas: LayerSize(width: 1920, height: 1080), frameRate: 30, firstFramePTS: 0)
        doc.tracks.screen = LayerTrackInfo(file: "screen.mp4", codec: "hevc", status: "ok")
        doc.tracks.camera = LayerTrackInfo(file: "camera.mov", codec: "hevcWithAlpha", alpha: true, status: "ok")
        let manifest = TakeLayerManifest(document: doc, fileExists: { _ in true })
        let corner = Shot.shareAndCamera(personID: nil, corner: .bottomRight, widthFraction: 0.25)
        let timeline = ProgramLayoutTimeline(entries: [
            ProgramLayoutEntry(t: 0, layout: snap(.myStage, src())),
            ProgramLayoutEntry(t: 5, layout: snap(corner, src(screen: true)))])
        let plan = TakeComposeRules.decide(manifest: manifest, timeline: timeline).plan
        XCTAssertEqual(plan?.needs, [.screen, .camera1])
        XCTAssertEqual(plan?.movable, [.camera1])
        // A guest on air is still only in the recording, not "your camera".
        let guest = ProgramLayoutTimeline(entries: [ProgramLayoutEntry(t: 0, layout: snap(.activeSpeaker, src(people: [7], speaker: 7)))])
        XCTAssertEqual(TakeComposeRules.decide(manifest: manifest, timeline: guest), .flatOnly(TakeComposeRules.otherPeopleLine))
    }

    // Old files: snapshots written before built-in shots had boxes decode, and are not composed as "Me".
    func testAnOldBuiltInSnapshotWithNoBoxesIsFlatOnlyWithAnHonestLine() throws {
        let json = #"{"shot":"Active speaker","cameraShape":"rounded","chatOn":false,"reactionsOn":false,"boxes":[]}"#
        let old = try JSONDecoder().decode(ProgramLayoutSnapshot.self, from: Data(json.utf8))
        var doc = LayerDocument(take: "T.mp4", canvas: LayerSize(width: 1920, height: 1080), frameRate: 30, firstFramePTS: 0)
        doc.tracks.camera = LayerTrackInfo(file: "camera.mov", codec: "hevcWithAlpha", alpha: true, status: "ok")
        let manifest = TakeLayerManifest(document: doc, fileExists: { _ in true })
        let a = TakeComposeRules.decide(manifest: manifest, timeline: ProgramLayoutTimeline(entries: [ProgramLayoutEntry(t: 0, layout: old)]))
        XCTAssertEqual(a, .flatOnly(TakeComposeRules.noBoxesLine))
        XCTAssertNotEqual(TakeComposeRules.noBoxesLine, TakeComposeRules.noLayersLine, "the layers were saved; the line must not say they were not")
    }
}
