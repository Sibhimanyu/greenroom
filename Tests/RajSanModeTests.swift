import XCTest
import CoreGraphics

/// layouts-builder R53: Raj San Mode is three displays (browser + Chat shared; Recording panel + Gallery for the
/// owner; the Projector), and R51.4: the Recording panel takes its rectangle's size.
final class RajSanModeTests: XCTestCase {
    private let main = LayoutScreen(id: "MAIN", name: "Built-in", visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875), isMain: true)
    private let left = LayoutScreen(id: "LEFT", name: "Left", visibleFrame: CGRect(x: -1920, y: 0, width: 1920, height: 1050), isMain: false)
    private let right = LayoutScreen(id: "RIGHT", name: "Right", visibleFrame: CGRect(x: 1440, y: 0, width: 1920, height: 1050), isMain: false)
    private let ph: CGFloat = 900

    private var raj: LayoutTemplate { LayoutLibrary.shipped(LayoutLibrary.rajMode)! }

    // MARK: The shipped arrangement

    func testTheMainDisplayIsTheBrowserWithChatAtTheTopRight() {
        let pieces = raj.oneDisplay
        XCTAssertEqual(pieces.count, 2)
        XCTAssertEqual(pieces[0].kind.app?.bundleID, LayoutLibrary.builtInBrowserBundleID)
        XCTAssertEqual(pieces[0].rect, UnitRect(x: 0, y: 0, w: 0.75, h: 1))
        XCTAssertTrue(pieces[1].kind.isChat)
        XCTAssertEqual(pieces[1].rect, UnitRect(x: 0.75, y: 0, w: 0.25, h: 7.0 / 12))
        XCTAssertFalse(LayoutGeometry.hasOverlap(pieces[0].rect, with: [pieces[1].rect]))
    }

    func testTheSecondDisplayIsTheRecordingPanelAThirdAndTheGalleryTwoThirds() {
        let pieces = raj.extraDisplays[0].pieces
        XCTAssertEqual(pieces.count, 2)
        XCTAssertTrue(pieces[0].kind.isRecordingPanel)
        XCTAssertEqual(pieces[0].rect, UnitRect(x: 0, y: 0, w: 1.0 / 3, h: 1))
        XCTAssertEqual(pieces[1].kind.view, .gallery)
        XCTAssertEqual(pieces[1].rect, UnitRect(x: 1.0 / 3, y: 0, w: 2.0 / 3, h: 1))
        XCTAssertFalse(LayoutGeometry.hasOverlap(pieces[0].rect, with: [pieces[1].rect]))
        XCTAssertEqual(pieces[0].rect.maxX, pieces[1].rect.x, accuracy: 1e-9, "they tile with no gap")
        XCTAssertEqual(pieces[1].rect.maxX, 1, accuracy: 1e-9)
    }

    func testTheThirdDisplayIsTheProjectorFullScreen() {
        XCTAssertEqual(raj.extraDisplays[1].pieces.count, 1)
        XCTAssertTrue(raj.extraDisplays[1].pieces[0].kind.isRoomScreen)
        XCTAssertEqual(raj.extraDisplays[1].pieces[0].rect, .full)
        XCTAssertEqual(raj.extraDisplays.map(\.displayUUID), ["", ""], "automatic displays, no one's saved id")
        XCTAssertEqual(raj.displayCount, 3)
        XCTAssertEqual(raj.usedDisplayCount, 3)
    }

    func testEveryPieceMeetsItsMinimumOnATypicalDisplay() {
        for (slot, size) in [(LayoutSlot.main, CGSize(width: 1440, height: 875)), (.extra(0), CGSize(width: 1920, height: 1050)),
                             (.extra(1), CGSize(width: 1920, height: 1050))] {
            for piece in raj.pieces(for: slot) {
                let min = LayoutGeometry.minimumPoints(for: piece.kind)
                XCTAssertGreaterThanOrEqual(piece.rect.w * size.width, min.width, "\(piece.kind) width")
                XCTAssertGreaterThanOrEqual(piece.rect.h * size.height, min.height, "\(piece.kind) height")
            }
        }
    }

    func testItsBlurb() {
        XCTAssertEqual(LayoutLibrary.description(forStarter: LayoutLibrary.rajMode),
                       "Share the browser with chat; your Recording panel and everyone on the second screen; the audience screen on the third.")
    }

    // MARK: Fewer displays connected

    func testThreeDisplaysPlaceEverythingAndTheProjectorHasItsOwn() {
        let r = LayoutResolver.resolve(raj, screens: [main, right, left], primaryHeight: ph)
        XCTAssertEqual(r.placed.count, 5)
        XCTAssertEqual(r.recordingPanel?.screen.id, "LEFT")
        XCTAssertEqual(r.placed.first { $0.piece.kind.view == .gallery }?.screen.id, "LEFT")
        XCTAssertEqual(r.roomScreen?.screen.id, "RIGHT")
        XCTAssertEqual(r.chat?.screen.id, "MAIN")
    }

    func testTwoDisplaysSkipTheProjectorAndNothingElseChanges() {
        let r = LayoutResolver.resolve(raj, screens: [main, right], primaryHeight: ph)
        XCTAssertNil(r.roomScreen, "no window for the audience screen")
        XCTAssertEqual(r.placed.count, 4)
        XCTAssertEqual(r.recordingPanel?.screen.id, "RIGHT")
        XCTAssertEqual(r.placed.first { $0.piece.kind.view == .gallery }?.screen.id, "RIGHT")
        XCTAssertNotNil(r.chat)
        XCTAssertTrue(r.notes.isEmpty)
    }

    func testOneDisplayIsTheMainArrangementOnly() {
        let r = LayoutResolver.resolve(raj, screens: [main], primaryHeight: ph)
        XCTAssertEqual(r.variant, .oneDisplay)
        XCTAssertEqual(r.placed.count, 2)
        XCTAssertNil(r.recordingPanel)
        XCTAssertNil(r.roomScreen)
        XCTAssertNotNil(r.chat)
    }

    func testTheHomeLineSaysThreeDisplaysWhenNotAllAreConnected() {
        XCTAssertEqual(LayoutPanelRules.displaysNote(used: raj.usedDisplayCount, usedConnected: 1), "Uses 3 displays when connected")
        XCTAssertEqual(LayoutPanelRules.displaysNote(used: raj.usedDisplayCount, usedConnected: 2), "Uses 3 displays when connected")
        XCTAssertEqual(LayoutPanelRules.displaysNote(used: raj.usedDisplayCount, usedConnected: 3), "Using 3 displays")
    }

    // MARK: Users who have the old Raj

    private func previousRaj() -> LayoutTemplate {
        var t = raj
        t.extraDisplays = [ExtraDisplay(pieces: [LayoutPiece(kind: .meeting(fillsDisplay: true, startsHidden: false), rect: .full)])]
        return t
    }

    private func suite() -> UserDefaults {
        let name = "raj-three-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    func testAnUneditedPreviousRajBecomesTheNewOneKeepingItsIdAndSelection() {
        let old = previousRaj()
        var lib = LayoutLibrary(templates: [LayoutLibrary.shipped(LayoutLibrary.leaveAlone)!, old], activeID: old.id)
        XCTAssertTrue(lib.migrateRajThreeDisplays(defaults: suite(), save: { _ in true }))
        let now = lib.template(id: old.id)!
        XCTAssertEqual(now.displayCount, 3)
        XCTAssertTrue(now.isAsShipped)
        XCTAssertEqual(lib.activeID, old.id)
    }

    func testAnEditedRajStaysTheOwners() {
        var edited = previousRaj()
        edited.oneDisplay[1].rect = UnitRect(x: 0.75, y: 0, w: 0.25, h: 0.5)
        var lib = LayoutLibrary(templates: [edited])
        lib.migrateRajThreeDisplays(defaults: suite(), save: { _ in true })
        XCTAssertEqual(lib.templates[0], edited)
        var renamed = previousRaj(); renamed.name = "My Raj"
        var lib2 = LayoutLibrary(templates: [renamed])
        lib2.migrateRajThreeDisplays(defaults: suite(), save: { _ in true })
        XCTAssertEqual(lib2.templates[0], renamed)
    }

    func testItRunsOnceAndOnlyAfterASuccessfulSave() {
        let d = suite()
        var lib = LayoutLibrary(templates: [previousRaj()])
        XCTAssertFalse(lib.migrateRajThreeDisplays(defaults: d, save: { _ in false }))
        XCTAssertFalse(d.bool(forKey: LayoutLibrary.rajThreeDisplaysMigratedKey))
        XCTAssertTrue(lib.migrateRajThreeDisplays(defaults: d, save: { _ in true }))
        XCTAssertFalse(lib.migrateRajThreeDisplays(defaults: d, save: { _ in true }), "once")
    }

    func testRestoreOriginalBringsBackTheThreeDisplayOne() {
        var lib = LayoutLibrary(templates: [previousRaj()])
        let id = lib.templates[0].id
        XCTAssertTrue(lib.restoreOriginal(id))
        XCTAssertEqual(lib.template(id: id)?.displayCount, 3)
    }

    // MARK: The Recording panel takes its box (R51.4)

    func testThePanelTakesItsRectanglesFullSize() {
        let size = RecordingPanelRules.placedSize(rect: CGSize(width: 640, height: 1050), visible: CGSize(width: 1920, height: 1025))
        XCTAssertEqual(size, CGSize(width: 640, height: 1025), "the height is clamped to the screen")
    }

    func testThePanelNeverGoesBelowItsMinimumOrPastTheScreen() {
        XCTAssertEqual(RecordingPanelRules.placedSize(rect: CGSize(width: 200, height: 100), visible: CGSize(width: 1920, height: 1000)),
                       CGSize(width: 360, height: 400))
        XCTAssertEqual(RecordingPanelRules.placedSize(rect: CGSize(width: 5000, height: 600), visible: CGSize(width: 1440, height: 875)),
                       CGSize(width: 1440, height: 600))
    }

    func testTheListLayoutAdaptsToTheWidthItGets() {
        XCTAssertEqual(PanelListRules.layout(width: 480), .stacked)
        XCTAssertEqual(PanelListRules.layout(width: 640), .beside)
    }
}
