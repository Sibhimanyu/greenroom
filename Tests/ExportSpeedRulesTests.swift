import CoreVideo
import XCTest

// Save speed (scripts/bench-export.sh): which layer files a composed save decodes, and the pooled buffers the alpha split uses.
final class ExportSpeedRulesTests: XCTestCase {
    private let all = ["screen", "camera1", "camera1.mask", "camera2", "camera2.mask"]

    func testMaskMoviesNotUsedAreNotDecoded() {
        XCTAssertEqual(TakeComposeRules.requiredKeys(all, wantedMasks: []), ["screen", "camera1", "camera2"])
    }

    func testAWantedMaskIsKeptAndOnlyThatOne() {
        XCTAssertEqual(TakeComposeRules.requiredKeys(all, wantedMasks: [.camera1]), ["screen", "camera1", "camera1.mask", "camera2"])
        XCTAssertEqual(TakeComposeRules.requiredKeys(all, wantedMasks: [.camera1, .camera2]), all)
    }

    func testPictureFilesAreNeverDropped() {
        XCTAssertEqual(TakeComposeRules.requiredKeys(["screen", "camera1"], wantedMasks: []), ["screen", "camera1"])
    }

    func testPoolHandsOutBuffersOfTheAskedShape() {
        let a = LayerBufferPools.shared.buffer(64, 32, kCVPixelFormatType_OneComponent8)
        XCTAssertEqual(a.map(CVPixelBufferGetWidth), 64)
        XCTAssertEqual(a.map(CVPixelBufferGetHeight), 32)
        XCTAssertEqual(a.map(CVPixelBufferGetPixelFormatType), kCVPixelFormatType_OneComponent8)
        let b = LayerBufferPools.shared.buffer(64, 32, kCVPixelFormatType_32BGRA)
        XCTAssertEqual(b.map(CVPixelBufferGetPixelFormatType), kCVPixelFormatType_32BGRA)
    }

    // MARK: The overlay timeline, read once

    private func timeline(chats: Int, reactions: Int, hiddenOldTake: Bool = false) -> ProgramLayoutTimeline {
        func snapshot(chat: Bool, reactions: Bool) -> ProgramLayoutSnapshot {
            ProgramLayoutSnapshot(shot: "Record", cameraShape: "rounded", chatOn: chat, reactionsOn: reactions, boxes: [])
        }
        var entries = [ProgramLayoutEntry(t: 0, layout: snapshot(chat: true, reactions: true))]
        for i in 0..<chats {
            var e = ProgramLayoutEntry(t: 1 + Double(i) * 0.7); e.chatShown = "m\(i)"; e.sender = "S\(i % 5)"; e.text = "text \(i)"
            entries.append(e)
            if hiddenOldTake, i % 9 == 0 { var h = ProgramLayoutEntry(t: e.t + 3); h.chatHidden = "m\(i)"; entries.append(h) }
        }
        for i in 0..<reactions {
            var e = ProgramLayoutEntry(t: 0.5 + Double(i) * 0.31); e.reaction = "r\(i)"; e.sender = "S"; e.glyph = "x"; entries.append(e)
        }
        entries.append(ProgramLayoutEntry(t: 120, layout: snapshot(chat: false, reactions: true)))
        entries.append(ProgramLayoutEntry(t: 240, layout: snapshot(chat: true, reactions: false)))
        entries.sort { $0.t < $1.t }
        return ProgramLayoutTimeline(overlaysBurnedIn: false, entries: entries)
    }

    func testPreparedTimelineAnswersLikeTheOneReadOnEveryCall() {
        for old in [false, true] {
            let line = timeline(chats: 400, reactions: 900, hiddenOldTake: old)
            var edits = TimelineEdits()
            edits.hiddenChatIDs = ["m5", "m100", "m399"]
            edits.hiddenReactionIDs = ["r7", "r500"]
            let prepared = OverlayPlaybackRules.Prepared(line)
            for t in stride(from: -1.0, through: 330, by: 0.37) {
                let a = OverlayPlaybackRules.frame(at: t, timeline: line, edits: edits)
                let b = prepared.frame(at: t, edits: edits)
                XCTAssertEqual(a?.frame, b?.frame, "t=\(t) oldTake=\(old)")
                XCTAssertEqual(a?.regions, b?.regions, "t=\(t)")
            }
        }
    }

    func testPreparedTimelineWithEntriesOutOfOrderFallsBack() {
        var line = timeline(chats: 20, reactions: 20)
        line.entries.reverse()
        let prepared = OverlayPlaybackRules.Prepared(line)
        for t in [0.0, 5, 12, 30] {
            XCTAssertEqual(OverlayPlaybackRules.frame(at: t, timeline: line, edits: TimelineEdits())?.frame,
                           prepared.frame(at: t, edits: TimelineEdits())?.frame)
        }
    }
}
