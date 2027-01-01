import AVFoundation
import CoreImage
import XCTest

// Spec: studio-recording R148.1 to R148.7. A meeting take's other people and shared screen: the rules, then real small
// files written by the real writers from made-up planar frames and read back.

final class PeopleLayerRulesTests: XCTestCase {
    private let file = CGSize(width: 1280, height: 720)

    // R148.2
    func testAPictureIsFittedCentredAndScaledUpOnEvenPixels() {
        XCTAssertEqual(PeopleLayerRules.pictureRect(source: CGSize(width: 640, height: 360), file: file),
                       CGRect(x: 0, y: 0, width: 1280, height: 720))
        XCTAssertEqual(PeopleLayerRules.pictureRect(source: CGSize(width: 640, height: 480), file: file),
                       CGRect(x: 160, y: 0, width: 960, height: 720))
        let odd = PeopleLayerRules.pictureRect(source: CGSize(width: 202, height: 360), file: file)
        XCTAssertEqual(odd.minX.truncatingRemainder(dividingBy: 2), 0)
        XCTAssertEqual(odd.width.truncatingRemainder(dividingBy: 2), 0)
    }

    // R148.3
    func testANewPictureIsWrittenAndAnOldOneOnceASecond() {
        XCTAssertEqual(PeopleLayerRules.write(isNew: true, sinceLast: 0, frameRate: 30), .new)
        XCTAssertEqual(PeopleLayerRules.write(isNew: false, sinceLast: nil, frameRate: 30), .nothing)
        XCTAssertEqual(PeopleLayerRules.write(isNew: false, sinceLast: 0.9, frameRate: 30), .nothing)
        XCTAssertEqual(PeopleLayerRules.write(isNew: false, sinceLast: 29.0 / 30, frameRate: 30), .again)
    }

    // R148.4
    func testPresenceAndNamesAreEventsOnlyWhenTheyChange() {
        var p = MeetingPresenceNotes()
        let full = CGRect(x: 0, y: 0, width: 1280, height: 720), narrow = CGRect(x: 160, y: 0, width: 960, height: 720)
        let first = p.events(people: [7: full], share: nil, names: [7: "Ana", 8: "Bo"], ownerName: "Sam")
        XCTAssertEqual(first.map(\.type), ["ownerName", "personName", "personName", "person"])
        XCTAssertEqual(first.last?.fields, ["id": .number(7), "on": .bool(true), "x": .number(0), "y": .number(0),
                                            "width": .number(1280), "height": .number(720)])
        XCTAssertTrue(p.events(people: [7: full], share: nil, names: [7: "Ana", 8: "Bo"], ownerName: "Sam").isEmpty)
        XCTAssertEqual(p.events(people: [7: narrow], share: nil, names: [:], ownerName: "Sam").map(\.type), ["person"])
        let off = p.events(people: [:], share: full, names: [:], ownerName: "Sam")
        XCTAssertEqual(off.map(\.type), ["person", "zoomShare"])
        XCTAssertEqual(off[0].fields, ["id": .number(7), "on": .bool(false)])
        XCTAssertEqual(off[1].fields["on"], .bool(true))
        XCTAssertEqual(p.events(people: [:], share: nil, names: [:], ownerName: "Sam").map(\.fields), [["on": .bool(false)]])
    }

    // R148.6
    func testOneHiccupStopsNobodyAndTwoBadWindowsStopOne() {
        var s = PeopleShedding()
        let c = [PeopleShedding.Candidate(id: 1, onAir: false, lastOnAir: nil, order: 0)]
        XCTAssertNil(s.step(at: 0, mp4Dropped: 0, peopleDropped: 0, candidates: c))
        XCTAssertNil(s.step(at: 2, mp4Dropped: 20, peopleDropped: 0, candidates: c), "one bad window")
        XCTAssertNil(s.step(at: 4, mp4Dropped: 20, peopleDropped: 0, candidates: c), "a good one forgets it")
        XCTAssertNil(s.step(at: 6, mp4Dropped: 30, peopleDropped: 0, candidates: c))
        XCTAssertNil(s.step(at: 7, mp4Dropped: 40, peopleDropped: 0, candidates: c), "the window is not over")
        XCTAssertEqual(s.step(at: 8, mp4Dropped: 40, peopleDropped: 0, candidates: c), 1)
        XCTAssertNil(s.step(at: 10, mp4Dropped: 50, peopleDropped: 0, candidates: c), "the next needs two again")
        XCTAssertNil(s.step(at: 12, mp4Dropped: 52, peopleDropped: 2, candidates: c), "two frames are not dropping")
    }

    func testPeopleFilesThatKeepDroppingAreEnough() {
        var s = PeopleShedding()
        let c = [PeopleShedding.Candidate(id: 3, onAir: true, lastOnAir: 4, order: 0)]
        XCTAssertNil(s.step(at: 0, mp4Dropped: 0, peopleDropped: 0, candidates: c))
        XCTAssertNil(s.step(at: 2, mp4Dropped: 0, peopleDropped: 10, candidates: c))
        XCTAssertEqual(s.step(at: 4, mp4Dropped: 0, peopleDropped: 20, candidates: c), 3)
    }

    func testNeverOnAirGoesFirstThenTheLongestOffAirAndOnAirLast() {
        let air = PeopleShedding.Candidate(id: 1, onAir: true, lastOnAir: 100, order: 0)
        let old = PeopleShedding.Candidate(id: 2, onAir: false, lastOnAir: 10, order: 1)
        let recent = PeopleShedding.Candidate(id: 3, onAir: false, lastOnAir: 90, order: 2)
        let never = PeopleShedding.Candidate(id: 4, onAir: false, lastOnAir: nil, order: 3)
        XCTAssertEqual(PeopleShedding.next([air, old, recent, never]), 4)
        XCTAssertEqual(PeopleShedding.next([air, old, recent]), 2)
        XCTAssertEqual(PeopleShedding.next([air, recent]), 3)
        XCTAssertEqual(PeopleShedding.next([air]), 1)
        XCTAssertNil(PeopleShedding.next([]))
    }

    // R148.7
    func testRecoveryListsPeopleAndShareNamedFromTheEventsAndKeepsTheUnreadable() throws {
        XCTAssertEqual(LayerRecovery.personID(file: "person-16778240.mp4"), 16778240)
        XCTAssertNil(LayerRecovery.personID(file: "screen.mp4"))
        let lines = [
            LayerStore.headerEvent(canvas: LayerSize(width: 1920, height: 1080), frameRate: 30),
            LayerEvent(t: 0, type: "personName", fields: ["id": .number(9), "name": .string("Old")]),
            LayerEvent(t: 1, type: "personName", fields: ["id": .number(9), "name": .string("Bo")]),
            LayerEvent(t: 0, type: "person", fields: ["id": .number(9), "on": .bool(true)]),
            LayerEvent(t: 2, type: "person", fields: ["id": .number(5), "on": .bool(true)]),
        ]
        let doc = try XCTUnwrap(LayerRecovery.document(take: "T.mp4", lines: lines, files: [
            LayerFileFact(name: "person-5.mp4", seconds: nil), LayerFileFact(name: "person-9.mp4", seconds: 30),
            LayerFileFact(name: "share.mp4", seconds: 30, size: LayerSize(width: 1280, height: 800)),
            LayerFileFact(name: "person-12.mp4", seconds: 4),   // stopped early
        ], fallbackCanvas: nil, fallbackFrameRate: nil, takeSeconds: 30))
        let people = try XCTUnwrap(doc.tracks.people)
        XCTAssertEqual(people.map(\.id), [9, 5, 12])
        XCTAssertEqual(people.map(\.name), ["Bo", "", ""])
        XCTAssertEqual(people[2].info.status, "short")
        XCTAssertEqual(people[2].info.seconds, 4, "a short track without its length is never drawn")
        XCTAssertEqual(people[0].info.status, "ok")
        XCTAssertEqual(people[0].info.size, MeetingLayerEvents.personSize)
        XCTAssertEqual(people[1].info.status, "failed")
        XCTAssertNotNil(people[1].info.reason)
        XCTAssertEqual(doc.tracks.share?.size, LayerSize(width: 1280, height: 800))
    }

    // R148 format: how two cameras sit is written only when two are drawn.
    func testTheLayoutSaysHowTwoCamerasSit() throws {
        let sources = DirectorSources(people: [], ownerCameraOn: true)
        let one = ProgramLayoutSnapshot.make(shot: .myStage, sources: sources, settings: OverlaySettings(), cameraShape: .rounded)
        XCTAssertNil(one.cameraArrangement)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(one), as: UTF8.self).contains("cameraArrangement"))
        let two = ProgramLayoutSnapshot.make(shot: .myStage, sources: sources, settings: OverlaySettings(), cameraShape: .rounded,
                                             cameraArrangement: CameraArrangement.sideBySide.rawValue)
        XCTAssertEqual(two.cameraArrangement, "sideBySide")
        XCTAssertNotEqual(one, two)
    }

    // R148.7: the composer's and the session page's view of the files.
    func testTheManifestKnowsPeopleAndShareWithoutMakingThemLayerKinds() {
        var doc = LayerDocument(take: "T.mp4", canvas: LayerSize(width: 1920, height: 1080), frameRate: 30, firstFramePTS: 0)
        doc.tracks.people = [PersonLayerTrack(id: 4, name: "Bo", info: LayerTrackInfo(file: "person-4.mp4", codec: "hevc", status: "ok"))]
        doc.tracks.share = LayerTrackInfo(file: "share.mp4", codec: "hevc", status: "ok")
        let manifest = TakeLayerManifest(document: doc) { $0 != "person-4.mp4" }
        XCTAssertEqual(manifest.meeting.people.map(\.id), [4])
        XCTAssertEqual(manifest.meeting.people.first?.status, .missing)
        XCTAssertEqual(manifest.meeting.share?.status, .ok)
        XCTAssertTrue(manifest.entries.isEmpty)
    }

    // R148.7
    func testPeopleAndShareFilesAreSharedLikeTheOtherLayers() {
        for name in ["person-4.mp4", "share.mp4"] {
            XCTAssertEqual(ShareIncludeRules.decide("Take layers/\(name)", options: ShareOptions()), ShareIncludeRules.decide("Take layers/screen.mp4", options: ShareOptions()))
        }
    }
}

final class MeetingLayerWriterTests: XCTestCase {
    private var folder: URL!
    private let first = CMTime(seconds: 100, preferredTimescale: 600)

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("meeting-layers-\(UUID().uuidString)")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    /// A flat video-range planar 420 picture, as the people feed hands them on.
    private func planar(_ width: Int, _ height: Int, y: UInt8, cb: UInt8, cr: UInt8) -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8Planar, nil, &buffer)
        let b = buffer!
        CVPixelBufferLockBaseAddress(b, [])
        for (plane, value) in [y, cb, cr].enumerated() {
            memset(CVPixelBufferGetBaseAddressOfPlane(b, plane), Int32(value),
                   CVPixelBufferGetBytesPerRowOfPlane(b, plane) * CVPixelBufferGetHeightOfPlane(b, plane))
        }
        CVPixelBufferUnlockBaseAddress(b, [])
        return b
    }

    private func picture(_ id: UInt32, _ buffer: CVPixelBuffer, tick: Int, share: Bool = false) -> PeopleFrame {
        PeopleFrame(userID: id, isShare: share, pixelBuffer: buffer, hostTime: CMTime(value: Int64(tick / 2), timescale: 15),
                    width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
    }

    private func layerFrame(_ meeting: MeetingLayerPictures) -> StageLayerFrame {
        let scene = LayerScene(shape: "", cameraShape: "", presenceBox: LayerPresenceBox(widthFraction: 0, rightInset: 0, bottomInset: 0,
                                                                                       cutoutHeightFraction: 0, cutoutRightInset: 0),
                               showsContent: false, showsCamera: false, mirrorsCamera: false, contentIsWholeDisplay: false, removal: "",
                               background: "Normal", backgroundImage: "", liveSlot: 0, fade: nil, contentRect: nil, cameraRect: nil,
                               plateRect: nil, screenSourceSize: nil, cameraSourceSize: nil, cameraSourceRect: nil,
                               whiteboardMode: false, marksPresent: false, alpha: "none")
        var f = StageLayerFrame(time: .zero, screen: nil, screenSeq: 0, marks: nil, camera: nil, cameraPTS: nil, mask: nil, scene: scene)
        f.meeting = meeting
        return f
    }

    private func layers(log: @escaping (String) -> Void = { _ in }) -> TakeLayers {
        TakeLayers(folder: folder, takeName: "T.mp4", canvas: CGSize(width: 640, height: 360), frameRate: 30,
                   freeBytes: { nil }, log: log)
    }

    /// Ticks at 30 a second of take, offered a little faster than real time. `meeting` says what is held at a tick.
    private func run(_ layers: TakeLayers, ticks: Range<Int>, paused: Int = 0,
                     meeting: (Int) -> MeetingLayerPictures) async throws {
        for i in ticks {
            layers.offer(layerFrame(meeting(i)), mapped: first + CMTime(value: Int64(i - paused), timescale: 30))
            try await Task.sleep(nanoseconds: 15_000_000)
        }
    }

    private func samples(_ name: String) throws -> [Double] {
        let asset = AVURLAsset(url: folder.appendingPathComponent(name))
        let track = try XCTUnwrap(asset.tracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(out)
        XCTAssertTrue(reader.startReading())
        var times: [Double] = []
        while let s = out.copyNextSampleBuffer() {
            if CMSampleBufferGetNumSamples(s) > 0 { times.append(CMSampleBufferGetPresentationTimeStamp(s).seconds) }
        }
        return times.sorted()
    }

    private func pixel(_ name: String, at seconds: Double, x: Int, y: Int) throws -> [Int] {
        let asset = AVURLAsset(url: folder.appendingPathComponent(name))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image = try generator.copyCGImage(at: CMTime(seconds: seconds, preferredTimescale: 600), actualTime: nil)
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                              space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: -x, y: y - (image.height - 1), width: image.width, height: image.height))
        return bytes.prefix(3).map(Int.init)
    }

    /// The RGB the program's drawing makes of the same frame.
    private func drawn(_ buffer: CVPixelBuffer) throws -> [Int] {
        let bgra = try XCTUnwrap(I420Conversion.bgra(from: buffer))
        CVPixelBufferLockBaseAddress(bgra, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(bgra, .readOnly) }
        let p = try XCTUnwrap(CVPixelBufferGetBaseAddress(bgra)).assumingMemoryBound(to: UInt8.self)
        return [Int(p[2]), Int(p[1]), Int(p[0])]
    }

    // R148.1, R148.2, R148.3, R148.4
    func testEveryFileStartsAtTheFirstFrameAndReachesTheEnd() async throws {
        let wide = planar(640, 360, y: 120, cb: 90, cr: 180), tall = planar(320, 240, y: 150, cb: 160, cr: 100)
        let late = planar(640, 360, y: 80, cb: 128, cr: 128), screen = planar(800, 600, y: 200, cb: 128, cr: 128)
        let layers = layers()
        layers.setFirstFrame(first)
        // 6 s of take with a 1 s pause after tick 60: A all along, changing size at 90; B from 45 to 75 and again from
        // 150; the share from 30.
        func meeting(_ i: Int) -> MeetingLayerPictures {
            var m = MeetingLayerPictures()
            m.people = [picture(1, i < 90 ? wide : tall, tick: i)]
            if (45..<75).contains(i) || i >= 150 { m.people.append(picture(2, late, tick: i)) }
            if i >= 30 { m.share = picture(9, screen, tick: 0, share: true) }   // one picture, held
            m.names = [1: "Ana", 2: "Bo", 3: "Cy"]
            m.ownerName = "Sam"
            return m
        }
        try await run(layers, ticks: 0..<60, meeting: meeting)
        for i in 60..<90 {   // paused: nothing is mapped
            layers.offer(layerFrame(meeting(i)), mapped: nil)
        }
        try await run(layers, ticks: 90..<210, paused: 30, meeting: meeting)
        let summary = await layers.finish()
        XCTAssertTrue(summary.kept)

        let doc = try XCTUnwrap(LayerStore.readFinal(in: folder))
        let people = try XCTUnwrap(doc.tracks.people)
        XCTAssertEqual(people.map(\.id), [1, 2])
        XCTAssertEqual(people.map(\.name), ["Ana", "Bo"])
        XCTAssertEqual(people.map(\.info.status), ["ok", "ok"])
        XCTAssertEqual(doc.tracks.share?.status, "ok")
        XCTAssertEqual(doc.tracks.share?.size, LayerSize(width: 800, height: 600), "the shape of its first picture")

        let length = 6.0   // 180 ticks of take
        for name in ["person-1.mp4", "person-2.mp4", "share.mp4"] {
            let times = try samples(name)
            XCTAssertEqual(try XCTUnwrap(times.first), 0, accuracy: 0.001, "\(name) starts at the take's first frame")
            XCTAssertEqual(try XCTUnwrap(times.last), 179.0 / 30, accuracy: 0.05, "\(name) reaches the end")
            let duration = try await AVURLAsset(url: folder.appendingPathComponent(name)).load(.duration).seconds
            XCTAssertEqual(duration, length, accuracy: 0.1, name)
        }
        // Once a second at least, from the moment there is a picture; the pause leaves no gap.
        for (name, from) in [("person-1.mp4", 0.0), ("person-2.mp4", 1.5), ("share.mp4", 1.0)] {
            let times = try samples(name).filter { $0 >= from }
            XCTAssertLessThan(zip(times.dropFirst(), times).map(-).max() ?? 0, 1.05, name)
        }
        XCTAssertLessThan(try samples("share.mp4").count, 10, "a picture that does not change is written once a second")
        let natural = try await AVURLAsset(url: folder.appendingPathComponent("person-1.mp4")).loadTracks(withMediaType: .video)[0].load(.naturalSize)
        XCTAssertEqual(natural, CGSize(width: 1280, height: 720))

        // Presence, on the take's clock (the pause removed), with the picture's place in its file.
        let ones = doc.events.filter { $0.type == "person" && $0.fields["id"] == .number(1) }
        XCTAssertEqual(ones.count, 2)
        XCTAssertEqual(ones[1].t, 2.0, accuracy: 0.001, "tick 90 less the 30 paused")
        XCTAssertEqual(ones[1].fields["x"], .number(160))
        XCTAssertEqual(ones[1].fields["width"], .number(960))
        let twos = doc.events.filter { $0.type == "person" && $0.fields["id"] == .number(2) }
        XCTAssertEqual(twos.map { $0.fields["on"] }, [.bool(true), .bool(false), .bool(true)])
        XCTAssertEqual(twos.map(\.t), [1.5, 2.0, 4.0])
        XCTAssertEqual(doc.events.filter { $0.type == "personName" }.count, 3, "also the one with no camera")
        XCTAssertEqual(doc.events.filter { $0.type == "ownerName" }.count, 1)
        XCTAssertEqual(doc.events.filter { $0.type == "zoomShare" }.map(\.t), [1.0])

        // Colour is what the drawing makes of the same frame; the bars beside a 4:3 picture are dark.
        for (name, at, buffer) in [("person-1.mp4", 1.0, wide), ("person-1.mp4", 4.0, tall), ("person-2.mp4", 0.5, late), ("share.mp4", 3.0, screen)] {
            let got = try pixel(name, at: at, x: name == "share.mp4" ? 400 : 640, y: name == "share.mp4" ? 300 : 360)
            let want = try drawn(buffer)
            for c in 0..<3 { XCTAssertEqual(got[c], want[c], accuracy: 8, "\(name) at \(at): \(got) against \(want)") }
        }
        XCTAssertLessThan(try pixel("person-1.mp4", at: 4.0, x: 40, y: 360)[0], 50)
    }

    // R148.3: a picture that found its queue full is still new next tick (a still shared screen sends no other).
    func testAPictureThatFoundTheQueueFullIsWrittenWhenThereIsRoom() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let writer = PictureLayerWriter(label: "person 1", folder: folder, profile: LayerEncoderRules.person(1),
                                        size: CGSize(width: 640, height: 360), frameRate: 30, log: { _ in })
        let buffers = [60, 120, 200].map { planar(640, 360, y: UInt8($0), cb: 128, cr: 128) }
        func offer(_ i: Int, tick: Int) {
            writer.offer(picture(1, buffers[i], tick: i * 2), mapped: first + CMTime(value: Int64(tick), timescale: 30), first: first)
        }
        offer(0, tick: 0); offer(1, tick: 1); offer(2, tick: 2)   // the first is still setting the file up
        XCTAssertEqual(writer.stats.dropped, 1)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        offer(2, tick: 3)
        try await Task.sleep(nanoseconds: 300_000_000)
        await writer.finish(end: first + CMTime(value: 6, timescale: 30))
        let want = try drawn(buffers[2])
        XCTAssertEqual(try pixel("person-1.mp4", at: 0.15, x: 320, y: 180)[0], want[0], accuracy: 8)
    }

    // R148.5
    func testAFileThatFailsStopsAlone() async throws {
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("person-2.mp4/in-the-way"),
                                                withIntermediateDirectories: true)
        var lines: [String] = []
        let layers = layers(log: { lines.append($0) })
        layers.setFirstFrame(first)
        let buffer = planar(640, 360, y: 100, cb: 128, cr: 128)
        try await run(layers, ticks: 0..<60) { i in
            var m = MeetingLayerPictures()
            m.people = [picture(1, buffer, tick: i), picture(2, buffer, tick: i)]
            m.names = [1: "Ana", 2: "Zed"]
            return m
        }
        _ = await layers.finish()
        let people = try XCTUnwrap(LayerStore.readFinal(in: folder)?.tracks.people)
        XCTAssertEqual(people.map(\.info.status), ["ok", "failed"])
        XCTAssertNotNil(people[1].info.reason)
        XCTAssertTrue(LayerStore.readFinal(in: folder)?.events.contains { $0.type == "person" && $0.fields["id"] == .number(2) && $0.fields["on"] == .bool(true) && $0.fields["width"] == .number(1280) } == true,
                      "on the program with no file: composing has to know")
        // Sixty were offered; a busy Mac leaves some out.
        XCTAssertGreaterThan(try samples("person-1.mp4").count, 10)
        XCTAssertFalse(lines.isEmpty)
        XCTAssertFalse(lines.joined().contains("Zed") || lines.joined().contains("Ana"), "no names in the log")
    }

    // R148.6, R148.7
    func testLowDiskFinishesThemShort() async throws {
        let layers = layers()
        layers.setFirstFrame(first)
        let buffer = planar(640, 360, y: 100, cb: 128, cr: 128)
        let meeting: (Int) -> MeetingLayerPictures = { i in
            var m = MeetingLayerPictures(); m.people = [self.picture(1, buffer, tick: i)]; return m
        }
        try await run(layers, ticks: 0..<30, meeting: meeting)
        layers.stopForLowDisk()
        try await run(layers, ticks: 30..<45) { i in
            var m = meeting(i); m.people.append(self.picture(2, buffer, tick: i))
            m.share = self.picture(9, buffer, tick: i, share: true)
            return m
        }
        _ = await layers.finish()
        let doc = try XCTUnwrap(LayerStore.readFinal(in: folder))
        XCTAssertEqual(doc.tracks.people?.map(\.id), [1], "no new file on a full disk")
        XCTAssertEqual(doc.tracks.people?.first?.info.status, "short")
        XCTAssertEqual(try XCTUnwrap(doc.tracks.people?.first?.info.seconds), 1.0, accuracy: 0.15)
        XCTAssertEqual(try XCTUnwrap(samples("person-1.mp4").last), 1.0, accuracy: 0.15)
        // Pictures the program had with no file for them are still said to be there.
        XCTAssertNil(doc.tracks.share)
        XCTAssertTrue(doc.events.contains { $0.type == "person" && $0.fields["id"] == .number(2) && $0.fields["on"] == .bool(true) })
        XCTAssertTrue(doc.events.contains { $0.type == "zoomShare" && $0.fields["on"] == .bool(true) && $0.fields["width"] == .number(640) })
    }

    // R148.6: the MP4 keeps losing frames.
    func testAPersonWhoIsShedIsShortAndStillSaidToBeThere() async throws {
        var lost = 0
        let layers = TakeLayers(folder: folder, takeName: "T.mp4", canvas: CGSize(width: 640, height: 360), frameRate: 30,
                                freeBytes: { nil }, log: { _ in }, mp4Drops: { lost += 1; return lost })
        layers.setFirstFrame(first)
        let buffer = planar(640, 360, y: 100, cb: 128, cr: 128)
        try await run(layers, ticks: 0..<180) { i in
            var m = MeetingLayerPictures()
            // Off for a moment after they were stopped, then there again.
            if !(150..<160).contains(i) { m.people = [picture(1, buffer, tick: i)] }
            return m
        }
        _ = await layers.finish()
        let doc = try XCTUnwrap(LayerStore.readFinal(in: folder))
        let info = try XCTUnwrap(doc.tracks.people?.first?.info)
        XCTAssertEqual(info.status, "short")
        XCTAssertEqual(try XCTUnwrap(info.seconds), 4.0, accuracy: 0.2, "two bad windows of 2 s")
        XCTAssertEqual(doc.events.filter { $0.type == "person" }.map { $0.fields["on"] }, [.bool(true), .bool(false), .bool(true)])
    }

    // R148.4: a meeting where nobody else has a picture still says who is there.
    func testNamesAreWrittenWithNoCameraAtAll() async throws {
        let layers = layers()
        layers.setFirstFrame(first)
        try await run(layers, ticks: 0..<10) { _ in
            var m = MeetingLayerPictures(); m.names = [3: "Cy"]; m.ownerName = "Sam"; return m
        }
        _ = await layers.finish()
        let doc = try XCTUnwrap(LayerStore.readFinal(in: folder))
        XCTAssertNil(doc.tracks.people)
        XCTAssertEqual(doc.events.filter { $0.type == "personName" || $0.type == "ownerName" }.map(\.fields),
                       [["name": .string("Sam")], ["id": .number(3), "name": .string("Cy")]])
    }

    // R148.7: no finish(), as a crash leaves it.
    func testWhatACrashLeavesReadsAndRebuilds() async throws {
        let layers = layers()
        layers.setFirstFrame(first)
        let buffer = planar(640, 360, y: 100, cb: 128, cr: 128)
        try await run(layers, ticks: 0..<200) { i in
            var m = MeetingLayerPictures()
            m.people = [picture(1, buffer, tick: i)]
            m.share = picture(9, buffer, tick: i, share: true)
            m.names = [1: "Ana"]
            return m
        }
        try await Task.sleep(nanoseconds: 500_000_000)
        var files: [LayerFileFact] = []
        for name in ["person-1.mp4", "share.mp4"] {
            let seconds = try await AVURLAsset(url: folder.appendingPathComponent(name)).load(.duration).seconds
            XCTAssertGreaterThan(seconds, 3, "\(name): at most a fragment or two is lost")
            files.append(LayerFileFact(name: name, seconds: seconds))
        }
        let lines = LayerStore.readLines(folder.appendingPathComponent(LayerStore.liveName))
        let doc = try XCTUnwrap(LayerRecovery.document(take: "T.mp4", lines: lines, files: files,
                                                       fallbackCanvas: nil, fallbackFrameRate: nil, takeSeconds: 200.0 / 30))
        XCTAssertEqual(doc.tracks.people?.map(\.name), ["Ana"])
        XCTAssertEqual(doc.tracks.people?.first?.info.status, "ok")
        XCTAssertEqual(doc.tracks.share?.status, "ok")
        XCTAssertTrue(doc.events.contains { $0.type == "person" })
        layers.discard()
    }
}
