import AppKit
import AVFoundation
import CoreImage
import XCTest

// Spec: studio-recording R148.1 to R148.9, R148.11. Both halves at once: a made-up meeting (flat colour planar frames,
// never real footage) recorded by the REAL writers (`TakeLayers` with `MeetingLayerPictures`, the MP4 by `StageEncoder`,
// the layout timeline by `ProgramLayoutStore`), read by `TakeFolder`, exported by the recipe a saved version uses, and
// each frame compared with what the program itself drew at that moment.
final class MeetingRecordComposeTests: XCTestCase {
    private typealias RGB = (r: Int, g: Int, b: Int)
    private static let red: RGB = (220, 30, 30), green: RGB = (30, 200, 60), blue: RGB = (30, 60, 220), yellow: RGB = (230, 210, 40),
                       purple: RGB = (150, 40, 190), black: RGB = (0, 0, 0)

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("meeting-record-compose-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    // MARK: The meeting, at a take time

    private struct Person { var id: UInt32; var colour: RGB; var width = 640; var height = 360 }
    private struct Moment {
        var people: [Person]
        var share = false
        var camera = true
        var design: ShotDesign
        var speaker: UInt32 = 1
        var recent: [UInt32] = []
        var everyone: [UInt32] = [1, 2, 3]
    }

    private static let full = UnitRect(x: 0, y: 0, w: 1, h: 1)
    private static func box(_ role: ShotRole, _ rect: UnitRect) -> ShotBox { ShotBox(role: role, rect: rect, nameChip: true) }
    private static let speaker = ShotDesign(id: "speaker", name: "Speaker", boxes: [box(.activeSpeaker, full)])
    private static let everyone = ShotDesign(id: "all", name: "Everyone", boxes: [box(.everyoneGrid, full)])
    private static let sharing = ShotDesign(id: "share", name: "Share", boxes: [
        box(.share, full), box(.activeSpeaker, UnitRect(x: 0.05, y: 0.65, w: 0.25, h: 0.25)),
        box(.secondSpeaker, UnitRect(x: 0.7, y: 0.65, w: 0.25, h: 0.25))])
    private static let names: [UInt32: String] = [1: "Asha", 2: "Ben", 3: "Chitra", 4: "Ben"]

    /// Eight seconds: Asha's camera turns 4:3 at 3 s; Ben leaves at 4 s and is back as a new id at 5 s; the share starts
    /// at 4 s; your camera goes off at 6.5 s. Chitra never has a camera.
    private static func meeting(_ t: Double) -> Moment {
        let asha = Person(id: 1, colour: red, width: t < 3 ? 640 : 480, height: 360)
        let ben = Person(id: 2, colour: green), back = Person(id: 4, colour: purple)
        let people = [asha] + (t < 4 ? [ben] : t >= 5 ? [back] : [])
        var m = Moment(people: people, share: t >= 4, camera: t < 6.5, design: speaker)
        switch t {
        case ..<1: break
        case ..<2: m.speaker = 2
        case ..<3: m.design = everyone
        case ..<4: break
        case ..<5: m.design = sharing; m.recent = [2]
        default: m.design = everyone; m.everyone = [1, 4, 3]
        }
        return m
    }

    private func sources(_ m: Moment) -> DirectorSources {
        DirectorSources(people: m.everyone, ownerCameraOn: m.camera, shareOn: m.share, speaker: m.speaker, recent: m.recent,
                        everyone: m.everyone)
    }

    // MARK: Pictures

    /// A flat frame as Zoom gives one: three planes (BT.601, video range).
    private var planes: [String: CVPixelBuffer] = [:]
    private func planar(_ w: Int, _ h: Int, _ c: RGB) -> CVPixelBuffer {
        let key = "\(w)x\(h):\(c)"
        if let made = planes[key] { return made }
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_420YpCbCr8Planar, nil, &made)
        let b = made!
        let r = Double(c.r), g = Double(c.g), bl = Double(c.b)
        let values = [16 + 0.257 * r + 0.504 * g + 0.098 * bl, 128 - 0.148 * r - 0.291 * g + 0.439 * bl, 128 + 0.439 * r - 0.368 * g - 0.071 * bl]
        CVPixelBufferLockBaseAddress(b, [])
        for (plane, value) in values.enumerated() {
            memset(CVPixelBufferGetBaseAddressOfPlane(b, plane), Int32(value.rounded()),
                   CVPixelBufferGetBytesPerRowOfPlane(b, plane) * CVPixelBufferGetHeightOfPlane(b, plane))
        }
        CVPixelBufferUnlockBaseAddress(b, [])
        planes[key] = b
        return b
    }

    private func bgra(_ w: Int, _ h: Int, _ c: RGB) -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &made)
        let px = made!
        CVPixelBufferLockBaseAddress(px, [])
        let base = CVPixelBufferGetBaseAddress(px)!.assumingMemoryBound(to: UInt8.self), stride = CVPixelBufferGetBytesPerRow(px)
        for y in 0..<h {
            for x in 0..<w {
                let i = y * stride + x * 4
                base[i] = UInt8(c.b); base[i + 1] = UInt8(c.g); base[i + 2] = UInt8(c.r); base[i + 3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(px, [])
        return px
    }

    private func frame(_ p: Person, tick: Int, share: Bool = false) -> PeopleFrame {
        PeopleFrame(userID: p.id, isShare: share, pixelBuffer: planar(p.width, p.height, p.colour),
                    hostTime: CMTime(value: Int64(tick / 2), timescale: 15), width: p.width, height: p.height)
    }
    /// The share is one still picture, 16:10.
    private var sharePicture: PeopleFrame { frame(Person(id: 9, colour: Self.blue, width: 960, height: 600), tick: 0, share: true) }

    private func scene(camera: Bool) -> LayerScene {
        LayerScene(shape: "", cameraShape: "rounded", presenceBox: LayerPresenceBox(widthFraction: 0, rightInset: 0, bottomInset: 0,
                                                                                  cutoutHeightFraction: 0, cutoutRightInset: 0),
                   showsContent: false, showsCamera: camera, mirrorsCamera: false, contentIsWholeDisplay: false, removal: "",
                   background: "normal", backgroundImage: "", liveSlot: 0, fade: nil, contentRect: nil, cameraRect: nil,
                   plateRect: nil, screenSourceSize: nil, cameraSourceSize: camera ? LayerSize(width: 640, height: 360) : nil,
                   cameraSourceRect: nil, whiteboardMode: false, marksPresent: false, alpha: "none")
    }

    // MARK: Recording

    private struct Take {
        var url: URL
        var layers: TakeLayers
    }

    /// Records `seconds` of take the way the recorder does: the MP4, the layers and the layout timeline on one clock, with
    /// a pause of 1.5 s at 3 s. `crash` copies what is on disk before anything is closed.
    private func record(_ name: String, seconds: Double, moment: (Double) -> Moment,
                        mp4Drops: @escaping (Double) -> Int = { _ in 0 }, crash: Bool = false) async throws -> URL {
        let url = folder.appendingPathComponent("\(name).mp4")
        let first = CMTime(seconds: 100, preferredTimescale: 600)
        var now = 0.0
        let layers = TakeLayers(folder: LayerStore.folder(for: url), takeName: url.lastPathComponent,
                                canvas: CGSize(width: 1920, height: 1080), frameRate: 30, freeBytes: { nil }, log: { _ in },
                                mp4Drops: { mp4Drops(now) })
        let encoder = try StageEncoder(output: .file(url), size: CGSize(width: 1920, height: 1080), frameRate: 30, withAudio: false)
        encoder.start(at: first)
        layers.setFirstFrame(first)
        XCTAssertTrue(ProgramLayoutStore.begin(for: url))
        var timeline = ProgramLayoutTimeline()
        let black = bgra(1920, 1080, Self.black), camera = bgra(640, 360, Self.yellow)
        let pauseAt = 90, pause = 45
        for i in 0..<(Int(seconds * 30) + pause) {
            let paused = (pauseAt..<pauseAt + pause).contains(i)
            let tick = i < pauseAt ? i : i - pause
            let t = Double(tick) / 30
            now = t
            let m = moment(t)
            var f = StageLayerFrame(time: .zero, screen: nil, screenSeq: 0, marks: nil, camera: m.camera ? CameraRaw(camera) : nil,
                                    cameraPTS: m.camera ? CMTime(value: 1, timescale: 30) : nil, mask: nil, scene: scene(camera: m.camera),
                                    picture: m.camera ? .plain(camera) : nil)
            var meeting = MeetingLayerPictures()
            meeting.people = m.people.map { frame($0, tick: i) }
            meeting.share = m.share ? sharePicture : nil
            meeting.names = Self.names.filter { $0.key != 4 || t >= 5 }
            meeting.ownerName = "Sam"
            let shot = Shot(m.design)
            meeting.onAir = Set(PeopleFeedRules.drawn(shot, sources(m)).map(\.id))
            f.meeting = meeting
            let mapped = paused ? nil : first + CMTime(value: Int64(tick), timescale: 30)
            if let mapped {
                for _ in 0..<200 where !encoder.isReady { try await Task.sleep(nanoseconds: 1_000_000) }
                encoder.appendVideo(black, at: mapped)
                let layout = ProgramLayoutSnapshot.make(shot: shot, sources: sources(m), settings: OverlaySettings(), cameraShape: .rounded)
                if let entry = timeline.noteLayout(layout, at: t), let line = ProgramLayoutStore.jsonLine(entry) {
                    ProgramLayoutStore.append(line, for: url)
                }
            }
            layers.offer(f, mapped: mapped)
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        guard crash else {
            _ = await encoder.finish()
            _ = await layers.finish()
            ProgramLayoutStore.finish(timeline, for: url)
            return url
        }
        try await Task.sleep(nanoseconds: 700_000_000)
        // What a crash leaves: the fragments written so far, no finals.
        let after = folder.appendingPathComponent("crashed")
        try FileManager.default.createDirectory(at: after, withIntermediateDirectories: true)
        let copy = after.appendingPathComponent(url.lastPathComponent)
        for (from, to) in [(url, copy), (LayerStore.folder(for: url), LayerStore.folder(for: copy)),
                           (ProgramLayoutStore.linesURL(for: url), ProgramLayoutStore.linesURL(for: copy))] {
            try FileManager.default.copyItem(at: from, to: to)
        }
        encoder.cancel(label: "take", log: { _ in })
        layers.discard()
        return copy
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
        subscript(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int) {
            let i = (y * 1920 + x) * 4
            return (Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2]))
        }
    }

    private func export(_ take: URL, _ edit: TakeEditDocument = TakeEditDocument()) async throws -> AVAssetImageGenerator {
        let recipe = try await VersionRender.recipe(take: take, edit: edit)
        XCTAssertNotNil(recipe.program, "the take should compose")
        let out = folder.appendingPathComponent("out-\(UUID().uuidString).mp4")
        try await VideoExporter.export(recipe: recipe, to: out, hevc: false, maxHeight: nil, fileType: .mp4, onProgress: { _ in })
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: out))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return generator
    }

    private func picture(_ generator: AVAssetImageGenerator, _ t: Double) async throws -> Picture {
        Picture(try await generator.image(at: CMTime(seconds: t, preferredTimescale: 600)).image)
    }

    private func assert(_ p: (r: Int, g: Int, b: Int), is colour: RGB, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(abs(p.r - colour.r) < 45 && abs(p.g - colour.g) < 45 && abs(p.b - colour.b) < 45,
                      "\(message): \(p) is not \(colour)", file: file, line: line)
    }

    /// What the program drew for this moment, from the same frames.
    private func live(_ m: Moment) throws -> Picture {
        let camera = m.camera ? bgra(640, 360, Self.yellow) : nil
        let layers = StageLayerFrame(time: .zero, screen: nil, screenSeq: 0, marks: nil,
                                     camera: camera.map(CameraRaw.init), cameraPTS: nil, mask: nil,
                                     scene: scene(camera: m.camera), picture: camera.map { .plain($0) })
        let inputs = ShotDrawing.Inputs(sources: sources(m), people: Dictionary(uniqueKeysWithValues: m.people.map { ($0.id, frame($0, tick: 0)) }),
                                        share: m.share ? sharePicture : nil, layers: layers, names: Self.names, ownerName: "Sam")
        let image = ShotDrawing().picture(for: Shot(m.design), inputs)
        return Picture(try XCTUnwrap(CIContext().createCGImage(image, from: CGRect(x: 0, y: 0, width: 1920, height: 1080),
                                                              format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)))
    }

    private func assertMatches(_ composed: Picture, _ live: Picture, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        var different = 0, total = 0
        var first: String?
        for y in stride(from: 3, to: 1080, by: 12) {
            for x in stride(from: 3, to: 1920, by: 12) {
                let a = live[x, y], b = composed[x, y]
                total += 1
                if abs(a.r - b.r) > 40 || abs(a.g - b.g) > 40 || abs(a.b - b.b) > 40 {
                    different += 1
                    if first == nil { first = "at (\(x), \(y)) the program drew \(a), composed \(b)" }
                }
            }
        }
        XCTAssertLessThan(Double(different) / Double(total), 0.01, "\(message): \(different) of \(total) differ; \(first ?? "")",
                          file: file, line: line)
    }

    // MARK: Tests

    // R148.1 to R148.4, R148.8, R148.9, R148.11
    func testARecordedMeetingComposesToWhatTheProgramDrew() async throws {
        let take = try await record("Meeting", seconds: 8, moment: Self.meeting)
        let doc = try XCTUnwrap(LayerStore.readFinal(in: LayerStore.folder(for: take)))
        XCTAssertEqual(doc.tracks.people?.map(\.id), [1, 2, 4], "rejoining is a new file; no camera is no file")
        XCTAssertEqual(doc.tracks.people?.map(\.info.status), ["ok", "ok", "ok"])
        XCTAssertEqual(doc.tracks.share?.status, "ok")
        let contents = TakeFolder.read(take)
        XCTAssertNil(contents.capabilities.availability.line)
        XCTAssertEqual(contents.composeSource?.plan.people.map(\.id), [1, 2, 4])

        let out = try await export(take)
        for t in [0.5, 1.5, 2.5, 3.5, 4.5, 5.5, 7.25] {
            assertMatches(try await picture(out, t), try live(Self.meeting(t)), "at \(t) s")
        }
        // Not vacuous: the colours that have to be there, around the pause and the changes.
        assert(try await picture(out, 0.5)[960, 540], is: Self.red, "Asha speaks")
        assert(try await picture(out, 1.5)[960, 540], is: Self.green, "Ben speaks")
        assert(try await picture(out, 2.9)[1440, 270], is: Self.red, "just before the pause, Everyone")
        assert(try await picture(out, 3.1)[960, 540], is: Self.red, "just after it, the speaker, now 4:3")
        assert(try await picture(out, 4.5)[960, 200], is: Self.blue, "the share that started mid-take")
        assert(try await picture(out, 5.5)[480, 810], is: Self.purple, "Ben back under a new id")
        assert(try await picture(out, 7.25)[1440, 270], is: Self.purple, "you off: the others move up")

        // R148.11: your camera was on, then off, and the take says so.
        let scenes = LayerSceneIndex(events: doc.events)
        XCTAssertTrue(SceneBoxWords.ownerHasPicture(scenes, at: 1))
        XCTAssertFalse(SceneBoxWords.ownerHasPicture(scenes, at: 7))
    }

    /// Ben is on air for the first two seconds only.
    private static func offAir(_ t: Double) -> Moment {
        var m = Moment(people: [Person(id: 1, colour: red), Person(id: 2, colour: green)], design: speaker, everyone: [1, 2])
        if t < 2 { m.design = everyone }
        return m
    }

    /// The MP4 "loses frames" for the first 4.5 s, so one person is stopped at about 4 s.
    private static func drops() -> (Double) -> Int {
        var lost = 0
        return { t in if t < 4.5 { lost += 1 }; return lost }
    }

    // R148.6, R148.8
    func testAFileStoppedShortOffAirStillComposes() async throws {
        let take = try await record("OffAir", seconds: 7, moment: Self.offAir, mp4Drops: Self.drops())
        let people = try XCTUnwrap(LayerStore.readFinal(in: LayerStore.folder(for: take))?.tracks.people)
        XCTAssertEqual(people.map(\.info.status), ["ok", "short"], "the one off air is stopped first")
        XCTAssertNil(TakeFolder.read(take).capabilities.availability.line)
        let out = try await export(take)
        assertMatches(try await picture(out, 1.0), try live(Self.offAir(1.0)), "both, before")
        assertMatches(try await picture(out, 6.5), try live(Self.offAir(6.5)), "after the short file ended")
    }

    // R148.6, R148.8
    func testAFileStoppedShortOnAirFallsBackWithItsLine() async throws {
        let take = try await record("OnAir", seconds: 7, moment: { _ in
            Moment(people: [Person(id: 1, colour: Self.red)], design: Self.speaker, everyone: [1])
        }, mp4Drops: Self.drops())
        XCTAssertEqual(LayerStore.readFinal(in: LayerStore.folder(for: take))?.tracks.people?.first?.info.status, "short")
        let availability = TakeFolder.read(take).capabilities.availability
        XCTAssertNil(availability.plan)
        XCTAssertEqual(availability.line, "Asha's picture stops part way through this take, so it is edited from the recording.")
    }

    // R148.7
    func testACrashedMeetingIsRecoveredAndComposes() async throws {
        let take = try await record("Crash", seconds: 8, moment: Self.meeting, crash: true)
        let layers = LayerStore.folder(for: take)
        XCTAssertNil(LayerStore.readFinal(in: layers), "a crash writes no layers.json")
        let seconds = await LayerRebuild.readableSeconds(take)
        await LayerRebuild.run(take: take, seconds: seconds, folder: layers, log: { XCTFail($0) })
        ProgramLayoutStore.finish(nil, for: take)
        let doc = try XCTUnwrap(LayerStore.readFinal(in: layers))
        XCTAssertEqual(doc.tracks.people?.map(\.id), [1, 2, 4])
        XCTAssertEqual(doc.tracks.people?.map(\.name), ["Asha", "Ben", "Ben"])
        XCTAssertNil(TakeFolder.read(take).capabilities.availability.line)
        let out = try await export(take)
        // A crash loses the last fragment or so; check well before it.
        for t in [0.5, 2.5, 3.5, 4.5, 5.5] {
            assertMatches(try await picture(out, t), try live(Self.meeting(t)), "recovered, at \(t) s")
        }
    }
}
