import XCTest
import CoreGraphics
@testable import GreenroomTests

final class PresentationRulesTests: XCTestCase {
    func testSlideRequestsAreClampedIntoTheDeck() {
        XCTAssertEqual(PresentationRules.clampedSlide(-3, count: 12), 0)
        XCTAssertEqual(PresentationRules.clampedSlide(4, count: 12), 4)
        XCTAssertEqual(PresentationRules.clampedSlide(99, count: 12), 11)
        XCTAssertNil(PresentationRules.clampedSlide(0, count: 0), "no deck, no slide")
    }

    func testAPageIsDrawnInItsOwnShape() {
        XCTAssertEqual(PresentationRules.drawSize(page: CGSize(width: 960, height: 540), width: 1920), CGSize(width: 1920, height: 1080))
        XCTAssertEqual(PresentationRules.drawSize(page: CGSize(width: 612, height: 792), width: 1000), CGSize(width: 1000, height: 1294))
        XCTAssertEqual(PresentationRules.drawSize(page: .zero, width: 1920), CGSize(width: 1920, height: 1080))
    }

    func testRequestedWidthStaysInRange() {
        XCTAssertEqual(PresentationRules.requestedWidth(1), 64)
        XCTAssertEqual(PresentationRules.requestedWidth(1280), 1280)
        XCTAssertEqual(PresentationRules.requestedWidth(100_000), 4096)
    }

    func testFitNeverCropsAndCentres() {
        let slot = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        // A 4:3 slide in a 16:9 slot is pillarboxed.
        let four3 = PresentationRules.fitRect(content: CGSize(width: 1024, height: 768), in: slot)
        XCTAssertEqual(four3.height, 1080, accuracy: 0.001)
        XCTAssertEqual(four3.width, 1440, accuracy: 0.001)
        XCTAssertEqual(four3.midX, slot.midX, accuracy: 0.001)
        // A portrait page is pillarboxed hard; it stays inside.
        let portrait = PresentationRules.fitRect(content: CGSize(width: 612, height: 792), in: slot)
        XCTAssertTrue(slot.contains(portrait))
        // A wide one in a square slot is letterboxed.
        let wide = PresentationRules.fitRect(content: CGSize(width: 1920, height: 1080), in: CGRect(x: 10, y: 20, width: 500, height: 500))
        XCTAssertEqual(wide.width, 500, accuracy: 0.001)
        XCTAssertEqual(wide.midY, 270, accuracy: 0.001)
        XCTAssertEqual(PresentationRules.fitRect(content: .zero, in: slot), .zero)
    }

    func testStatusLines() {
        XCTAssertEqual(PresentationRules.statusText(.waiting), "Waiting for the presenter")
        XCTAssertEqual(PresentationRules.statusText(.slides(current: 3, count: 12)), "Slide 3 of 12")
        XCTAssertEqual(PresentationRules.statusText(.streaming), "Streaming from the presenter\u{2019}s browser")
        XCTAssertEqual(PresentationRules.statusText(.stopped), "Presenter stopped the presentation")
        XCTAssertEqual(PresentationRules.statusText(.disconnected), "Presenter disconnected")
        XCTAssertEqual(PresentationRules.linkText(nil), "Starting\u{2026}")
        XCTAssertEqual(PresentationRules.linkText(URL(string: "https://192.168.1.5:8443/present")), "https://192.168.1.5:8443/present")
    }

    func testStagePlansTheSlidesAsTheScreenWithoutCapture() {
        let plan = ShareSurfaceRules.plan(kind: .presentation)
        XCTAssertFalse(plan.capturesScreen, "no ScreenCaptureKit while slides are the source")
        XCTAssertTrue(plan.drawsPresentation)
        XCTAssertTrue(plan.plateHasPicture)
        XCTAssertEqual(ShareSurfaceRules.picked(plan, hasCapture: true, hasPage: true, hasPresentation: false), .nothing)
        XCTAssertEqual(ShareSurfaceRules.picked(plan, hasCapture: false, hasPage: false, hasPresentation: true), .presentation)
    }

    func testStageIsARecordStyleMode() {
        XCTAssertTrue(MeetingMode.stage.isRecordStyle)
        XCTAssertTrue(MeetingMode.record.isRecordStyle)
        XCTAssertFalse(MeetingMode.create.isRecordStyle)
        XCTAssertFalse(MeetingMode.join.isRecordStyle)
        XCTAssertEqual(MeetingMode.stage.tab.label, "Stage")
        XCTAssertEqual(MeetingMode.allCases.last, .stage)
    }

    // Spec: stage-mode S8 (widths snap to a few buckets; a small bounded cache)
    func testWidthBucketsSnapUp() {
        XCTAssertEqual(PresentationRules.widthBucket(64), 960)
        XCTAssertEqual(PresentationRules.widthBucket(960), 960)
        XCTAssertEqual(PresentationRules.widthBucket(961), 1280)
        XCTAssertEqual(PresentationRules.widthBucket(1920), 1920)
        XCTAssertEqual(PresentationRules.widthBucket(2000), 2560)
        XCTAssertEqual(PresentationRules.widthBucket(3000), 3840)
        XCTAssertEqual(PresentationRules.widthBucket(4096), 3840, "the biggest bucket is the ceiling")
        XCTAssertEqual(Set((200...4096).map(PresentationRules.widthBucket)).count, 5)
    }

    // Spec: stage-mode S8
    func testLRUCacheKeepsTheNewestAndDropsTheOldest() {
        var c = LRUCache<Int, String>(capacity: 3)
        for i in 1...3 { c.set("v\(i)", for: i) }
        XCTAssertEqual(c.value(for: 1), "v1")        // 1 is now the newest
        c.set("v4", for: 4)                            // drops 2, the oldest
        XCTAssertNil(c.value(for: 2))
        XCTAssertEqual(c.value(for: 1), "v1")
        XCTAssertEqual(c.value(for: 3), "v3")
        XCTAssertEqual(c.count, 3)
        c.set("v1b", for: 1)
        XCTAssertEqual(c.value(for: 1), "v1b")
        XCTAssertEqual(c.count, 3, "overwriting adds nothing")
        c.removeAll()
        XCTAssertEqual(c.count, 0)
        XCTAssertEqual(PresentationRules.maxCachedSlides, 12)
    }

    func testPresenterChipValue() {
        XCTAssertEqual(PresentationRules.presenterChipValue(.waiting), "Waiting")
        XCTAssertEqual(PresentationRules.presenterChipValue(.slides(current: 3, count: 12)), "Slide 3/12")
        XCTAssertEqual(PresentationRules.presenterChipValue(.streaming), "Live")
        XCTAssertEqual(PresentationRules.presenterChipValue(.stopped), "Stopped")
        XCTAssertEqual(PresentationRules.presenterChipValue(.disconnected), "Disconnected")
    }

    func testPresenterButtonSaysKnockingWhileSomebodyWaits() {
        let waiting = PresentationRules.presenterChipValue(.waiting)
        XCTAssertEqual(StageKnockRules.chipValue(base: waiting, knocks: [Knock(id: "a", label: "Maya")]), "Knocking")
        XCTAssertEqual(StageKnockRules.chipValue(base: PresentationRules.presenterChipValue(.streaming), knocks: []), "Live")
    }

    func testStatusCardWordsAndSize() {
        XCTAssertEqual(PresentationRules.StatusCard.stopped.title, "The presentation has stopped")
        XCTAssertEqual(PresentationRules.StatusCard.disconnected.title, "The presenter disconnected")
        XCTAssertEqual(PresentationRules.statusCardLine, "It comes back when they start again.")
        XCTAssertEqual(PresentationRules.statusCardSize, CGSize(width: 1920, height: 1080))
        for w in [PresentationRules.StatusCard.stopped.title, PresentationRules.StatusCard.disconnected.title, PresentationRules.statusCardLine] {
            XCTAssertFalse(w.lowercased().contains("class"), w)
        }
    }

    func testEveryStatusCardIsBlackInTheSlotAndNothingShowingHasItsLine() {
        for card in [PresentationRules.StatusCard.stopped, .disconnected, .waiting, .reconnecting, .blank] {
            XCTAssertEqual(PresentationRules.slotLook(for: card), .black, "\(card)")
        }
        XCTAssertEqual(PresentationRules.noScreenLine, "Presenter\u{2019}s screen: nothing showing")
        XCTAssertTrue(PresentationRules.keepsStateOnRejoin(card: .blank, slideDrawn: false), "the black stays until a new frame")
    }

    func testStatusCardTextFitsInsideTheCard() {
        // Title and line stacked must be a small part of the height, so the card reads as calm and never clips.
        let R = PresentationRules.self
        let block = (R.statusCardTitleFont + R.statusCardLineFont) * R.statusCardLineHeight + R.statusCardGap
        XCTAssertLessThan(block * 1920, 1080 * 0.3)
        XCTAssertGreaterThan(R.statusCardTitleFont, R.statusCardLineFont)
    }

    // Review: a PDF presenter coming back clears "The presenter disconnected".
    func testARejoinKeepsASlideOnlyWhenNoStatusCardIsUp() {
        typealias R = PresentationRules
        XCTAssertTrue(R.keepsStateOnRejoin(card: nil, slideDrawn: true))
        XCTAssertFalse(R.keepsStateOnRejoin(card: nil, slideDrawn: false))
        XCTAssertFalse(R.keepsStateOnRejoin(card: .disconnected, slideDrawn: true))
        XCTAssertTrue(R.keepsStateOnRejoin(card: .reconnecting, slideDrawn: true))
        XCTAssertFalse(R.keepsStateOnRejoin(card: .reconnecting, slideDrawn: false))
        XCTAssertTrue(R.keepsStateOnRejoin(card: .stopped, slideDrawn: false))
        XCTAssertTrue(R.keepsStateOnRejoin(card: .waiting, slideDrawn: false))
    }

    // S18.5: a dropped link shows a card with its own words, never the last frame held still.
    func testTheReconnectingCardHasItsOwnWords() {
        typealias C = PresentationRules.StatusCard
        XCTAssertEqual(C.reconnecting.title, "The presenter is reconnecting")
        XCTAssertEqual(C.reconnecting.line, PresentationRules.reconnectingCardLine)
        XCTAssertEqual(C.disconnected.line, PresentationRules.statusCardLine)
    }
}
