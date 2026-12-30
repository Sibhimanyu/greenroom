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
    var moved: () -> Void = {}
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        moved()
    }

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
    /// The one picture view; the Meeting window parents it in a tile or on the stage.
    let view = OwnShareView(frame: .zero)
    /// The sink is on the source: see `ShownShareRules.takesFrames`.
    private var taking = false
    /// Further views of the same frames (the Shared screen window's, R93): one view can have one parent only.
    private let extraViews = NSHashTable<OwnShareView>.weakObjects()
    private var lastPicture: NSImage?

    /// R93: the owner's share is there to look at: the feed runs and the meeting really gets the share (R90.7).
    /// The Meeting window's "Your screen" tile and the Shared screen window both ask this.
    var isShowing: Bool {
        ShownShareRules.ownShown(feedRunning: isRunning, sharesWithMeeting: CoordinatorController.shared.map { $0.ownShareStatus == .share } ?? true)
    }

    /// Another picture view fed by the same frames (no second renderer).
    func makeView() -> OwnShareView {
        let v = OwnShareView(frame: .zero)
        if let lastPicture { v.show(lastPicture) }
        extraViews.add(v)
        v.moved = { [weak self] in MainActor.assumeIsolated { self?.follow() } }
        return v
    }

    private let sink = StagePreviewSink(framesPerSecond: OwnShareFeed.framesPerSecond, width: 640)
    private weak var source: StageFrameSource?

    private init() {
        view.moved = { [weak self] in MainActor.assumeIsolated { self?.follow() } }
        sink.onPicture = { [weak self] picture, _ in
            guard let self else { return }
            self.lastPicture = picture
            self.view.show(picture)
            for v in self.extraViews.allObjects { v.show(picture) }
        }
    }

    func start(source: StageFrameSource) {
        guard !isRunning else { return }
        isRunning = true
        self.source = source
        follow()
    }

    private func follow() {
        let wanted = ShownShareRules.takesFrames(running: isRunning, roomsSurface: RoomsSurface.isOn,
                                                 viewInAWindow: view.window != nil || extraViews.allObjects.contains { $0.window != nil })
        guard wanted != taking else { return }
        taking = wanted
        if wanted { source?.addSink(sink) } else { source?.removeSink(sink) }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        follow()
        source = nil
        lastPicture = nil
        view.layer?.contents = nil
        view.removeFromSuperview()
        for v in extraViews.allObjects { v.layer?.contents = nil }
    }
}
