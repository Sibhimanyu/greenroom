//
//  CameraLookPreview.swift
//  Greenroom
//
//  Your camera for a preview that has no Stage behind it (Rooms' Settings page with no room open): the Stage's own
//  `CutoutPublisher`, so the person is found and the picture made as everywhere else. Only a `CameraPicture` is drawn:
//  with a look wanted and not ready, nothing.
//

import AVFoundation
import CoreImage
import CoreVideo
import os

final class CameraLookPreview: ObservableObject {
    /// The newest finished picture, not mirrored. Nil until the first one, and after `stop`. Main thread.
    @Published private(set) var picture: CGImage?
    /// Width over height of the pictures, told on the main thread.
    var onShape: ((CGFloat) -> Void)?

    private struct Wanted: Equatable { var camera: String; var mode: CameraBackground; var image: String }

    private let open: (String) -> CutoutPublisher?
    private let queue = DispatchQueue(label: "greenroom.camera-look-preview", qos: .userInitiated)
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var publisher: CutoutPublisher?   // queue only
    private var wanted: Wanted?               // main only
    private var turn = 0                      // main only: a picture from before a change of camera or look is dropped
    /// What the frame thread is to draw now.
    private let now = LockedBox((wantsLook: false, turn: 0))

    init(open: @escaping (String) -> CutoutPublisher? = { CutoutPublisher(uid: $0, slot: 0) }) {
        self.open = open
    }

    deinit {
        if let publisher { DispatchQueue.global(qos: .userInitiated).async { publisher.stop() } }
    }

    /// Main thread. No camera: everything is closed.
    func run(camera: String?, background: CameraBackground, image: String) {
        guard let camera else { return stop() }
        let next = Wanted(camera: camera, mode: background, image: image)
        guard next != wanted else { return }
        let reopens = next.camera != wanted?.camera
        // Another camera, or another look: the picture held is not of what is wanted now.
        if reopens || (next.mode != .normal && wanted?.mode == .normal) { turn += 1; picture = nil }
        wanted = next
        let wantsLook = next.mode != .normal, token = turn
        now.store((wantsLook, token))
        queue.async { [weak self] in
            guard let self else { return }
            if next.mode != .normal { CameraEffects.warmUp() }
            let behind = next.mode == .image ? CameraBackgroundLibrary.image(for: next.image) : nil
            if !reopens { self.publisher?.setBackground(next.mode, image: behind); return }
            self.publisher?.stop()
            self.publisher = self.open(next.camera)
            self.publisher?.setBackground(next.mode, image: behind)
            self.publisher?.onFrame = { [weak self] frame in self?.draw(frame) }
            self.publisher?.start()
        }
    }

    /// Main thread.
    func stop() {
        guard wanted != nil else { return }
        wanted = nil
        turn += 1
        picture = nil
        queue.async { [self] in
            publisher?.stop()
            publisher = nil
        }
    }

    /// The camera's queue: a slow draw drops the camera's next frames, it never queues them.
    private func draw(_ frame: CutoutPublisher.Frame) {
        let (wantsLook, token) = now.load()
        // No finished picture of the look wanted, nothing to show.
        guard let shown = frame.picture, shown.hasLook == wantsLook, shown.image.extent.width > 0 else { return }
        let extent = shown.image.extent
        let scale = min(1, 960 / extent.width)
        let small = shown.image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let made = context.createCGImage(small, from: small.extent) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.turn == token else { return }
            self.onShape?(extent.width / extent.height)
            self.picture = made
        }
    }
}
