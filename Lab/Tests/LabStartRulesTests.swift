//
//  LabStartRulesTests.swift
//
//  When a take begins after Record (`LabStartGate`), and what the player shows before a layer's first picture
//  (`LabPlayerRules`, `LabVideoStart`).
//
import AVFoundation
import XCTest

final class LabStartRulesTests: XCTestCase {
    /// Fake streams: the camera is there first, the screen's keyframe comes 4 s later.
    func testTheTakeStartsAtTheScreenKeyframeNotTheCamera() {
        var machine = LabStartGate.Machine(name: "Mac 1", hasScreen: false, hasCamera: false)
        var started: Double?
        for step in 0...100 {
            let t = Double(step) / 10
            machine.hasCamera = t >= 0.1
            machine.hasScreen = t >= 4.0
            if case let .start(late) = LabStartGate.decide([machine], cameraWanted: true, elapsed: t) {
                XCTAssertEqual(late, [])
                started = t
                break
            }
        }
        XCTAssertEqual(started, 4.0)
    }

    func testAfterSixSecondsItStartsAndNamesTheLateMachine() {
        let machines = [LabStartGate.Machine(name: "Mac 1", hasScreen: true, hasCamera: true),
                        LabStartGate.Machine(name: "Mac 2", hasScreen: false, hasCamera: true)]
        XCTAssertEqual(LabStartGate.decide(machines, cameraWanted: true, elapsed: 5.9), .wait)
        XCTAssertEqual(LabStartGate.decide(machines, cameraWanted: true, elapsed: 6), .start(late: ["Mac 2 had sent no screen picture"]))
    }

    func testTheCameraIsWaitedForOnlyWhenItIsRecorded() {
        let machines = [LabStartGate.Machine(name: "Mac 1", hasScreen: true, hasCamera: false)]
        XCTAssertEqual(LabStartGate.decide(machines, cameraWanted: true, elapsed: 1), .wait)
        XCTAssertEqual(LabStartGate.decide(machines, cameraWanted: false, elapsed: 1), .start(late: []))
    }

    func testThePlayerOpensAtTheFirstScreenPictureAndSaysSoBeforeIt() {
        XCTAssertEqual(LabPlayerRules.openingMs(screenStartMs: 4060, totalMs: 15000), 4060)
        XCTAssertEqual(LabPlayerRules.openingMs(screenStartMs: 0, totalMs: 15000), 0)
        XCTAssertEqual(LabPlayerRules.openingMs(screenStartMs: 20000, totalMs: 15000), 0)
        XCTAssertEqual(LabPlayerRules.screenStartsNote(currentMs: 0, screenStartMs: 4060), "Screen starts at 0:04")
        XCTAssertNil(LabPlayerRules.screenStartsNote(currentMs: 4060, screenStartMs: 4060))
        XCTAssertNil(LabPlayerRules.screenStartsNote(currentMs: 0, screenStartMs: 60))
    }

    func testHiddenLayersAreKeptPerTakeAndLeftOutOfTheZip() throws {
        var file = LabSessionFile(name: "s", createdAt: Date(timeIntervalSince1970: 0), devices: [])
        XCTAssertEqual(file.view(take: "Take 1"), LabTakeView())
        XCTAssertEqual(file.hiddenFilePatterns, [])
        file.setView(LabTakeView(hideCamera: true, hideScreen: ["Mac [2]"]), take: "Take 1")
        let back = try JSONDecoder().decode(LabSessionFile.self, from: JSONEncoder().encode(file))
        XCTAssertEqual(back.view(take: "Take 1").hideCamera, true)
        XCTAssertEqual(back.view(take: "Take 2"), LabTakeView())
        XCTAssertEqual(back.hiddenFilePatterns, ["*/Take 1 layers/*/camera*", "*/Take 1 layers/*/mask*",
                                                 "*/Take 1 layers/Mac ?2?/screen.mp4"])
        file.setView(LabTakeView(), take: "Take 1")
        XCTAssertNil(file.takeViews)
    }

    /// The same `zip -x` the export runs, on a real folder.
    func testTheZipLeavesOnlyTheHiddenFilesOut() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("lab-zip-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        var file = LabSessionFile(name: "s", createdAt: Date(), devices: [])
        file.setView(LabTakeView(hideCamera: true, hideScreen: ["Mac [2]"]), take: "Take 1")
        let paths = ["Take 1 layers/Mac 1/camera.mov", "Take 1 layers/Mac 1/screen.mp4", "Take 1 layers/Mac [2]/screen.mp4",
                     "Take 1 layers/Mac [2]/layers.json", "Take 11 layers/Mac 1/camera.mov"]
        for p in paths {
            let url = root.appendingPathComponent("My session/\(p)")
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
        }
        func run(_ tool: String, _ args: [String]) throws -> String {
            let p = Process(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = args; p.currentDirectoryURL = root
            let out = Pipe(); p.standardOutput = out
            try p.run()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
        }
        _ = try run("/usr/bin/zip", ["-r", "-q", "out.zip", "My session", "-x"] + file.hiddenFilePatterns)
        let listed = Set(try run("/usr/bin/unzip", ["-Z1", "out.zip"]).split(separator: "\n").map(String.init).filter { !$0.hasSuffix("/") })
        XCTAssertEqual(listed, ["My session/Take 1 layers/Mac 1/screen.mp4", "My session/Take 1 layers/Mac [2]/layers.json",
                                "My session/Take 11 layers/Mac 1/camera.mov"])
    }

    /// A real movie whose first picture is at 2 s: the composition holds it from zero.
    func testALateFirstPictureIsHeldFromTheStart() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lab-late-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264,
                                                                           AVVideoWidthKey: 160, AVVideoHeightKey: 90])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 160, 90, kCVPixelFormatType_32BGRA, nil, &buffer)
        for i in 0..<30 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 5_000_000) }
            XCTAssertTrue(adaptor.append(buffer!, withPresentationTime: CMTime(value: Int64(60 + i), timescale: 30)))
        }
        input.markAsFinished()
        await writer.finishWriting()

        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let source = try XCTUnwrap(tracks.first)
        let range = try await source.load(.timeRange)
        let composition = AVMutableComposition()
        let track = try XCTUnwrap(composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
        let first = await LabVideoStart.insert(source, of: asset, range: range, into: track)
        XCTAssertEqual(first.seconds, 2, accuracy: 0.05)
        XCTAssertFalse(track.segments.contains { $0.isEmpty }, "no black stretch")
        XCTAssertEqual(track.timeRange.start, .zero)
        XCTAssertEqual(track.timeRange.duration.seconds, 3, accuracy: 0.05)

        // A clip is that stretch of the composition, as its own movie.
        let clip = url.deletingPathExtension().appendingPathExtension("clip.mp4")
        defer { try? FileManager.default.removeItem(at: clip) }
        let video = try await AVMutableVideoComposition.videoComposition(withPropertiesOf: composition)
        let saved = await LabClipExport.export(asset: composition, video: video, audio: nil, rangeMs: 1000...2500, to: clip)
        XCTAssertTrue(saved)
        let length = try await AVURLAsset(url: clip).load(.duration)
        XCTAssertEqual(length.seconds, 1.5, accuracy: 0.1)
    }

    /// A device with a camera file and no screen file has a picture and no video composition: the clip is a movie.
    func testACameraOnlyClipIsAMovie() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lab-camera-clip-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let camera = dir.appendingPathComponent("camera.mp4")
        let writer = try AVAssetWriter(outputURL: camera, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264,
                                                                           AVVideoWidthKey: 160, AVVideoHeightKey: 90])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 160, 90, kCVPixelFormatType_32BGRA, nil, &buffer)
        for i in 0..<60 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 5_000_000) }
            XCTAssertTrue(adaptor.append(buffer!, withPresentationTime: CMTime(value: Int64(i), timescale: 30)))
        }
        input.markAsFinished()
        await writer.finishWriting()

        let device = LabTakeContents.DeviceTracks(folderName: "Mac 1", screenFile: nil, cameraFile: camera, micFile: nil, soundFile: nil)
        let made = await LabPlayerComposition.build(device: device, control: nil)
        let built = try XCTUnwrap(made)
        XCTAssertNil(built.video)
        XCTAssertTrue(LabClipExport.hasPicture(built.composition))
        let clip = dir.appendingPathComponent("clip.mp4")
        let saved = await LabClipExport.export(asset: built.composition, video: built.video, audio: nil, rangeMs: 500...1500, to: clip)
        XCTAssertTrue(saved)
        let tracks = try await AVURLAsset(url: clip).loadTracks(withMediaType: .video)
        XCTAssertEqual(tracks.count, 1)
    }
}
