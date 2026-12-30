import AppKit
import AVFoundation
import CoreImage
import XCTest

// Spec: studio-recording R148.3, R148.8, R148.9. A synthetic meeting take (flat colours, never real footage) on disk, read by
// `TakeFolder` and exported by the same recipe a saved version uses; the right colour must be in the right box at each moment.
final class MeetingComposeEndToEndTests: XCTestCase {
    private typealias RGB = (r: Int, g: Int, b: Int)
    private static let red: RGB = (220, 30, 30), green: RGB = (30, 200, 60), blue: RGB = (30, 60, 220), yellow: RGB = (230, 210, 40)
    private static let black: RGB = (0, 0, 0)

    private var folder: URL!
    private var take: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("meeting-compose-\(UUID().uuidString)")
        take = folder.appendingPathComponent("Take.mp4")
        try FileManager.default.createDirectory(at: LayerStore.folder(for: take), withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    // MARK: The take

    /// Person 1's camera is 4:3: pillarboxed in its file.
    private let pillar = CGRect(x: 160, y: 0, width: 960, height: 720)
    private let shareRect = CGRect(x: 0, y: 40, width: 1280, height: 720)

    private func person(_ role: ShotRole, _ rect: UnitRect, chip: Bool = false) -> ShotBox { ShotBox(role: role, rect: rect, nameChip: chip) }
    private var full: UnitRect { UnitRect(x: 0, y: 0, w: 1, h: 1) }
    private var speakerDesign: ShotDesign { ShotDesign(id: "speaker", name: "Speaker", boxes: [person(.activeSpeaker, full)]) }
    private var everyoneDesign: ShotDesign { ShotDesign(id: "all", name: "Everyone", boxes: [person(.everyoneGrid, full)]) }
    private var shareDesign: ShotDesign {
        ShotDesign(id: "share", name: "Share", boxes: [person(.share, full),
                                                       person(.activeSpeaker, UnitRect(x: 0.05, y: 0.65, w: 0.25, h: 0.25)),
                                                       person(.secondSpeaker, UnitRect(x: 0.7, y: 0.65, w: 0.25, h: 0.25))])
    }
    private func sources(speaker: UInt32, recent: [UInt32] = [], share: Bool = false) -> DirectorSources {
        DirectorSources(people: [1, 2, 3], ownerCameraOn: true, shareOn: share, speaker: speaker, recent: recent, everyone: [1, 2, 3])
    }
    private func snapshot(_ design: ShotDesign, _ s: DirectorSources) -> ProgramLayoutSnapshot {
        ProgramLayoutSnapshot.make(shot: Shot(design), sources: s, settings: OverlaySettings(), cameraShape: .rounded)
    }

    private func writeTake() async throws {
        let layers = LayerStore.folder(for: take)
        // Four seconds. The pictures of the others have one sample a second and end early, as a still picture does (R148.3).
        try await movie(take, 1920, 1080, times: stride(from: 0, to: 120, by: 1).map { Double($0) / 30 }, end: 4) { _, _ in Self.black }
        try await movie(layers.appendingPathComponent("camera.mp4"), 640, 360, times: (0..<120).map { Double($0) / 30 }, end: 4) { _, _ in Self.yellow }
        let pillar = self.pillar, shareRect = self.shareRect
        try await movie(layers.appendingPathComponent("person-1.mp4"), 1280, 720, times: [0, 1, 2, 3], end: 3.2) { x, y in
            pillar.contains(CGPoint(x: x, y: y)) ? Self.red : Self.black
        }
        try await movie(layers.appendingPathComponent("person-2.mp4"), 1280, 720, times: [0, 1, 2, 3], end: 3.2) { _, _ in Self.green }
        try await movie(layers.appendingPathComponent("share.mp4"), 1280, 800, times: [0, 1, 2, 3], end: 3.3) { x, y in
            shareRect.contains(CGPoint(x: x, y: y)) ? Self.blue : Self.black
        }

        var doc = LayerDocument(take: "Take.mp4", canvas: LayerSize(width: 1920, height: 1080), frameRate: 30, firstFramePTS: 0)
        doc.tracks.camera = LayerTrackInfo(file: "camera.mp4", codec: "h264", status: "ok")
        doc.tracks.people = [PersonLayerTrack(id: 1, name: "Asha", info: LayerTrackInfo(file: "person-1.mp4", codec: "h264", status: "ok")),
                             PersonLayerTrack(id: 2, name: "Ben", info: LayerTrackInfo(file: "person-2.mp4", codec: "h264", status: "ok"))]
        doc.tracks.share = LayerTrackInfo(file: "share.mp4", codec: "h264", status: "ok")
        func at(_ t: Double, _ type: String, _ id: UInt32?, _ rect: CGRect?, on: Bool = true) -> LayerEvent {
            var f: [String: LayerValue] = ["on": .bool(on)]
            if let id { f["id"] = .number(Double(id)) }
            if let rect { f["x"] = .number(rect.minX); f["y"] = .number(rect.minY); f["width"] = .number(rect.width); f["height"] = .number(rect.height) }
            return LayerEvent(t: t, type: type, fields: f)
        }
        let names: [(UInt32, String)] = [(1, "Asha"), (2, "Ben"), (3, "Chitra")]
        doc.events = names.map { LayerEvent(t: 0, type: MeetingLayerEvents.personName, fields: ["id": .number(Double($0.0)), "name": .string($0.1)]) }
        doc.events += [LayerEvent(t: 0, type: MeetingLayerEvents.ownerName, fields: ["name": .string("Sam")]),
                       at(0, MeetingLayerEvents.person, 1, pillar), at(0, MeetingLayerEvents.person, 2, CGRect(x: 0, y: 0, width: 1280, height: 720)),
                       at(3, MeetingLayerEvents.share, nil, shareRect),
                       // Asha's camera goes off.
                       at(3.5, MeetingLayerEvents.person, 1, nil, on: false)]
        XCTAssertTrue(LayerStore.writeFinal(doc, in: layers))

        let shareSources = sources(speaker: 1, recent: [2], share: true)
        let timeline = ProgramLayoutTimeline(overlaysBurnedIn: false, entries: [
            ProgramLayoutEntry(t: 0, layout: snapshot(speakerDesign, sources(speaker: 1))),
            ProgramLayoutEntry(t: 1, layout: snapshot(speakerDesign, sources(speaker: 2))),
            ProgramLayoutEntry(t: 2, layout: snapshot(everyoneDesign, sources(speaker: 2))),
            ProgramLayoutEntry(t: 3, layout: snapshot(shareDesign, shareSources)),
        ])
        try JSONEncoder().encode(timeline).write(to: ProgramLayoutStore.jsonURL(for: take))
    }

    private func movie(_ url: URL, _ w: Int, _ h: Int, times: [Double], end: Double, _ colour: (Int, Int) -> RGB) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264,
                                                                           AVVideoWidthKey: w, AVVideoHeightKey: h])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let buffer = self.buffer(w, h, colour)
        for t in times {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            XCTAssertTrue(adaptor.append(buffer, withPresentationTime: CMTime(seconds: t, preferredTimescale: 600)))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(seconds: end, preferredTimescale: 600))
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
    }

    private func buffer(_ w: Int, _ h: Int, _ colour: (Int, Int) -> RGB) -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &made)
        let px = made!
        CVPixelBufferLockBaseAddress(px, [])
        let base = CVPixelBufferGetBaseAddress(px)!.assumingMemoryBound(to: UInt8.self), stride = CVPixelBufferGetBytesPerRow(px)
        for y in 0..<h {
            for x in 0..<w {
                let c = colour(x, y), i = y * stride + x * 4
                base[i] = UInt8(c.b); base[i + 1] = UInt8(c.g); base[i + 2] = UInt8(c.r); base[i + 3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(px, [])
        return px
    }

    // MARK: Reading pixels (program space, top-left origin)

    private struct Picture {
        let bytes: [UInt8]
        init(_ image: CGImage) {
            var out = [UInt8](repeating: 0, count: 1920 * 1080 * 4)
            out.withUnsafeMutableBytes { raw in
                let context = CGContext(data: raw.baseAddress, width: 1920, height: 1080, bitsPerComponent: 8, bytesPerRow: 1920 * 4,
                                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                context.draw(image, in: CGRect(x: 0, y: 0, width: 1920, height: 1080))
            }
            bytes = out
        }
        func write(_ path: String) {
            var copy = bytes
            copy.withUnsafeMutableBytes { raw in
                let context = CGContext(data: raw.baseAddress, width: 1920, height: 1080, bitsPerComponent: 8, bytesPerRow: 1920 * 4,
                                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                try? NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
            }
        }
        subscript(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int) {
            let i = (y * 1920 + x) * 4
            return (Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2]))
        }
    }

    private func export(_ edit: TakeEditDocument) async throws -> (URL, AVAssetImageGenerator) {
        let recipe = try await VersionRender.recipe(take: take, edit: edit)
        XCTAssertNotNil(recipe.program, "the take should compose")
        let out = folder.appendingPathComponent("out-\(UUID().uuidString).mp4")
        try await VideoExporter.export(recipe: recipe, to: out, hevc: false, maxHeight: nil, fileType: .mp4, onProgress: { _ in })
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: out))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return (out, generator)
    }

    private func frame(_ generator: AVAssetImageGenerator, _ t: Double) async throws -> Picture {
        Picture(try await generator.image(at: CMTime(seconds: t, preferredTimescale: 600)).image)
    }

    private func assert(_ p: (r: Int, g: Int, b: Int), is colour: RGB, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(abs(p.r - colour.r) < 45 && abs(p.g - colour.g) < 45 && abs(p.b - colour.b) < 45,
                      "\(message): \(p) is not \(colour)", file: file, line: line)
    }

    /// A name card: the flat Ink, none of the four picture colours.
    private func assertCard(_ p: (r: Int, g: Int, b: Int), _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(p.r < 60 && p.g < 70 && p.b > 15 && p.b < 90, "\(message): \(p) is not a name card", file: file, line: line)
    }

    // MARK: Tests

    func testTheRightPictureIsInTheRightBoxThroughTheTake() async throws {
        try await writeTake()
        let contents = TakeFolder.read(take)
        XCTAssertNil(contents.capabilities.availability.line)
        XCTAssertEqual(contents.composeSource?.plan.people.map(\.id), [1, 2])
        let (_, out) = try await export(TakeEditDocument())

        var p = try await frame(out, 0.5)
        assert(p[960, 540], is: Self.red, "speaker Asha")
        assert(p[12, 540], is: Self.red, "Asha's bars are cut off before the picture is fitted")
        assert(try await frame(out, 29.0 / 30)[960, 540], is: Self.red, "the frame before the speaker changes")
        assert(try await frame(out, 1.0)[960, 540], is: Self.green, "the frame the speaker changes")
        assert(try await frame(out, 1.9)[960, 540], is: Self.green, "speaker Ben, between his file's samples")

        p = try await frame(out, 2.5)
        assert(p[480, 270], is: Self.yellow, "Everyone: you first")
        assert(p[1440, 270], is: Self.red, "Everyone: Asha")
        assert(p[480, 810], is: Self.green, "Everyone: Ben")
        assertCard(p[1000, 560], "Everyone: Chitra has no file and no picture")

        p = try await frame(out, 3.25)
        assert(p[960, 200], is: Self.blue, "the share, its bars cut")
        assert(p[336, 837], is: Self.red, "Asha in the corner, past the last sample of the file")
        assert(p[1584, 837], is: Self.green, "Ben in the other corner")

        assertCard(try await frame(out, 3.75)[150, 750], "Asha's camera went off")

        p = try await frame(out, 119.0 / 30)
        assert(p[960, 200], is: Self.blue, "the share on the last frame")
        assert(p[1584, 837], is: Self.green, "Ben on the last frame")
    }

    /// Editing in rooms, "Picture": the choice is drawn from the kept files, for its stretch only.
    @MainActor func testAPictureChosenInRoomsShowsForItsStretchOnly() async throws {
        try await writeTake()
        let cast = RoomEditRender.cast(take: take)
        XCTAssertEqual(cast.people.map(\.name), ["Asha", "Ben"])
        XCTAssertTrue(cast.hasYou)
        XCTAssertTrue(cast.hasShare)
        var doc = RoomEditDocument()
        doc.apply {
            $0.changes = [RoomEditChange(kind: .picture, spans: [RoomEditSpan(start: 0.2, end: 0.8)], picture: "person.2",
                                         boxes: RoomPictureChoice.just(2).boxes(cast)),
                          RoomEditChange(kind: .picture, spans: [RoomEditSpan(start: 1.2, end: 1.8)], picture: "you",
                                         boxes: RoomPictureChoice.justYou.boxes(cast))]
        }
        XCTAssertTrue(RoomEditStore.save(doc, for: take))
        let out = folder.appendingPathComponent("rooms.mp4")
        try await RoomEditRender.export(take: take, to: out)
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: out))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        assert(try await frame(generator, 0.1)[960, 540], is: Self.red, "as recorded before the stretch")
        assert(try await frame(generator, 0.5)[960, 540], is: Self.green, "only Ben")
        assert(try await frame(generator, 0.9)[960, 540], is: Self.red, "as recorded after it")
        assert(try await frame(generator, 1.5)[960, 540], is: Self.yellow, "only you")
        assert(try await frame(generator, 1.9)[960, 540], is: Self.green, "as recorded again")
    }

    /// Day 28: a room\u{2019}s reactions on a take composed again from its layers.
    func testReactionsAreDrawnOverAPictureComposedFromTheLayers() async throws {
        try await writeTake()
        var timeline = try XCTUnwrap(ProgramLayoutStore.load(for: take))
        for i in timeline.entries.indices { timeline.entries[i].layout?.floats = true }
        try JSONEncoder().encode(timeline).write(to: ProgramLayoutStore.jsonURL(for: take))
        ReactionLogStore.finish([ReactionLogEntry(id: "r1", sender: "", glyph: "\u{1F44F}", time: Date(timeIntervalSince1970: 0),
                                                  positionMs: 1000, source: ReactionLogRules.page)], for: take)
        func made(_ name: String, _ on: Bool) async throws -> AVAssetImageGenerator {
            var doc = RoomEditDocument()
            doc.apply { $0.reactions = on }
            XCTAssertTrue(RoomEditStore.save(doc, for: take))
            let out = folder.appendingPathComponent(name)
            try await RoomEditRender.export(take: take, to: out)
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: out))
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            return generator
        }
        let on = try await made("on.mp4", true), off = try await made("off.mp4", false)
        func differing(at t: Double) async throws -> Int {
            let a = try await frame(on, t), b = try await frame(off, t)
            return zip(a.bytes, b.bytes).filter { abs(Int($0) - Int($1)) > 60 }.count
        }
        let before = try await differing(at: 0.5), during = try await differing(at: 1.5)
        XCTAssertLessThan(before, 50, "nothing before the tap")
        XCTAssertGreaterThan(during, 500)
    }

    func testCutsAndSpeedKeepThePicturesWithTheirMoments() async throws {
        try await writeTake()
        var edit = TakeEditDocument()
        edit.cuts = [.init(id: UUID(), start: 0.5, end: 1.5)]   // 0...0.5, then 1.5...4
        edit.speed = [.init(id: UUID(), start: 0, end: 3, factor: 2)]   // edited 0...3 plays in 1.5 s
        let (_, out) = try await export(edit)
        assert(try await frame(out, 0.1)[960, 540], is: Self.red, "take 0.2 s")
        assert(try await frame(out, 0.35)[960, 540], is: Self.green, "take 1.7 s, after the cut")
        assert(try await frame(out, 0.75)[480, 270], is: Self.yellow, "take 2.5 s, Everyone")
        assert(try await frame(out, 1.25)[960, 200], is: Self.blue, "take 3.5 s, the share")
    }

    /// The instructions of the composition ask only for what their stretch draws.
    func testEachStretchDecodesOnlyWhatItDraws() async throws {
        try await writeTake()
        let source = try XCTUnwrap(TakeFolder.read(take).composeSource)
        let built = try await EditComposition.build(urls: [take], pieces: EditComposition.wholeFilePieces(fileDurations: [4]), program: source)
        let video = try XCTUnwrap(FinishedVideo.composedEdit(for: built, composer: TakeComposer(source: source, arrangement: TakeArrangement()),
                                                             crop: nil, post: nil))
        let ids = try XCTUnwrap(built.programTracks).ids
        func keys(at t: Double) -> Set<String> {
            let instruction = video.instructions.compactMap { $0 as? LayerInstruction }.first { $0.timeRange.end.seconds > t }
            let asked = Set((instruction?.requiredSourceTrackIDs ?? []).compactMap { ($0 as? NSNumber)?.int32Value })
            return Set(ids.filter { asked.contains($0.value) }.keys)
        }
        XCTAssertEqual(keys(at: 0.5), ["camera1", "person.1"])
        XCTAssertEqual(keys(at: 1.5), ["camera1", "person.2"])
        XCTAssertEqual(keys(at: 2.5), ["camera1", "person.1", "person.2"])
        XCTAssertEqual(keys(at: 3.8), ["camera1", "share", "person.2"])
    }

    /// Nobody has a picture and you have no camera: the frame reads no file at all, and is still drawn.
    func testAStretchWithOnlyANameCardNeedsNoTrack() async throws {
        try await writeTake()
        let layout = ProgramLayoutTimeline(overlaysBurnedIn: false, entries: [
            ProgramLayoutEntry(t: 0, layout: snapshot(speakerDesign, sources(speaker: 1)))])
        try JSONEncoder().encode(layout).write(to: ProgramLayoutStore.jsonURL(for: take))
        let (_, out) = try await export(TakeEditDocument())
        assert(try await frame(out, 0.5)[960, 540], is: Self.red, "Asha")
        assertCard(try await frame(out, 3.75)[150, 750], "her card, with nothing to decode")
    }

    // MARK: R148.10, R148.11: a person's changes show in the exported frames

    private func editing(_ set: LayerEditSet) -> TakeEditDocument {
        var edit = TakeEditDocument()
        edit.arrangement.edits = set
        return edit
    }

    private func assertCanvas(_ p: (r: Int, g: Int, b: Int), _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        assert(p, is: (16, 24, 40), message, file: file, line: line)
    }

    // Spec: studio-recording R148.10, R148.11
    func testAMovedSwappedHiddenAndLeftOutBoxShowInTheExportedFrames() async throws {
        try await writeTake()
        var set = LayerEditSet(edits: [.placement(NormRect(x: 0, y: 0, width: 0.5, height: 0.5), start: 0, end: 1, piece: .activeSpeaker)])
        set = SceneBoxEdits.show("person.1", in: .activeSpeaker, at: 1, scope: .fromHere, set: set, takeEnd: 4).set
        set = SceneBoxEdits.leaveOut(["person.1"], at: 2, scope: .fromHere, set: set, takeEnd: 4).set
        set = SceneBoxEdits.hide(true, .screen, at: 3, scope: .fromHere, set: set, takeEnd: 4).set
        let (_, out) = try await export(editing(set))

        var p = try await frame(out, 0.5)
        assert(p[480, 270], is: Self.red, "the speaker's box, moved to the top left")
        assertCanvas(p[1440, 810], "where it was")

        assert(try await frame(out, 1.5)[960, 540], is: Self.red, "Asha shown where Ben spoke")

        p = try await frame(out, 2.5)
        assert(p[480, 270], is: Self.yellow, "Everyone without Asha: you")
        assert(p[1440, 270], is: Self.green, "Ben moves up into her place")
        assertCard(p[560, 850], "and Chitra's card")
        for x in [200, 480, 960, 1440, 1700] {
            for y in [200, 270, 810, 900] { XCTAssertFalse(p[x, y].r > 180 && p[x, y].g < 80, "Asha is in no cell (\(x), \(y))") }
        }

        p = try await frame(out, 3.25)
        assertCanvas(p[960, 200], "the shared screen is hidden")
        assert(p[336, 837], is: Self.red, "the speakers stay")
        assert(p[1584, 837], is: Self.green, "both of them")
    }

    /// A take whose scenes never drew you still has your camera: it is read only while a box asks for you.
    // Spec: studio-recording R148.11
    func testYouCanBeShownInATakeThatNeverDrewYou() async throws {
        try await writeTake()
        let layout = ProgramLayoutTimeline(overlaysBurnedIn: false, entries: [
            ProgramLayoutEntry(t: 0, layout: snapshot(speakerDesign, sources(speaker: 1)))])
        try JSONEncoder().encode(layout).write(to: ProgramLayoutStore.jsonURL(for: take))
        let source = try XCTUnwrap(TakeFolder.read(take).composeSource)
        XCTAssertEqual(source.plan.needs, [])
        XCTAssertTrue(source.plan.hasYou)
        let set = SceneBoxEdits.show("you", in: .activeSpeaker, at: 2, scope: .fromHere, set: LayerEditSet(), takeEnd: 4).set
        let (_, out) = try await export(editing(set))
        assert(try await frame(out, 1.0)[960, 540], is: Self.red, "Asha, as recorded")
        assert(try await frame(out, 3.0)[960, 540], is: Self.yellow, "you")
    }

    // MARK: R148.9: the composed picture is the program's

    /// A flat frame as Zoom gives one: three planes (BT.601, video range).
    private func i420(_ w: Int, _ h: Int, _ c: RGB, id: UInt32) throws -> PeopleFrame {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_420YpCbCr8Planar, nil, &made)
        let planar = try XCTUnwrap(made)
        let r = Double(c.r), g = Double(c.g), b = Double(c.b)
        let planes = [16 + 0.257 * r + 0.504 * g + 0.098 * b, 128 - 0.148 * r - 0.291 * g + 0.439 * b, 128 + 0.439 * r - 0.368 * g - 0.071 * b]
        CVPixelBufferLockBaseAddress(planar, [])
        for (plane, value) in planes.enumerated() {
            memset(CVPixelBufferGetBaseAddressOfPlane(planar, plane), Int32(value.rounded()),
                   CVPixelBufferGetBytesPerRowOfPlane(planar, plane) * CVPixelBufferGetHeightOfPlane(planar, plane))
        }
        CVPixelBufferUnlockBaseAddress(planar, [])
        return PeopleFrame(userID: id, isShare: false, pixelBuffer: planar, hostTime: .zero, width: w, height: h)
    }

    func testEveryoneComposedMatchesTheProgramsOwnDrawing() async throws {
        try await writeTake()
        let (_, out) = try await export(TakeEditDocument())
        let composed = try await frame(out, 2.5)

        let camera = buffer(640, 360) { _, _ in Self.yellow }
        let neutral = LayerScene(shape: "", cameraShape: "", presenceBox: LayerPresenceBox(widthFraction: 0, rightInset: 0, bottomInset: 0,
                                                                                           cutoutHeightFraction: 0, cutoutRightInset: 0),
                                 showsContent: false, showsCamera: true, mirrorsCamera: false, contentIsWholeDisplay: false, removal: "",
                                 background: "Normal", backgroundImage: "", liveSlot: 0, fade: nil, contentRect: nil, cameraRect: nil,
                                 plateRect: nil, screenSourceSize: nil, cameraSourceSize: nil, cameraSourceRect: nil,
                                 whiteboardMode: false, marksPresent: false, alpha: "none")
        let layers = StageLayerFrame(time: .zero, screen: nil, screenSeq: 0, marks: nil, camera: CameraRaw(camera), cameraPTS: nil, mask: nil, scene: neutral,
                                     picture: .plain(camera))
        let inputs = try ShotDrawing.Inputs(sources: sources(speaker: 2), people: [1: i420(960, 720, Self.red, id: 1),
                                                                                   2: i420(1280, 720, Self.green, id: 2)],
                                            layers: layers, names: [1: "Asha", 2: "Ben", 3: "Chitra"], ownerName: "Sam")
        let image = ShotDrawing().picture(for: Shot(everyoneDesign), inputs)
        let live = Picture(try XCTUnwrap(CIContext().createCGImage(image, from: CGRect(x: 0, y: 0, width: 1920, height: 1080),
                                                                   format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)))
        // A grid of points over the whole picture, the card's name and the rounded corners among them.
        var different = 0, total = 0
        for y in stride(from: 3, to: 1080, by: 12) {
            for x in stride(from: 3, to: 1920, by: 12) {
                let a = live[x, y], b = composed[x, y]
                total += 1
                if abs(a.r - b.r) > 40 || abs(a.g - b.g) > 40 || abs(a.b - b.b) > 40 { different += 1 }
            }
        }
        if ProcessInfo.processInfo.environment["GR_DUMP"] != nil || Double(different) / Double(total) >= 0.01 {
            for (name, picture) in [("live", live), ("composed", composed)] { picture.write("/tmp/gr-mc-\(name).png") }
        }
        XCTAssertLessThan(Double(different) / Double(total), 0.01, "\(different) of \(total) points differ")
    }
}
