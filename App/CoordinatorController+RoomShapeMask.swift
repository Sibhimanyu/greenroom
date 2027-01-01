//
//  CoordinatorController+RoomShapeMask.swift
//  Greenroom Rooms
//
//  The person is looked for, for the recording's Cutout camera shape, only while a recording reads it. It starts
//  before the countdown and is waited for, so the first recorded frame has its mask. A drawn layout's cutout and
//  Blur or an Image behind you ask for themselves, as before.
//

import Foundation

extension CoordinatorController {

    var shapeWantsPersonMask: Bool {
        CameraShapeRules.wantsPersonMask(recordingCameraShape, roomOpen: roomIsOpen, take: roomTakeComing || isRecording)
    }

    /// The cameras are told what is wanted now.
    func followShapeMask() {
        secondCamera.setWantsPersonMask(roomCutouts.second || shapeWantsPersonMask)
        refreshStagePicture()
    }

    /// A recording is on its way: ask, and wait (a second at most) until your camera's picture has its mask.
    func armShapeMask() async {
        roomTakeComing = true
        guard roomIsOpen, shapeWantsPersonMask else { return }
        followShapeMask()
        guard let stage, stage.latestCameraRaw(slot: 0) != nil else { return }
        for _ in 0..<33 where !stage.hasPersonMask(slot: 0) {
            try? await Task.sleep(nanoseconds: 30_000_000)
        }
    }

    /// The take has started, or is not going to.
    func disarmShapeMask() {
        guard roomTakeComing else { return }
        roomTakeComing = false
        if roomIsOpen { followShapeMask() }
    }
}
