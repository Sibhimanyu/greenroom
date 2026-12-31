import CoreMedia
import CoreVideo
import XCTest

/// Day 28: the call shows a reaction on its sender\u{2019}s tile itself, so the picture sent to it never has one:
/// guests see it once.
final class RoomReactionSenderTests: XCTestCase {
    private class Frames: StageFrameSink {
        private let lock = NSLock()
        private var bytes = Data()
        private var count = 0
        var picture: Data { lock.lock(); defer { lock.unlock() }; return bytes }
        var seen: Int { lock.lock(); defer { lock.unlock() }; return count }
        func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) {
            CVPixelBufferLockBaseAddress(frame, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
            let row = CVPixelBufferGetBytesPerRow(frame)
            var data = Data()
            if let base = CVPixelBufferGetBaseAddress(frame) {
                data = Data(bytes: base, count: row * CVPixelBufferGetHeight(frame))
            }
            lock.lock(); bytes = data; count += 1; lock.unlock()
        }
    }
    private final class Viewer: Frames, StageViewerSink {}
    private final class Take: Frames, StageTakeSink {
        var takeBegan: Double? = ProcessInfo.processInfo.systemUptime - 1
    }

    private func wait(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    /// Day 30: the preview of the recording shows them before Record too; a take starts with none of those.
    func testThePreviewShowsThemWithNoTakeAndATakeStartsClear() throws {
        let take = Take()
        take.takeBegan = nil
        let (program, _, _, preview) = try started(take)
        wait(1)
        let plain = preview.picture
        func tap(_ id: String, recording: Bool) {
            var floats = RoomFloats()
            floats.add(id: id, emoji: "\u{1F44F}", at: ProcessInfo.processInfo.systemUptime)
            program.setRoomFloats(floats, recording: recording)
            wait(1)
        }
        tap("off", recording: false)
        XCTAssertEqual(preview.picture, plain, "the switch off: nothing")
        tap("on", recording: true)
        XCTAssertNotEqual(preview.picture, plain, "no take: it rises")
        take.takeBegan = ProcessInfo.processInfo.systemUptime
        wait(0.3)
        XCTAssertEqual(preview.picture, plain, "Record: gone")
        take.takeBegan = nil
        tap("after", recording: true)
        XCTAssertNotEqual(preview.picture, plain, "stopped: they rise again")
    }

    /// A room\u{2019}s picture with the call\u{2019}s senders, a take and a preview of the recording, once all have frames.
    private func started(_ take: Take) throws -> (ProgramCompositor, Frames, Viewer, Frames) {
        let stage = try XCTUnwrap(StageCompositor())
        let program = try XCTUnwrap(ProgramCompositor(upstream: stage))
        var facts = RoomFacts()
        facts.mode = .meeting
        facts.faces = RoomFaces(ownerName: "Asha", you: .init(red: 0.8, green: 0.85, blue: 0.7),
                                guest: .init(red: 0.95, green: 0.86, blue: 0.67), ink: .init(red: 0, green: 0.1, blue: 0))
        var room = RoomRules.make(RoomReading(), facts)
        room.showsCameraOff = true
        var configuration = ProgramConfiguration()
        configuration.room = room
        program.apply(configuration, shotFade: nil)
        // The call\u{2019}s senders, a take being written and a preview of the recording.
        let sender = Frames(), viewer = Viewer(), preview = Frames()
        program.addSink(sender)
        program.addSink(viewer)
        program.addSink(take)
        program.addPreviewSink(preview)
        addTeardownBlock {
            program.stop()
            stage.stop()
        }
        stage.start(StageConfiguration(layout: StageLayout(showsContent: false, showsCamera: false), share: ShareTarget()))
        let end = Date().addingTimeInterval(10)
        while Date() < end, sender.seen == 0 || viewer.seen == 0 || preview.seen == 0 { wait(0.05) }
        return (program, sender, viewer, preview)
    }

    func testWhatTheCallIsSentHasNoEmojiWithReactionsUp() throws {
        let take = Take()
        let (program, sender, viewer, preview) = try started(take)
        wait(1)
        let before = (sender: sender.picture, viewer: viewer.picture, take: take.picture, preview: preview.picture)
        XCTAssertFalse(before.sender.isEmpty)
        XCTAssertFalse(before.viewer.isEmpty)

        // Your own and somebody else\u{2019}s, with the recording\u{2019}s switch on. (The audience screen\u{2019}s is a picture of its own.)
        var floats = RoomFloats()
        let now = ProcessInfo.processInfo.systemUptime
        XCTAssertTrue(floats.add(id: "you", emoji: "\u{1F44F}", at: now))
        XCTAssertTrue(floats.add(id: "zoom:7", emoji: "\u{1F389}", at: now))
        program.setRoomFloats(floats, recording: true)
        wait(1.2)

        XCTAssertNotEqual(preview.picture, before.preview, "they are up: the preview of the recording shows them")
        XCTAssertEqual(sender.picture, before.sender, "the call\u{2019}s picture, byte for byte")
        XCTAssertEqual(viewer.picture, before.viewer, "and the guests\u{2019}")
        XCTAssertEqual(take.picture, before.take, "and the file")
    }

    /// The older overlay draws into the call\u{2019}s picture: a room\u{2019}s reaction never reaches it.
    func testARoomGivesTheOverlayNoReaction() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/CoordinatorController+Overlays.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        let guarded = try XCTUnwrap(source.range(of: "guard !room else { return }"))
        let noted = try XCTUnwrap(source.range(of: "noteReaction("))
        XCTAssertLessThan(guarded.lowerBound, noted.lowerBound)
    }
}
