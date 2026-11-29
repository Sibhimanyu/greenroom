//
//  LayerFrameRebuilder.swift
//  Greenroom
//
//  One frame of the composite, rebuilt from a take's layers (docs/specs/editor-layers.md R6): the
//  plate cropped back to the screen, the camera as the recorded look had it (cutout, Blur or Image behind
//  the person, or the raw picture), and `StageRenderer.compose` doing the drawing, exactly as
//  `StageCompositor` calls it. Pure on its inputs: Core Image pictures in, one picture out. No time, no files.
//

import CoreImage
import Foundation

enum LayerFrameRebuilder {

    /// `plate`: the screen layer's frame. `camera`: the camera layer's colour with alpha 1 (the raw picture).
    /// `alpha`: the camera layer's alpha as one grey channel, the size of `camera`. Both origins at 0.
    /// `edits` (stage 3, R13, R14): the screen's zoom and blur regions, applied to the screen picture before it is
    /// placed, so the camera is never touched by them. `scene` is already the one with the camera edits laid over it.
    static func rebuild(scene: LayerScene, plate: CIImage?, camera: CIImage?, alpha: CIImage?,
                        renderer: StageRenderer, edits: LayerResolved? = nil) -> CIImage {
        let stage = LayerSceneMapping.stageScene(from: scene)

        // R6.2: the screen is the part of the plate where it was drawn. Marks are in it already.
        var screen: CIImage?
        if scene.showsContent, let plate,
           let crop = LayerPlateCrop.cropRect(plateRect: scene.plateRect, plateSize: plate.extent.size) {
            screen = plate.cropped(to: crop)
            if let edits, !edits.changesNothing, let picture = screen {
                screen = edited(screen: origin(picture), scene: scene, edits: edits, canvas: renderer.canvas)
            }
        }

        var cameras: [Int: StageCameraInput] = [:]
        let use = LayerCameraUse.decide(alpha: scene.alpha, showsCamera: scene.showsCamera)
        if use != .absent, var raw = camera {
            var matte = alpha
            // R6.4: a frame that was centred in a larger file comes back at its own size.
            if let part = LayerCameraCrop.rect(file: raw.extent.size, recorded: scene.cameraSourceSize) {
                raw = origin(raw.cropped(to: part))
                matte = matte.map { origin($0.cropped(to: part)) }
            }
            switch use {
            case .cutout:
                // Colour times alpha over clear: what CutoutPublisher made at recording.
                let cutout = matte.map {
                    raw.applyingFilter("CIBlendWithMask", parameters: [
                        kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: raw.extent),
                        kCIInputMaskImageKey: $0,
                    ])
                } ?? CIImage(color: .clear).cropped(to: raw.extent)
                cameras[0] = StageCameraInput(raw: raw, cutout: cutout)
            case .backgroundEffect:
                let picture = stage.background == .image ? CameraBackgroundLibrary.image(for: stage.backgroundImage) : nil
                let effect = CameraEffects.apply(raw, maskImage: matte, mode: stage.background, background: picture)
                cameras[0] = StageCameraInput(raw: raw, cutout: nil,
                                              background: stage.background == .normal ? nil : effect)
            case .raw:
                cameras[0] = StageCameraInput(raw: raw, cutout: nil)
            case .absent:
                break
            }
        }
        return renderer.compose(scene: stage, screen: screen, marks: nil, cameras: cameras)
    }

    /// R13.5, R14: zoom first (the screen picture stays its own size), then each blur region where it lies on the
    /// drawn screen.
    private static func edited(screen: CIImage, scene: LayerScene, edits: LayerResolved, canvas: CGSize) -> CIImage {
        var image = screen
        let size = screen.extent.size
        let full = CGRect(origin: .zero, size: size)
        if let zoom = edits.zoom {
            let part = LayerEditMath.coreImageRect(zoom.rect(in: size).integral.intersection(full), height: size.height)
            let s = size.width / max(part.width, 1)
            image = origin(image.cropped(to: part)).transformed(by: CGAffineTransform(scaleX: s, y: s)).cropped(to: full)
        }
        guard let content = LayerEditSupport.contentRect(scene: scene, screenSize: size, canvas: canvas) else { return image }
        let scale = size.width / 1920
        for blur in edits.blurs {
            guard let region = LayerEditMath.screenRect(region: blur.region, canvas: canvas, content: content, screenSize: size)
            else { continue }
            let box = LayerEditMath.coreImageRect(region.integral.intersection(full), height: size.height)
            guard box.width >= 1, box.height >= 1 else { continue }
            let changed: CIImage
            switch blur.style {
            case .blur:
                changed = image.clampedToExtent().applyingGaussianBlur(sigma: (6 + blur.strength * 54) * scale)
            case .pixelate:
                changed = image.clampedToExtent().applyingFilter("CIPixellate", parameters: [
                    kCIInputScaleKey: (6 + blur.strength * 42) * scale,
                    kCIInputCenterKey: CIVector(x: box.minX, y: box.minY),
                ])
            }
            image = changed.cropped(to: box).composited(over: image)
        }
        return image
    }

    private static func origin(_ image: CIImage) -> CIImage {
        let e = image.extent
        return e.origin == .zero ? image : image.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
    }
}
