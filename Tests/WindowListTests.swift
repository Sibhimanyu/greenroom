import XCTest

/// Layouts-builder R51: the window list of Add a window (owner, 2026-12-13): Participants (was
/// "People list"), no Spotlight person, and the Recording panel as a window a workspace places.
final class WindowListTests: XCTestCase {
    private func piece(_ kind: LayoutPiece.Kind, _ rect: UnitRect = .full) -> LayoutPiece { LayoutPiece(kind: kind, rect: rect) }
    private func view(_ v: MeetingView, hidden: Bool = false) -> LayoutPiece.Kind { .view(v, startsHidden: hidden) }

    // MARK: Piece symbols

    // Spec: layouts-builder R51
    func testTheGreenroomBrowserAndOtherOwnPiecesAreDrawnWithSymbols() {
        XCTAssertEqual(WindowListRules.browserSymbol, "globe")
        XCTAssertFalse(WindowListRules.recordingPanelSymbol.isEmpty)
    }

    // MARK: Participants

    func testPeopleIsCalledParticipantsAndTheSavedIdIsUnchanged() {
        XCTAssertEqual(MeetingView.people.title, "Participants")
        XCTAssertEqual(MeetingView.people.blurb, "Everyone in the meeting, with actions")
        XCTAssertEqual(MeetingView.people.rawValue, "people")
    }

    func testTheAddPanelOffersNoSpotlight() {
        let kinds = MeetingViewPieces.addEntries(viewsEnabled: true).compactMap { $0.kind.view }
        XCTAssertFalse(kinds.contains(.spotlight))
        XCTAssertTrue(kinds.contains(.people))
        XCTAssertTrue(kinds.contains(.handsUp))
    }

    // MARK: Retiring Spotlight

    func testASavedSpotlightBecomesTheActiveSpeaker() {
        let rect = UnitRect(x: 0.25, y: 0, w: 0.5, h: 0.5)
        let t = LayoutTemplate(name: "T", oneDisplay: [piece(view(.spotlight, hidden: true), rect)])
        let out = t.retiringSpotlight()
        XCTAssertEqual(out.oneDisplay.first?.kind, view(.activeSpeaker, hidden: true))
        XCTAssertEqual(out.oneDisplay.first?.rect, rect)
        XCTAssertEqual(out.oneDisplay.first?.id, t.oneDisplay.first?.id)
    }

    func testASpotlightIsKeptWhenAnActiveSpeakerOrStripAlreadyThere() {
        for other in [MeetingView.activeSpeaker, .speakerStrip] {
            let spot = piece(view(.spotlight))
            let t = LayoutTemplate(name: "T", oneDisplay: [piece(view(other)), spot])
            XCTAssertEqual(t.retiringSpotlight().oneDisplay.last, spot, "\(other)")
        }
    }

    func testTwoSpotlightsBecomeOneActiveSpeaker() {
        let t = LayoutTemplate(name: "T", oneDisplay: [piece(view(.spotlight)), piece(view(.spotlight))])
        XCTAssertEqual(t.retiringSpotlight().oneDisplay.compactMap { $0.kind.view }, [.activeSpeaker, .spotlight])
    }

    func testTheSecondDisplayIsMigratedToo() {
        let t = LayoutTemplate(name: "T", twoDisplays: TwoDisplay(second: [piece(view(.spotlight))]))
        XCTAssertEqual(t.retiringSpotlight().twoDisplays?.second.first?.kind, view(.activeSpeaker))
    }

    func testDecodingASavedWorkspaceMigratesIt() throws {
        let json = """
        {"id":"\(UUID())","name":"X","oneDisplay":[
          {"id":"\(UUID())","kind":{"type":"view","view":"spotlight","startsHidden":false},"rect":{"x":0,"y":0,"w":0.5,"h":0.5}}]}
        """
        let t = try JSONDecoder().decode(LayoutTemplate.self, from: Data(json.utf8))
        XCTAssertEqual(t.oneDisplay.first?.kind, view(.activeSpeaker))
    }

    func testOtherViewsAreLeftAlone() {
        let t = LayoutTemplate(name: "T", oneDisplay: [piece(view(.people)), piece(.chat)])
        XCTAssertEqual(t.retiringSpotlight(), t)
    }

    // MARK: Recording panel

    func testTheRecordingPanelRoundTripsWithItsOwnTypeName() throws {
        let p = piece(.recordingPanel, UnitRect(x: 0.5, y: 0, w: 0.25, h: 1))
        let data = try JSONEncoder().encode(p)
        XCTAssertEqual(try JSONDecoder().decode(LayoutPiece.self, from: data), p)
        let kind = try JSONEncoder().encode(LayoutPiece.Kind.recordingPanel)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: kind) as? [String: Any])
        XCTAssertEqual(json["type"] as? String, "recordingPanel")
    }

    func testOneRecordingPanelPerWorkspaceOnEitherDisplay() {
        let t = LayoutTemplate(name: "T")
        XCTAssertTrue(t.canAdd(.recordingPanel, to: .main))
        XCTAssertTrue(t.canAdd(.recordingPanel, to: .second))
        let has = LayoutTemplate(name: "T", oneDisplay: [piece(.recordingPanel)])
        XCTAssertFalse(has.canAdd(.recordingPanel, to: .main))
        XCTAssertFalse(has.canAdd(.recordingPanel, to: .second))
    }

    func testTheRecordingPanelWords() {
        XCTAssertEqual(WindowListRules.recordingPanelTitle, "Recording panel")
        XCTAssertEqual(WindowListRules.recordingPanelBlurb, "What is recorded, the scenes, Stage this")
        XCTAssertEqual(WindowListRules.recordingPanelSymbol, "film")
    }

    func testTheRecordingPanelHasASizeForTheListLayout() {
        let cells = LayoutGeometry.defaultCells(for: .recordingPanel)
        XCTAssertGreaterThan(cells.rows, cells.cols)
        let minimum = LayoutGeometry.minimumPoints(for: .recordingPanel)
        XCTAssertGreaterThanOrEqual(minimum.height, 240)
        XCTAssertLessThanOrEqual(minimum.width, 440)
    }

    func testItHasNoInspectorRowsAndOpensHiddenFromEveryoneUnlessTheOwnerSaysOtherwise() {
        XCTAssertEqual(PieceInspectorRules.rows(for: .recordingPanel, slot: .main), [])
        XCTAssertEqual(Visibility.onMyScreen(piece: piece(.recordingPanel)), .fixedOn(Visibility.onYourScreenReason))
        XCTAssertEqual(Visibility.everyoneSees(piece: piece(.recordingPanel), target: .wholeScreen), .off)
        var shown = piece(.recordingPanel)
        shown.opensHiddenFromShare = false
        XCTAssertEqual(Visibility.everyoneSees(piece: shown, target: .wholeScreen), .on)
    }

    func testItOpensOnlyWhereThePanelIsNotAlreadyShownElseWhere() {
        XCTAssertTrue(WindowListRules.opensAsOwnWindow(sideOpen: false, poppedOpen: false))
        XCTAssertFalse(WindowListRules.opensAsOwnWindow(sideOpen: true, poppedOpen: false))
        XCTAssertFalse(WindowListRules.opensAsOwnWindow(sideOpen: false, poppedOpen: true))
        // studio-recording R135: a pass the owner asked for moves it out of the side column; popped out stays.
        XCTAssertTrue(WindowListRules.opensAsOwnWindow(sideOpen: true, poppedOpen: false, explicitPass: true))
        XCTAssertFalse(WindowListRules.opensAsOwnWindow(sideOpen: false, poppedOpen: true, explicitPass: true))
    }
}
