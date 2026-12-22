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

    static func forTake(_ recording: URL) -> OverlayBurnIn? {
        make(timeline: TakeFolder.layout(of: recording), edits: TakeFolder.removals(of: recording))
    }

    /// Nil: the picture already has them (no marker), or there is nothing to draw.
    static func make(timeline: ProgramLayoutTimeline?, edits: TimelineEdits) -> OverlayBurnIn? {
        guard let timeline, !timeline.overlaysBurnedIn,
              // R133: chat and reactions are logged even when no scene showed them. R143: a chat panel shows with no message.
              timeline.entries.contains(where: { $0.layout.map { !$0.settings.isOff } ?? false }),
              timeline.entries.contains(where: { $0.chatShown != nil || $0.reaction != nil || $0.layout?.settings.chatPanel == true }) else { return nil }
        return OverlayBurnIn(timeline: timeline, edits: edits)
    }

    /// A transparent picture of the overlays at `t`, `width` pixels wide (16:9), for the player to lay over the video; nil when
    /// nothing shows.
    final class Still {
        private let painter: Painter
        private let context = CIContext(options: [.cacheIntermediates: false])
        init(_ painter: Painter) { self.painter = painter }
        func image(at t: Double, width: CGFloat) -> CGImage? {
            let rect = CGRect(x: 0, y: 0, width: width, height: (width * 9 / 16).rounded())
            let clear = CIImage(color: .clear).cropped(to: rect)
            let drawn = painter.draw(over: clear, at: t)
            guard drawn !== clear else { return nil }
            return context.createCGImage(drawn, from: rect, format: .BGRA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        }
    }
    func still() -> Still { Still(painter()) }

    /// Draws the overlays at `t` (seconds in the take) over `base`, at the picture's own size; `base` is returned when nothing shows.
    final class Painter: @unchecked Sendable {
        private let burn: OverlayBurnIn
        /// The timeline read once: a save asks for every frame of the take.
        private let prepared: OverlayPlaybackRules.Prepared
        private let drawing = OverlayDrawing()
        private let lock = NSLock()
        init(_ burn: OverlayBurnIn) { self.burn = burn; self.prepared = OverlayPlaybackRules.Prepared(burn.timeline) }

        func draw(over base: CIImage, at t: Double) -> CIImage {
            guard let shown = prepared.frame(at: t, edits: burn.edits) else { return base }
            let scale = max(0.1, base.extent.width / DirectorRules.programSize.width)
            lock.lock(); defer { lock.unlock() }
            let overlay = drawing.apply(to: CIImage(color: .clear).cropped(to: base.extent), shown.frame, scale: scale, regions: shown.regions)
            return overlay.composited(over: base).cropped(to: base.extent)
        }
    }

    func painter() -> Painter { Painter(self) }
}
