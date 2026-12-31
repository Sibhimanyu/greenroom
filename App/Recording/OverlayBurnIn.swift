//
//  OverlayBurnIn.swift
//  Greenroom
//
//  Chat and reactions are not in a take's MP4 (docs/specs/studio-recording.md R63.6). This draws them from the take's layout timeline
//  with the program's own `OverlayDrawing` (R62.1: one renderer): as a per-frame painter for every export (through `FinishedVideo`, the one way outputs get their picture) and as a
//  transparent picture for the session page's player. What the owner removed (R63.4) is left out. A take from before R63.6 has them
//  in its picture already, so nothing here applies to it.
//
import AVFoundation
import CoreImage
import Foundation

/// What a take needs to have its chat and reactions drawn: its timeline and the removal marks. Nil for a take that has them burned in
/// or has nothing to draw.
struct OverlayBurnIn: Equatable {
    let timeline: ProgramLayoutTimeline
    let edits: TimelineEdits
    /// The take's chat pictures (R149.8); nil: every picture is a file row.
    var pictures: URL? = nil
    /// Greenroom Rooms: the take\u{2019}s reactions, rising.
    var floats = RoomFloats()

    static func forTake(_ recording: URL) -> OverlayBurnIn? {
        make(timeline: TakeFolder.layout(of: recording), edits: TakeFolder.removals(of: recording),
             reactions: ReactionLogStore.load(for: recording), take: recording)
    }

    /// Nil: the picture already has them (no marker), or there is nothing to draw. `reactions`: the take\u{2019}s log.
    static func make(timeline: ProgramLayoutTimeline?, edits: TimelineEdits, reactions: [ReactionLogEntry] = [],
                     take: URL? = nil) -> OverlayBurnIn? {
        guard let timeline, !timeline.overlaysBurnedIn else { return nil }
        // R133: chat and reactions are logged even when no scene showed them. R143: a chat panel shows with no message.
        let overlaid = timeline.entries.contains(where: { $0.layout.map { !$0.settings.isOff } ?? false })
            && timeline.entries.contains(where: { $0.chatShown != nil || $0.reaction != nil || $0.layout?.settings.chatPanel == true })
        let floats = RoomTakeReactions.floats(reactions, timeline: timeline, choice: edits.reactionsOn,
                                              shown: edits.reactionsShown, hidden: edits.hidesReaction)
        guard overlaid || !floats.risen.isEmpty else { return nil }
        return OverlayBurnIn(timeline: timeline, edits: edits, pictures: take.map(TakeFiles.chatFolder(for:)), floats: floats)
    }

    /// A transparent picture of the overlays at `t`, `width` pixels wide (16:9), for the player to lay over the video; nil when
    /// nothing shows.
    final class Still {
        private let painter: Painter
        private let context = CIContext(options: [.cacheIntermediates: false])
        init(_ painter: Painter) { self.painter = painter }
        /// Calls `body` on the main queue once the chat pictures are read, so a paused player can draw again.
        func whenLoaded(_ body: @escaping () -> Void) { painter.loading.notify(queue: .main, execute: body) }
        func image(at t: Double, width: CGFloat) -> CGImage? {
            let rect = CGRect(x: 0, y: 0, width: width, height: (width * 9 / 16).rounded())
            let clear = CIImage(color: .clear).cropped(to: rect)
            let drawn = painter.draw(over: clear, at: t)
            guard drawn !== clear else { return nil }
            return context.createCGImage(drawn, from: rect, format: .BGRA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        }
    }
    /// For the player, which asks on the main thread: it never waits for the pictures (a file row until they are read).
    func still() -> Still { Still(Painter(self, waits: false)) }

    /// Draws the overlays at `t` (seconds in the take) over `base`, at the picture's own size; `base` is returned when nothing shows.
    final class Painter: @unchecked Sendable {
        private let burn: OverlayBurnIn
        /// The timeline read once: a save asks for every frame of the take.
        private let prepared: OverlayPlaybackRules.Prepared
        private let drawing = OverlayDrawing()
        private let lock = NSLock()
        /// The chat pictures, read once on the pictures' own queue (never on the queue that draws).
        fileprivate let loading = DispatchGroup()
        private let waits: Bool
        private var pictures: [String: OverlayPicture] = [:]

        init(_ burn: OverlayBurnIn, waits: Bool = true) {
            self.burn = burn
            self.prepared = OverlayPlaybackRules.Prepared(burn.timeline, floats: burn.floats)
            self.waits = waits
            guard let folder = burn.pictures else { return }
            let names = burn.timeline.pictureNames
            guard !names.isEmpty else { return }
            ChatPictures.queue.async(group: loading) { [weak self] in
                for name in names {
                    guard let self else { return }
                    guard let picture = ChatPictures.load(folder.appendingPathComponent(name)) else { continue }
                    self.lock.lock(); self.pictures[name] = picture; self.lock.unlock()
                }
            }
        }

        func draw(over base: CIImage, at t: Double) -> CIImage {
            if waits { loading.wait() }   // done after the first picture of an export
            lock.lock(); defer { lock.unlock() }
            guard let shown = prepared.frame(at: t, edits: burn.edits, pictures: pictures) else { return base }
            let scale = max(0.1, base.extent.width / DirectorRules.programSize.width)
            let overlay = drawing.apply(to: CIImage(color: .clear).cropped(to: base.extent), shown.frame, scale: scale, regions: shown.regions)
            return overlay.composited(over: base).cropped(to: base.extent)
        }
    }

    func painter() -> Painter { Painter(self) }
}
