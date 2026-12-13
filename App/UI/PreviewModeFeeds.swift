//
//  PreviewModeFeeds.swift
//  Greenroom
//
//  The two live pictures Home's preview modes draw from (docs/specs/studio-recording.md, R25): the plain
//  camera (`ChannelCompositor.cameraOnly`, exactly what Zoom gets) and the screen (the share plate). Each
//  exists only while a board needs it, at a low rate and small size, so the preview's own Stage picture,
//  frame rate and CPU are untouched. Separate compositors, never the meeting's: nothing here can touch
//  what Zoom is sent.
//
import AppKit

@MainActor
final class PreviewModeFeeds: ObservableObject {
    @Published private(set) var camera: NSImage?
    @Published private(set) var screen: NSImage?

    private let cameraSink = StagePreviewSink(framesPerSecond: 15, width: 640)
    private let screenSink = StagePreviewSink(framesPerSecond: 10, width: 960)
    private var cameraSource: ChannelCompositor?
    private var screenSource: ChannelCompositor?
    private var stageID: ObjectIdentifier?
    /// Told when the camera picture's compositor appears or goes (R57.3): the coordinator then feeds it the second
    /// camera and opens that camera only while this is non-nil.
    var onCameraSource: ((ChannelCompositor?) -> Void)?

    /// Attach what the board needs and let go of the rest. Cheap to call again; a new Stage re-attaches.
    func sync(stage: StageCompositor?, needsCamera: Bool, needsScreen: Bool) {
        guard let stage else { stop(); return }
        if stageID != ObjectIdentifier(stage) { stop(); stageID = ObjectIdentifier(stage) }
        if needsCamera, cameraSource == nil {
            cameraSink.onPicture = { [weak self] image, _ in self?.camera = image }
            let c = ChannelCompositor(kind: .cameraOnly, upstream: stage)
            c.addSink(cameraSink)
            cameraSource = c
            onCameraSource?(c)
        } else if !needsCamera, let c = cameraSource {
            c.removeSink(cameraSink); c.stop(); cameraSource = nil; camera = nil
            onCameraSource?(nil)
        }
        if needsScreen, screenSource == nil {
            screenSink.onPicture = { [weak self] image, _ in self?.screen = image }
            let c = ChannelCompositor(kind: .sharePlate, upstream: stage)
            c.addSink(screenSink)
            screenSource = c
        } else if !needsScreen, let c = screenSource {
            c.removeSink(screenSink); c.stop(); screenSource = nil; screen = nil
        }
    }

    func stop() {
        let hadCamera = cameraSource != nil
        cameraSource?.removeSink(cameraSink); cameraSource?.stop(); cameraSource = nil
        if hadCamera { onCameraSource?(nil) }
        screenSource?.removeSink(screenSink); screenSource?.stop(); screenSource = nil
        camera = nil; screen = nil; stageID = nil
    }
}

