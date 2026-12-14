//
//  LegacyLayerAdapter.swift
//  Greenroom
//
//  Takes from before the layout timeline (one camera, `layers.json` with the stage's scenes, chat and reactions burned into the
//  flat copy) are read through this adapter into the same model as every other take: a `ProgramLayoutTimeline` whose
//  snapshots draw the screen and Camera 1 where the stage drew them. The one engine (`TakeComposer`) then edits them like any
//  take; there is no second editor for old layers. Foundation and CoreGraphics only; the tests compile this file as it is.
//
//  What the adapter keeps: where the screen and the camera were (the scene's own `contentRect` and `cameraRect`), the camera
//  shape, the look (Blur, Image) and whether the camera was shown. What it cannot: crossfades rebuild as cuts, and Presenter's
//  panel is just a screen box and a camera box.
//
//  Spec: editor-layers "One engine"
//

import CoreGraphics
import Foundation

enum LegacyLayerAdapter {
    /// The layout timeline an old take's layers describe; nil without a document or a scene.
    static func timeline(from document: LayerDocument?) -> ProgramLayoutTimeline? {
        guard let document else { return nil }
        let canvas = CGSize(width: document.canvas.width, height: document.canvas.height)
        let index = LayerSceneIndex(events: document.events)
        guard !index.isEmpty else { return nil }
        var entries: [ProgramLayoutEntry] = []
        for (n, span) in index.spans.enumerated() {
            // The first scene holds from the take's first picture.
            entries.append(ProgramLayoutEntry(t: n == 0 ? 0 : span.start, layout: snapshot(of: span.scene, canvas: canvas)))
        }
        return ProgramLayoutTimeline(overlaysBurnedIn: false, entries: entries)
    }

    static func snapshot(of scene: LayerScene, canvas: CGSize) -> ProgramLayoutSnapshot {
        var boxes: [ProgramLayoutSnapshot.Box] = []
        let whole = LayerRect(x: 0, y: 0, width: Double(canvas.width), height: Double(canvas.height))
        if scene.showsContent {
            boxes.append(.init(role: "share", sources: ["ownerScreen"], rect: scene.contentRect ?? whole, radius: 0, border: false,
                               fit: "fit", nameChip: false))
        }
        if scene.showsCamera {
            let rect = scene.cameraRect ?? (scene.showsContent ? corner(of: canvas) : whole)
            boxes.append(.init(role: "mainCamera", sources: ["camera1"], rect: rect, radius: 0, border: false, fit: "fill",
                               nameChip: false))
        }
        let look = scene.background == "Normal" || scene.alpha == "none" ? nil : scene.background
        return ProgramLayoutSnapshot(shot: "Recorded", cameraShape: cameraShape(scene.cameraShape), chatOn: false, reactionsOn: false,
                                     boxes: boxes, look: look, lookImage: look == "Image" ? scene.backgroundImage : nil)
    }

    /// `RecordingCameraShape` words: the stage's Square and Rounded rectangle both draw as the rounded box.
    static func cameraShape(_ word: String) -> String {
        word == "circle" || word == "cutout" ? word : "rounded"
    }

    private static func corner(of canvas: CGSize) -> LayerRect {
        let w = Double(canvas.width) * 0.2, h = w * 9 / 16, margin = Double(canvas.width) * 0.02
        return LayerRect(x: Double(canvas.width) - w - margin, y: Double(canvas.height) - h - margin, width: w, height: h)
    }

    // MARK: Capabilities

    /// An old take's capabilities and the timeline to compose it with. A take with a layout timeline is read as it is (the
    /// timeline returned is nil: the caller already has it). One without gets the adapted timeline when its layers describe
    /// one; its chat and reactions stay burned into the flat copy, so the capabilities still say so.
    static func capabilities(manifest: TakeLayerManifest, document: LayerDocument?, layout: ProgramLayoutTimeline?)
        -> (capabilities: TakeCapabilities, adapted: ProgramLayoutTimeline?) {
        let plain = TakeCapabilities.decide(manifest: manifest, timeline: layout)
        guard layout == nil, let adapted = timeline(from: document) else { return (plain, nil) }
        var capabilities = TakeCapabilities.decide(manifest: manifest, timeline: adapted)
        capabilities.hasLayoutTimeline = false
        capabilities.overlaysBurnedIn = true
        return (capabilities, adapted)
    }
}
