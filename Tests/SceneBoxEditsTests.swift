import XCTest

// Spec: studio-recording R148.10, R148.11. The boxes of a scene as things a person changes: which is which, every change and
// scope, what is saved and read back, and the layout the take then draws.
final class SceneBoxEditsTests: XCTestCase {

    // MARK: Helpers

    private func box(_ role: String, _ sources: [String], _ x: Double = 0, _ y: Double = 0, _ w: Double = 1920,
                     _ h: Double = 1080, cast: UInt32? = nil) -> ProgramLayoutSnapshot.Box {
        .init(role: role, sources: sources, rect: LayerRect(x: x, y: y, width: w, height: h), radius: 0, border: false,
              fit: "fill", nameChip: false, cast: cast)
    }
    private func snap(_ boxes: [ProgramLayoutSnapshot.Box]) -> ProgramLayoutSnapshot {
        ProgramLayoutSnapshot(shot: "Scene", cameraShape: "rounded", chatOn: false, reactionsOn: false, boxes: boxes)
    }
    private var meetingScene: ProgramLayoutSnapshot {
        snap([box("share", ["share"]),
              box("activeSpeaker", ["person(1)"], 40, 700, 480, 270),
              box("secondSpeaker", ["person(2)"], 600, 700, 480, 270),
              box("myCamera", ["ownerCamera"], 1400, 700, 480, 270)])
    }
    private func arrangement(_ set: LayerEditSet) -> TakeArrangement {
        var a = TakeArrangement()
        a.edits = set
        return a
    }
    private func resolve(_ set: LayerEditSet, at t: Double, base: ProgramLayoutSnapshot? = nil) -> TakeEditFrame {
        TakeEditRules.resolve(base ?? meetingScene, arrangement: arrangement(set), at: t)
    }
    private func sources(_ box: SceneBox, _ frame: TakeEditFrame) -> [String]? {
        frame.layout.boxes.first { SceneBox.of($0) == box }?.sources
    }
    private func rect(_ box: SceneBox, _ frame: TakeEditFrame) -> LayerRect? {
        frame.layout.boxes.first { SceneBox.of($0) == box }?.rect
    }
    private let corner = NormRect(x: 0, y: 0, width: 0.25, height: 0.25)

    // MARK: Which box is which

    func testABoxIsNamedByItsRole() {
        XCTAssertEqual(meetingScene.boxes.map(SceneBox.of), [.screen, .activeSpeaker, .secondSpeaker, .camera1])
        XCTAssertEqual(SceneBox.of(box("share", ["ownerScreen"])), .screen, "your screen and a shared one are one box")
        XCTAssertEqual(SceneBox.of(box("everyoneGrid", ["ownerCamera", "person(2)"])), .everyone)
        XCTAssertEqual(SceneBox.of(box("sharer", ["person(3)"])), .sharer)
        XCTAssertEqual(SceneBox.of(box("activeSpeaker", ["person(3)"], cast: 3)), .person(3))
        XCTAssertNil(SceneBox.of(box("chat", ["stage"])))
        XCTAssertNil(SceneBox.of(box("myScreen", ["stage"])))
    }

    func testAShotFixedOnOnePersonRecordsIt() {
        let s = DirectorSources(people: [1, 2], ownerCameraOn: true, shareOn: false, speaker: 1, recent: [2], everyone: [1, 2])
        XCTAssertEqual(ShotBoxRules.boxes(shot: .onePerson(2), sources: s).map(\.cast), [2])
        XCTAssertEqual(ShotBoxRules.boxes(shot: .activeSpeaker, sources: s).map(\.cast), [nil])
    }

    func testEveryBoxWordReadsBack() {
        for b: SceneBox in [.screen, .camera1, .camera2, .activeSpeaker, .secondSpeaker, .everyone, .sharer, .person(42)] {
            XCTAssertEqual(SceneBox(word: b.word), b)
        }
        XCTAssertEqual(SceneBox.camera1.word, "camera1")
        XCTAssertEqual(SceneBox.screen.word, "screen")
        XCTAssertNil(SceneBox(word: "thirdSpeaker"))
    }

    // MARK: Moving

    func testEveryBoxMovesAndTheOthersStay() {
        for target: SceneBox in [.screen, .activeSpeaker, .secondSpeaker, .camera1] {
            for scope in CameraMoveScope.allCases {
                let set = CameraChanges.moving(target, to: corner, at: 5, scope: scope, from: corner, in: LayerEditSet(), takeEnd: 20).set
                XCTAssertEqual(rect(target, resolve(set, at: 6)), LayerRect(x: 0, y: 0, width: 480, height: 270), "\(target)")
                XCTAssertEqual(rect(target, resolve(set, at: 1)) != rect(target, resolve(set, at: 6)), scope == .fromHere, "\(target)")
                for other in meetingScene.boxes where SceneBox.of(other) != target {
                    XCTAssertEqual(rect(SceneBox.of(other)!, resolve(set, at: 6)), other.rect)
                }
            }
        }
    }

    func testAMoveOfARoleIsASavedKindOfItsOwn() {
        let speaker = CameraChanges.moving(.activeSpeaker, to: corner, at: 5, scope: .fromHere, from: corner, in: LayerEditSet(), takeEnd: 20).set
        XCTAssertEqual(speaker.edits.map(\.kind), [.boxPlacement])
        XCTAssertEqual(speaker.edits.first?.piece, "activeSpeaker")
        // The layers that had words before write them exactly as before.
        let mine = CameraChanges.moving(.camera1, to: corner, at: 5, scope: .fromHere, from: corner, in: LayerEditSet(), takeEnd: 20).set
        XCTAssertEqual(mine.edits.map(\.kind), [.cameraPlacement])
        XCTAssertNil(mine.edits.first?.piece)
        let screen = CameraChanges.moving(.screen, to: corner, at: 5, scope: .fromHere, from: corner, in: LayerEditSet(), takeEnd: 20).set
        XCTAssertEqual(screen.edits.first.map { [$0.kind.rawValue, $0.piece ?? ""] }, ["cameraPlacement", "screen"])
    }

    /// A box keeps the cut it had: moving a full-bleed speaker does not round it.
    func testAMovedBoxKeepsItsLook() {
        let base = snap([box("activeSpeaker", ["person(1)"])])
        let set = CameraChanges.moving(.activeSpeaker, to: corner, at: 0, scope: .wholeTake, from: corner, in: LayerEditSet(), takeEnd: 20).set
        XCTAssertEqual(resolve(set, at: 1, base: base).layout.boxes[0].shape, "rectangle")
        XCTAssertNil(resolve(LayerEditSet(), at: 1, base: base).layout.boxes[0].shape, "untouched: as recorded")
    }

    func testARoleBoxStacksAndTakesAShape() {
        var set = CameraChanges.styling(.screen, stack: 10, rect: NormRect(x: 0, y: 0, width: 1, height: 1), at: 0, scope: .wholeTake,
                                        from: corner, in: LayerEditSet(), takeEnd: 20).set
        set = CameraChanges.styling(.activeSpeaker, shape: "circle", rect: corner, at: 0, scope: .wholeTake, from: corner,
                                    in: set, takeEnd: 20).set
        let out = resolve(set, at: 1).layout.boxes
        XCTAssertEqual(out.last.flatMap(SceneBox.of), .screen)
        XCTAssertEqual(out.first { SceneBox.of($0) == .activeSpeaker }?.shape, "circle")
        XCTAssertEqual(LayerEditRules.allowedShapes(.activeSpeaker, plan: nil), [.rectangle, .rounded, .circle])
    }

    // MARK: Hide

    func testHideTakesOneBoxAway() {
        for scope in CameraMoveScope.allCases {
            let set = SceneBoxEdits.hide(true, .secondSpeaker, at: 5, scope: scope, set: LayerEditSet(), takeEnd: 20).set
            XCTAssertNil(sources(.secondSpeaker, resolve(set, at: 6)))
            XCTAssertNotNil(sources(.activeSpeaker, resolve(set, at: 6)))
            XCTAssertEqual(sources(.secondSpeaker, resolve(set, at: 1)) == nil, scope == .wholeTake)
            XCTAssertTrue(resolve(set, at: 6).hidBoxes)
            // Off again, from here on, or for the whole take.
            let off = SceneBoxEdits.hide(false, .secondSpeaker, at: 8, scope: scope, set: set, takeEnd: 20).set
            XCTAssertNotNil(sources(.secondSpeaker, resolve(off, at: 9)))
            XCTAssertEqual(sources(.secondSpeaker, resolve(off, at: 6)) == nil, scope == .fromHere)
        }
    }

    func testHidingTheOnlyBoxLeavesTheCanvasNotMe() {
        let base = snap([box("activeSpeaker", ["person(1)"])])
        let set = SceneBoxEdits.hide(true, .activeSpeaker, at: 0, scope: .wholeTake, set: LayerEditSet(), takeEnd: 20).set
        let frame = resolve(set, at: 1, base: base)
        let shot = TakeComposer.boxes(from: frame.layout, camera: true, screen: false, fallback: !frame.hidBoxes)
        XCTAssertEqual(shot.boxes.count, 0)
        XCTAssertFalse(shot.fellBackToStage)
    }

    func testHidingTheCameraStillMeansYou() {
        var set = LayerEditSet(edits: [.hideCamera(start: 0, end: 20)])
        set = SceneBoxEdits.show("you", in: .activeSpeaker, at: 0, scope: .wholeTake, set: set, takeEnd: 20).set
        let frame = resolve(set, at: 1)
        XCTAssertNil(sources(.camera1, frame))
        XCTAssertNil(sources(.activeSpeaker, frame), "you were put there, and you are hidden")
        XCTAssertEqual(sources(.secondSpeaker, frame), ["person(2)"])
    }

    // MARK: Show

    func testShowPutsSomeoneElseInABox() {
        for target: SceneBox in [.activeSpeaker, .secondSpeaker, .camera1] {
            let set = SceneBoxEdits.show("person.7", in: target, at: 5, scope: .fromHere, set: LayerEditSet(), takeEnd: 20).set
            XCTAssertEqual(sources(target, resolve(set, at: 6)), ["person(7)"], "\(target)")
            XCTAssertNotEqual(sources(target, resolve(set, at: 1)), ["person(7)"])
        }
        let you = SceneBoxEdits.show("you", in: .activeSpeaker, at: 5, scope: .wholeTake, set: LayerEditSet(), takeEnd: 20).set
        XCTAssertEqual(sources(.activeSpeaker, resolve(you, at: 1)), ["ownerCamera"])
        // The shared screen is not a box of one person.
        let screen = SceneBoxEdits.show("you", in: .screen, at: 0, scope: .wholeTake, set: LayerEditSet(), takeEnd: 20).set
        XCTAssertEqual(sources(.screen, resolve(screen, at: 1)), ["share"])
    }

    /// The box is what was chosen, not who is in it: a moved box with someone else in it is one box.
    func testMoveShowHideAndLeaveOutTogether() {
        let grid = snap([box("everyoneGrid", ["ownerCamera", "person(1)", "person(2)"], 0, 0, 1920, 700),
                         box("activeSpeaker", ["person(1)"], 40, 750, 480, 270),
                         box("myCamera", ["ownerCamera"], 1400, 750, 480, 270)])
        var set = CameraChanges.moving(.camera1, to: corner, at: 0, scope: .wholeTake, from: corner, in: LayerEditSet(), takeEnd: 20).set
        set = SceneBoxEdits.show("person.2", in: .camera1, at: 0, scope: .wholeTake, set: set, takeEnd: 20).set
        set = SceneBoxEdits.hide(true, .activeSpeaker, at: 0, scope: .wholeTake, set: set, takeEnd: 20).set
        set = SceneBoxEdits.leaveOut(["person.1", "you"], at: 0, scope: .wholeTake, set: set, takeEnd: 20).set
        let frame = resolve(set, at: 1, base: grid)
        XCTAssertEqual(sources(.everyone, frame), ["person(2)"])
        XCTAssertEqual(sources(.camera1, frame), ["person(2)"])
        XCTAssertEqual(rect(.camera1, frame), LayerRect(x: 0, y: 0, width: 480, height: 270))
        XCTAssertNil(sources(.activeSpeaker, frame))
    }

    // MARK: Leave out

    func testLeavingEveryoneOutKeepsAtLeastOne() {
        let grid = snap([box("everyoneGrid", ["person(1)", "person(2)"])])
        let set = SceneBoxEdits.leaveOut(["person.1", "person.2"], at: 0, scope: .wholeTake, set: LayerEditSet(), takeEnd: 20).set
        XCTAssertEqual(sources(.everyone, resolve(set, at: 1, base: grid)), ["person(1)", "person(2)"])
        let rows = SceneBoxWords.everyoneRows(recorded: ["person(1)", "person(2)"], left: ["person.1"], names: [1: "Asha", 2: "Ben"])
        XCTAssertEqual(rows.map(\.shown), [false, true])
        XCTAssertEqual(rows.map(\.locked), [false, true])
        // Everyone ticked again: nothing is left of it.
        let back = SceneBoxEdits.leaveOut([], at: 0, scope: .wholeTake, set: set, takeEnd: 20).set
        XCTAssertTrue(back.isEmpty)
    }

    // MARK: Scopes

    func testFromHereLastsUntilTheNextChange() {
        var set = SceneBoxEdits.show("person.2", in: .activeSpeaker, at: 10, scope: .fromHere, set: LayerEditSet(), takeEnd: 30).set
        set = SceneBoxEdits.show("person.3", in: .activeSpeaker, at: 5, scope: .fromHere, set: set, takeEnd: 30).set
        XCTAssertEqual([7, 12].map { SceneBoxEdits.current(.showInBox, .activeSpeaker, at: $0, in: set)?.show }, ["person.3", "person.2"])
        // Back to as recorded in the middle: the change begun earlier stops there, the later one stays.
        set = SceneBoxEdits.show(nil, in: .activeSpeaker, at: 7, scope: .fromHere, set: set, takeEnd: 30).set
        XCTAssertEqual([6, 8, 12].map { SceneBoxEdits.current(.showInBox, .activeSpeaker, at: $0, in: set)?.show },
                       ["person.3", nil, "person.2"])
        // The whole take replaces them all.
        set = SceneBoxEdits.show("you", in: .activeSpeaker, at: 20, scope: .wholeTake, set: set, takeEnd: 30).set
        XCTAssertEqual(set.edits.count, 1)
        XCTAssertEqual(set.edits.first?.start, 0)
        XCTAssertEqual(set.edits.first?.end, 30)
        // Nothing to take off: nothing changes (so there is nothing to undo).
        XCTAssertEqual(SceneBoxEdits.hide(false, .everyone, at: 3, scope: .fromHere, set: set, takeEnd: 30).set, set)
    }

    /// Undo is the older value of the list: every change makes a new one and leaves the older one as it was.
    func testEveryChangeCanBeUndoneByTheOlderList() {
        let before = SceneBoxEdits.hide(true, .activeSpeaker, at: 2, scope: .fromHere, set: LayerEditSet(), takeEnd: 30).set
        var history = [LayerEditSet(), before]
        history.append(SceneBoxEdits.show("person.2", in: .secondSpeaker, at: 4, scope: .fromHere, set: history.last!, takeEnd: 30).set)
        history.append(SceneBoxEdits.leaveOut(["you"], at: 6, scope: .wholeTake, set: history.last!, takeEnd: 30).set)
        XCTAssertEqual(history.map(\.edits.count), [0, 1, 2, 3])
        XCTAssertEqual(history[1], before)
        XCTAssertNotNil(sources(.activeSpeaker, resolve(history[0], at: 5)))
    }

    // MARK: Saved

    private func allKinds() -> LayerEditSet {
        var set = CameraChanges.moving(.everyone, to: corner, at: 1, scope: .fromHere, from: corner, in: LayerEditSet(), takeEnd: 30).set
        set = CameraChanges.moving(.person(9), to: corner, at: 2, scope: .fromHere, from: corner, in: set, takeEnd: 30).set
        set = SceneBoxEdits.hide(true, .screen, at: 3, scope: .fromHere, set: set, takeEnd: 30).set
        set = SceneBoxEdits.show("person.2", in: .camera1, at: 4, scope: .fromHere, set: set, takeEnd: 30).set
        set = SceneBoxEdits.leaveOut(["you", "person.3"], at: 5, scope: .fromHere, set: set, takeEnd: 30).set
        return set
    }

    func testTheEditFileRoundTrips() throws {
        var document = TakeEditDocument()
        document.arrangement.edits = allKinds()
        let data = try JSONEncoder().encode(document)
        let back = try XCTUnwrap(try? JSONDecoder().decode(TakeEditDocument.self, from: data))
        XCTAssertEqual(back.arrangement.edits, document.arrangement.edits)
        XCTAssertTrue(back.arrangement.edits.unknown.isEmpty)
    }

    /// A list from before this has none of the new fields and reads and writes as it did.
    func testAnOlderEditIsWrittenBackUnchanged() throws {
        let old = #"{"version":1,"edits":[{"id":"11111111-1111-1111-1111-111111111111","kind":"cameraPlacement","start":1,"end":9,"enabled":true,"keyframes":[{"t":1,"rect":{"x":0,"y":0,"width":0.5,"height":0.5}}],"ease":"easeInOut","piece":"screen","strength":0.6,"style":"blur"}]}"#
        let set = try JSONDecoder().decode(LayerEditSet.self, from: Data(old.utf8))
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let written = try JSONSerialization.jsonObject(with: encoder.encode(set)) as? NSDictionary
        XCTAssertEqual(written, try JSONSerialization.jsonObject(with: Data(old.utf8)) as? NSDictionary)
    }

    /// A word this version does not know is kept as written, never drawn as Camera 1.
    func testAWordFromALaterVersionIsKeptNotGuessed() throws {
        let later = #"{"version":1,"edits":[{"id":"11111111-1111-1111-1111-111111111111","kind":"boxPlacement","piece":"thirdSpeaker","start":0,"end":9},{"id":"22222222-2222-2222-2222-222222222222","kind":"cameraPlacement","piece":"camera9","start":0,"end":9},{"id":"33333333-3333-3333-3333-333333333333","kind":"showInBox","piece":"sharer","show":"guest.1","start":0,"end":9},{"id":"44444444-4444-4444-4444-444444444444","kind":"spotlightBox","start":0,"end":9}]}"#
        let set = try JSONDecoder().decode(LayerEditSet.self, from: Data(later.utf8))
        XCTAssertEqual(set.edits, [])
        XCTAssertEqual(set.unknown.count, 4)
    }

    /// What 1.17 does with these files: it decodes each edit or keeps it as written. Its list of kinds does not have the new
    /// ones, so every new edit is kept; a new word inside `cameraPlacement` would have been read as Camera 1.
    func testEveryNewChangeHasAKindAnOlderAppDoesNotKnow() {
        let older: Set<String> = ["cameraPlacement", "hideCamera", "blurRegion", "screenZoom", "followPerson"]
        for edit in allKinds().edits { XCTAssertFalse(older.contains(edit.kind.rawValue), edit.kind.rawValue) }
    }

    // MARK: Lists and words

    func testNamesAreToldApartAndOnlyPeopleWithAPictureAreOffered() {
        func track(_ id: UInt32, _ name: String, until: Double? = nil) -> TakeMeetingTrack {
            TakeMeetingTrack(id: id, name: name, file: "p\(id).mp4", startOffset: 0, status: .ok, until: until)
        }
        func on(_ id: UInt32, _ t: Double, _ on: Bool = true) -> LayerEvent {
            LayerEvent(t: t, type: MeetingLayerEvents.person, fields: ["id": .number(Double(id)), "on": .bool(on)])
        }
        let people = [track(1, "Priya"), track(2, "Priya"), track(3, "Arun", until: 4), track(4, "Meera")]
        let presence = MeetingPresence(events: [on(1, 0), on(2, 0), on(3, 0), on(4, 20)])
        let names = SceneBoxWords.names(people: people, presence: presence)
        XCTAssertEqual(names, [1: "Priya", 2: "Priya (2)", 3: "Arun", 4: "Meera"])
        var plan = TakeComposePlan(needs: [.camera1], entries: [], movable: [.camera1], maskedCameras: [])
        plan.meeting = true
        plan.people = people
        XCTAssertEqual(SceneBoxWords.showChoices(plan: plan, presence: presence, names: names, at: 2, current: nil).map(\.title),
                       ["As recorded", "You", "Arun", "Priya", "Priya (2)"])
        XCTAssertEqual(SceneBoxWords.showChoices(plan: plan, presence: presence, names: names, at: 10, current: "person.3").map(\.title),
                       ["As recorded", "You", "Priya", "Priya (2)", "Arun"], "the one chosen stays listed past their picture")
    }

    // R148.11: "You" only while your camera had a picture, as the take's scenes recorded it.
    func testYouAreOfferedOnlyWhileYourCameraHadAPicture() {
        let scene = LayerScene(shape: "", cameraShape: "", presenceBox: LayerPresenceBox(widthFraction: 0, rightInset: 0, bottomInset: 0,
                                                                                       cutoutHeightFraction: 0, cutoutRightInset: 0),
                               showsContent: false, showsCamera: true, mirrorsCamera: false, contentIsWholeDisplay: false, removal: "",
                               background: "", backgroundImage: "", liveSlot: 0, fade: nil, contentRect: nil, cameraRect: nil,
                               plateRect: nil, screenSourceSize: nil, cameraSourceSize: LayerSize(width: 640, height: 360),
                               cameraSourceRect: nil, whiteboardMode: false, marksPresent: false, alpha: "none")
        var timeline = LayerTimeline()
        timeline.observe(scene, at: 0)
        var off = scene
        off.showsCamera = false
        timeline.observe(off, at: 2)
        var dead = scene   // in the picture, but the device sends nothing
        dead.cameraSourceSize = nil
        timeline.observe(dead, at: 4)
        timeline.observe(scene, at: 6)
        let scenes = LayerSceneIndex(events: timeline.events)
        XCTAssertEqual([1, 3, 5, 7].map { SceneBoxWords.ownerHasPicture(scenes, at: $0) }, [true, false, false, true])
        XCTAssertTrue(SceneBoxWords.ownerHasPicture(LayerSceneIndex(events: []), at: 1), "nothing recorded says nothing")

        var plan = TakeComposePlan(needs: [.camera1], entries: [], movable: [.camera1], maskedCameras: [])
        plan.meeting = true
        func titles(youOn: Bool, current: String?) -> [String] {
            SceneBoxWords.showChoices(plan: plan, presence: MeetingPresence(), names: [:], at: 3, current: current, youOn: youOn).map(\.title)
        }
        XCTAssertEqual(titles(youOn: false, current: nil), ["As recorded"])
        XCTAssertEqual(titles(youOn: false, current: "you"), ["As recorded", "You"], "a choice already made stays listed")
    }

    func testChangesAreNamedByBoxAndWhatWasDone() {
        let names: [UInt32: String] = [1: "Priya", 3: "Arun"]
        XCTAssertEqual(allKinds().edits.map { SceneBoxWords.label($0, meeting: true, names: names) },
                       ["Everyone: moved", "A person\u{2019}s box: moved", "Screen: hidden", "Shows A participant", "Left out 2 people"])
        let show = SceneBoxEdits.show("person.1", in: .activeSpeaker, at: 0, scope: .wholeTake, set: LayerEditSet(), takeEnd: 9).set
        XCTAssertEqual(SceneBoxWords.label(show.edits[0], meeting: true, names: names), "Shows Priya")
        XCTAssertEqual(SceneBox.camera1.title(meeting: true), "My camera")
        XCTAssertEqual(SceneBox.person(3).title(names: names), "Arun\u{2019}s box")
    }
}
