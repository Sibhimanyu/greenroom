import XCTest

/// What the inspector shows for a selection (docs/specs/editor-redesign.md R34 to R40).
final class InspectorRulesTests: XCTestCase {
    // Spec: editor-redesign R34
    func testNothingSelectedIsThisVideo() {
        XCTAssertEqual(InspectorRules.subject(InspectorFacts()), .nothing)
        XCTAssertEqual(InspectorRules.title(.nothing), "This video")
    }

    // Spec: editor-redesign R34
    func testEachSelectionHasItsSubject() {
        XCTAssertEqual(InspectorRules.subject(InspectorFacts(pick: 10...20)), .pick)
        XCTAssertEqual(InspectorRules.subject(InspectorFacts(cutSelected: true)), .cut)
        XCTAssertEqual(InspectorRules.subject(InspectorFacts(speedSelected: true)), .speed)
        XCTAssertEqual(InspectorRules.subject(InspectorFacts(mark: .blur)), .mark(.blur))
        XCTAssertEqual(InspectorRules.subject(InspectorFacts(mark: .text)), .mark(.text))
        XCTAssertEqual(InspectorRules.subject(InspectorFacts(mark: .arrow)), .mark(.arrow))
        XCTAssertEqual(InspectorRules.subject(InspectorFacts(musicSelected: true)), .music)
        XCTAssertEqual(InspectorRules.subject(InspectorFacts(voiceSelected: true)), .voice)
        XCTAssertEqual(InspectorRules.subject(InspectorFacts(clipSelected: true)), .clip)
    }

    // Spec: editor-redesign R34
    func testAClickedObjectBeatsAPickedStretch() {
        XCTAssertEqual(InspectorRules.subject(InspectorFacts(pick: 1...5, mark: .blur)), .mark(.blur))
        XCTAssertEqual(InspectorRules.subject(InspectorFacts(pick: 1...5, musicSelected: true)), .music)
        XCTAssertEqual(InspectorRules.subject(InspectorFacts(pick: 1...5, cutSelected: true, speedSelected: true)), .speed)
    }

    // Spec: editor-redesign R34
    func testEverySubjectHasATitle() {
        let all: [InspectorSubject] = [.nothing, .pick, .cut, .speed, .mark(.blur), .mark(.text), .mark(.arrow), .music, .voice, .clip]
        XCTAssertEqual(Set(all.map(InspectorRules.title)).count, all.count)
    }

    // Spec: editor-redesign R35
    func testAPickedStretchOffersEverythingTheOldToolsDid() {
        let actions = InspectorRules.pickSections.flatMap(\.actions)
        // Remove and Speed (the pill), Blur (the pill, B), Text and Arrow (the Effects popover).
        XCTAssertEqual(Set(actions), Set(InspectorRules.PickAction.allCases))
        XCTAssertEqual(InspectorRules.pickSections.first?.actions, [.remove, .speed])
        XCTAssertEqual(InspectorRules.key(.remove), "\u{232B}")
        XCTAssertEqual(InspectorRules.key(.blur), "\u{21E7}B")
    }

    // Spec: editor-redesign R35
    func testRangeLineSaysTheTimesAndTheLength() {
        XCTAssertEqual(InspectorRules.rangeLine(820, 1010), "13:40 to 16:50 \u{00B7} 3:10")
        XCTAssertEqual(InspectorRules.rangeLine(3600, 3725), "1:00:00 to 1:02:05 \u{00B7} 2:05")
    }

    // Spec: editor-redesign R36
    func testLengthLine() {
        XCTAssertEqual(InspectorRules.lengthLine(original: 2930, saved: 2407), "48:50 \u{00B7} saves as 40:07")
        XCTAssertEqual(InspectorRules.lengthLine(original: 121, saved: 121), "2:01")
    }

    // Spec: editor-redesign R36
    func testEditListSaysWhatWasDone() {
        var f = InspectorRules.EditFacts()
        f.duration = 2930; f.trimStart = 38; f.trimEnd = 2860
        f.cuts = [240, 60]
        f.speeds = [(2, 230)]
        f.blurs = 2; f.arrows = 1
        f.crop = true
        f.musicName = "Calm piano"
        f.joinedCount = 2
        let rows = InspectorRules.editRows(f)
        XCTAssertEqual(rows.map(\.target), [.trim, .cut, .speed, .mark, .crop, .music, .joined])
        XCTAssertEqual(rows[0].detail, "0:38 and 1:10 off the ends")
        XCTAssertEqual(rows[1].title, "2 stretches removed")
        XCTAssertEqual(rows[1].detail, "5:00 in all")
        XCTAssertEqual(rows[2].title, "Faster")
        XCTAssertEqual(rows[2].detail, "2\u{00D7} for 3:50")
        XCTAssertEqual(rows[3].detail, "2 blurs, 1 arrow")
        XCTAssertEqual(rows[5].title, "Calm piano")
    }

    // Spec: editor-redesign R36
    func testEditListIsEmptyWhenNothingIsEdited() {
        var f = InspectorRules.EditFacts()
        f.duration = 100; f.trimEnd = 100
        XCTAssertTrue(InspectorRules.editRows(f).isEmpty)
        XCTAssertEqual(InspectorRules.emptyHints.count, 4)
    }

    // Spec: editor-redesign R36
    func testSlowAndManySpeedChanges() {
        var f = InspectorRules.EditFacts()
        f.duration = 100; f.trimEnd = 100
        f.speeds = [(0.5, 10)]
        XCTAssertEqual(InspectorRules.editRows(f)[0].title, "Slower")
        f.speeds = [(2, 10), (4, 5)]
        XCTAssertEqual(InspectorRules.editRows(f)[0].title, "2 speed changes")
        XCTAssertEqual(InspectorRules.editRows(f)[0].detail, "2\u{00D7}, 4\u{00D7}")
    }

    // Spec: editor-redesign R39
    func testMarkPillShowsTheArmedTool() {
        XCTAssertEqual(InspectorRules.activeTool(pending: nil, cropping: false), .select)
        XCTAssertEqual(InspectorRules.activeTool(pending: .blur, cropping: false), .blur)
        XCTAssertEqual(InspectorRules.activeTool(pending: .arrow, cropping: false), .arrow)
        XCTAssertEqual(InspectorRules.activeTool(pending: .text, cropping: true), .crop)
        XCTAssertEqual(InspectorRules.MarkTool.allCases.count, 5)
    }

    // Spec: editor-redesign R36
    func testRecordedInputShowsOnlyWithEvents() {
        XCTAssertFalse(InspectorRules.showsRecordedInput(hasEvents: false))
        XCTAssertTrue(InspectorRules.showsRecordedInput(hasEvents: true))
    }

    // Spec: editor-redesign R42
    func testWordsHaveNoEmDashes() {
        let words = InspectorRules.emptyHints + [InspectorRules.footerNote(), InspectorRules.voicesLine(on: true, people: 3),
                                                  InspectorRules.voicesLine(on: false, people: 3)]
            + InspectorRules.PickAction.allCases.flatMap { [InspectorRules.name($0), InspectorRules.detail($0)] }
        for w in words { XCTAssertFalse(w.contains("\u{2014}"), w) }
    }
}
