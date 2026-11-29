import XCTest

/// The lane timeline's rules: one clock, which lanes show, hits, snapping, zoom,
/// the Voices summary and the words. Pure arithmetic.
final class TimelineLaneRulesTests: XCTestCase {
    private let axis = TimelineAxis(duration: 100, width: 1000, origin: 184)

    // MARK: R18 one clock

    func testAxisMapsTimeToPointsAndBackWithTheHeaderOrigin() {
        // Spec: editor-redesign R18
        XCTAssertEqual(axis.x(for: 0), 184)
        XCTAssertEqual(axis.x(for: 50), 684)
        XCTAssertEqual(axis.time(at: 684), 50, accuracy: 0.0001)
        XCTAssertEqual(axis.time(at: 0), 0)            // left of the lanes: the start
        XCTAssertEqual(axis.time(at: 99_999), 100)     // far right: the end
    }

    func testEveryLaneAsksTheSameAxisSoABandLinesUp() {
        // Spec: editor-redesign R18, R20
        let bands = RemovedBands.make(cuts: [(start: 20, end: 30)], axis: axis)
        XCTAssertEqual(bands[0].start, axis.x(for: 20))
        XCTAssertEqual(bands[0].end, axis.x(for: 30))
    }

    func testAxisWithNoDurationDoesNotDivideByZero() {
        // Spec: editor-redesign R18
        let empty = TimelineAxis(duration: 0, width: 500, origin: 10)
        XCTAssertEqual(empty.x(for: 5), 10)
        XCTAssertEqual(empty.time(at: 100), 0)
    }

    // MARK: R22 zoom

    func testZoomStepsDoubleAndStayInRange() {
        // Spec: editor-redesign R22
        XCTAssertEqual(TimelineZoom.stepIn(1), 2)
        XCTAssertEqual(TimelineZoom.stepIn(16), 16)
        XCTAssertEqual(TimelineZoom.stepOut(2), 1)
        XCTAssertEqual(TimelineZoom.stepOut(1), 1)
        XCTAssertEqual(TimelineZoom.clamp(.nan), 1)
    }

    func testSliderIsLogarithmicAndRoundTrips() {
        // Spec: editor-redesign R22
        XCTAssertEqual(TimelineZoom.slider(forZoom: 1), 0, accuracy: 1e-9)
        XCTAssertEqual(TimelineZoom.slider(forZoom: 16), 1, accuracy: 1e-9)
        XCTAssertEqual(TimelineZoom.slider(forZoom: 4), 0.5, accuracy: 1e-9)
        for z in [1.0, 1.5, 3, 8, 16] {
            XCTAssertEqual(TimelineZoom.zoom(forSlider: TimelineZoom.slider(forZoom: z)), z, accuracy: 1e-9)
        }
    }

    func testFitIsOneAndZoomedWidthGrowsFromTheViewport() {
        // Spec: editor-redesign R22
        XCTAssertTrue(TimelineZoom.isFit(TimelineZoom.fit))
        XCTAssertFalse(TimelineZoom.isFit(2))
        XCTAssertEqual(TimelineAxis.zoomedWidth(viewport: 800, zoom: 4), 3200)
        XCTAssertEqual(TimelineAxis.zoomedWidth(viewport: 800, zoom: 0.2), 800)
        XCTAssertEqual(TimelineZoom.label(2), "2×")
        XCTAssertEqual(TimelineZoom.label(1.5), "1.5×")
    }

    func testRulerStepKeepsLabelsSeventyPointsApart() {
        // Spec: editor-redesign R22
        let step = TimelineRuler.step(duration: 3000, width: 1000)
        XCTAssertGreaterThanOrEqual(CGFloat(step / 3000) * 1000, 70)
        XCTAssertEqual(TimelineRuler.step(duration: 60, width: 1000), 5)
    }

    // MARK: R19 plan

    func testPlanWithNoMarksNoVoicesIsVideoAndMusic() {
        // Spec: editor-redesign R19
        let plan = LanePlan.make(hasClips: false, noteRows: 0, voiceCount: 0, voicesOpen: false)
        XCTAssertEqual(plan.rows.map(\.kind), [.video, .music])
        XCTAssertNil(plan.row(.voices))
        XCTAssertEqual(plan.total, LanePlan.videoHeight + LanePlan.gap + LanePlan.musicHeight)
    }

    func testPlanOrderIsClipsVideoNotesVoicesMusicAndRowsDoNotOverlap() {
        // Spec: editor-redesign R19
        let plan = LanePlan.make(hasClips: true, noteRows: 2, voiceCount: 4, voicesOpen: false)
        XCTAssertEqual(plan.rows.map(\.kind), [.clips, .video, .notes, .voices, .music])
        for (a, b) in zip(plan.rows, plan.rows.dropFirst()) {
            XCTAssertEqual(b.top, a.top + a.height + LanePlan.gap)
        }
        XCTAssertEqual(plan.rows.last!.top + plan.rows.last!.height, plan.total)
    }

    func testCollapsedVoicesIsOneLaneWhateverTheNumberOfPeople() {
        // Spec: editor-redesign R15
        let few = LanePlan.make(hasClips: false, noteRows: 0, voiceCount: 2, voicesOpen: false)
        let many = LanePlan.make(hasClips: false, noteRows: 0, voiceCount: 12, voicesOpen: false)
        XCTAssertEqual(few.row(.voices)!.height, LanePlan.voicesHeight)
        XCTAssertEqual(many.total, few.total)
        XCTAssertEqual(many.voiceListHeight, 0)
        XCTAssertFalse(many.voiceListScrolls)
    }

    func testOpenVoicesKeepsTheCombinedLaneAndAddsOneLanePerPerson() {
        // Spec: editor-redesign R15, R17
        let plan = LanePlan.make(hasClips: false, noteRows: 0, voiceCount: 3, voicesOpen: true)
        let list = LanePlan.voiceContent(count: 3)
        XCTAssertEqual(plan.row(.voices)!.height, LanePlan.voicesHeight + LanePlan.gap + list)
        XCTAssertEqual(plan.voiceListHeight, list)
        XCTAssertFalse(plan.voiceListScrolls)
    }

    func testOpenVoicesWithManyPeopleIsCappedAndScrolls() {
        // Spec: editor-redesign R17
        let eight = LanePlan.make(hasClips: false, noteRows: 0, voiceCount: 8, voicesOpen: true)
        let thirty = LanePlan.make(hasClips: false, noteRows: 0, voiceCount: 30, voicesOpen: true)
        XCTAssertTrue(eight.voiceListScrolls)
        XCTAssertEqual(eight.voiceListHeight, LanePlan.voiceListCap)
        XCTAssertEqual(thirty.total, eight.total, "the cap, not the head count, sets the height")
        // Video and Music stay on screen: their rows do not depend on the head count.
        XCTAssertEqual(thirty.row(.video)!.height, LanePlan.videoHeight)
        XCTAssertEqual(thirty.row(.music)!.height, LanePlan.musicHeight)
    }

    func testFiveOrFewerPeopleDoNotScroll() {
        // Spec: editor-redesign R17
        XCTAssertFalse(LanePlan.make(hasClips: false, noteRows: 0, voiceCount: 5, voicesOpen: true).voiceListScrolls)
        XCTAssertTrue(LanePlan.make(hasClips: false, noteRows: 0, voiceCount: 6, voicesOpen: true).voiceListScrolls)
    }

    func testLabelsShowFromSeventyPointsWide() {
        // Spec: editor-redesign R19
        XCTAssertFalse(LaneLayout.showsLabel(barWidth: 69.9))
        XCTAssertTrue(LaneLayout.showsLabel(barWidth: 70))
    }

    func testHeaderColumnIs184WhenWideAnd140WhenNarrow() {
        // Spec: editor-redesign R19
        XCTAssertEqual(LaneLayout.headerWidth(forWidth: 1100), 184)
        XCTAssertEqual(LaneLayout.headerWidth(forWidth: 900), 140)
    }

    func testOverlappingBarsGetTheirOwnRows() {
        // Spec: editor-redesign R19
        let a = UUID(), b = UUID(), c = UUID()
        let packed = LaneRows.pack([(a, 0, 10), (b, 5, 15), (c, 20, 30)])
        XCTAssertEqual(packed.count, 2)
        XCTAssertEqual(packed.rows[a], 0)
        XCTAssertEqual(packed.rows[b], 1)
        XCTAssertEqual(packed.rows[c], 0)
    }

    // MARK: R20 removed bands

    func testRemovedBandCarriesItsLengthWhenWideAndNothingWhenNarrow() {
        // Spec: editor-redesign R20
        let wide = RemovedBands.make(cuts: [(start: 10, end: 20)], axis: axis)[0]
        XCTAssertEqual(wide.label, "Removed 0:10")
        let narrow = RemovedBands.make(cuts: [(start: 10, end: 10.2)], axis: axis)[0]
        XCTAssertNil(narrow.label)
        XCTAssertGreaterThanOrEqual(narrow.end - narrow.start, 2)
    }

    // MARK: R21 hits and snapping

    private func plan() -> LanePlan { LanePlan.make(hasClips: false, noteRows: 0, voiceCount: 3, voicesOpen: false) }

    func testPressOnTheRulerScrubs() {
        // Spec: editor-redesign R21
        XCTAssertEqual(LaneHitRules.decide(point: CGPoint(x: 400, y: 10), plan: plan(), axis: axis, handles: []), .scrub)
    }

    func testPressOnAnyLaneStartsAPickAtThatTime() {
        // Spec: editor-redesign R21
        let p = plan()
        for kind in [LaneKind.video, .voices, .music] {
            let row = p.row(kind)!
            let point = CGPoint(x: 684, y: LanePlan.ruler + row.top + row.height / 2)
            XCTAssertEqual(LaneHitRules.decide(point: point, plan: p, axis: axis, handles: []), .select(anchor: 50))
        }
    }

    func testClosestHandleWinsOnTheVideoLaneOnly() {
        // Spec: editor-redesign R21
        let p = plan()
        let handles: [(x: CGFloat, target: LaneHitTarget)] = [(684, .trimLead), (690, .trimTrail)]
        let video = p.row(.video)!
        let onVideo = CGPoint(x: 688, y: LanePlan.ruler + video.top + 10)
        XCTAssertEqual(LaneHitRules.decide(point: onVideo, plan: p, axis: axis, handles: handles), .trimTrail)
        let music = p.row(.music)!
        let onMusic = CGPoint(x: 688, y: LanePlan.ruler + music.top + 10)
        XCTAssertEqual(LaneHitRules.decide(point: onMusic, plan: p, axis: axis, handles: handles), .select(anchor: axis.time(at: 688)))
    }

    func testAHandleOutOfReachDoesNotCatchThePress() {
        // Spec: editor-redesign R21, R30
        let p = plan()
        let video = p.row(.video)!
        let point = CGPoint(x: 684 + LaneHitRules.tolerance + 1, y: LanePlan.ruler + video.top + 10)
        guard case .select = LaneHitRules.decide(point: point, plan: p, axis: axis, handles: [(684, .trimLead)]) else {
            return XCTFail("expected a pick")
        }
    }

    func testPickIsOrderedClampedAndNeedsAShortLength() {
        // Spec: editor-redesign R21
        XCTAssertEqual(LaneHitRules.pick(anchor: 30, current: 10, duration: 100), 10...30)
        XCTAssertEqual(LaneHitRules.pick(anchor: 90, current: 500, duration: 100), 90...100)
        XCTAssertNil(LaneHitRules.pick(anchor: 10, current: 10.1, duration: 100))
    }

    func testEdgesSnapWithinSixPointsAndNotBeyondOrWhenOff() {
        // Spec: editor-redesign R21
        // 1000 pt for 100 s: 10 pt per second. 0.4 s is 4 pt, 0.7 s is 7 pt.
        XCTAssertEqual(LaneSnap.snapped(50.4, candidates: [50, 70], axis: axis), 50)
        XCTAssertEqual(LaneSnap.snapped(50.7, candidates: [50, 70], axis: axis), 50.7)
        XCTAssertEqual(LaneSnap.snapped(50.4, candidates: [50], axis: axis, enabled: false), 50.4)
        XCTAssertEqual(LaneSnap.snapped(50.4, candidates: [50.5, 50], axis: axis), 50.5, "the nearer wins")
    }

    // MARK: R16 summary

    private let voices = ["Sibhi", "Priya", "Arun", "Lena"].map { LaneVoice(file: "\($0).m4a", name: $0) }

    func testSummaryIsNilWhenEverythingIsDefault() {
        // Spec: editor-redesign R16
        XCTAssertNil(VoiceLaneSummary.text(voices: voices, settings: VoiceMixSettings()))
    }

    func testSummaryNamesTheDifferentSettings() {
        // Spec: editor-redesign R16
        var s = VoiceMixSettings()
        s.setMute(true, for: "Sibhi.m4a")
        s.setMute(true, for: "Lena.m4a")
        s.setSolo(true, for: "Priya.m4a")
        s.setVolume(0.5, for: "Arun.m4a")
        XCTAssertEqual(VoiceLaneSummary.text(voices: voices, settings: s), "2 muted · Priya soloed · Arun \u{2212}6 dB")
    }

    func testSummaryUsesNamesForOneAndCountsForMany() {
        // Spec: editor-redesign R16
        var one = VoiceMixSettings()
        one.setMute(true, for: "Lena.m4a")
        XCTAssertEqual(VoiceLaneSummary.text(voices: voices, settings: one), "Lena muted")
        var many = VoiceMixSettings()
        for v in voices.prefix(3) { many.setVolume(1.5, for: v.file) }
        XCTAssertEqual(VoiceLaneSummary.text(voices: voices, settings: many), "3 volumes changed")
    }

    func testSummaryIgnoresPeopleNoLongerInTheTake() {
        // Spec: editor-redesign R16
        var s = VoiceMixSettings()
        s.setMute(true, for: "Gone.m4a")
        XCTAssertNil(VoiceLaneSummary.text(voices: voices, settings: s))
    }

    func testDecibelsUseATrueMinus() {
        // Spec: editor-redesign R16
        XCTAssertEqual(VoiceLaneSummary.decibels(0.5), "\u{2212}6 dB")
        XCTAssertEqual(VoiceLaneSummary.decibels(2), "+6 dB")
        XCTAssertEqual(VoiceLaneSummary.decibels(1), "0 dB")
        XCTAssertEqual(VoiceLaneSummary.decibels(0), "silent")
    }

    // MARK: R15 combined waveform and the remembered choice

    func testCombinedWaveformIsTheLoudestHeardVoicePerBucket() {
        // Spec: editor-redesign R15
        let lanes: [[Float]] = [[0.2, 0.9, 0], [0.5, 0.1, 0]]
        XCTAssertEqual(VoiceCombine.peaks(lanes, volumes: [1, 1]), [0.5, 0.9, 0])
        XCTAssertEqual(VoiceCombine.peaks(lanes, volumes: [0, 1]), [0.5, 0.1, 0], "a muted voice adds nothing")
        XCTAssertEqual(VoiceCombine.peaks(lanes, volumes: [2, 1])[1], 1, "capped at 1")
        XCTAssertEqual(VoiceCombine.peaks([], volumes: []), [])
    }

    func testOpenChoiceIsPerTakeSavedAndDefaultsToClosed() throws {
        // Spec: editor-redesign R15
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lane-view-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertFalse(LaneViewState.load(in: folder).voicesOpen)
        XCTAssertTrue(LaneViewState.save(LaneViewState(voicesOpen: true), in: folder))
        XCTAssertTrue(LaneViewState.load(in: folder).voicesOpen)
        try Data("{ nonsense".utf8).write(to: LaneViewState.url(in: folder))
        XCTAssertFalse(LaneViewState.load(in: folder).voicesOpen, "a corrupt file is the default")
    }

    func testApplyingALaneChangeGoesThroughTheMuteSoloRules() {
        // Spec: editor-redesign R23
        var soloed = VoiceMixSettings()
        soloed.setSolo(true, for: "Priya.m4a")
        var wanted = soloed.lane("Priya.m4a")
        wanted.mute = true
        let next = soloed.applying(wanted, for: "Priya.m4a")
        XCTAssertTrue(next.lane("Priya.m4a").mute)
        XCTAssertFalse(next.lane("Priya.m4a").solo, "mute and solo never both stay on")
        var louder = VoiceLaneSetting()
        louder.volume = 1.5
        XCTAssertEqual(VoiceMixSettings().applying(louder, for: "Arun.m4a").lane("Arun.m4a").volume, 1.5)
    }

    // MARK: R29 words

    func testPickedIsAnnouncedWithItsLengthInWords() {
        // Spec: editor-redesign R29
        XCTAssertEqual(LaneWords.picked(820...1010), "Picked 13:40 to 16:50, 3 minutes 10 seconds")
        XCTAssertEqual(LaneWords.spoken(60), "1 minute")
        XCTAssertEqual(LaneWords.spoken(3661), "1 hour 1 minute 1 second")
    }

    func testLaneAndClipLabels() {
        // Spec: editor-redesign R29
        XCTAssertEqual(LaneWords.range(1560, 1800), "26:00 to 30:00")
        XCTAssertEqual(LaneWords.videoLane(removed: 2, speeds: 1, joins: 0), "Video lane, 2 removed stretches, 1 speed change")
        XCTAssertEqual(LaneWords.videoLane(removed: 0, speeds: 0, joins: 0), "Video lane")
        // Spec: editor-redesign R50
        XCTAssertEqual(LaneWords.videoLane(removed: 0, speeds: 0, joins: 0, splits: 2), "Video lane, 2 splits")
        XCTAssertEqual(LaneWords.videoLane(removed: 1, speeds: 0, joins: 0, splits: 1), "Video lane, 1 split, 1 removed stretch")
        XCTAssertEqual(LaneWords.voicesLane(people: 8), "Voices lane, 8 people")
        XCTAssertEqual(LaneWords.voicesValue(open: false, summary: "Lena muted", separate: true), "Collapsed. Lena muted")
        XCTAssertEqual(LaneWords.voicesValue(open: true, summary: nil, separate: true), "Expanded")
        XCTAssertEqual(LaneWords.voicesValue(open: true, summary: nil, separate: false), "Using the recording's own sound")
        XCTAssertEqual(LaneWords.volume(1.5), "150 percent")
    }
}
