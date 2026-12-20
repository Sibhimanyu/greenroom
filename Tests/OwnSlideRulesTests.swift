import CoreGraphics
import XCTest

/// docs/specs/stage-mode.md S15: the host's own slides.
final class OwnSlideRulesTests: XCTestCase {
    private typealias R = OwnSlideRules

    private let a = R.Item(id: "a", name: "Intro", file: "a.png")
    private let b = R.Item(id: "b", name: "Agenda", file: "b.png")

    func testAcceptsImagesAndPDFsOnly() {
        for e in ["png", "JPG", "jpeg", "HEIC", "heif", "pdf", "PDF"] { XCTAssertTrue(R.accepts(fileExtension: e), e) }
        for e in ["gif", "txt", "key", ""] { XCTAssertFalse(R.accepts(fileExtension: e), e) }
        XCTAssertTrue(R.isPDF(fileExtension: "Pdf"))
        XCTAssertFalse(R.isPDF(fileExtension: "png"))
    }

    func testNamesComeFromTheFileName() {
        XCTAssertEqual(R.baseName(fileName: "Intro.png"), "Intro")
        XCTAssertEqual(R.baseName(fileName: "Opening slide.v2.jpg"), "Opening slide.v2")
        XCTAssertEqual(R.baseName(fileName: ".png"), "Slide")
        XCTAssertEqual(R.baseName(fileName: "  .pdf"), "Slide")
    }

    func testPDFPagesAreNumberedOnlyWhenThereAreSeveral() {
        XCTAssertEqual(R.names(base: "Intro", pages: 1), ["Intro"])
        XCTAssertEqual(R.names(base: "Intro", pages: 3), ["Intro \u{00B7} 1", "Intro \u{00B7} 2", "Intro \u{00B7} 3"])
        XCTAssertEqual(R.names(base: "Intro", pages: 0), ["Intro"])
    }

    func testFitSizeKeepsTheShapeInsideTheProgram() {
        XCTAssertEqual(R.fitSize(page: CGSize(width: 612, height: 792)), CGSize(width: 835, height: 1080))   // portrait
        XCTAssertEqual(R.fitSize(page: CGSize(width: 960, height: 540)), CGSize(width: 1920, height: 1080))
        XCTAssertEqual(R.fitSize(page: CGSize(width: 4000, height: 1000)), CGSize(width: 1920, height: 480))
        XCTAssertEqual(R.fitSize(page: .zero), R.drawBox)
    }

    func testScreenRowStartsWithThePresenterAndLightsExactlyOne() {
        let none = R.cards([a, b], onAir: nil)
        XCTAssertEqual(none.map(\.title), ["Presenter\u{2019}s screen", "Intro", "Agenda"])
        XCTAssertEqual(none.map(\.onAir), [true, false, false])
        XCTAssertEqual(none.map(\.isPresenter), [true, false, false])
        let live = R.cards([a, b], onAir: .init(id: "b"))
        XCTAssertEqual(live.map(\.onAir), [false, false, true])
        // a source that is no longer in the list is the presenter's screen
        XCTAssertEqual(R.cards([a], onAir: .init(id: "gone")).map(\.onAir), [true, false])
    }

    func testPickingASlideOrThePresenterChangesOnlyTheScreenSource() {
        XCTAssertEqual(R.picking("a", current: nil), .init(id: "a"))
        XCTAssertEqual(R.picking("b", current: .init(id: "a")), .init(id: "b"))
        XCTAssertEqual(R.picking("a", current: .init(id: "a")), .init(id: "a"))
        XCTAssertNil(R.picking(R.presenterID, current: .init(id: "a")))
    }

    func testRemovingTheSlideOnAirFallsBackToThePresenter() {
        let r1 = R.removing("a", from: [a, b], onAir: .init(id: "a"))
        XCTAssertEqual(r1.items, [b]); XCTAssertNil(r1.onAir)
        XCTAssertTrue(R.cards(r1.items, onAir: r1.onAir)[0].onAir)
        let r2 = R.removing("b", from: [a, b], onAir: .init(id: "a"))
        XCTAssertEqual(r2.items, [a]); XCTAssertEqual(r2.onAir, .init(id: "a"))
    }

    func testCardNamesAreCleanedOfHashesAndExtensions() {
        XCTAssertEqual(R.displayTitle("32210dd9f484-IMG_1586", position: 1), "IMG_1586")
        XCTAssertEqual(R.displayTitle("32210dd9f484-IMG_1586.png", position: 1), "IMG_1586")
        XCTAssertEqual(R.displayTitle("Intro \u{00B7} 2", position: 4), "Intro \u{00B7} 2")
        XCTAssertEqual(R.displayTitle("Q3-plan", position: 2), "Q3-plan")
        XCTAssertEqual(R.displayTitle("Slide", position: 2), "Slide 2")
        XCTAssertEqual(R.displayTitle("32210dd9f484", position: 3), "Slide 3")
        XCTAssertEqual(R.displayTitle("  ", position: 1), "Slide 1")
    }

    func testAMissingFileDropsItsSlide() {
        XCTAssertEqual(R.keeping([a, b], existing: ["b.png"]), [b])
    }

    func testATallSlideGetsAWideCanvasSoCardsOnItStayReadable() {
        XCTAssertEqual(OwnSlideRules.canvas(for: CGSize(width: 886, height: 1920)), CGSize(width: 3413, height: 1920))
        XCTAssertEqual(OwnSlideRules.canvas(for: CGSize(width: 1000, height: 1000)), CGSize(width: 1778, height: 1000))
        XCTAssertNil(OwnSlideRules.canvas(for: CGSize(width: 1440, height: 1080)), "4:3 stays as it is")
        XCTAssertNil(OwnSlideRules.canvas(for: CGSize(width: 1920, height: 1080)))
        XCTAssertNil(OwnSlideRules.canvas(for: .zero))
    }

    // MARK: several presenters (stage-webrtc S28)

    func testSeveralPresentersAreEachACardWithTheOnAirOneLit() {
        let tiles = HotSwitchRules.tiles([.init(slot: 1, name: "Priya"), .init(slot: 2, name: "Marcus"), .init(slot: 3, name: "Lena")], onAir: 2)
        let slide = OwnSlideRules.Item(id: "s1", name: "Welcome", file: "s1.png")
        let cards = OwnSlideRules.cards([slide], onAir: nil, presenters: tiles, presenterOnAir: 2)
        XCTAssertEqual(cards.map(\.id), ["presenter", "presenter2", "presenter3", "s1"])
        XCTAssertEqual(cards.map(\.title), ["Priya", "Marcus", "Lena", "Welcome"])
        XCTAssertEqual(cards.map(\.onAir), [false, true, false, false])
        XCTAssertEqual(cards.map(\.standby), [true, false, true, false])
        XCTAssertEqual(cards.prefix(3).map(\.isPresenter), [true, true, true])
        XCTAssertEqual(cards.prefix(3).map(\.slot), [1, 2, 3])
    }

    func testAnOwnSlideOnTheScreenLightsNoPresenter() {
        let tiles = HotSwitchRules.tiles([.init(slot: 1, name: "A"), .init(slot: 2, name: "B")], onAir: 1)
        let slide = OwnSlideRules.Item(id: "s1", name: "Welcome", file: "s1.png")
        let cards = OwnSlideRules.cards([slide], onAir: .init(id: "s1"), presenters: tiles, presenterOnAir: 1)
        XCTAssertEqual(cards.map(\.onAir), [false, false, true])
    }

    func testOnePresenterIsTheOldSingleCard() {
        let tiles = HotSwitchRules.tiles([.init(slot: 2, name: "Only")], onAir: 2)
        let cards = OwnSlideRules.cards([], onAir: nil, presenters: tiles, presenterOnAir: 2)
        XCTAssertEqual(cards.map(\.id), ["presenter"])
        XCTAssertEqual(cards.first?.title, OwnSlideRules.presenterTitle)
        XCTAssertNil(cards.first?.slot)
        XCTAssertEqual(cards.first?.person, "Only", "the person's name rides along for the crew snapshot")
        var bare = cards[0]; bare.person = nil
        XCTAssertEqual(OwnSlideRules.cards([], onAir: nil), [bare], "same as the call without presenters, bar the name")
    }

    func testPickingAnyPresenterCardMakesThePresenterTheSource() {
        for id in ["presenter", "presenter2", "presenter4"] {
            XCTAssertNil(OwnSlideRules.picking(id, current: .init(id: "s1")), id)
            XCTAssertTrue(OwnSlideRules.isPresenterCard(id))
        }
        XCTAssertFalse(OwnSlideRules.isPresenterCard("s1"))
        XCTAssertFalse(OwnSlideRules.isPresenterCard("presenter5"))
    }
}
