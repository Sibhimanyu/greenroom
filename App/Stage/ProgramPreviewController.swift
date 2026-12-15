//
//  ProgramPreviewController.swift
//  Greenroom
//
//  Home's Recording preview feed (docs/specs/studio-recording.md, R62.1, R62.2): a small, slow picture of what the
//  `ProgramCompositor` draws, so the preview IS the recording and costs little (about 640 px wide, 15 fps). The sink
//  is attached to the program only while Home's preview is a viewer (`ProgramViewer.homePreview`) and moves to a new
//  program when the stage is made again. The frames sit on an object of their own so only the picture's view redraws.
//
import AppKit

@MainActor
final class ProgramPreviewController {
    static let width: CGFloat = 640
    static let framesPerSecond = 15.0
    /// The Stage console's picture is the big one on its window (S10.2): wider, a little smoother.
    static let consoleWidth: CGFloat = 1280
    static let consoleFramesPerSecond = 20.0

    let feed = ProgramPreviewFeed()
    private let sink: StagePreviewSink

    init(width: CGFloat = ProgramPreviewController.width, framesPerSecond: Double = ProgramPreviewController.framesPerSecond) {
        sink = StagePreviewSink(framesPerSecond: framesPerSecond, width: width)
    }
    private weak var attached: ProgramCompositor?
    private var attachedWithOverlays = true

    var isAttached: Bool { attached != nil }

    /// Attach while `wanted` and a program exists; let go otherwise. Cheap to call again.
    /// `chatAndReactions` false: the clean picture the meeting gets In my video (R106.2).
    func sync(program: ProgramCompositor?, wanted: Bool, chatAndReactions: Bool = true) {
        let target = wanted ? program : nil
        if attached === target, target == nil || attachedWithOverlays == chatAndReactions { return }
        if let old = attached { old.removePreviewSink(sink) }
        attached = nil
        if let target {
            sink.onPicture = { [weak self] image, _ in self?.feed.image = image }
            target.addPreviewSink(sink, chatAndReactions: chatAndReactions)
            attached = target
            attachedWithOverlays = chatAndReactions
        } else {
            feed.image = nil
        }
    }
}
