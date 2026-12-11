//
//  OwnShareFeed.swift
//  Greenroom
//
//  What the owner's outgoing share looks like, for the Meeting window (studio-recording R19.11).
//  While the share channel runs, the coordinator hands this the share-plate source; a small
//  `StagePreviewSink` (the same pattern the Settings preview uses) takes about 12 frames a
//  second, scales them on its own queue and hands a picture to the main thread. The plate
//  compositor's render queue is never held up. No Zoom types: the tile is drawn from our own frames.
//
import AppKit

/// A flat picture view: the newest frame, aspect-fit on black.
final class OwnShareView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.contentsGravity = .resizeAspect
        setAccessibilityElement(true)
        setAccessibilityLabel(OwnShareTileRules.label)
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { false }

    func show(_ picture: NSImage) {
        layer?.contents = picture.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
}

@MainActor
final class OwnShareFeed {
    static let shared = OwnShareFeed()
    static let framesPerSecond: Double = 12

    /// The share channel is running: the tile exists.
    private(set) var isRunning = false
    /// The one picture view; the window parents it in a tile or on the stage.
    let view = OwnShareView(frame: .zero)

    private let sink = StagePreviewSink(framesPerSecond: OwnShareFeed.framesPerSecond, width: 640)
    private weak var source: StageFrameSource?

    private init() {
        sink.onPicture = { [weak self] picture, _ in self?.view.show(picture) }
    }

    func start(source: StageFrameSource) {
        guard !isRunning else { return }
        isRunning = true
        self.source = source
        source.addSink(sink)
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        source?.removeSink(sink)
        source = nil
        view.layer?.contents = nil
        view.removeFromSuperview()
    }
}
