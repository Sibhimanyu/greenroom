import AVFoundation
import CoreImage
import XCTest

/// PV2 and PV3: the editor's music and speed are the saved video's.
final class MusicRulesTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("MusicRulesTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: directory) }

    private func sequence(_ seconds: Double) -> EditSequence {
        EditSequence(segments: [EditSegment(id: UUID(), url: URL(fileURLWithPath: "/a"), fileDuration: seconds,
                                            srcStart: 0, srcEnd: seconds)])
    }

    /// 30 s of music over a 60 s stretch at 2x: the saved video is 30 s long there and all of the music is heard.
    func testThirtySecondsOfMusicOverADoubledStretchPlaysWhole() throws {
        let timeline = sequence(60).timeline(cuts: [], speed: [EditSpeedSpan(start: 0, end: 60, factor: 2)])
        let music = try XCTUnwrap(MusicPlacement(videoDuration: timeline.finalDuration, start: 0, clipStart: 0,
                                                 clipEnd: 30, fileDuration: 30, loops: false, fades: true))
        XCTAssertEqual(music.length, 30, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(music.fileTime(at: 29.9)), 29.9, accuracy: 1e-9)
        // The bar ends at the end of the stretch.
        XCTAssertEqual(timeline.timelineTime(forFinal: music.end), 60, accuracy: 1e-6)
    }

    func testOverlappingSpeedBlocksPlayAsTheyExport() {
        let timeline = sequence(60).timeline(cuts: [], speed: [EditSpeedSpan(start: 10, end: 30, factor: 2),
                                                               EditSpeedSpan(start: 20, end: 40, factor: 4)])
        XCTAssertEqual(timeline.speedFactor(atTimeline: 5), 1)
        XCTAssertEqual(timeline.speedFactor(atTimeline: 15), 2)
        // The block that started first keeps the overlap; the second runs from where it ends.
        XCTAssertEqual(timeline.speedFactor(atTimeline: 25), 2)
        XCTAssertEqual(timeline.speedFactor(atTimeline: 35), 4)
        XCTAssertEqual(timeline.speedFactor(atTimeline: 45), 1)
        XCTAssertEqual(timeline.finalDuration, 30 + 10 + 2.5, accuracy: 1e-9)
    }

    func testFadesAndLoops() throws {
        let music = try XCTUnwrap(MusicPlacement(videoDuration: 25, start: 2, clipStart: 1, clipEnd: 11,
                                                 fileDuration: 12, loops: true, fades: true))
        XCTAssertEqual(music.end, 25, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(music.fileTime(at: 15)), 4, accuracy: 1e-9)   // second time round
        XCTAssertNil(music.fileTime(at: 1))
        XCTAssertEqual(music.gain(at: 2), 0)
        XCTAssertEqual(music.gain(at: 2.75), 0.5, accuracy: 1e-9)
        XCTAssertEqual(music.gain(at: 10), 1)
        XCTAssertEqual(music.gain(at: 24.25), 0.5, accuracy: 1e-9)
        XCTAssertNil(MusicPlacement(videoDuration: 10, start: 10, clipStart: 0, clipEnd: 5, fileDuration: 5,
                                    loops: false, fades: true))
    }

    func testTrimmingTheLeftEndStaysInsideTheFile() {
        XCTAssertEqual(MusicPlacement.leadTrim(wanted: -9, baseStart: 5, clipStart: 2, clipEnd: 10), -2)
        XCTAssertEqual(MusicPlacement.leadTrim(wanted: 20, baseStart: 5, clipStart: 2, clipEnd: 10), 7.5)
    }

    // MARK: against the export's own mix

    private func tone(_ name: String, seconds: Double) throws -> URL {
        let url = directory.appendingPathComponent(name)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let count = AVAudioFrameCount(seconds * 44_100)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count))
        buffer.frameLength = count
        for i in 0..<Int(count) { buffer.floatChannelData![0][i] = 0.2 * sin(Float(i) * 0.06) }
        try file.write(from: buffer)
        return url
    }

    /// The export lays the music in `EditComposition`'s output; a stand-in for the take (a long tone as a voice of the
    /// composition) gives it the length of the edited video, cuts and speed included.
    func testTheExportsMixPlacesTheMusicWhereTheEditorPlaysIt() async throws {
        let music = try tone("music.caf", seconds: 4)
        let timeline = sequence(30).timeline(cuts: [(5, 9)], speed: [EditSpeedSpan(start: 10, end: 20, factor: 2)])
        for loops in [false, true] {
            let composition = AVMutableComposition()
            let track = try XCTUnwrap(composition.addMutableTrack(withMediaType: .audio,
                                                                  preferredTrackID: kCMPersistentTrackID_Invalid))
            let take = try tone("take.caf", seconds: 30)
            let takeAsset = AVURLAsset(url: take)   // held: its track reads through it
            let takeTrack = try await takeAsset.loadTracks(withMediaType: .audio)[0]
            try track.insertTimeRange(CMTimeRange(start: .zero, duration: CMTime(seconds: timeline.finalDuration,
                                                                                 preferredTimescale: 600)),
                                      of: takeTrack, at: .zero)
            let start = timeline.finalTime(fromEdited: 12)
            let recipe = ExportRecipe(segmentURLs: [], pieces: timeline.pieces, cropRectNormalized: nil,
                                      overlayAudio: .init(url: music, volume: 0.8, start: start, clipStart: 0.5,
                                                          clipEnd: 3.5, loops: loops, fades: true),
                                      speedRanges: timeline.speedRanges)
            let built = EditComposition.Built(composition: composition, infos: [], placements: [])
            let mix = try await VideoExporter.audioMix(recipe: recipe, built: built)
            let placed = try XCTUnwrap(MusicPlacement(videoDuration: composition.duration.seconds, start: start,
                                                      clipStart: 0.5, clipEnd: 3.5, fileDuration: 4,
                                                      loops: loops, fades: true))
            let added = try XCTUnwrap(composition.tracks(withMediaType: .audio).last)
            let pieces = added.segments.filter { !$0.isEmpty }.map(\.timeMapping)
            XCTAssertEqual(try XCTUnwrap(pieces.first).target.start.seconds, placed.start, accuracy: 0.01)
            XCTAssertEqual(try XCTUnwrap(pieces.last).target.end.seconds, placed.end, accuracy: 0.01)
            for piece in pieces {
                let at = piece.target.start.seconds + 0.01
                XCTAssertEqual(try XCTUnwrap(placed.fileTime(at: at)), piece.source.start.seconds + 0.01, accuracy: 0.02)
            }
            let parameters = try XCTUnwrap(mix?.inputParameters.first { $0.trackID == added.trackID })
            var from: Float = -1, to: Float = -1
            var range = CMTimeRange.zero
            for (t, expectedFrom, expectedTo) in [(placed.start + 0.01, Float(0), Float(0.8)),
                                                  (placed.end - 0.01, Float(0.8), Float(0))] {
                XCTAssertTrue(parameters.getVolumeRamp(for: CMTime(seconds: t, preferredTimescale: 600),
                                                       startVolume: &from, endVolume: &to, timeRange: &range))
                XCTAssertEqual(from, expectedFrom, accuracy: 0.001)
                XCTAssertEqual(to, expectedTo, accuracy: 0.001)
                XCTAssertEqual(range.duration.seconds, placed.fade, accuracy: 0.01)
            }
        }
    }
}

/// Stands in for the app's drawer, which `VideoExporter` names for a take edited from its layers. These tests compile
/// `VideoExporter` for its audio mix; the drawer itself needs the whole Stage and is not part of this target.
final class TakeComposer: TakeFrameDrawing {
    init(source: TakeComposeSource, arrangement: TakeArrangement) {}
    func drawFrame(from request: AVAsynchronousVideoCompositionRequest, ids: TakeTrackIDs, at t: Double) -> CIImage {
        .empty()
    }
}
