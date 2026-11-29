import CoreGraphics
import XCTest

/// The controls for the stage 3 layer edits (docs/specs/editor-redesign.md R55 to R66).
final class LayerEditUIRulesTests: XCTestCase {
    private let canvas = CGSize(width: 1920, height: 1080)

    /// A recorded scene: a bubble on a shared screen. `alpha` is what the camera layer's alpha holds.
    private func scene(shape: WebcamShape = .circle, background: CameraBackground = .normal, alpha: String? = nil) -> LayerScene {
        var layout = StageLayout()
        layout.shape = shape
        var s = StageScene()
        s.layout = layout
        s.background = background
        var out = LayerScene(scene: s, contentRect: CGRect(origin: .zero, size: canvas),
                             cameraRect: CGRect(x: 1400, y: 560, width: 460, height: 460),
                             screenSize: CGSize(width: 1920, height: 1080), cameraSize: CGSize(width: 1280, height: 720),
                             whiteboardMode: false, marksPresent: false, canvas: canvas)
        if let alpha { out.alpha = alpha }
        return out
    }

    /// A mask from 0 to 6 s and from 10 s; none from 6 to 10 s (the engine's own test take).
    private func index() -> LayerSceneIndex {
        var t = LayerTimeline()
        t.observe(scene(background: .blur, alpha: "backgroundEffect"), at: 0)
        t.observe(scene(alpha: "none"), at: 6)
        t.observe(scene(background: .blur, alpha: "backgroundEffect"), at: 10)
        return LayerSceneIndex(events: t.events)
    }

    // MARK: Clocks (R55)

    // Spec: editor-redesign R55
    func testTimelineAndRecordingDifferByTheFirstPictureTime() {
        XCTAssertEqual(LayerEditTimes.recording(10.05, videoStart: 0.05), 10, accuracy: 1e-9)
        XCTAssertEqual(LayerEditTimes.timeline(10, videoStart: 0.05), 10.05, accuracy: 1e-9)
        XCTAssertEqual(LayerEditTimes.recording(0.01, videoStart: 0.05), 0, "never before the take's first frame")
    }

    // Spec: editor-redesign R55
    func testAStretchIsCutToTheTake() {
        let r = LayerEditTimes.recordingRange(start: 90, end: 130, takeDuration: 100, videoStart: 0)
        XCTAssertEqual(r?.start, 90)
        XCTAssertEqual(r?.end, 100)
        XCTAssertNil(LayerEditTimes.recordingRange(start: 100.05, end: 140, takeDuration: 100, videoStart: 0),
                     "a stretch in a joined clip has no recording time")
        XCTAssertNil(LayerEditTimes.recordingRange(start: 5, end: 5.05, takeDuration: 100, videoStart: 0), "a blip is no edit")
    }

    // Spec: editor-redesign R55
    func testMovingAnEditKeepsItInsideTheTakeAndLongEnough() {
        let a = LayerEditTimes.clamped(start: -5, end: 3, takeDuration: 100, videoStart: 0)
        XCTAssertEqual(a.start, 0); XCTAssertEqual(a.end, 3)
        let b = LayerEditTimes.clamped(start: 99.99, end: 130, takeDuration: 100, videoStart: 0)
        XCTAssertEqual(b.end, 100, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(b.end - b.start, LayerEditTimes.minLength - 1e-9)
        let c = LayerEditTimes.clamped(start: 20, end: 20, takeDuration: 100, videoStart: 0.1)
        XCTAssertGreaterThanOrEqual(c.end - c.start, LayerEditTimes.minLength - 1e-9)
    }

    // MARK: Access (R56)

    // Spec: editor-redesign R56
    func testAccessFollowsTheAvailabilityAndTheSwitch() {
        XCTAssertEqual(LayerAccess(.none, on: true), .none)
        XCTAssertEqual(LayerAccess(.unavailable("line"), on: true), .unusable("line"))
        XCTAssertFalse(LayerAccess.none.lanesShown)
        XCTAssertFalse(LayerAccess.unusable("x").isUsable)
        XCTAssertTrue(LayerAccess.usable(on: false).isUsable)
        XCTAssertFalse(LayerAccess.usable(on: false).lanesShown, "lanes show only while the picture comes from the layers")
        XCTAssertTrue(LayerAccess.usable(on: true).lanesShown)
    }

    // MARK: Actions (R57, R58)

    // Spec: editor-redesign R57
    func testNoLayersMeansEveryActionIsOffWithTheReason() {
        for action in [LayerPickAction.hideCamera, .shape(.square), .background(.blur), .blurScreen] {
            let none = LayerPickRules.state(action, access: .none, stretch: (1, 5), index: nil, duration: 20)
            XCTAssertEqual(none, .off(LayerPickRules.noLayersReason))
            let bad = LayerPickRules.state(action, access: .unusable("Files are missing."), stretch: (1, 5), index: nil, duration: 20)
            XCTAssertEqual(bad, .off("Files are missing."))
        }
    }

    // Spec: editor-redesign R57
    func testAStretchInAJoinedVideoIsOff() {
        let s = LayerPickRules.state(.hideCamera, access: .usable(on: true), stretch: nil, index: index(), duration: 20)
        XCTAssertEqual(s, .off(LayerPickRules.joinedReason))
    }

    // Spec: editor-redesign R57
    func testBubbleShapesAndHidingNeedNoMask() {
        let idx = index()
        XCTAssertEqual(LayerPickRules.state(.hideCamera, access: .usable(on: false), stretch: (6, 10), index: idx, duration: 20), .on)
        XCTAssertEqual(LayerPickRules.state(.shape(.square), access: .usable(on: true), stretch: (6, 10), index: idx, duration: 20), .on)
        XCTAssertEqual(LayerPickRules.state(.background(.normal), access: .usable(on: true), stretch: (6, 10), index: idx, duration: 20), .on)
        XCTAssertEqual(LayerPickRules.state(.blurScreen, access: .usable(on: true), stretch: (6, 10), index: idx, duration: 20), .on)
    }

    // Spec: editor-redesign R57
    func testACutoutNeedsAMaskWherePicked() {
        let idx = index()
        // 6 to 10 s had no mask at all: off with the reason.
        let none = LayerPickRules.state(.shape(.cutout), access: .usable(on: true), stretch: (7, 9), index: idx, duration: 20)
        XCTAssertEqual(none, .off(LayerPickRules.noCutoutReason))
        // 4 to 12 s: 4 of the 8 seconds have none: enabled, with a note.
        let part = LayerPickRules.state(.shape(.cutout), access: .usable(on: true), stretch: (4, 12), index: idx, duration: 20)
        XCTAssertTrue(part.enabled)
        XCTAssertEqual(part.note, "4 seconds of this stretch has no person cut-out and stays as recorded.")
        // 0 to 5 s has a mask.
        XCTAssertEqual(LayerPickRules.state(.shape(.presenterLarge), access: .usable(on: true), stretch: (0, 5), index: idx, duration: 20), .on)
    }

    // Spec: editor-redesign R57
    func testABackgroundNeedsAMaskButOriginalDoesNot() {
        let idx = index()
        XCTAssertEqual(LayerPickRules.state(.background(.blur), access: .usable(on: true), stretch: (7, 9), index: idx, duration: 20),
                       .off(LayerPickRules.noCutoutReason))
        XCTAssertEqual(LayerPickRules.state(.background(.image), access: .usable(on: true), stretch: (7, 9), index: idx, duration: 20),
                       .off(LayerPickRules.noCutoutReason))
        XCTAssertEqual(LayerPickRules.state(.background(.normal), access: .usable(on: true), stretch: (7, 9), index: idx, duration: 20), .on)
    }

    // Spec: editor-redesign R57
    func testEveryShapeTheEngineHasIsOffered() {
        XCTAssertEqual(Set(LayerPickRules.shapes), Set(WebcamShape.allCases))
        XCTAssertEqual(LayerPickRules.shapes.count, WebcamShape.allCases.count)
        XCTAssertEqual(LayerPickRules.backdrops, CameraBackground.allCases)
    }

    // Spec: editor-redesign R57
    func testEachActionMakesTheEngineEditForTheStretch() {
        XCTAssertEqual(LayerPickRules.edit(for: .hideCamera, start: 2, end: 5)?.kind, .hideCamera)
        let shape = LayerPickRules.edit(for: .shape(.square), start: 2, end: 5)
        XCTAssertEqual(shape?.kind, .cameraShape); XCTAssertEqual(shape?.shape, "square")
        XCTAssertEqual(shape?.start, 2); XCTAssertEqual(shape?.end, 5)
        let bg = LayerPickRules.edit(for: .background(.image), start: 2, end: 5, image: "forest")
        XCTAssertEqual(bg?.background, "Image"); XCTAssertEqual(bg?.backgroundImage, "forest")
        XCTAssertEqual(LayerPickRules.edit(for: .background(.blur), start: 2, end: 5, image: "forest")?.backgroundImage, "")
        XCTAssertNil(LayerPickRules.edit(for: .blurScreen, start: 2, end: 5), "the blur needs its box")
    }

    // Spec: editor-redesign R58
    func testTheBlurIsMadeWithItsBoxAndStrength() {
        let box = NormRect(x: 0.1, y: 0.1, width: 0.4, height: 0.3)
        let e = LayerPickRules.blurEdit(region: box, start: 3, end: 8)
        XCTAssertEqual(e.kind, .blurRegion)
        XCTAssertEqual(e.region, box)
        XCTAssertEqual(e.strength, LayerBlurLevel.strong.strength)
        XCTAssertEqual(LayerBlurLevel.nearest(to: 0.4), .soft)
        XCTAssertEqual(LayerBlurLevel.nearest(to: 0.6), .strong)
        XCTAssertEqual(LayerBlurLevel.nearest(to: 0.95), .solid)
        XCTAssertEqual(LayerBlurLevel.allCases.map(\.label), ["Soft", "Strong", "Solid"])
    }

    // Spec: editor-redesign R57
    func testTheRowsSayWhenTheyTurnTheSwitchOn() {
        XCTAssertTrue(LayerPickRules.detail(.hideCamera, access: .usable(on: false)).hasSuffix("Turns on Edit from layers"))
        XCTAssertFalse(LayerPickRules.detail(.hideCamera, access: .usable(on: true)).contains("Turns on"))
        XCTAssertEqual(LayerPickRules.key(.hideCamera), "H")
        XCTAssertEqual(LayerPickRules.key(.blurScreen), "\u{21E7}B")
    }

    // Spec: editor-redesign R58
    func testShiftBBlursTheScreenWhenLayersCanBeEdited() {
        XCTAssertEqual(LayerPickRules.blurTarget(access: .usable(on: true)), .screen)
        XCTAssertEqual(LayerPickRules.blurTarget(access: .usable(on: false)), .screen)
        XCTAssertEqual(LayerPickRules.blurTarget(access: .none), .picture)
        XCTAssertEqual(LayerPickRules.blurTarget(access: .unusable("x")), .picture)
    }

    // MARK: Lanes (R59 to R63)

    // Spec: editor-redesign R59
    func testTheLanePlanHasScreenAndCameraOnlyWhenAsked() {
        let without = LanePlan.make(hasClips: false, noteRows: 0, voiceCount: 0, voicesOpen: false)
        XCTAssertNil(without.row(.screen)); XCTAssertNil(without.row(.camera))
        let with = LanePlan.make(hasClips: false, noteRows: 0, voiceCount: 0, voicesOpen: false, layerRows: (0, 2))
        let kinds = with.rows.map(\.kind)
        XCTAssertEqual(kinds, [.video, .screen, .camera, .music], "Screen and Camera sit under the video")
        XCTAssertEqual(with.row(.screen)?.height, LanePlan.layerLaneMinHeight)
        XCTAssertEqual(with.row(.camera)?.height, LanePlan.layerLaneHeight(rows: 2))
        XCTAssertGreaterThan(LanePlan.layerLaneHeight(rows: 3), LanePlan.layerLaneHeight(rows: 2))
        // The lanes never overlap: each starts below the one before.
        for (a, b) in zip(with.rows, with.rows.dropFirst()) { XCTAssertEqual(b.top, a.top + a.height + LanePlan.gap) }
    }

    // Spec: editor-redesign R59
    func testScreenAndCameraBlocksGoOnTheirLane() {
        XCTAssertEqual(LayerBlocks.lane(for: .blurRegion), .screen)
        XCTAssertEqual(LayerBlocks.lane(for: .screenZoom), .screen)
        for kind in [LayerEditKind.hideCamera, .cameraShape, .cameraBackground, .cameraPlacement] {
            XCTAssertEqual(LayerBlocks.lane(for: kind), .camera)
        }
        XCTAssertEqual(Set(LayerEditKind.allCases.map(LayerBlocks.title)).count, LayerEditKind.allCases.count)
    }

    // Spec: editor-redesign R60
    func testEveryEditIsABlockInTheEditorsClock() {
        var set = LayerEditSet()
        set.add(.hideCamera(start: 10, end: 14))
        set.add(.shape(.roundedRectangle, start: 20, end: 25))
        set.add(.blur(NormRect(x: 0, y: 0, width: 0.5, height: 0.5), start: 30, end: 34))
        let blocks = LayerBlocks.blocks(from: set, videoStart: 0.05, index: nil, duration: 100, cuts: [], trimStart: 0, trimEnd: 100)
        XCTAssertEqual(blocks.map(\.label), ["Hidden", "Rounded", "Blur"])
        XCTAssertEqual(blocks.map(\.lane), [.camera, .camera, .screen])
        XCTAssertEqual(blocks[0].start, 10.05, accuracy: 1e-9)
        XCTAssertEqual(blocks[0].end, 14.05, accuracy: 1e-9)
        XCTAssertEqual(blocks.map(\.id), set.edits.map(\.id))
        XCTAssertFalse(blocks.contains { $0.cutAway || $0.partial })
    }

    // Spec: editor-redesign R60
    func testBlockLabelsSayWhatTheEditDoes() {
        XCTAssertEqual(LayerBlocks.label(for: .background(.blur, start: 0, end: 1)), "Blurred background")
        XCTAssertEqual(LayerBlocks.label(for: .background(.normal, start: 0, end: 1)), "Original background")
        XCTAssertEqual(LayerBlocks.label(for: .background(.image, image: "forest", start: 0, end: 1)), "Picture background")
        XCTAssertEqual(LayerBlocks.label(for: .shape(.cutout, start: 0, end: 1)), "Cutout")
        XCTAssertEqual(LayerBlocks.label(for: .placement(NormRect(x: 0, y: 0, width: 0.2, height: 0.2), start: 0, end: 1)), "Moved")
    }

    // Spec: editor-redesign R60
    func testABlockOverAMissingMaskIsPartial() {
        var set = LayerEditSet()
        set.add(.shape(.cutout, start: 4, end: 12))
        let blocks = LayerBlocks.blocks(from: set, videoStart: 0, index: index(), duration: 20, cuts: [], trimStart: 0, trimEnd: 20)
        XCTAssertTrue(blocks[0].partial)
        XCTAssertTrue(LayerBlocks.value(blocks[0]).contains("partly not possible"))
    }

    // Spec: editor-redesign R61
    func testAnEditOnRemovedTimeIsMarkedCutAway() {
        XCTAssertTrue(LayerBlocks.isCutAway(start: 12, end: 14, cuts: [(10, 20)], trimStart: 0, trimEnd: 100))
        XCTAssertFalse(LayerBlocks.isCutAway(start: 8, end: 14, cuts: [(10, 20)], trimStart: 0, trimEnd: 100), "part of it is kept")
        XCTAssertTrue(LayerBlocks.isCutAway(start: 1, end: 3, cuts: [], trimStart: 5, trimEnd: 100), "trimmed away")
        XCTAssertFalse(LayerBlocks.isCutAway(start: 1, end: 3, cuts: [], trimStart: 0, trimEnd: 100))
        XCTAssertTrue(LayerBlocks.isCutAway(start: 12, end: 18, cuts: [(10, 14), (14, 20)], trimStart: 0, trimEnd: 100),
                      "two removed stretches that touch")
    }

    // Spec: editor-redesign R62
    func testLaneWordsCountTheEdits() {
        var set = LayerEditSet()
        set.add(.hideCamera(start: 10, end: 14))
        set.add(.shape(.square, start: 20, end: 25))
        set.add(.blur(NormRect(x: 0, y: 0, width: 0.5, height: 0.5), start: 30, end: 34))
        let blocks = LayerBlocks.blocks(from: set, videoStart: 0, index: nil, duration: 100, cuts: [], trimStart: 0, trimEnd: 100)
        XCTAssertEqual(LayerBlocks.laneWords(.camera, blocks: blocks), "Camera lane, 2 edits, 1 hidden stretch")
        XCTAssertEqual(LayerBlocks.laneWords(.screen, blocks: blocks), "Screen lane, 1 edit")
        XCTAssertEqual(LayerBlocks.laneWords(.screen, blocks: []), "Screen lane, no edits")
        XCTAssertEqual(LayerBlocks.value(blocks[2]), "0:30 to 0:34")
    }

    // Spec: editor-redesign R62
    func testOverlappingBlocksGetTheirOwnRow() {
        var set = LayerEditSet()
        set.add(.shape(.square, start: 1, end: 10))
        set.add(.hideCamera(start: 5, end: 12))
        let blocks = LayerBlocks.blocks(from: set, videoStart: 0, index: nil, duration: 100, cuts: [], trimStart: 0, trimEnd: 100)
        let packed = LayerBlocks.rows(blocks)
        XCTAssertEqual(packed.count, 2)
        XCTAssertNotEqual(packed.rows[blocks[0].id], packed.rows[blocks[1].id])
    }

    // Spec: editor-redesign R63
    func testTheLaterEditOfAKindWinsAndTheInspectorSaysSo() {
        var set = LayerEditSet()
        let first = LayerEdit.shape(.square, start: 1, end: 10)
        let second = LayerEdit.shape(.circle, start: 5, end: 12)
        set.add(first); set.add(second)
        XCTAssertEqual(LayerBlocks.overlapLine(id: first.id, in: set),
                       "A later edit of the same kind covers part of this one. The later one shows.")
        XCTAssertEqual(LayerBlocks.overlapLine(id: second.id, in: set),
                       "This one shows where it overlaps an earlier edit of the same kind.")
        var apart = LayerEditSet()
        apart.add(.shape(.square, start: 1, end: 4)); apart.add(.shape(.circle, start: 5, end: 8))
        XCTAssertNil(LayerBlocks.overlapLine(id: apart.edits[0].id, in: apart))
        // Different kinds and blurs never conflict.
        var mixed = LayerEditSet()
        mixed.add(.shape(.square, start: 1, end: 10)); mixed.add(.hideCamera(start: 1, end: 10))
        XCTAssertNil(LayerBlocks.overlapLine(id: mixed.edits[0].id, in: mixed))
        var blurs = LayerEditSet()
        let r = NormRect(x: 0, y: 0, width: 0.3, height: 0.3)
        blurs.add(.blur(r, start: 1, end: 10)); blurs.add(.blur(r, start: 2, end: 9))
        XCTAssertNil(LayerBlocks.overlapLine(id: blurs.edits[0].id, in: blurs))
    }

    // Spec: editor-redesign R59
    func testRecordedChangesAreFaintTicksAfterTheFirstScene() {
        let ticks = LayerBlocks.recordedChanges(index: index(), videoStart: 0.5, takeDuration: 100)
        XCTAssertEqual(ticks.count, 2)
        XCTAssertEqual(ticks[0], 6.5, accuracy: 1e-9)
        XCTAssertEqual(ticks[1], 10.5, accuracy: 1e-9)
        XCTAssertEqual(LayerBlocks.recordedChanges(index: nil, videoStart: 0, takeDuration: 100), [])
    }

    // MARK: Words and the inspector (R64, R65)

    // Spec: editor-redesign R64
    func testTheLineUnderTheTimelineExplainsWhyThereAreNoLanes() {
        XCTAssertEqual(LayerWords.timelineLine(.none), LayerWords.noLayersLine)
        XCTAssertEqual(LayerWords.timelineLine(.unusable("Files are missing.")), "Files are missing.")
        XCTAssertEqual(LayerWords.timelineLine(.usable(on: false)), LayerWords.offLine)
        XCTAssertNil(LayerWords.timelineLine(.usable(on: true)))
        for line in [LayerWords.noLayersLine, LayerWords.offLine, LayerWords.cutAwayNote, LayerWords.hiddenNote, LayerWords.blurNote] {
            XCTAssertFalse(line.contains("\u{2014}"), "no em dashes")
            XCTAssertFalse(line.lowercased().contains("class"), "meeting, not class")
        }
    }

    // Spec: editor-redesign R65
    func testALayerEditIsItsOwnInspectorSubject() {
        XCTAssertEqual(InspectorRules.subject(InspectorFacts(layerEdit: .hideCamera)), .layer(.hideCamera))
        XCTAssertEqual(InspectorRules.subject(InspectorFacts(pick: 1...5, layerEdit: .blurRegion)), .layer(.blurRegion),
                       "a clicked edit beats a picked stretch")
        XCTAssertEqual(InspectorRules.title(.layer(.blurRegion)), "Blur on the screen")
        XCTAssertEqual(InspectorRules.title(.layer(.hideCamera)), "Camera hidden")
        let titles = LayerEditKind.allCases.map { InspectorRules.title(.layer($0)) }
        XCTAssertEqual(Set(titles).count, titles.count)
    }

    // Spec: editor-redesign R65
    func testSpokenLengthsForTheNotes() {
        XCTAssertEqual(LayerPickRules.spoken(1), "1 second")
        XCTAssertEqual(LayerPickRules.spoken(12), "12 seconds")
        XCTAssertEqual(LayerPickRules.spoken(60), "1 minute")
        XCTAssertEqual(LayerPickRules.spoken(125), "2 minutes 5 seconds")
    }
}
