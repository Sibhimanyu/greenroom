import XCTest

/// A layout's own background colour, and the cutout that keeps the whole head (day 29).
final class RoomGroundTests: XCTestCase {
    private func layout(_ parts: [RoomLayoutPart], ground: String? = nil) -> RoomOwnLayout {
        var made = RoomOwnLayout(id: "one", name: "Demo", parts: parts)
        made.ground = ground
        return made
    }
    private var me: RoomLayoutPart { RoomLayoutPart(id: "me", role: .me, rect: UnitRect(x: 0.56, y: 0.4, w: 0.44, h: 0.6), shape: .cutout) }

    // MARK: The word

    func testAWordIsKeptAndAnUnknownOneIsDrawnAsSand() throws {
        for word in [nil, "white", "green", "plum"] as [String?] {
            let back = try JSONDecoder().decode(RoomOwnLayout.self, from: JSONEncoder().encode(layout([me], ground: word)))
            XCTAssertEqual(back.ground, word)
        }
        XCTAssertNil(RoomGround.colour(nil))
        XCTAssertNil(RoomGround.colour("plum"))
        XCTAssertNil(RoomGround.sand.word)
        XCTAssertEqual(RoomGround.colour("green"), FaceTile.Colour(red: 0, green: Double(0x40) / 255, blue: Double(0x1C) / 255))
        XCTAssertEqual(RoomGround.allCases.map(\.title), ["Sand", "White", "Grey", "Green", "Black"])
    }

    func testItStaysWithTheLayout() {
        var list = [layout([me], ground: "black")]
        XCTAssertEqual(RoomOwnRules.duplicate("one", in: &list)?.ground, "black")
        let copy = RoomLayoutEditRequest.make(.make(.own("one")), room: UUID(), own: list, screen: true, others: 1, place: .recording)
        XCTAssertEqual(copy.layout.ground, "black")
        var made = list[0]
        made.forPicture = true
        let picture = RoomLayoutEditRequest.make(.picture(RoomPictureLayout.word(own: "one")), room: UUID(), own: [made],
                                                 screen: true, others: 1, place: .participants)
        XCTAssertEqual(picture.layout.ground, "black")
        XCTAssertEqual(RoomRecordingViewRules.card(list[0]).tiles.map(\.ground), ["black"])
        // The audience screen does not borrow the recording's picture across two colours.
        XCTAssertFalse(RoomAudienceView.same(layout([me]), list[0]))
        XCTAssertTrue(RoomAudienceView.same(layout([me]), layout([me], ground: "plum")))
    }

    func testTheCardCarriesIt() throws {
        var setup = RoomSetup()
        setup.ownLayouts = [layout([me], ground: "grey")]
        var room = SavedRoom(name: "Room")
        room.setup = setup
        let card = RoomWebCard.make(room)
        let sent = try XCTUnwrap(card.fields["ownLayouts"]?.read([RoomOwnLayout].self))
        XCTAssertEqual(sent.map(\.ground), ["grey"])
        // Coming back, it is the layout that is already here: nothing to save.
        XCTAssertFalse(RoomWebCard.changes(name: nil, fields: card.fields, in: room).contains { if case .saveLayout = $0 { return true }; return false })
    }

    func testPaintingIsOneStepOfUndo() {
        var editing = RoomLayoutEditing(layout([me]))
        editing.paint(.green)
        XCTAssertEqual(editing.draft.ground, "green")
        XCTAssertTrue(editing.changed)
        editing.paint(.green)
        editing.undo()
        XCTAssertNil(editing.draft.ground)
        XCTAssertFalse(editing.canUndo)
        editing.redo()
        XCTAssertEqual(editing.draft.ground, "green")
        editing.paint(.sand)
        XCTAssertNil(editing.draft.ground)
    }

    // MARK: The cutout

    func testAWholeHeightStandsOnTheFootAndGoesOverOnlyAtTheSides() {
        let slot = CGRect(x: 100, y: 50, width: 400, height: 540)
        let placed = CameraShapeRules.wholeHeight(CGSize(width: 1280, height: 720), in: slot)
        XCTAssertEqual(placed, CGRect(x: -180, y: 50, width: 960, height: 540))
        // A box wider than the camera leaves room at the sides; the height is still the box's.
        let wide = CameraShapeRules.wholeHeight(CGSize(width: 640, height: 480), in: CGRect(x: 0, y: 0, width: 900, height: 300))
        XCTAssertEqual(wide, CGRect(x: 250, y: 0, width: 400, height: 300))
    }

    func testTheHeadStaysInARoomAndNowhereElseChanges() throws {
        let person = try Drawn.person()
        let box = CGRect(x: 1075, y: 0, width: 845, height: 648)   // the ready-made "You cut out"
        let canvas = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let pieces = [CameraShapeDrawing.Piece(look: person.picture, raw: person.picture, mask: person.mask)]
        func draw(_ whole: Bool, in box: CGRect) throws -> CIImage {
            try XCTUnwrap(CameraShapeDrawing.draw(.cutout, pieces: pieces, in: box, canvas: canvas, scale: 1, wholeHeight: whole))
        }
        let old = CameraShapeDrawing.draw(.cutout, pieces: pieces, in: box, canvas: canvas, scale: 1)
        XCTAssertEqual(Drawn.bytes(try XCTUnwrap(old), box), Drawn.bytes(try draw(false, in: box), box), "off is the default")
        // The head tops out at 700 of 720: in the box that is 630 of 648.
        XCTAssertEqual(Drawn.alpha(try draw(true, in: box), CGPoint(x: box.midX, y: 620)), 255, accuracy: 2)
        XCTAssertLessThan(Drawn.alpha(try draw(true, in: box), CGPoint(x: box.midX, y: 642)), 80)
        XCTAssertEqual(Drawn.alpha(try draw(false, in: box), CGPoint(x: box.midX, y: 646)), 255, accuracy: 2, "cut off before")
        // Wider than the camera: the sides stay empty, not smeared.
        let wide = CGRect(x: 0, y: 0, width: 1600, height: 400)
        XCTAssertEqual(Drawn.alpha(try draw(true, in: wide), CGPoint(x: 20, y: 20)), 0)

        guard let out = Drawn.out else { return }
        let slide = CIImage(color: CIColor(red: 0.85, green: 0.89, blue: 0.95)).cropped(to: canvas)
        for (name, whole) in [("cutout-before", false), ("cutout-after", true)] {
            let was = whole ? box : CGRect(x: 1075, y: 0, width: 845, height: 518)
            try Drawn.write(try draw(whole, in: was).composited(over: slide), "\(name).png", in: out)
        }
        try Drawn.write(person.picture, "cutout-camera.png", in: out)
    }

    // MARK: The picture

    func testEveryGroundIsDrawnBehindTheParts() throws {
        let person = try Drawn.person()
        let parts = [
            RoomLayoutPart(id: "screen", role: .screen, rect: UnitRect(x: 0.03, y: 0.05, w: 0.5, h: 0.5)),
            RoomLayoutPart(id: "talking", role: .talking, rect: UnitRect(x: 0.56, y: 0.05, w: 0.2, h: 0.2)),
            RoomLayoutPart(id: "chat", role: .chat, rect: UnitRect(x: 0.78, y: 0.05, w: 0.19, h: 0.6)),
            RoomLayoutPart(id: "question", role: .question, rect: UnitRect(x: 0.03, y: 0.62, w: 0.38, h: 0.32)),
            me,
        ]
        let feed = RoomPanelFeed()
        RoomExamples.fill(feed)
        let scene = LayerScene(shape: "", cameraShape: "", presenceBox: LayerPresenceBox(widthFraction: 0, rightInset: 0,
                               bottomInset: 0, cutoutHeightFraction: 0, cutoutRightInset: 0), showsContent: true,
                               showsCamera: true, mirrorsCamera: false, contentIsWholeDisplay: false, removal: "",
                               background: "Normal", backgroundImage: "", liveSlot: 0, fade: nil, contentRect: nil,
                               cameraRect: nil, plateRect: nil, screenSourceSize: nil, cameraSourceSize: nil,
                               cameraSourceRect: nil, whiteboardMode: false, marksPresent: false, alpha: "none")
        var mine: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1280, 720, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:] as [CFString: Any]] as CFDictionary, &mine)
        Drawn.context.render(person.picture, to: try XCTUnwrap(mine))
        let layers = StageLayerFrame(time: .zero, screen: nil, screenSeq: 0, marks: nil, camera: mine.map(CameraRaw.init),
                                     cameraPTS: nil, mask: nil, scene: scene, picture: .plain(person.picture),
                                     personMask: person.mask)
        var sources = DirectorSources()
        sources.ownerCameraOn = true
        sources.look = RoomLook(ground: .init(red: 0.961, green: 0.949, blue: 0.925), deep: .init(red: 0.91, green: 0.88, blue: 0.835),
                                ink: .init(red: 0.055, green: 0.14, blue: 0.086), owner: "Sam")
        for ground in RoomGround.allCases {
            let made = layout(parts, ground: ground.word)
            var showing = RoomShowing(kind: .own, layout: made, editing: true)
            showing.placed = ["me": [SpeakerDwell.owner]]
            let shot = RoomStageLook.place(showing, sources, over: ResolvedShot(background: ShotStandard.background, boxes: [],
                                                                               fellBackToStage: false))
            XCTAssertEqual(shot.ground, RoomGround.colour(ground.word))
            var inputs = ShotDrawing.Inputs(sources: sources, layers: layers)
            inputs.panels = { feed.image($0, size: $1, host: $2) }
            inputs.examples = { feed.image($0, size: $1, host: "") }
            let picture = ShotDrawing().picture(of: shot, inputs)
            // A corner of the picture, where no part is.
            let corner = Drawn.bytes(picture, CGRect(x: 4, y: 4, width: 1, height: 1))
            let want = ground.hex ?? 0xF5F2EC
            for (got, wanted) in zip(corner, [want >> 16 & 0xFF, want >> 8 & 0xFF, want & 0xFF]) {
                XCTAssertEqual(Double(got), Double(wanted), accuracy: 3, ground.rawValue)
            }
            if let out = Drawn.out { try Drawn.write(picture, "ground-\(ground.rawValue).png", in: out) }
        }
    }
}

/// A made-up person in front of a made-up wall, the head near the top of the camera, and their mask.
private enum Drawn {
    static let context = CIContext(options: [.cacheIntermediates: false])
    static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    static var out: URL? { ProcessInfo.processInfo.environment["ROOM_GROUND_OUT"].map { URL(fileURLWithPath: $0) } }

    static func person() throws -> (picture: CIImage, mask: CVPixelBuffer) {
        func drawn(mask: Bool) throws -> CIImage {
            let page = try XCTUnwrap(CGContext(data: nil, width: 1280, height: 720, bitsPerComponent: 8, bytesPerRow: 0,
                                               space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            func fill(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ path: CGPath) {
                page.setFillColor(mask ? CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1) : CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
                page.addPath(path)
                page.fillPath()
            }
            page.setFillColor(mask ? CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1) : CGColor(srgbRed: 0.6, green: 0.68, blue: 0.62, alpha: 1))
            page.fill(CGRect(x: 0, y: 0, width: 1280, height: 720))
            fill(0.2, 0.33, 0.52, CGPath(roundedRect: CGRect(x: 390, y: -150, width: 500, height: 500), cornerWidth: 200,
                                         cornerHeight: 200, transform: nil))
            fill(0.78, 0.57, 0.43, CGPath(rect: CGRect(x: 590, y: 320, width: 100, height: 100), transform: nil))
            fill(0.78, 0.57, 0.43, CGPath(ellipseIn: CGRect(x: 520, y: 390, width: 240, height: 310), transform: nil))
            fill(0.19, 0.13, 0.1, CGPath(ellipseIn: CGRect(x: 520, y: 590, width: 240, height: 110), transform: nil))
            return CIImage(cgImage: try XCTUnwrap(page.makeImage()))
        }
        var mask: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1280, 720, kCVPixelFormatType_OneComponent8,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:] as [CFString: Any]] as CFDictionary, &mask)
        context.render(try drawn(mask: true), to: try XCTUnwrap(mask))
        return (try drawn(mask: false), try XCTUnwrap(mask))
    }

    static func bytes(_ image: CIImage, _ rect: CGRect) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: Int(rect.width) * Int(rect.height) * 4)
        context.render(image, toBitmap: &out, rowBytes: Int(rect.width) * 4, bounds: rect, format: .RGBA8, colorSpace: srgb)
        return out
    }

    static func alpha(_ image: CIImage, _ at: CGPoint) -> Double { Double(bytes(image, CGRect(origin: at, size: CGSize(width: 1, height: 1)))[3]) }

    static func write(_ image: CIImage, _ name: String, in folder: URL) throws {
        try context.writePNGRepresentation(of: image.transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5)),
                                           to: folder.appendingPathComponent(name), format: .RGBA8, colorSpace: srgb)
    }
}
