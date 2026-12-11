//
//  CoordinatorController+RecordingLayers.swift
//  Greenroom
//
//  The coordinator's half of the layout timeline (docs/specs/recording-layers.md R8.3): the moments a take's
//  layers cannot see from the picture alone, handed to the recorder, which stamps each with the take's position
//  (the chat's clock). The picture's own changes (shape, size, where things sit) come from the stage, not from here.
//
//  Camera state and the camera piece and share (applySetupEffect), a layout switch, Stop video, the share's label
//  and the app a slide show moved to, and pause and resume. All of it is a no-op unless the take saves layers.
//
import Combine
import Foundation

extension CoordinatorController {

    /// A take with layers has just started: what is true now, then what changes. Main thread.
    func startLayerEvents(_ recorder: SessionRecorder) {
        layerEventCancellables.removeAll()
        guard recorder.recordsLayers, let stage else { return }
        noteLayerCameraState()
        noteLayerLayoutSwitch()
        recorder.noteLayerEvent("videoStopped", ["stopped": .bool(videoStopped)])
        noteLayerShare()
        // R12.2: on My stage the timeline has no shot event at all, as before the program.
        if DirectorRules.notesShotEvent(.takeStart, shot: shot) { noteLayerShot(shot, speaker: nil) }
        // The share's label and the slide-show follow arrive from the stage's own status.
        Publishers.CombineLatest(stage.status.$shareLabel, stage.status.$followingApp)
            .dropFirst()
            .removeDuplicates { $0.0 == $1.0 && $0.1 == $1.1 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.noteLayerShare() }
            .store(in: &layerEventCancellables)
    }

    func stopLayerEvents() { layerEventCancellables.removeAll() }

    func noteLayerCameraState() {
        let state = cameraState
        recorder?.noteLayerEvent("cameraState", ["raw": .string(String(describing: state)), "name": .string(state.name)])
    }

    func noteLayerShare() {
        let share = meetingSetup.share
        recorder?.noteLayerEvent("share", [
            "kind": .string(share.kind.rawValue),
            "text": .string(LookSummary.shareText(share)),
            "label": stage?.status.shareLabel.map(LayerValue.string) ?? .null,
            "followingApp": stage?.status.followingApp.map(LayerValue.string) ?? .null,
        ])
    }

    func noteLayerCameraPiece() {
        let piece = meetingSetup.cameraPiece
        recorder?.noteLayerEvent("cameraPiece", ["shape": .string(piece.shape.rawValue)])
    }

    func noteLayerLayoutSwitch() {
        let active = layoutLibrary.active
        recorder?.noteLayerEvent("layoutSwitched", [
            "id": active.map { .string($0.id.uuidString) } ?? .null,
            "name": active.map { .string($0.name) } ?? .null,
        ])
    }

    func noteLayerVideoStopped() {
        recorder?.noteLayerEvent("videoStopped", ["stopped": .bool(videoStopped)])
    }

    /// The take's own pause: its position holds at the moment a pause begins, so both markers share that time.
    func noteLayerPause(_ paused: Bool) {
        recorder?.noteLayerEvent("pausedHere", ["paused": .bool(paused)])
    }

    /// What `applySetupEffect` changed in use: one moment for each of the three settings.
    func noteLayerSetup(_ inUse: Set<MeetingSetup.Setting>) {
        if inUse.contains(.cameraState) { noteLayerCameraState() }
        if inUse.contains(.cameraPiece) { noteLayerCameraPiece() }
        if inUse.contains(.share) { noteLayerShare() }
    }
}
