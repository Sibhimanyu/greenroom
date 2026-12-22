import AVFoundation
import XCTest

// Spec: studio-recording R148.8, R148.12. Which meeting takes compose from their layers, and the line when one does not.
final class MeetingComposeRulesTests: XCTestCase {

    // MARK: Helpers

    private func box(_ role: String, _ sources: [String]) -> ProgramLayoutSnapshot.Box {
        .init(role: role, sources: sources, rect: LayerRect(x: 0, y: 0, width: 1920, height: 1080), radius: 0, border: false, fit: "fill", nameChip: false)
    }
    private func snap(_ boxes: [ProgramLayoutSnapshot.Box], arrangement: String? = nil, shape: String = "rounded",
                      look: String? = nil) -> ProgramLayoutSnapshot {
        ProgramLayoutSnapshot(shot: "Scene", cameraShape: shape, chatOn: false, reactionsOn: false, boxes: boxes, look: look,
                              cameraArrangement: arrangement)
    }
    /// Layouts ten seconds apart.
    private func timeline(_ s: ProgramLayoutSnapshot...) -> ProgramLayoutTimeline {
        ProgramLayoutTimeline(overlaysBurnedIn: false,
                              entries: s.enumerated().map { ProgramLayoutEntry(t: Double($0.offset) * 10, layout: $0.element) })
    }
    private func info(_ file: String, _ status: String = "ok", seconds: Double? = nil) -> LayerTrackInfo {
        LayerTrackInfo(file: file, codec: "hevc", status: status, seconds: seconds)
    }
    private func on(_ id: UInt32, _ t: Double, _ on: Bool = true) -> LayerEvent {
        var f: [String: LayerValue] = ["id": .number(Double(id)), "on": .bool(on)]
        if on { f["x"] = .number(0); f["y"] = .number(0); f["width"] = .number(1280); f["height"] = .number(720) }
        return LayerEvent(t: t, type: MeetingLayerEvents.person, fields: f)
    }
    private func shareOn(_ t: Double) -> LayerEvent {
        LayerEvent(t: t, type: MeetingLayerEvents.share, fields: ["on": .bool(true), "x": .number(0), "y": .number(0),
                                                                 "width": .number(1280), "height": .number(800)])
    }
    private func named(_ id: UInt32, _ name: String) -> LayerEvent {
        LayerEvent(t: 0, type: MeetingLayerEvents.personName, fields: ["id": .number(Double(id)), "name": .string(name)])
    }
    private func manifest(people: [PersonLayerTrack]? = nil, share: LayerTrackInfo? = nil, events: [LayerEvent] = [],
                          screen: String? = nil, camera: String? = "ok", camera2: String? = nil, missing: Set<String> = []) -> TakeLayerManifest {
        var doc = LayerDocument(take: "T.mp4", canvas: LayerSize(width: 1920, height: 1080), frameRate: 30, firstFramePTS: 0)
        if let screen { doc.tracks.screen = info("screen.mp4", screen) }
        if let camera { doc.tracks.camera = LayerTrackInfo(file: "camera.mov", codec: "hevc", alpha: true, status: camera) }
        if let camera2 { doc.tracks.camera2 = LayerTrackInfo(file: "camera2.mov", codec: "hevc", alpha: true, status: camera2) }
        doc.tracks.people = people
        doc.tracks.share = share
        doc.events = events
        return TakeLayerManifest(document: doc, fileExists: { !missing.contains($0) })
    }
    private func track(_ id: UInt32, _ name: String, _ status: String = "ok") -> PersonLayerTrack {
        PersonLayerTrack(id: id, name: name, info: info("person-\(id).mp4", status))
    }
    private func plan(_ m: TakeLayerManifest, _ t: ProgramLayoutTimeline) -> TakeComposePlan? {
        TakeComposeRules.decide(manifest: m, timeline: t).plan
    }
    private func line(_ m: TakeLayerManifest, _ t: ProgramLayoutTimeline) -> String? { TakeComposeRules.decide(manifest: m, timeline: t).line }

    // MARK: R148.8 people

    func testPeopleWithFilesComposeAndEveryOneIsOffered() {
        let m = manifest(people: [track(1, "Asha"), track(2, "Ben"), track(3, "Chitra")],
                         events: [on(1, 0), on(2, 0), on(3, 0), named(1, "Asha")])
        let p = plan(m, timeline(snap([box("activeSpeaker", ["person(1)"])]), snap([box("everyoneGrid", ["ownerCamera", "person(2)"])])))
        XCTAssertEqual(p?.meeting, true)
        XCTAssertEqual(p?.needs, [.camera1])
        XCTAssertEqual(p?.people.map(\.id), [1, 2, 3])   // 3 was never on air but can be put in a box later
        XCTAssertEqual(p?.people.map(\.onAir), [true, true, false])
    }

    func testAPersonNeverOnIsANameCardAndStopsNothing() {
        // Named, in a box, no file and no `on` event.
        let m = manifest(events: [named(7, "Dev")], camera: nil)
        let p = plan(m, timeline(snap([box("activeSpeaker", ["person(7)"])])))
        XCTAssertNotNil(p)
        XCTAssertEqual(p?.people, [])
        XCTAssertEqual(p?.needs, [])
    }

    func testAPersonOnAirWithAFailedMissingOrShortFileGoesToTheRecordingAndIsNamed() {
        let t = timeline(snap([box("activeSpeaker", ["person(1)"])]))
        let events = [named(1, "Asha"), on(1, 0)]
        let failed = "Asha's picture could not be saved for editing, so this take is edited from the recording."
        XCTAssertEqual(line(manifest(people: [track(1, "Asha", "failed")], events: events), t), failed)
        XCTAssertEqual(line(manifest(people: [track(1, "Asha")], events: events, missing: ["person-1.mp4"]), t), failed)
        XCTAssertEqual(line(manifest(people: [], events: events), t), failed)
        XCTAssertEqual(line(manifest(people: [track(1, "Asha", "short")], events: events), t),
                       "Asha's picture stops part way through this take, so it is edited from the recording.")
    }

    func testAFailedFileNeverOnAirDoesNotMatter() {
        // Ben is there but never drawn; Asha is drawn only while her picture is gone (her card).
        let m = manifest(people: [track(1, "Asha", "failed"), track(2, "Ben", "failed"), track(3, "Chitra")],
                         events: [on(1, 0), on(1, 5, false), on(2, 0), on(3, 0)])
        let p = plan(m, timeline(snap([box("activeSpeaker", ["person(3)"])]), snap([box("activeSpeaker", ["person(1)"])])))
        XCTAssertEqual(p?.people.map(\.id), [3])
    }

    func testTheShareFollowsTheSameRule() {
        let t = timeline(snap([box("share", ["share"])]))
        XCTAssertEqual(plan(manifest(share: info("share.mp4"), events: [shareOn(0)]), t)?.share?.onAir, true)
        XCTAssertEqual(line(manifest(share: info("share.mp4", "failed"), events: [shareOn(0)]), t),
                       "The shared screen could not be saved for editing, so this take is edited from the recording.")
        XCTAssertNotNil(plan(manifest(share: info("share.mp4", "failed"), events: [named(1, "A")]), t))   // never on
        let elsewhere = timeline(snap([box("activeSpeaker", ["person(9)"])]))
        XCTAssertNotNil(plan(manifest(share: info("share.mp4", "failed"), events: [shareOn(0)]), elsewhere))
    }

    // MARK: Old takes, two cameras, looks

    func testAnOldTakeWithOtherPeopleAnswersAsBefore() {
        let t = timeline(snap([box("activeSpeaker", ["person(1)"])]))
        XCTAssertEqual(line(manifest(), t), TakeComposeRules.otherPeopleLine)
        XCTAssertEqual(line(manifest(), timeline(snap([box("share", ["share"])]))), TakeComposeRules.otherPeopleLine)
        XCTAssertEqual(line(TakeLayerManifest(document: nil, fileExists: { _ in true }), t), TakeComposeRules.noLayersLine)
        XCTAssertFalse(plan(manifest(), timeline(snap([box("mainCamera", ["camera1"])])))!.meeting)
    }

    func testMyCameraWithTwoCamerasComposesOnlyWhenTheArrangementWasRecorded() {
        let mine = box("myCamera", ["ownerCamera"])
        XCTAssertEqual(line(manifest(camera2: "ok"), timeline(snap([mine]))), TakeComposeRules.otherPeopleLine)
        let p = plan(manifest(camera2: "ok"), timeline(snap([mine], arrangement: "sideBySide", shape: "cutout")))
        XCTAssertEqual(p?.needs, [.camera1, .camera2])
        XCTAssertEqual(p?.movable, [.camera1])
        XCTAssertEqual(p?.layerPieces, [.camera1])   // Camera 2 is inside the camera picture: no box of its own
        XCTAssertEqual(p?.maskedCameras, [.camera1, .camera2])
        XCTAssertEqual(line(manifest(camera2: "failed"), timeline(snap([mine], arrangement: "corner"))),
                       "Camera 2 could not be saved for editing, so this take is edited from the recording.")
    }

    func testMeKeepsItsBlurInAMeeting() {
        let t = timeline(snap([box("myScreen", ["stage"])], look: "Blur"))
        XCTAssertEqual(plan(manifest(events: [named(1, "A")]), t)?.maskedCameras, [.camera1])
        XCTAssertEqual(plan(manifest(), t)?.maskedCameras, [])   // as before for a take with no meeting layers
    }

    // MARK: Decoding

    func testAFrameShowingTwoOfTenPeopleAsksForOnlyThoseTracks() {
        let ids = (1...10).map { UInt32($0) }
        let m = manifest(people: ids.map { track($0, "P\($0)") }, share: info("share.mp4"),
                         events: ids.map { on($0, 0) } + [shareOn(0)])
        var doc = LayerDocument(take: "T.mp4", canvas: LayerSize(width: 1920, height: 1080), frameRate: 30, firstFramePTS: 0)
        doc.events = ids.map { on($0, 0) } + [shareOn(0), on(2, 25, false)]
        let t = timeline(snap([box("activeSpeaker", ["person(2)"]), box("secondSpeaker", ["person(5)"])]),
                         snap([box("activeSpeaker", ["person(9)"])]),
                         snap([box("share", ["share"]), box("secondSpeaker", ["person(2)"])]))
        guard let p = plan(m, t) else { return XCTFail() }
        let source = TakeComposeSource(take: URL(fileURLWithPath: "/tmp/T.mp4"), plan: p, timeline: t, document: doc, removed: TimelineEdits())
        XCTAssertEqual(source.files.count, 12)   // share + ten people, and your camera in case you are put in a box (R148.11)
        let tracks = TakeTrackIDs(ids: Dictionary(uniqueKeysWithValues: source.files.enumerated().map { ($1.key, CMPersistentTrackID($0 + 1)) }),
                                  source: source)
        let composer = TakeComposer(source: source, arrangement: TakeArrangement())
        func asked(_ from: Double, _ to: Double) -> Set<String> {
            let chosen = Set(composer.requiredTracks(tracks, from: from, to: to))
            return Set(tracks.ids.filter { chosen.contains($0.value) }.keys)
        }
        XCTAssertEqual(asked(1, 5), ["person.2", "person.5"])
        XCTAssertEqual(asked(11, 15), ["person.9"])
        XCTAssertEqual(asked(21, 24), ["share", "person.2"])
        XCTAssertEqual(asked(26, 29), ["share"])   // gone: their card, nothing to decode
        XCTAssertEqual(asked(5, 15), ["person.2", "person.5", "person.9"])
    }

    // MARK: A short file that has all the take needs (R148.8)

    /// People's files are stopped on purpose when the Mac is busy: one that reaches the end of its last stretch on air composes.
    func testAShortFileThatCoversEveryStretchOnAirIsUsable() {
        func m(_ seconds: Double, events: [LayerEvent]) -> TakeLayerManifest {
            var doc = LayerDocument(take: "T.mp4", canvas: LayerSize(width: 1920, height: 1080), frameRate: 30, firstFramePTS: 0)
            doc.tracks.camera = info("camera.mov", seconds: 60)
            doc.tracks.people = [PersonLayerTrack(id: 1, name: "Asha", info: info("person-1.mp4", "short", seconds: seconds)),
                                 PersonLayerTrack(id: 2, name: "Ben", info: info("person-2.mp4", seconds: 60))]
            doc.events = [named(1, "Asha"), on(1, 0), on(2, 0)] + events
            return TakeLayerManifest(document: doc, fileExists: { _ in true })
        }
        // Asha is on air from 0 to 10, then Ben to the end.
        let t = timeline(snap([box("activeSpeaker", ["person(1)"])]), snap([box("activeSpeaker", ["person(2)"])]))
        let p = plan(m(9.6, events: []), t)
        XCTAssertEqual(p?.people.first?.onAir, true, "within half a second of 10")
        XCTAssertEqual(p?.people.first?.until, 10, "held over the fraction it lacks, and a name card after it")
        XCTAssertEqual(plan(m(30, events: []), t)?.people.first?.until, 30, "what it has past its time on air is still offered")
        XCTAssertNotNil(line(m(9, events: []), t), "a second short of its time on air")
        // On air to the end of the take: the file must reach it.
        let whole = timeline(snap([box("activeSpeaker", ["person(1)"])]))
        XCTAssertNil(line(m(59.8, events: []), whole))
        XCTAssertNotNil(line(m(30, events: []), whole))
        // The person left at 20: only that much was on air.
        XCTAssertNil(line(m(20, events: [on(1, 20, false)]), whole))
    }

    func testAShortShareThatCoversItsTimeOnAirIsUsable() {
        let t = timeline(snap([box("share", ["share"])]), snap([box("activeSpeaker", ["person(9)"])]))
        XCTAssertNil(line(manifest(share: info("share.mp4", "short", seconds: 9.8), events: [shareOn(0)]), t))
        XCTAssertNotNil(line(manifest(share: info("share.mp4", "short", seconds: 8), events: [shareOn(0)]), t))
    }
}
