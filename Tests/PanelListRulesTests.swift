import XCTest

// Spec: studio-recording R53, the Recording panel as a list: the rows, their states and reasons, the words, the layout.
final class PanelListRulesTests: XCTestCase {
    private typealias R = PanelListRules
    private let ana = PanelPerson(id: 10, name: "Ana")
    private let ben = PanelPerson(id: 11, name: "Ben")
    private let me = PanelPerson(id: SpeakerDwell.owner, name: "Me")

    private func tiles(others: [PanelPerson], sharer: UInt32?? = .none, live: Shot = .myStage, queued: Shot? = nil,
                       recent: [UInt32] = [], library: ShotLibrary = ShotLibrary(), recordMode: Bool = false) -> [ShotTile] {
        let share: ShotTileRules.Share? = sharer.map { ShotTileRules.Share(sharerID: $0) }
        return ShotTileRules.tiles(others: others, owner: me, share: share, recentSpeakers: recent, live: live, queued: queued,
                                   corner: .bottomRight, widthFraction: 0.25, library: library, mode: recordMode ? .record : .meeting)
    }

    private func rows(others: [PanelPerson]? = nil, sharer: UInt32?? = .none, live: Shot = .myStage, queued: Shot? = nil,
                      recent: [UInt32] = [], library: ShotLibrary = ShotLibrary(), recordMode: Bool = false) -> [PanelListRow] {
        R.rows(tiles: tiles(others: others ?? [ana, ben], sharer: sharer, live: live, queued: queued, recent: recent, library: library, recordMode: recordMode),
               library: library, mode: recordMode ? .record : .meeting)
    }

    // Spec: studio-recording R53.2
    func testScenesComeInTheStripOrderThenTheAutomaticTiles() {
        let r = rows(sharer: .some(10), recent: [10, 11])
        XCTAssertEqual(r.compactMap(\.key), Array(1...9), "the first nine rows have the keys 1 to 9, in order")
        XCTAssertEqual(r.first?.name, "Active speaker")
        XCTAssertTrue(r.contains { $0.name == "Ana" }, "the automatic one-person tile is a row")
        XCTAssertTrue(r.contains { $0.name == "Share + Ana" })
    }

    // Spec: studio-recording R53.2
    func testTheLiveRowIsOnAirAndTheLinedUpOneIsNext() {
        let r = rows(sharer: .some(10), live: .everyone, queued: .onePerson(10), recent: [10, 11])
        XCTAssertEqual(r.filter { $0.state == .onAir }.map(\.name), ["Everyone"])
        XCTAssertEqual(r.filter { $0.state == .next }.map(\.name), ["Ana"])
        XCTAssertEqual(r.filter { $0.state == .idle }.count, r.count - 2)
        XCTAssertTrue(r.allSatisfy(\.isEnabled))
    }

    // Spec: studio-recording R53.2
    func testASceneThatCannotShowIsListedDimmedWithWhy() {
        let r = rows(others: [], sharer: .none)
        let share = r.first { $0.name == "Share + camera" }
        XCTAssertEqual(share?.state, .unavailable("Needs a shared screen"))
        XCTAssertEqual(share?.isEnabled, false)
        XCTAssertEqual(r.first { $0.name == "Active speaker" }?.state, .unavailable("Needs someone else"))
        XCTAssertEqual(r.first { $0.name == "Everyone" }?.state, .unavailable("Needs someone else"))
        XCTAssertEqual(r.first { $0.name == "Side by side" }?.state, .unavailable("Needs two speakers"))
        XCTAssertEqual(r.first { $0.name == "Me" }?.isEnabled, true)
        XCTAssertEqual(r.compactMap(\.key), r.compactMap(\.key).sorted(), "dimmed rows keep their place in the strip")
    }

    // Spec: studio-recording R123 (P1): a share tile with no picture yet says it waits, by name.
    func testAShareSceneWaitingForItsPictureSaysSo() {
        let waiting = ShotTileRules.tiles(others: [ana, ben], owner: me, share: .init(sharerID: 10, waiting: true), recentSpeakers: [],
                                          live: .myStage, queued: nil, corner: .bottomRight, widthFraction: 0.25, library: ShotLibrary(),
                                          mode: .meeting)
        let r = R.rows(tiles: waiting, library: ShotLibrary(), mode: .meeting, people: [ana, ben])
        let share = r.first { $0.name == "Share + Ana" }
        XCTAssertEqual(share?.waiting, "Waiting for Ana's screen")
        XCTAssertEqual(share.flatMap { R.stateText($0, monitor: .idle) }, "Waiting for Ana's screen")
        XCTAssertEqual(share?.isEnabled, true, "it can still be lined up")
        XCTAssertNil(r.first { $0.name == "Me" }?.waiting)
        let nameless = R.rows(tiles: waiting, library: ShotLibrary(), mode: .meeting)
        XCTAssertEqual(nameless.first { $0.name == "Share + Ana" }?.waiting, "Waiting for the shared screen")
        let arrived = ShotTileRules.tiles(others: [ana, ben], owner: me, share: .init(sharerID: 10), recentSpeakers: [], live: .myStage,
                                          queued: nil, corner: .bottomRight, widthFraction: 0.25, library: ShotLibrary(), mode: .meeting)
        XCTAssertTrue(R.rows(tiles: arrived, library: ShotLibrary(), mode: .meeting, people: [ana]).allSatisfy { $0.waiting == nil })
    }

    // Spec: studio-recording R53.2
    func testASceneThatCanShowIsNotDimmed() {
        let r = rows(sharer: .some(10), recent: [10, 11])
        XCTAssertFalse(r.contains { if case .unavailable = $0.state { return true } else { return false } })
    }

    // Spec: studio-recording R53.6
    func testARecordTakeLeavesOutWhatNeedsAMeetingAndDimsTheShareScene() {
        let r = rows(others: [], recordMode: true)
        XCTAssertFalse(r.contains { $0.name == "Active speaker" || $0.name == "Everyone" || $0.name == "Side by side" })
        XCTAssertEqual(r.first { $0.name == "Share + camera" }?.state, .unavailable("Needs a shared screen"))
        XCTAssertEqual(r.first { $0.name == "Me" }?.isEnabled, true)
    }

    // Spec: studio-recording R53.6
    func testMoreThanNineRowsLeaveTheRestWithoutAKey() {
        let many = (0..<6).map { PanelPerson(id: UInt32(20 + $0), name: "P\($0)") }
        let r = rows(others: many, sharer: .some(20), recent: [20, 21])
        XCTAssertGreaterThan(r.count, 9)
        XCTAssertEqual(r.prefix(9).compactMap(\.key), Array(1...9))
        XCTAssertTrue(r.dropFirst(9).allSatisfy { $0.key == nil })
    }

    // Spec: studio-recording R53.6
    func testASceneDeletedWhileLinedUpHasNoRowAndNothingIsNext() {
        var library = ShotLibrary()
        let design = ShotDesign(id: "custom-1", name: "Talk", boxes: [ShotBox(role: .myCamera, rect: UnitRect(x: 0, y: 0, w: 0.5, h: 0.5))])
        library.saved = [design]
        let linedUp: Shot = .design(design)
        XCTAssertEqual(rows(queued: linedUp, library: library).filter { $0.state == .next }.map(\.name), ["Talk"])
        let gone = rows(queued: linedUp, library: ShotLibrary())
        XCTAssertFalse(gone.contains { $0.name == "Talk" })
        XCTAssertTrue(gone.filter { $0.state == .next }.isEmpty, "no row is Next, so the Next picture shows its empty line")
    }

    // Spec: studio-recording R53.2
    func testTheStateWordsFollowTheTake() {
        XCTAssertEqual(R.stateText(.onAir, monitor: .recording), "On air")
        XCTAssertEqual(R.stateText(.onAir, monitor: .paused), "Paused")
        XCTAssertEqual(R.stateText(.onAir, monitor: .idle), "Starts here")
        XCTAssertEqual(R.stateText(.next, monitor: .recording), "Next")
        XCTAssertNil(R.stateText(.idle, monitor: .recording))
        XCTAssertEqual(R.stateText(.unavailable("Needs two speakers"), monitor: .recording), "Needs two speakers")
    }

    // Spec: studio-recording R53.2
    func testVoiceOverReadsADimmedRowWithItsReason() {
        let row = PanelListRow(id: "scene-sideBySide", name: "Side by side", key: 5, state: .unavailable("Needs two speakers"), tileID: nil)
        XCTAssertEqual(R.spoken(row, monitor: .recording), "Scene 5, Side by side, unavailable, needs two speakers")
        let live = PanelListRow(id: "x", name: "Share + Ana", key: 4, state: .onAir, tileID: "x")
        XCTAssertEqual(R.spoken(live, monitor: .recording), "Scene 4, Share plus Ana, recording now")
    }

    // Spec: studio-recording R53.5
    func testTheListIsAsTallAsItsRowsUpToSixWhenStacked() {
        XCTAssertEqual(R.listHeight(rows: 5, layout: .stacked).min, 160)
        XCTAssertEqual(R.listHeight(rows: 5, layout: .stacked).max, 160)
        XCTAssertEqual(R.listHeight(rows: 14, layout: .stacked).max, 192, "six rows, then it scrolls")
        XCTAssertEqual(R.listHeight(rows: 0, layout: .stacked).max, 0)
        XCTAssertEqual(R.listHeight(rows: 14, layout: .beside).max, 448)
        XCTAssertEqual(R.listHeight(rows: 14, layout: .beside).min, 128, "gives way to the section down to four rows")
        XCTAssertEqual(R.listHeight(rows: 2, layout: .beside).min, 64)
    }

    // Spec: studio-recording R53.5
    func testTheLayoutStacksInTheSidePanelAndGoesBesideInAWideWindow() {
        XCTAssertEqual(R.layout(width: 300), .stacked)
        XCTAssertEqual(R.layout(width: 400), .stacked)
        XCTAssertEqual(R.layout(width: 639), .stacked)
        XCTAssertEqual(R.layout(width: 640), .beside)
        XCTAssertEqual(R.pictureWidth(contentWidth: 1000, columnGap: 20), 680, "R87.2: no fixed cap, the pictures take what the list leaves")
        XCTAssertEqual(R.pictureWidth(contentWidth: 640, columnGap: 20), 320)
        XCTAssertEqual(R.pictureWidth(contentWidth: 100, columnGap: 20), 0)
        XCTAssertEqual(R.pictureWidth(contentWidth: 1000, columnGap: 20, height: 1400), 680, "a tall window lets them grow to the width")
        XCTAssertEqual(R.pictureWidth(contentWidth: 1000, columnGap: 20, height: 700), 471, "a short window makes the pictures smaller so both and the controls fit")
        XCTAssertEqual(R.pictureWidth(contentWidth: 1000, columnGap: 20, height: 300), 240, "never smaller than the floor")
    }

    // Spec: studio-recording R87.1
    func testATallWindowStacksSoTheRecordingPictureIsBig() {
        // The owner's window: about 950 x 1570, five rows. Beside would give two 598-wide pictures and empty space under them.
        XCTAssertEqual(R.layout(width: 950, height: 1570, rows: 5), .stacked)
        XCTAssertEqual(R.layout(width: 1000, height: 700, rows: 5), .beside, "a landscape window keeps both pictures side by side with the list")
        XCTAssertEqual(R.layout(width: 1440, height: 900, rows: 5), .beside)
        XCTAssertEqual(R.layout(width: 600, height: 1570, rows: 5), .stacked, "narrow is always stacked")
        XCTAssertEqual(R.layout(width: 950, height: nil, rows: 5), .beside, "not measured yet: by width, as before")
    }
}
