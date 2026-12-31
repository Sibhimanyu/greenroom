import CoreImage
import XCTest

/// Day 29: the audience screen on a presenter\u{2019}s laptop. Which way it goes, the mark each picture carries, the rate
/// on a weak link, and the picture with the laptop\u{2019}s own screen left out, drawn by the audience renderer.
final class RoomLaptopAudienceTests: XCTestCase {
    private let page = CGSize(width: 1920, height: 1080)
    private let screen = CGRect(x: 40, y: 230, width: 1100, height: 620)

    private func facts(_ change: (inout RoomLaptopFacts) -> Void = { _ in }) -> RoomLaptopFacts {
        var f = RoomLaptopFacts()
        f.screens = [.init(yours: true, pixels: screen, radius: 36)]
        f.others = true
        change(&f)
        return f
    }

    private func mode(_ change: (inout RoomLaptopFacts) -> Void = { _ in }) -> RoomLaptopMode {
        RoomLaptopPictureRules.mode(facts(change))
    }

    // MARK: Which of the three

    func testTheirScreenAloneIsTodaysPicture() {
        XCTAssertEqual(mode { $0.others = false }, .own)
    }

    func testTheirScreenAmongOtherThingsIsAroundIt() {
        guard case .around(let place) = mode() else { return XCTFail("not around") }
        XCTAssertEqual(place.rect.minX, 40.0 / 1920, accuracy: 0.0001)
        XCTAssertEqual(place.rect.minY, 230.0 / 1080, accuracy: 0.0001)
        XCTAssertEqual(place.rect.width, 1100.0 / 1920, accuracy: 0.0001)
        XCTAssertEqual(place.radius, 36.0 / 1920, accuracy: 0.0001)
        XCTAssertTrue(place.fit)
    }

    func testAnythingElseIsTheFinishedPicture() {
        XCTAssertEqual(mode { $0.screens[0].yours = false }, .whole(holdsYours: false), "somebody else\u{2019}s")
        XCTAssertEqual(mode { $0.screens = [] }, .whole(holdsYours: false), "no screen")
        XCTAssertEqual(mode { $0.over = [CGRect(x: 1000, y: 700, width: 300, height: 300)] }, .whole(holdsYours: true), "covered")
        XCTAssertEqual(mode { $0.screens[0].odd = true }, .whole(holdsYours: true), "a circle or cutout")
        XCTAssertEqual(mode { $0.screens[0].faded = true }, .whole(holdsYours: true), "fading in")
        XCTAssertEqual(mode { $0.screens = []; $0.yoursInside = true }, .whole(holdsYours: true), "in the recording")
        XCTAssertEqual(mode { $0.screens.append(.init(yours: false, pixels: .zero)) }, .whole(holdsYours: true), "two")
    }

    func testSomethingThatOnlyTouchesIsNotOverIt() {
        guard case .around = mode({ $0.over = [CGRect(x: self.screen.maxX, y: 0, width: 400, height: 1080)] }) else {
            return XCTFail("touching")
        }
    }

    func testAnOlderPageAndTheSharedDisplayGetTodays() {
        XCTAssertEqual(mode { $0.pageCan = false }, .own)
        XCTAssertEqual(mode { $0.sharesThatDisplay = true }, .own)
    }

    func testSentOnlyWhileTheyHaveTheScreenAndItIsNotTheirOwn() {
        XCTAssertFalse(RoomLaptopPictureRules.sends(mode(), onTheirScreen: false))
        XCTAssertFalse(RoomLaptopPictureRules.sends(.own, onTheirScreen: true))
        XCTAssertTrue(RoomLaptopPictureRules.sends(mode(), onTheirScreen: true))
    }

    func testThePageKeepsTheLastPictureFiveSeconds() {
        XCTAssertFalse(RoomLaptopPictureRules.pageGivesUp(lastPicture: 100, now: 105))
        XCTAssertTrue(RoomLaptopPictureRules.pageGivesUp(lastPicture: 100, now: 105.1))
        XCTAssertTrue(RoomLaptopPictureRules.pageGivesUp(lastPicture: nil, now: 0))
    }

    // MARK: The rate

    func testAWeakLinkStepsDownAndAGoodOneStepsBackUp() {
        var rate = RoomLaptopRate()
        XCTAssertEqual([rate.height, rate.fps(moving: true), rate.fps(moving: false)], [1080, 30, 15])
        rate.heard(weak: true, now: 0)
        rate.heard(weak: true, now: 1.9)
        XCTAssertEqual(rate.step, .full)
        rate.heard(weak: true, now: 2)
        XCTAssertEqual([rate.height, rate.fps(moving: true)], [1080, 15])
        rate.heard(weak: true, now: 4)
        XCTAssertEqual([rate.height, rate.fps(moving: true)], [720, 15])
        rate.heard(weak: true, now: 10)
        XCTAssertEqual(rate.step, .small)
        rate.heard(weak: false, now: 11)
        rate.heard(weak: false, now: 20.9)
        XCTAssertEqual(rate.step, .small)
        rate.heard(weak: false, now: 21)
        XCTAssertEqual(rate.step, .slow)
        rate.heard(weak: true, now: 22)
        rate.heard(weak: false, now: 23)
        rate.heard(weak: false, now: 33)
        XCTAssertEqual(rate.step, .full)
    }

    // MARK: The mark

    func testAMarkSaysThePlaceAndComesBack() throws {
        let made = try XCTUnwrap(RoomLaptopMark(mode(), picture: 7, frame: 65_537))
        XCTAssertEqual(made.bits.count, RoomLaptopMark.cells)
        let read = try XCTUnwrap(RoomLaptopMark(bits: made.bits))
        XCTAssertEqual(read, made)
        XCTAssertEqual([read.picture, read.frame], [7, 1])
        let place = try XCTUnwrap(read.place)
        // Under half a line of a 1080 page.
        XCTAssertEqual(place.rect.minX * 1920, screen.minX, accuracy: 0.5)
        XCTAssertEqual(place.rect.maxY * 1080, screen.maxY, accuracy: 0.5)
        XCTAssertEqual(place.radius * 1920, 36, accuracy: 0.5)
    }

    func testAWholePictureSaysWhetherTheirsIsInIt() throws {
        let read = try XCTUnwrap(RoomLaptopMark(bits: RoomLaptopMark(.whole(holdsYours: true), picture: 1, frame: 2)!.bits))
        XCTAssertTrue(read.whole && read.holdsYours)
        XCTAssertNil(read.place)
        XCTAssertNil(RoomLaptopMark(.own, picture: 1, frame: 2))
    }

    /// The same marks the page\u{2019}s test reads, so the two sides cannot drift apart.
    func testTheMarksAreTheOnesThePageReads() throws {
        struct Says: Decodable { var whole, holdsYours, fit: Bool; var x, y, w, h, radius, picture, frame: Int }
        struct Mark: Decodable { var name, bits: String; var says: Says? }
        struct File: Decodable { var marks: [Mark] }
        let at = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("server/questions/test/laptop-mark-fixtures.json")
        for one in try JSONDecoder().decode(File.self, from: Data(contentsOf: at)).marks {
            let bits = one.bits.map { $0 == "1" }
            guard let says = one.says else { XCTAssertNil(RoomLaptopMark(bits: bits), one.name); continue }
            var mark = RoomLaptopMark()
            mark.whole = says.whole; mark.holdsYours = says.holdsYours; mark.fit = says.fit
            mark.x = says.x; mark.y = says.y; mark.w = says.w; mark.h = says.h; mark.radius = says.radius
            mark.picture = says.picture; mark.frame = says.frame
            XCTAssertEqual(mark.bits, bits, one.name)
            XCTAssertEqual(RoomLaptopMark(bits: bits), mark, one.name)
        }
    }

    func testAMarkWithOneCellWrongIsRefused() {
        let bits = RoomLaptopMark(mode(), picture: 3, frame: 9)!.bits
        for index in bits.indices {
            var broken = bits
            broken[index].toggle()
            XCTAssertNil(RoomLaptopMark(bits: broken), "cell \(index)")
        }
        XCTAssertNil(RoomLaptopMark(bits: Array(repeating: false, count: RoomLaptopMark.cells)))
    }

    // MARK: The picture with the hole

    private let context = CIContext(options: [.workingColorSpace: NSNull()])

    private func pixel(_ image: CIImage, _ x: CGFloat, _ yFromTop: CGFloat) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: 4)
        context.render(image, toBitmap: &out, rowBytes: 4,
                       bounds: CGRect(x: x, y: image.extent.height - 1 - yFromTop, width: 1, height: 1),
                       format: .RGBA8, colorSpace: nil)
        return out
    }

    private func plain(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ size: CGSize) -> CIImage {
        CIImage(color: CIColor(red: r, green: g, blue: b)).cropped(to: CGRect(origin: .zero, size: size))
    }

    /// Their screen at the left, a person over the chat\u{2019}s place at the right, as the page\u{2019}s places are (bottom left).
    private func content() -> RoomAudienceFeed.Content {
        RoomAudienceFeed.Content(key: "room", under: plain(1, 1, 0, page), slots: [
            .init(rect: CGRect(x: 40, y: 230, width: 1100, height: 620), source: .screen),
            .init(rect: CGRect(x: 1180, y: 560, width: 700, height: 480), source: .picture(plain(0, 1, 0, CGSize(width: 640, height: 480)))),
        ], size: page)
    }

    func testThePageIsDrawnWithItsGroundWhereTheirScreenGoes() {
        let made = content()
        let holed = RoomLaptopPictureDraw.withoutScreen(made)
        XCTAssertEqual(holed.extent, CGRect(origin: .zero, size: page))
        XCTAssertEqual(pixel(holed, 590, 540), [255, 255, 0, 255], "the ground, not black")
        XCTAssertEqual(pixel(holed, 1530, 280), [0, 255, 0, 255], "the person stays")
        // The renderer with the screen there, for the difference.
        let full = RoomAudienceFeed.compose(made, screen: plain(1, 0, 1, CGSize(width: 1100, height: 620)), me: nil)
        XCTAssertEqual(pixel(full, 590, 540), [255, 0, 255, 255])
    }

    func testAChosenPartsPageIsReadForTheRules() {
        let f = RoomLaptopPictureDraw.facts(content(), onlyScreen: false, yours: true)
        XCTAssertEqual(f.screens.map(\.pixels), [CGRect(x: 40, y: 230, width: 1100, height: 620)])
        guard case .around(let place) = RoomLaptopPictureRules.mode(f) else { return XCTFail("not around") }
        XCTAssertEqual(place.rect.minY * 1080, 230, accuracy: 0.01)
        var risen = content()
        risen.rising = { $0 }
        guard case .around = RoomLaptopPictureRules.mode(RoomLaptopPictureDraw.facts(risen, onlyScreen: false, yours: true)) else {
            return XCTFail("reactions are the page\u{2019}s to draw")
        }
    }

    func testAnOwnLayoutLeavesTheScreenOutAndReadsWhatLiesOverIt() {
        func box(_ id: String, _ source: ProgramSource, _ rect: CGRect, shape: LayerShape? = nil) -> ResolvedBox {
            ResolvedBox(id: id, role: .share, sources: [source], rect: rect, radius: 0.1, border: false, fit: .fit,
                        nameChip: false, layerShape: shape)
        }
        func shot(_ boxes: [ResolvedBox]) -> ResolvedShot {
            ResolvedShot(background: ShotStandard.background, boxes: boxes, fellBackToStage: false)
        }
        let share = box("own-a", .share, screen), me = box("own-b", .camera1, CGRect(x: 1200, y: 100, width: 600, height: 400))
        let beside = shot([share, me])
        XCTAssertEqual(RoomLaptopPictureDraw.withoutScreen(beside).boxes.map(\.id), ["own-b"])
        guard case .around(let place) = RoomLaptopPictureRules.mode(RoomLaptopPictureDraw.facts(beside, on: page, yours: true)) else {
            return XCTFail("not around")
        }
        XCTAssertEqual(place.radius * 1920, 0.1 * 620 / 2, accuracy: 0.01)
        let over = shot([share, box("own-b", .camera1, CGRect(x: 900, y: 600, width: 400, height: 300))])
        XCTAssertEqual(RoomLaptopPictureRules.mode(RoomLaptopPictureDraw.facts(over, on: page, yours: true)), .whole(holdsYours: true))
        let beneath = shot([box("own-b", .camera1, CGRect(x: 900, y: 600, width: 400, height: 300)), share])
        guard case .around = RoomLaptopPictureRules.mode(RoomLaptopPictureDraw.facts(beneath, on: page, yours: true)) else {
            return XCTFail("what lies under the screen is not over it")
        }
        let filled = shot([box("own-a", .share, CGRect(origin: .zero, size: page))])
        XCTAssertEqual(RoomLaptopPictureRules.mode(RoomLaptopPictureDraw.facts(filled, on: page, yours: true)), .own)
        guard case .around = RoomLaptopPictureRules.mode(RoomLaptopPictureDraw.facts(shot([share]), on: page, yours: true)) else {
            return XCTFail("a screen with ground round it is a design")
        }
    }

    func testTheMarkGoesUnderThePictureAndReadsBack() throws {
        let mark = try XCTUnwrap(RoomLaptopMark(mode(), picture: 4, frame: 1234))
        for height in [1080, 720] {
            let size = RoomLaptopPictureDraw.sent(page, height: height)
            XCTAssertEqual(size, height == 1080 ? CGSize(width: 1920, height: 1088) : CGSize(width: 1280, height: 728))
            let out = RoomLaptopPictureDraw.marked(plain(1, 0, 0, page), mark: mark, size: size)
            XCTAssertEqual(out.extent, CGRect(origin: .zero, size: size))
            XCTAssertEqual(pixel(out, 10, 0), [255, 0, 0, 255])
            XCTAssertEqual(pixel(out, 10, size.height - 9), [255, 0, 0, 255], "the whole page is above the mark")
            let cell = size.width / CGFloat(RoomLaptopMark.cells)
            let bits = (0..<RoomLaptopMark.cells).map { pixel(out, (CGFloat($0) + 0.5) * cell, size.height - 4)[0] > 127 }
            XCTAssertEqual(RoomLaptopMark(bits: bits), mark, "\(height)")
        }
    }
}
