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

    let feed = ProgramPreviewFeed()
    private let sink = StagePreviewSink(framesPerSecond: ProgramPreviewController.framesPerSecond, width: ProgramPreviewController.width)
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
