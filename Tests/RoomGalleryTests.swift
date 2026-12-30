import XCTest

/// The Gallery window: when it is offered, its pages, where the talking one goes, and what is asked of the call.
final class RoomGalleryTests: XCTestCase {
    private func room(_ others: Int, sharing: Bool = false) -> RoomModel {
        var m = RoomModel(room: SavedRoom(name: "Tuesday room"))
        m.people = [RoomPerson(id: "you", name: "You Person", tint: .wheat, place: "This Mac", isYou: true)]
            + (0..<others).map {
                RoomPerson(id: "zoom:\($0 + 1)", name: "Person \($0 + 1)", tint: .honey, place: "Participant", isRemote: true)
            }
        m.iAmSharing = sharing
        return m
    }

    private func everyone(_ count: Int, off: Set<Int> = []) -> [(id: String, hasCamera: Bool)] {
        (0..<count).map { (id: "\($0)", hasCamera: !off.contains($0)) }
    }

    func testOfferedOnlyWithSomeoneElseInSharingOrNot() {
        XCTAssertFalse(room(0).offersGallery)
        XCTAssertFalse(room(0).moreRows().contains(.gallery))
        for sharing in [false, true] {
            XCTAssertTrue(room(1, sharing: sharing).offersGallery)
            XCTAssertTrue(room(1, sharing: sharing).moreRows().contains(.gallery))
        }
        var out = room(0)
        out.galleryIsOut = true
        XCTAssertTrue(out.offersGallery, "what is up can be closed")
    }

    func testComesBackOnlyWithSomeoneThere() {
        XCTAssertTrue(RoomGalleryRules.wanted(someone: true, kept: true))
        XCTAssertFalse(RoomGalleryRules.wanted(someone: false, kept: true))
        XCTAssertFalse(RoomGalleryRules.wanted(someone: true, kept: false))
    }

    func testTheRoomKeepsWhetherItWasOpen() throws {
        var setup = RoomSetup()
        XCTAssertNil(try JSONDecoder().decode(RoomSetup.self, from: JSONEncoder().encode(setup)).gallery)
        setup.gallery = true
        XCTAssertEqual(try JSONDecoder().decode(RoomSetup.self, from: JSONEncoder().encode(setup)).gallery, true)
    }

    func testTheRoomMenuRowUnderParticipants() {
        func rows(_ m: RoomModel?) -> [RoomMenuRow] { RoomTopMenuRules.rows(m, keys: RoomMenuKeys()) }
        func gallery(_ m: RoomModel?) -> RoomMenuRow? { rows(m).first { $0.key == .gallery } }
        for m in [nil, room(0)] {
            XCTAssertEqual(gallery(m)?.title, m == nil ? "Show Gallery" : "Show Gallery (when someone joins)")
            XCTAssertEqual(gallery(m)?.enabled, false)
        }
        let with = rows(room(2))
        let at = with.firstIndex { $0.key == .gallery }
        XCTAssertEqual(at, with.firstIndex { $0.key == .participants }.map { $0 + 1 })
        XCTAssertEqual(at.map { with[$0].title }, "Show Gallery")
        XCTAssertEqual(at.map { with[$0].enabled }, true)
        var out = room(2)
        out.galleryIsOut = true
        XCTAssertEqual(gallery(out)?.title, "Hide Gallery")
    }

    func testPagesKeepEveryTileWideEnough() {
        for area in [CGSize(width: 256, height: 170), CGSize(width: 696, height: 410), CGSize(width: 1416, height: 800),
                     CGSize(width: 500, height: 900)] {
            for count in [1, 2, 5, 12, 30, 49] {
                let (perPage, pages) = RoomGalleryRules.paged(count, in: area)
                XCTAssertGreaterThanOrEqual(perPage * pages, count)
                XCTAssertLessThan(perPage * (pages - 1), count)
                let room = CGSize(width: area.width, height: area.height - (pages > 1 ? RoomGalleryRules.footer : 0))
                for number in 0..<pages {
                    let on = RoomGalleryRules.page(Array(0..<count), number, of: perPage).count
                    let places = RoomGalleryRules.places(on, perPage: pages > 1 ? perPage : on, in: room)
                    XCTAssertEqual(places.count, on)
                    for place in places {
                        XCTAssertGreaterThanOrEqual(place.width, min(RoomGalleryRules.narrowest, room.width) - 0.5,
                                                    "\(count) in \(area)")
                        XCTAssertTrue(CGRect(origin: .zero, size: room).insetBy(dx: -0.5, dy: -0.5).contains(place),
                                      "\(count) in \(area): \(place)")
                    }
                }
            }
        }
    }

    func testAShortLastPageKeepsTheSizeAndIsCentred() {
        let size = CGSize(width: 696, height: 374)
        let full = RoomGalleryRules.places(12, perPage: 12, in: size)
        let short = RoomGalleryRules.places(1, perPage: 12, in: size)
        XCTAssertEqual(short[0].width, full[0].width, accuracy: 0.1)
        XCTAssertEqual(short[0].midX, size.width / 2, accuracy: 0.1)
    }

    func testCameraFirstInTheOrderTheyCame() {
        var order = RoomGalleryOrder()
        XCTAssertEqual(order.step(everyone(4, off: [0, 2]), talking: [], perPage: 9, now: 0), ["1", "3", "0", "2"])
        // A newcomer joins the end of their half, and nobody else moves.
        XCTAssertEqual(order.step(everyone(5, off: [0, 2]), talking: ["0"], perPage: 9, now: 1), ["1", "3", "4", "0", "2"])
    }

    func testTheTalkingOneElsewhereTakesTheLastPlaceAfterTwoSeconds() {
        var order = RoomGalleryOrder()
        let all = everyone(9)
        XCTAssertEqual(order.step(all, talking: ["7"], perPage: 4, now: 0).prefix(4), ["0", "1", "2", "3"])
        XCTAssertEqual(order.step(all, talking: ["7"], perPage: 4, now: 1.9).prefix(4), ["0", "1", "2", "3"])
        XCTAssertEqual(order.step(all, talking: ["7"], perPage: 4, now: 2.1), ["0", "1", "2", "7", "4", "5", "6", "3", "8"])
        // Quiet again: they stay, so nothing jumps back.
        XCTAssertEqual(order.step(all, talking: [], perPage: 4, now: 3).prefix(4), ["0", "1", "2", "7"])
        // The next one waits for the place to have been held.
        _ = order.step(all, talking: ["8"], perPage: 4, now: 4)
        XCTAssertEqual(order.step(all, talking: ["8"], perPage: 4, now: 6.5).prefix(4), ["0", "1", "2", "7"])
        XCTAssertEqual(order.step(all, talking: ["8"], perPage: 4, now: 8.2).prefix(4), ["0", "1", "2", "8"])
    }

    func testATalkingLastPlaceIsLeftAlone() {
        var order = RoomGalleryOrder()
        for now in [0.0, 3, 20] {
            XCTAssertEqual(order.step(everyone(6), talking: ["3", "5"], perPage: 4, now: now).prefix(4), ["0", "1", "2", "3"])
        }
    }

    func testAShortWordElsewhereMovesNobody() {
        var order = RoomGalleryOrder()
        _ = order.step(everyone(9), talking: ["7"], perPage: 4, now: 0)
        _ = order.step(everyone(9), talking: [], perPage: 4, now: 1)
        XCTAssertEqual(order.step(everyone(9), talking: ["7"], perPage: 4, now: 2.5).prefix(4), ["0", "1", "2", "3"])
    }

    func testFacesAndGalleryAddUp() {
        defer { (RoomPeopleScreenDemand.faces, RoomPeopleScreenDemand.gallery) = ([], []) }
        RoomPeopleScreenDemand.faces = [(id: 1, tier: .p360)]
        RoomPeopleScreenDemand.gallery = [(id: 2, tier: .p180), (id: 1, tier: .p180)]
        XCTAssertEqual(RoomPeopleScreenDemand.drawn.map(\.id), [1, 2])
        XCTAssertEqual(RoomPeopleScreenDemand.drawn.map(\.tier), [.p360, .p180])
        XCTAssertTrue(RoomPeopleScreenDemand.wantsFeed)
        RoomPeopleScreenDemand.faces = []
        XCTAssertTrue(RoomPeopleScreenDemand.wantsFeed, "closing Faces leaves the Gallery's")
        XCTAssertEqual(RoomPeopleScreenDemand.drawn.map(\.id), [2, 1])
    }

    func testFortyNineStayInsideTheCallsBudget() {
        let many = (1...49).map { (id: UInt32($0), tier: PeopleTier.p360) }
        let plan = RoomPeopleScreenDemand.addingFaces(to: [:], faces: many, cameraOn: Set(1...49))
        let units = plan.values.reduce(0) { $0 + (PeopleFeedRules.videoTier($1.tier)?.sharedUnits ?? 0) }
        XCTAssertLessThanOrEqual(units, VideoBudget.sharedUnits)
    }

    /// Nine large tiles: nine pictures, not four sharp ones and five names.
    func testEveryoneGetsAPictureBeforeAnyoneGetsALargerOne() {
        func plan(_ count: Int, held: [UInt32: PeopleFeedRules.Ask] = [:]) -> [UInt32: PeopleFeedRules.Ask] {
            RoomPeopleScreenDemand.addingFaces(to: held, faces: (1...count).map { (id: UInt32($0), tier: PeopleTier.p360) },
                                               cameraOn: Set(1...UInt32(count)))
        }
        func units(_ plan: [UInt32: PeopleFeedRules.Ask]) -> Int {
            plan.values.reduce(0) { $0 + (PeopleFeedRules.videoTier($1.tier)?.sharedUnits ?? 0) }
        }
        for count in [1, 4, 5, 9, 16, 17, 25] {
            let made = plan(count)
            XCTAssertEqual(made.count, count)
            XCTAssertLessThanOrEqual(units(made), VideoBudget.sharedUnits, "\(count)")
            XCTAssertLessThanOrEqual(made.values.filter { $0.tier == .p360 }.count, 4, "\(count)")
        }
        XCTAssertTrue(plan(4).values.allSatisfy { $0.tier == .p360 })
        XCTAssertTrue(plan(17).values.allSatisfy { $0.tier == .p180 })
        // The recording's own stay as they are, and count.
        let beside = plan(25, held: [30: .init(tier: .p360), 1: .init(tier: .p720)])
        XCTAssertEqual(beside[1]?.tier, .p720)
        XCTAssertEqual(beside[30]?.tier, .p360)
        XCTAssertEqual(beside.count, 26)
        XCTAssertLessThanOrEqual(units(beside), VideoBudget.sharedUnits)
        XCTAssertEqual(RoomPeopleScreenDemand.adding(to: [:], cameraOn: Array(1...9)).count, 9)
    }

    func testAPageHoldsTwentyFiveAtMost() {
        for display in [CGSize(width: 1496, height: 880), CGSize(width: 1904, height: 1005), CGSize(width: 2544, height: 1360)] {
            XCTAssertEqual(RoomGalleryRules.paged(25, in: display).pages, 1)
            XCTAssertEqual(RoomGalleryRules.paged(26, in: display).perPage, 25)
            XCTAssertEqual(RoomGalleryRules.paged(26, in: display).pages, 2)
        }
        // With the recording showing one of them at a medium size, everyone still has a picture.
        let all = RoomPeopleScreenDemand.addingFaces(to: [1: .init(tier: .p360)],
                                                     faces: (1...25).map { (id: UInt32($0), tier: PeopleTier.p180) }, cameraOn: Set(1...25))
        XCTAssertEqual(all.count, 25)
    }

    func testBackFromAFullDisplay() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 875), had = CGRect(x: 100, y: 100, width: 600, height: 400)
        XCTAssertTrue(RoomGalleryRules.isFilled(visible, visible))
        XCTAssertFalse(RoomGalleryRules.isFilled(had, visible))
        XCTAssertEqual(RoomGalleryRules.unfilled(had, visible: visible), had)
        XCTAssertEqual(RoomGalleryRules.unfilled(nil, visible: visible).size, RoomGalleryRules.size)
        XCTAssertFalse(RoomGalleryRules.isFilled(RoomGalleryRules.unfilled(visible, visible: visible), visible))
    }
}
