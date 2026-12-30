//
//  CoordinatorController+RoomLife.swift
//  Greenroom Rooms
//
//  The engine's side of a room that has been closed. Whether a room is there is `RoomLife`'s to say
//  (UI/Rooms/Live/RoomLife.swift); `roomIsOpen` is only whether the engine still holds its session.
//

import Foundation

extension CoordinatorController {
    /// The room has gone and what is behind it is still being done: nothing of it may be turned on again.
    var roomIsHushed: Bool { RoomVisit.live?.life.isClosing == true }

    /// The engine holds a room's session, and the room is still there.
    var roomIsThere: Bool { roomIsOpen && !roomIsHushed }

    /// The room has been closed: from this moment nothing more of it is recorded, heard, seen or shared. What takes
    /// time (the take's file, the call) goes on behind. Asked again while the engine lets go, so each step only
    /// where it is still to do.
    func hushSoloRoom() {
        guard roomIsOpen else { return }
        disarmExit()
        if recordingCountdown != nil { cancelCountdown() }
        // Nothing from here on is in the file; the stop that follows finishes it with everything before.
        if isRecording { recorder?.pause() }
        endRoomLastFive()
        hushRoomPicture()
        if !shareTarget.sharesNothing { stopRoomShare() }
        if roomMicIsOn { setRoomMic(on: false) }
        if phase.isSessionUp && !cameraIsOff {
            setLiveCameraState(.off)
            RoomSettingsSnapshot.mark([MeetingSetupStore.cameraStateKey], in: defaults)
        }
        followRoomSecondCamera(nil, call: RoomCallCameras(kept: nil))
    }
}
