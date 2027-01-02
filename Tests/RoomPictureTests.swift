import CoreGraphics
import ImageIO
import XCTest

/// A room's own pictures (plans/rooms/briefs/day-26-room-pictures.md): kept, falling back, never lost. Every picture
/// is drawn here, in a temporary folder; no chooser is ever opened.
final class RoomPictureStoreTests: XCTestCase {
    private var folder: URL!
    private var store: RoomPictureStore!
    private let room = UUID(), other = UUID()

    override func setUpWithError() throws {
        folder = try DrawnPictures.folder()
        store = RoomPictureStore(appData: folder)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func made(_ name: String, _ width: Int = 320, _ height: Int = 200, _ type: String = "public.png",
                      shade: CGFloat = 0.5, clear: Bool = false, extra: [CFString: Any] = [:]) throws -> URL {
        try DrawnPictures.make(folder.appendingPathComponent(name), width, height, type, shade: shade, clear: clear,
                                  extra: extra)
    }

    private func add(_ file: URL, to room: UUID? = nil) throws -> String {
        try store.add(file, to: room ?? self.room).get()
    }

    private func properties(_ file: URL) -> [String: Any] {
        CGImageSourceCreateWithURL(file as CFURL, nil)
            .flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [String: Any] } ?? [:]
    }

    private func size(_ file: URL) -> [Int] {
        let p = properties(file)
        return [p["PixelWidth"] as? Int ?? 0, p["PixelHeight"] as? Int ?? 0]
    }

    func testAPictureIsCopiedIntoTheRoomAndOutlivesTheOriginal() throws {
        let file = try made("a.png")
        let id = try add(file)
        try FileManager.default.removeItem(at: file)
        XCTAssertEqual(store.pictures(of: room).map(\.id), [id])
        XCTAssertEqual(store.pictures(of: room)[0].url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent, "RoomPictures")
        XCTAssertEqual(store.url(forKey: RoomPictureRules.key(id))?.lastPathComponent, store.pictures(of: room)[0].url.lastPathComponent)
    }

    func testTheSamePictureTwiceIsOne() throws {
        let file = try made("a.png")
        XCTAssertEqual(try add(file), try add(file))
        XCTAssertEqual(store.pictures(of: room).count, 1)
    }

    func testEveryKindIsReadAndTransparencyStays() throws {
        let kinds = [("a.png", "public.png"), ("b.jpg", "public.jpeg"), ("c.tiff", "public.tiff"), ("d.heic", "public.heic")]
        for (index, kind) in kinds.enumerated() {
            _ = try add(try made(kind.0, 320, 200, kind.1, shade: CGFloat(index) / 5))
        }
        XCTAssertEqual(store.pictures(of: room).count, 4)
        let clear = try store.add(try made("e.png", clear: true), to: other).get()
        XCTAssertEqual(store.pictures(of: other).first?.url.lastPathComponent, "\(clear).png")
    }

    func testAHugeOneIsMadeSmallerAndASmallOneIsNotMadeLarger() throws {
        _ = try add(try made("big.jpg", 7000, 3500, "public.jpeg"))
        _ = try add(try made("small.jpg", 100, 60, "public.jpeg"), to: other)
        XCTAssertEqual(size(store.pictures(of: room)[0].url), [3840, 1920])
        XCTAssertEqual(size(store.pictures(of: other)[0].url), [100, 60])
    }

    func testItIsTurnedTheRightWayUpAndSaysNothingOfWhereItWasTaken() throws {
        let file = try made("turned.jpg", 400, 200, "public.jpeg", extra: [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 12.5, kCGImagePropertyGPSLongitude: 80.1],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "A camera"],
        ])
        XCTAssertNotNil(properties(file)["{GPS}"], "the made picture carries a place")
        _ = try add(file)
        let kept = store.pictures(of: room)[0].url
        XCTAssertEqual(size(kept), [200, 400])
        let after = properties(kept)
        XCTAssertNil(after["{GPS}"])
        XCTAssertNil((after["{TIFF}"] as? [String: Any])?["Model"])
        XCTAssertEqual(after["Orientation"] as? Int ?? 1, 1)
    }

    func testWhatCantBeReadSaysSoAndWritesNothing() throws {
        let junk = folder.appendingPathComponent("junk.png"), empty = folder.appendingPathComponent("empty.jpg")
        try Data("not a picture".utf8).write(to: junk)
        try Data().write(to: empty)
        let whole = try Data(contentsOf: try made("whole.png", 400, 400))
        let cut = folder.appendingPathComponent("cut.png")
        try whole.prefix(60).write(to: cut)
        let gif = try made("moving.gif", 40, 40, "com.compuserve.gif")
        for file in [junk, empty, cut, gif, folder.appendingPathComponent("gone.png")] {
            XCTAssertEqual(store.add(file, to: room), .failure(.unreadable), file.lastPathComponent)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.folder.path))
    }

    func testNoSpaceSaysSoAndWritesNothing() throws {
        store.freeSpace = { _ in 1_000 }
        XCTAssertEqual(store.add(try made("a.png"), to: room), .failure(.noSpace))
        XCTAssertEqual(store.pictures(of: room), [])
    }

    func testARoomHoldsTwelve() throws {
        for n in 0..<RoomPictureStore.most { _ = try add(try made("\(n).png", 40 + n, 40)) }
        XCTAssertEqual(store.add(try made("more.png", 90, 40), to: room), .failure(.full))
        XCTAssertEqual(store.pictures(of: room).count, 12)
    }

    /// The screens ask on every redraw: the folder is listed once, then again only after a change.
    func testTheListIsReadOncePerChange() throws {
        let id = try add(try made("a.png"))
        XCTAssertEqual(store.pictures(of: room).map(\.id), [id])
        try FileManager.default.removeItem(at: store.pictures(of: room)[0].url)
        XCTAssertEqual(store.pictures(of: room).map(\.id), [id], "from memory")
        store.reload(room)
        XCTAssertEqual(store.pictures(of: room), [])
        XCTAssertEqual(store.pictures(of: other), [])
        let next = try add(try made("b.png", shade: 0.9))
        XCTAssertEqual(store.pictures(of: room).map(\.id), [next], "added")
        store.copy(from: room, to: other)
        XCTAssertEqual(store.pictures(of: other).map(\.id), [next], "copied")
        store.remove(next, of: room)
        XCTAssertEqual(store.pictures(of: room), [], "removed")
        store.removeAll(of: other)
        XCTAssertEqual(store.pictures(of: other), [])
    }

    func testADamagedFileIsNotAPicture() throws {
        let id = try add(try made("a.png"))
        try Data("damaged".utf8).write(to: store.pictures(of: room)[0].url)
        store.reload(room)
        XCTAssertEqual(store.pictures(of: room), [])
        XCTAssertNil(store.url(forKey: RoomPictureRules.key(id)))
    }

    func testTwoRoomsWithOnePictureHaveTheirOwnCopies() throws {
        let file = try made("a.png")
        let id = try add(file)
        XCTAssertEqual(try add(file, to: other), id)
        store.removeAll(of: room)
        XCTAssertEqual(store.pictures(of: other).map(\.id), [id])
        XCTAssertNotNil(store.url(forKey: RoomPictureRules.key(id)))
    }

    func testAKeyNamesNothingButAPictureOfARoom() {
        for key in ["studio", "custom-1", "roompic-", "roompic-../../x", "roompic-zz"] {
            XCTAssertNil(store.url(forKey: key), key)
        }
        XCTAssertFalse(CameraBackgroundPreset.isCustomPicture(RoomPictureRules.key("ab12")), "never the app\u{2019}s own picture")
    }

    /// V18, 4: a recording made with a picture is rebuilt with it, whatever the room does since.
    func testARemovedPictureIsStillFoundByItsKeyAndNeverOfferedAgain() throws {
        let id = try add(try made("a.png"))
        store.remove(id, of: room)
        XCTAssertEqual(store.pictures(of: room), [])
        XCTAssertEqual(store.url(forKey: RoomPictureRules.key(id))?.deletingLastPathComponent().lastPathComponent, "removed")
        let again = try add(try made("a.png"))
        XCTAssertEqual(store.pictures(of: room).map(\.id), [again], "added again, it is the room\u{2019}s again")
        store.removeAll(of: room)
        XCTAssertEqual(store.pictures(of: room), [])
        XCTAssertNotNil(store.url(forKey: RoomPictureRules.key(id)))
    }

    /// The shared camera file: with nothing set, or a key that is not a room\u{2019}s, everyday finds what it found.
    func testEverydayFindsItsBackgroundAsBefore() throws {
        let before = CameraBackgroundLibrary.roomPicture
        defer { CameraBackgroundLibrary.roomPicture = before }
        CameraBackgroundLibrary.roomPicture = nil
        let presets = CameraBackgroundPreset.allCases.map { CameraBackgroundLibrary.url(for: $0.rawValue) }
        XCTAssertNil(CameraBackgroundLibrary.url(for: "roompic-ab12"))
        let custom = CameraBackgroundLibrary.url(for: "custom-1")
        let id = try add(try made("a.png"))
        let store = store!
        CameraBackgroundLibrary.roomPicture = { store.url(forKey: $0) }
        XCTAssertEqual(CameraBackgroundPreset.allCases.map { CameraBackgroundLibrary.url(for: $0.rawValue) }, presets)
        XCTAssertEqual(CameraBackgroundLibrary.url(for: "custom-1"), custom)
        XCTAssertNotNil(CameraBackgroundLibrary.image(for: RoomPictureRules.key(id)))
    }
}

/// The choices, and the audience screen.
final class RoomPictureRuleTests: XCTestCase {
    func testAPictureIsCalledByItsPlace() {
        XCTAssertEqual(RoomPictureRules.name(0), "Picture 1")
        XCTAssertEqual(RoomPictureRules.name(11), "Picture 12")
    }

    private let pictures = ["a1", "b2"].map { RoomPictureItem(id: $0, url: URL(fileURLWithPath: "/x/\($0).jpg")) }

    private func setup(behind: String? = nil, screen: String? = nil, wanted: Set<RoomAudiencePart> = [.room]) -> RoomSetup {
        var out = RoomSetup()
        out.background = behind.map { RoomBackground(kind: "image", picture: $0) }
        out.screenPicture = screen
        out.audience.wanted = wanted
        return out
    }

    func testTheTickedOneIsOnTheScreenElseTheFirstNeverAnotherForOneThatIsGone() {
        XCTAssertEqual(RoomPictureRules.forScreen(setup(), pictures), "a1")
        XCTAssertEqual(RoomPictureRules.forScreen(setup(screen: "b2"), pictures), "b2")
        XCTAssertNil(RoomPictureRules.forScreen(setup(screen: "zz"), pictures))
        XCTAssertNil(RoomPictureRules.forScreen(setup(), []))
    }

    func testGoneChoicesFallBackAndAreSaidOnce() {
        var s = setup(behind: "roompic-zz", screen: "yy", wanted: [.picture, .chat])
        XCTAssertEqual(RoomPictureRules.settle(&s, pictures), RoomPictureRules.goneBehind + " " + RoomPictureRules.goneScreen)
        XCTAssertEqual(s.background, RoomBackground())
        XCTAssertEqual(s.audience.wanted, [.chat])
        XCTAssertNil(RoomPictureRules.settle(&s, pictures), "once")
        var kept = setup(behind: "roompic-a1", screen: "b2", wanted: [.picture])
        let was = kept
        XCTAssertNil(RoomPictureRules.settle(&kept, pictures))
        XCTAssertEqual(kept, was)
        // The app\u{2019}s own and a built-in one are not a room\u{2019}s to judge.
        for name in ["custom-1", "studio"] {
            var app = setup(behind: name)
            XCTAssertNil(RoomPictureRules.settle(&app, []))
            XCTAssertEqual(app.background?.picture, name)
        }
    }

    func testInUse() {
        XCTAssertTrue(RoomPictureRules.inUse("a1", setup(behind: "roompic-a1"), pictures))
        XCTAssertTrue(RoomPictureRules.inUse("b2", setup(screen: "b2", wanted: [.picture]), pictures))
        XCTAssertFalse(RoomPictureRules.inUse("b2", setup(screen: "b2"), pictures), "ticked, with the tile off")
    }

    private let everything = Set(RoomAudiencePart.allCases)

    func testPictureAndTheWholePicturesTakeEachOthersPlace() {
        let table: [(Set<RoomAudiencePart>, RoomAudiencePart, Set<RoomAudiencePart>)] = [
            ([.room], .picture, [.picture]),
            ([.recording, .chat], .picture, [.picture, .chat]),
            ([.picture], .room, [.room]),
            ([.picture], .recording, [.recording]),
            ([.picture], .sharedScreen, [.picture, .sharedScreen]),
            ([.sharedScreen], .picture, [.sharedScreen, .picture]),
            ([.picture], .people, [.picture, .people]),
            ([.picture, .questions], .picture, [.questions]),
        ]
        for (had, press, wanted) in table {
            var show = RoomAudienceShow(wanted: had), now = RoomAudienceNow()
            RoomAudienceRules.press(press, &show, &now, there: everything)
            XCTAssertEqual(show.wanted, wanted, "\(had) + \(press)")
        }
    }

    func testAShareComesUpBesideAPictureOnlyWhenShareWasOn() {
        var now = RoomAudienceNow()
        RoomAudienceRules.follow(&now, [.picture], [.picture, .sharedScreen])
        XCTAssertEqual(RoomAudienceRules.shown([.picture], [.picture, .sharedScreen], now), [.picture])
        XCTAssertEqual(RoomAudienceRules.shown([.picture, .sharedScreen], [.picture, .sharedScreen]), [.picture, .sharedScreen])
        XCTAssertEqual(RoomAudienceRules.shown([.picture, .sharedScreen], [.picture]), [.picture], "and it comes back after")
    }

    /// V18, 3: the column beside a picture follows who spoke last, as beside a share.
    func testPeopleBesideAPictureAreTheFewWhoSpoke() {
        XCTAssertTrue(RoomAudienceRules.peopleAreAColumn([.picture, .people]))
        XCTAssertTrue(RoomAudienceRules.peopleAreAColumn([.picture, .people, .chat]))
        XCTAssertFalse(RoomAudienceRules.peopleAreAColumn([.people, .chat]), "the people are the picture")
    }

    func testTheTileIsThereWithAPicture() {
        var facts = RoomAudienceFacts()
        facts.askReason = "no"
        XCTAssertFalse(RoomAudienceRules.there(facts).contains(.picture))
        facts.picture = true
        XCTAssertEqual(RoomAudienceRules.there(facts), [.picture])
    }

    // MARK: A picture part is one certain picture (2 Jan)

    func testNoPictureTileOrSetWhileTheRoomHasNone() {
        var facts = RoomAudienceFacts()
        facts.chat = true
        for chosen in [RoomAudienceLayout.room, .parts([.picture]), .parts([.picture, .chat])] {
            for there in [facts, nil] {
                let cards = RoomAudienceLayouts.cards(there, chosen: chosen, own: [])
                XCTAssertFalse(cards.contains { if case .parts(let p) = $0.layout { return p.contains(.picture) } else { return false } },
                               "\(chosen)")
            }
        }
    }

    func testAPictureIsOfferedInTheEditorWithNoneKept() {
        for place in [RoomLayoutPlace.recording, .audience, .participants] {
            let request = RoomLayoutEditRequest.make(.make(.auto), room: UUID(), own: [], screen: true, others: 1, place: place)
            XCTAssertTrue(request.addable(request.layout).contains(.picture), "\(place)")
        }
    }

    /// The copy is made of the picture that is up, and its places are the screen\u{2019}s, whatever the picture\u{2019}s shape.
    func testACopyKeepsThePictureThatIsUpItsPlaceAndTheChat() throws {
        let folder = try DrawnPictures.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tall = try DrawnPictures.make(folder.appendingPathComponent("tall.png"), 300, 400, "public.png")
        let first = RoomPictureItem(id: "a1", url: folder.appendingPathComponent("none.png"))
        let up = RoomPictureItem(id: "b2", url: tall)
        let request = RoomLayoutEditRequest.make(.audience([.picture, .chat], "Picture + chat"), room: UUID(), own: [], screen: false,
                                                 others: 0, place: .audience, pictures: [first, up], picture: up.id)
        XCTAssertEqual(request.layout.parts.map(\.known), [.picture, .chat])
        let part = try XCTUnwrap(request.layout.parts.first { $0.known == .picture })
        XCTAssertEqual(part.picture, RoomPictureRules.key("b2"))
        let page = RoomStageLook.page(shape: 16.0 / 9)
        let screen = try XCTUnwrap(AudienceScreenLayout.arrange(page: page, parts: [.picture, .chat], people: 9, aspect: 0.75).screen)
        XCTAssertEqual(part.rect.x, screen.minX / page.width, accuracy: 0.001)
        XCTAssertEqual(part.rect.w, screen.width / page.width, accuracy: 0.001)
        XCTAssertEqual(part.rect.h, screen.height / page.height, accuracy: 0.001)
    }

    /// Every ready-made set and one kept from before: the parts of the copy are the parts of the set.
    func testACopyOfEverySetKeepsItsParts() {
        let picture = RoomPictureItem(id: "a1", url: URL(fileURLWithPath: "/x/a1.jpg"))
        let kept: [Set<RoomAudiencePart>] = [[.picture, .chat], [.picture, .sharedScreen], [.picture, .people, .questions],
                                             [.sharedScreen, .code], [.people, .chat], [.questions, .chat], [.code]]
        for parts in RoomAudienceLayouts.presets.map(\.parts) + kept {
            let request = RoomLayoutEditRequest.make(.audience(parts, "Set"), room: UUID(), own: [], screen: true, others: 1,
                                                     place: .audience, pictures: [picture])
            XCTAssertEqual(Set(request.layout.parts.compactMap { role in role.known.map(Self.part) }), parts, "\(parts)")
        }
    }

    /// A tile of a picture part carries the picture; the chat beside it is drawn too.
    func testEveryTileOfAPictureCarriesIt() throws {
        let key = RoomPictureRules.key("a1")
        let sets = RoomAudienceLayouts.tiles(for: .parts([.picture, .chat]), own: [], picture: "a1")
        XCTAssertEqual(sets.map(\.picture), [key, nil])
        let cards = RoomAudienceLayouts.cards(nil, chosen: .room, own: [], picture: "a1")
        let tile = try XCTUnwrap(cards.first { $0.layout == .parts([.picture]) }?.tiles)
        XCTAssertEqual(tile.map(\.picture), [key])
        let copy = RoomLayoutEditRequest.make(.audience([.picture, .chat], "Set"), room: UUID(), own: [], screen: false, others: 0,
                                              place: .audience,
                                              pictures: [RoomPictureItem(id: "a1", url: URL(fileURLWithPath: "/x/a1.jpg"))])
        let drawn = RoomRecordingViewRules.card(copy.layout).tiles
        XCTAssertEqual(drawn.map(\.picture), [key, nil])
        XCTAssertTrue(drawn.allSatisfy { CGRect(x: 0, y: 0, width: 1, height: 1).contains($0.rect) && $0.rect.width > 0.1 })
    }

    func testAPictureThatIsNotOnThisMacKeepsItsPart() {
        var setup = RoomSetup()
        setup.ownLayouts = [RoomOwnLayout(id: "a", name: "A", parts: [
            RoomLayoutPart(role: .picture, rect: UnitRect(x: 0, y: 0, w: 1, h: 1), picture: RoomPictureRules.key("abc123"))])]
        _ = RoomPictureRules.settle(&setup, [])
        XCTAssertEqual(setup.ownLayouts[0].parts.count, 1)
        XCTAssertNil(RoomPictureStore.listedURL(forKey: RoomPictureRules.key("abc123")))
        XCTAssertEqual(RoomRecordingViewRules.card(setup.ownLayouts[0]).tiles.map(\.picture), [RoomPictureRules.key("abc123")])
    }

    private static func part(_ role: RoomLayoutRole) -> RoomAudiencePart {
        switch role {
        case .screen: return .sharedScreen
        case .picture: return .picture
        case .chat: return .chat
        case .question: return .questions
        case .code: return .code
        default: return .people
        }
    }

    /// The picture is a main part, like a shared screen: with every other tile, at the usual shapes, nothing
    /// overlaps or leaves the page, and it keeps its own shape.
    func testLayoutWithEveryOtherTile() {
        let others: [RoomAudiencePart] = [.sharedScreen, .people, .chat, .questions, .code]
        for display in [CGSize(width: 1920, height: 1080), CGSize(width: 1920, height: 1200), CGSize(width: 1600, height: 1200),
                        CGSize(width: 1080, height: 1920)] {
            let page = AudienceScreenLayout.page(for: display)
            for aspect: CGFloat in [4.0 / 3, 16.0 / 9, 3.0 / 4, 21.0 / 9] {
                for mask in 0..<(1 << others.count) {
                    var parts: Set<RoomAudiencePart> = [.picture]
                    for (i, part) in others.enumerated() where mask & (1 << i) != 0 { parts.insert(part) }
                    let made = AudienceScreenLayout.arrange(page: page, parts: parts, people: 5, aspect: aspect)
                    let note = "\(parts) on \(display) at \(aspect)"
                    guard let screen = made.screen else { XCTFail("no main part: \(note)"); continue }
                    XCTAssertEqual(screen.width / screen.height, aspect, accuracy: 0.01, note)
                    XCTAssertNil(made.page, note)
                    let all = [screen] + made.people + [made.questions, made.chat, made.code].compactMap { $0 }
                    for (i, rect) in all.enumerated() {
                        XCTAssertTrue(CGRect(origin: .zero, size: page).insetBy(dx: -0.5, dy: -0.5).contains(rect), note)
                        for later in all.dropFirst(i + 1) {
                            XCTAssertTrue(rect.intersection(later).width < 0.5 || rect.intersection(later).height < 0.5, note)
                        }
                    }
                }
            }
        }
    }

    /// The web lists what the Mac offers: the tile is there with a picture, under an id the service takes.
    @MainActor func testTheWebOffersPictureOnlyWithAPicture() throws {
        var model = try XCTUnwrap(SampleRoomStore(state: "room-on-your-own").current)
        for offered in [[.room], [.room, .picture]] as [[RoomAudiencePart]] {
            var audience = RoomAudience()
            audience.isOn = true
            audience.offered = offered
            model.audience = audience
            let parts = RoomWebControls.make(model, hostName: "Sam", share: nil).audience?.parts.map(\.id)
            XCTAssertEqual(parts, offered.map(\.rawValue))
        }
    }

    func testAnOlderRoomReadsAndANewerOneReadsBack() throws {
        let old = try JSONDecoder().decode(RoomSetup.self, from: Data(#"{"audience":{"parts":["chat"],"rooms":true}}"#.utf8))
        XCTAssertNil(old.screenPicture)
        XCTAssertEqual(old.audience.wanted, [.chat])
        let new = setup(behind: "roompic-a1", screen: "b2", wanted: [.picture, .chat])
        XCTAssertEqual(try JSONDecoder().decode(RoomSetup.self, from: JSONEncoder().encode(new)), new)
        // How an older build reads a part it doesn\u{2019}t know, as "picture" is to it: the rest stay.
        let show = try JSONDecoder().decode(RoomAudienceShow.self, from: Data(#"{"parts":["not yet","chat"],"rooms":true}"#.utf8))
        XCTAssertEqual(show.wanted, [.chat])
    }
}

/// The presses, and a room\u{2019}s life, against a stand-in engine.
@MainActor final class RoomPicturePressTests: XCTestCase {
    private var folder: URL!
    private var mac: PictureMac!
    private var visit: RoomVisit!
    private var list: RoomListPresses!
    private var setup: RoomSetupPresses!
    private var actions = RoomActions()
    private var page = RoomsPage.rooms
    private var questions: [(RoomDeleteQuestion, () -> Void)] = []
    private var applied: [RoomSetup] = []
    private var room: UUID { visit.library.rooms.first { !$0.isPersonal }!.id }
    private var store: RoomPictureStore { RoomPictureStore(appData: folder) }
    private var kept: RoomSetup { visit.library.room(room)?.setup ?? RoomSetup() }

    override func setUp() async throws {
        folder = try DrawnPictures.folder()
        mac = PictureMac()
        mac.roomAppData = folder
        var library = RoomLibrary(folder: folder, firstName: "Mine")
        // An ordinary room in front: your own is never deleted.
        library.add(name: "Room")
        visit = RoomVisit(engine: mac, library: library)
        list = RoomListPresses(engine: mac, visit: visit)
        list.ask = { [unowned self] in questions.append(($0, $1)) }
        setup = RoomSetupPresses(engine: mac, visit: visit, list: list)
        setup.page = { [unowned self] in page }
        setup.ask = { [unowned self] in questions.append(($0, $1)) }
        setup.apply = { [unowned self] next, _ in applied.append(next) }
        setup.wire(&actions)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func file(_ name: String, shade: CGFloat = 0.5) throws -> URL {
        try DrawnPictures.make(folder.appendingPathComponent(name), 320, 200, "public.png", shade: shade)
    }

    private func open() {
        XCTAssertTrue(visit.open(room))
        XCTAssertTrue(visit.start(visit.library.room(room)!))
        page = .room
    }

    private func overList() {
        page = .rooms
        setup.listSettingsID = room
    }

    private func add(_ place: RoomPicturePlace, _ name: String, shade: CGFloat = 0.5, noScreen: Bool = false) throws -> String? {
        var said: String?
        mac.chosenFile = try file(name, shade: shade)
        actions.pictures.add(place, noScreen) { said = $0 }
        return said
    }

    func testAnExistingRoomOnYourPictureGetsItsOwnCopyOnce() throws {
        let own = try file("own.png")
        mac.ownBackgroundFile = own
        visit.library.update(room) { $0.setup = { var s = RoomSetup(); s.background = RoomBackground(kind: "image", picture: "custom-1"); return s }() }
        open()
        let pictures = store.pictures(of: room)
        XCTAssertEqual(pictures.count, 1)
        XCTAssertEqual(kept.background, RoomBackground(kind: "image", picture: RoomPictureRules.key(pictures[0].id)))
        XCTAssertEqual(mac.opening?.background, kept.background)
        XCTAssertTrue(FileManager.default.fileExists(atPath: own.path), "the app\u{2019}s own stays as it is")
        XCTAssertNil(visit.state.toast)
        visit.leave()
        open()
        XCTAssertEqual(store.pictures(of: room).count, 1)
    }

    func testARoomWhosePictureIsGoneShowsYouAsYouAreAndSaysSoOnce() {
        visit.library.update(room) { $0.setup = { var s = RoomSetup(); s.background = RoomBackground(kind: "image", picture: "roompic-ab"); return s }() }
        open()
        XCTAssertEqual(mac.opening?.background, RoomBackground())
        XCTAssertEqual(visit.state.toast?.text, RoomPictureRules.goneBehind)
        visit.leave()
        open()
        XCTAssertNil(visit.state.toast)
    }

    func testAPictureAddedBehindYouIsOnAtOnceAndOfferedForTheScreen() throws {
        open()
        XCTAssertNil(try add(.behindMe, "a.png"))
        let id = store.pictures(of: room)[0].id
        XCTAssertEqual(mac.chosenBackground, RoomBackground(kind: "image", picture: RoomPictureRules.key(id)))
        XCTAssertEqual(kept.background, mac.chosenBackground)
        XCTAssertEqual(RoomPictureRules.forScreen(kept, store.pictures(of: room)), id)
        XCTAssertFalse(kept.audience.wanted.contains(.picture))
    }

    func testAPictureForTheScreenGoesUpAndTheRoomKeepsIt() throws {
        open()
        XCTAssertNil(try add(.audience, "a.png", noScreen: true))
        let id = store.pictures(of: room)[0].id
        XCTAssertEqual(kept.screenPicture, id)
        XCTAssertEqual(kept.audience.wanted, [.picture])
        XCTAssertEqual(kept.uses?.audience, true, "with no screen yet, the one connected later starts by itself")
        XCTAssertEqual(applied.last, kept)
        XCTAssertNil(mac.chosenBackground)
    }

    func testDroppedAndPickedFromRoomSettingsOverTheList() throws {
        overList()
        actions.pictures.drop(try file("a.png"), .audience, false) { _ in }
        actions.pictures.drop(try file("b.png", shade: 0.9), .audience, false) { _ in }
        let ids = store.pictures(of: room).map(\.id)
        XCTAssertEqual(ids.count, 2)
        actions.pictures.pick(ids[0], .audience, false)
        XCTAssertEqual(kept.screenPicture, ids[0])
        XCTAssertNil(mac.chosenBackground)
        XCTAssertEqual(applied, [], "no open room to act on")
    }

    func testTheEditorsPictureIsKeptAndPutNowhere() throws {
        overList()
        _ = try add(.audience, "first.png")
        let before = kept
        var brought: [RoomPictureBrought] = []
        mac.chosenFile = try file("second.png", shade: 0.9)
        actions.pictures.bring(room, nil) { brought.append($0) }
        XCTAssertEqual(brought.count, 1)
        XCTAssertEqual(brought[0].pictures.count, 2)
        XCTAssertEqual(brought[0].id, brought[0].pictures.last?.id)
        XCTAssertNil(brought[0].words)
        XCTAssertEqual(kept, before, "nothing on any screen changed")
        XCTAssertNotNil(RoomPictureStore.listedURL(forKey: RoomPictureRules.key(brought[0].pictures[1].id)))

        mac.chosenFile = nil
        actions.pictures.bring(room, nil) { brought.append($0) }
        XCTAssertEqual(brought.count, 1, "Cancel says and adds nothing")

        let junk = folder.appendingPathComponent("junk.png")
        try Data("no".utf8).write(to: junk)
        actions.pictures.bring(room, junk) { brought.append($0) }
        XCTAssertEqual(brought.last?.words, RoomPictureRules.unreadable)
        XCTAssertNil(brought.last?.id)
        XCTAssertEqual(store.pictures(of: room).count, 2)
    }

    func testAPictureThatCantBeReadSaysSoAndChangesNothing() throws {
        open()
        let before = visit.library.room(room)
        let junk = folder.appendingPathComponent("junk.png")
        try Data("no".utf8).write(to: junk)
        var said: String?
        actions.pictures.drop(junk, .behindMe, false) { said = $0 }
        XCTAssertEqual(said, RoomPictureRules.unreadable)
        XCTAssertEqual(visit.library.room(room), before)
        XCTAssertNil(mac.chosenBackground)
    }

    /// Decoding and saving a camera-sized photo takes a good part of a second, so it is not done on the press.
    func testALargePhotoIsReadOffTheMainThreadAndThenIsInTheRoom() async throws {
        open()
        let large = try DrawnPictures.make(folder.appendingPathComponent("large.png"), 4200, 2400, "public.png", shade: 0.3)
        let done = expectation(description: "said")
        var said: String? = "not yet"
        var during = true
        actions.pictures.drop(large, .behindMe, false) { said = $0; XCTAssertFalse(during); done.fulfill() }
        during = false
        await fulfillment(of: [done], timeout: 30)
        XCTAssertNil(said)
        let id = store.pictures(of: room).first?.id
        XCTAssertNotNil(id)
        XCTAssertEqual(mac.chosenBackground?.picture, id.map(RoomPictureRules.key))
    }

    func testYourPictureChosenForARoomIsCopiedIntoIt() throws {
        mac.ownBackgroundFile = try file("own.png")
        open()
        actions.setup.openFor(room)
        page = .roomSettings
        actions.setup.background("own")
        let id = store.pictures(of: room)[0].id
        XCTAssertEqual(kept.background?.picture, RoomPictureRules.key(id))
    }

    func testRemovingAsksAndOnlyThenFallsBack() throws {
        open()
        _ = try add(.behindMe, "a.png")
        let id = store.pictures(of: room)[0].id
        actions.pictures.pick(id, .audience, false)
        actions.pictures.remove(id)
        XCTAssertEqual(questions.count, 1)
        XCTAssertTrue(questions[0].0.text.hasPrefix("It is in use in Room."))
        XCTAssertEqual(store.pictures(of: room).count, 1, "asked, not yet done")
        XCTAssertEqual(kept.screenPicture, id)
        questions[0].1()
        XCTAssertEqual(store.pictures(of: room), [])
        XCTAssertEqual(kept.background, RoomBackground())
        XCTAssertEqual(mac.chosenBackground, RoomBackground())
        XCTAssertNil(kept.screenPicture)
        XCTAssertFalse(kept.audience.wanted.contains(.picture))
    }

    func testRemovingAnotherLeavesTheChoicesAlone() throws {
        open()
        _ = try add(.behindMe, "a.png")
        _ = try add(.audience, "b.png", shade: 0.9)
        let before = kept
        let spare = try store.add(try file("c.png", shade: 0.2), to: room).get()
        actions.pictures.remove(spare)
        XCTAssertEqual(questions[0].0.text, "The room stops offering it. Recordings made with it keep it.")
        questions[0].1()
        XCTAssertEqual(kept, before)
        XCTAssertEqual(store.pictures(of: room).count, 2)
    }

    func testTheRemoveQuestionSaysRecordingsKeepThePicture() throws {
        open()
        _ = try add(.behindMe, "a.png")
        actions.pictures.remove(store.pictures(of: room)[0].id)
        XCTAssertTrue(questions[0].0.text.hasSuffix("Recordings made with it keep it."), questions[0].0.text)
    }

    /// V18, 6: the tile puts up one picture, and stays with that one.
    func testTheTilePressRemembersItsPictureAndSaysWhenItIsDamaged() throws {
        overList()
        let first = try store.add(try file("a.png"), to: room).get()
        _ = try store.add(try file("b.png", shade: 0.9), to: room).get()
        actions.setup.part(.picture)
        XCTAssertEqual(kept.screenPicture, first)
        try Data("damaged".utf8).write(to: store.pictures(of: room)[0].url)
        open()
        XCTAssertFalse(kept.audience.wanted.contains(.picture), "off, not the next one in its place")
        XCTAssertEqual(visit.state.toast?.text, RoomPictureRules.goneScreen)
    }

    /// A room saved before this, its tile on with none named.
    func testARoomOpeningWithPictureOnNamesTheOneThatIsUp() throws {
        overList()
        let first = try store.add(try file("a.png"), to: room).get()
        visit.library.update(room) { $0.setup = { var s = RoomSetup(); s.audience.wanted = [.picture]; return s }() }
        open()
        XCTAssertEqual(kept.screenPicture, first)
    }

    /// V18, 5: a folder nobody names goes the same way, only when rooms.json was read whole.
    func testAFolderNoRoomNamesIsPutAsideAtLaunch() throws {
        let nobody = UUID()
        let id = try store.add(try file("a.png"), to: nobody).get()
        let mine = try store.add(try file("b.png", shade: 0.9), to: room).get()
        let json = folder.appendingPathComponent(RoomLibrary.fileName)
        let whole = try Data(contentsOf: json)
        try Data("damaged".utf8).write(to: json)
        _ = RoomLibrary(folder: folder, firstName: "Room")
        XCTAssertEqual(store.pictures(of: nobody).map(\.id), [id], "rooms.json was not read")
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: whole) as? [String: Any])
        root["rooms"] = try XCTUnwrap(root["rooms"] as? [Any]) + [["name": "a room with no id"]]
        try JSONSerialization.data(withJSONObject: root).write(to: json)
        _ = RoomLibrary(folder: folder, firstName: "Room")
        XCTAssertEqual(store.pictures(of: nobody).map(\.id), [id], "nor read whole")
        try whole.write(to: json)
        _ = RoomLibrary(folder: folder, firstName: "Room")
        XCTAssertEqual(store.pictures(of: nobody), [])
        XCTAssertNotNil(store.url(forKey: RoomPictureRules.key(id)))
        XCTAssertEqual(store.pictures(of: room).map(\.id), [mine])
    }

    func testACopiedRoomHasItsOwnAndADeletedOneKeepsThemWhileItCanComeBack() throws {
        overList()
        _ = try add(.behindMe, "a.png")
        let first = room
        list.duplicate(first)
        let copy = visit.library.rooms.last!.id
        XCTAssertEqual(store.pictures(of: copy).map(\.id), store.pictures(of: first).map(\.id))
        list.askToDelete(copy)
        XCTAssertTrue(questions[0].0.text.contains(RoomPictureRules.deleteLine), questions[0].0.text)
        questions[0].1()
        XCTAssertEqual(store.pictures(of: copy).count, 1)
        visit.library.restore(copy)
        XCTAssertEqual(store.pictures(of: copy).count, 1)
        XCTAssertEqual(store.pictures(of: first).count, 1)
    }

    func testAPictureOfYourOwnForTheCardAndBackAgain() throws {
        overList()
        actions.setup.changePicture(room)
        XCTAssertEqual(setup.listSettingsPart, .picture)
        let art = try XCTUnwrap(kept.art)
        _ = try add(.card, "a.png")
        let covers = RoomPictureStore.covers(appData: folder)
        let first = try XCTUnwrap(covers.pictures(of: room).first?.id)
        XCTAssertEqual(kept.cover, first)
        XCTAssertEqual(store.pictures(of: room), [], "not one of the pictures behind you")
        XCTAssertNotNil(visit.library.cover(of: visit.library.room(room)!))
        actions.pictures.drop(try file("b.png", shade: 0.9), .card, false) { _ in }
        XCTAssertEqual(covers.pictures(of: room).count, 1, "one of its own at a time")
        let second = try XCTUnwrap(kept.cover)
        XCTAssertNotEqual(second, first)
        actions.setup.picture("lectern")
        XCTAssertEqual([kept.art, kept.cover], ["lectern", nil])
        XCTAssertEqual(covers.pictures(of: room).map(\.id), [second], "still there to choose again")
        actions.setup.picture(RoomArtRules.key(second))
        XCTAssertEqual([kept.art, kept.cover], ["lectern", second])
        XCTAssertNotEqual(art, "")
        list.askToDelete(room)
        XCTAssertTrue(questions[0].0.text.contains(RoomPictureRules.deleteLine), questions[0].0.text)
    }

    func testARoomWithNoPicturesSaysNothingOfThem() {
        list.askToDelete(room)
        XCTAssertFalse(questions[0].0.text.contains(RoomPictureRules.deleteLine))
    }

    func testARoomGoneForGoodTakesItsPicturesWithItAndAnUnreadFileTakesNone() throws {
        overList()
        _ = try add(.behindMe, "a.png")
        let id = room
        let picture = store.pictures(of: id)[0].id
        visit.library.add(name: "Other")
        visit.library.delete(id, at: Date(timeIntervalSinceNow: -RoomLibrary.deletedKept + 60))
        _ = RoomLibrary(folder: folder, firstName: "Room")
        XCTAssertEqual(store.pictures(of: id).count, 1, "still within its 30 days")
        let json = folder.appendingPathComponent(RoomLibrary.fileName)
        let whole = try Data(contentsOf: json)
        // Aged past its days, in the file itself.
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: whole) as? [String: Any])
        var deleted = try XCTUnwrap(root["deleted"] as? [[String: Any]])
        deleted[0]["at"] = Date(timeIntervalSinceNow: -RoomLibrary.deletedKept - 60).timeIntervalSinceReferenceDate
        root["deleted"] = deleted
        try Data("damaged".utf8).write(to: json)
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(RoomLibrary.backupName))
        _ = RoomLibrary(folder: folder, firstName: "Room")
        XCTAssertEqual(store.pictures(of: id).count, 1, "a file that can\u{2019}t be read removes nothing")
        try JSONSerialization.data(withJSONObject: root).write(to: json)
        _ = RoomLibrary(folder: folder, firstName: "Room")
        XCTAssertEqual(store.pictures(of: id), [])
        XCTAssertNotNil(store.url(forKey: RoomPictureRules.key(picture)), "its recordings still rebuild with it")
    }

    /// An older build rewrites the room without the field it doesn\u{2019}t know: the pictures are still the room\u{2019}s.
    func testARoomRewrittenWithoutTheChoiceStillHasItsPictures() throws {
        overList()
        _ = try add(.audience, "a.png")
        visit.library.update(room) { $0.setup?.screenPicture = nil; $0.setup?.audience.wanted = [] }
        XCTAssertEqual(RoomSetupRules.filled(mac.appLook, RoomSetupPage(room: visit.library.room(room)!)).pictures.count, 1)
    }
}

@MainActor private final class PictureMac: FakeRoom, RoomSetupEngine, RoomListEngine {
    var opening: RoomOpening?
    var chosenBackground: RoomBackground?
    var extraMicUIDs: [String] = []
    var ownBackgroundPicture: String? { ownBackgroundFile == nil ? nil : "custom-1" }
    override func openRoom(_ opening: RoomOpening) -> Bool {
        self.opening = opening
        return super.openRoom(opening)
    }
    func chooseRoomBackground(_ background: RoomBackground) { chosenBackground = background }
    func chooseRoomCamera(_ uid: String) {}
    func useSettingsCamera() {}
    func chooseRoomMic(_ uid: String) {}
    func useSettingsMic() {}
    func chooseRoomSpeaker(_ uid: String) {}
    func useSettingsSpeaker() {}
    func chooseRoomExtraMics(_ uids: [String]) {}
    func nameRoomSession(_ name: String) {}
    func roomLinkIsOurs(_ link: RoomGuestLink) -> Bool { false }
}

/// Drawn pictures in a temporary folder.
enum DrawnPictures {
    static func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("room-pictures-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func make(_ url: URL, _ width: Int, _ height: Int, _ type: String, shade: CGFloat = 0.5, clear: Bool = false,
                     extra: [CFString: Any] = [:]) throws -> URL {
        let info = clear ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info.rawValue))
        context.setFillColor(red: shade, green: 0.4, blue: 1 - shade, alpha: clear ? 0.5 : 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height / 3))
        let out = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil))
        CGImageDestinationAddImage(out, try XCTUnwrap(context.makeImage()), extra as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(out))
        return url
    }
}
