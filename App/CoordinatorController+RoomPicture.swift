//
//  CoordinatorController+RoomPicture.swift
//  Greenroom Rooms
//
//  "Participants see" (day 29) on the engine. Screen and camera is the everyday share; One picture is its
//  "inside my video" (`ShareDeliveryRules`, `.inMyVideo`): there is no second path. Here the open room\u{2019}s choice is
//  turned into this meeting\u{2019}s answer and into what the program draws for those who get the picture
//  (`ProgramCompositor.setOnePicture`: the call\u{2019}s video and the guests who came by the link). Turning either way
//  while you share keeps what people see until the other is up.
//

import Foundation

extension CoordinatorController {

    var roomShareDelivery: ShareDelivery { roomPeopleSee.onePicture ? .inMyVideo : .asShare }

    /// The room\u{2019}s choice, told on every beat.
    func followRoomPeopleSee(_ wanted: RoomPeopleSee) {
        guard roomIsThere else { return }
        let was = roomPeopleSee
        let changed = wanted != was
        if changed {
            roomPeopleSee = wanted
            if wanted.onePicture != was.onePicture { turnRoomPicture(on: wanted.onePicture) }
        }
        // In a call the meeting\u{2019}s answer is the room\u{2019}s, whatever else set it.
        if roomIsCall && phase.isSessionUp && meetingShareDelivery != roomShareDelivery {
            chooseShareDelivery(roomShareDelivery)
        }
        // At once, not a turn later: the program has the picture ready as the video asks for it.
        if changed { applyRoomView() }
    }

    private func turnRoomPicture(on: Bool) {
        roomPictureTurn.turned(onePicture: on, inCall: roomIsCall, sharing: !shareTarget.sharesNothing,
                               now: ProcessInfo.processInfo.systemUptime)
        roomPictureLingers = roomPictureTurn.lingersUntil != nil
        guard roomPictureTurn != RoomPictureTurn() else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(RoomPictureTurn.overlap * 1_000_000_000))
            guard let self else { return }
            // Turned again meanwhile: that turn has its own end.
            if on && self.roomPeopleSee.onePicture {
                self.endRoomShareHold()
            } else if !on && !self.roomPeopleSee.onePicture {
                self.roomPictureLingers = false
                self.applyRoomView()
            }
        }
    }

    /// Turning to One picture while sharing: the share stays until the video carries the picture.
    var roomHoldsShare: Bool {
        roomPeopleSee.onePicture && roomIsCall && !shareTarget.sharesNothing
            && roomPictureTurn.holdsShare(videoStopped: videoStopped, videoCarriesPicture: meetingVideoSwitch?.carriesProgram == true,
                                          now: ProcessInfo.processInfo.systemUptime)
    }

    func endRoomShareHold() {
        guard roomPictureTurn.holdsShareUntil != nil else { return }
        roomPictureTurn.holdsShareUntil = nil
        syncShareChannel(channelPlan)
    }

    /// What the program draws for those who get One picture. Nil: it is a share, or nothing of yours is shared.
    var roomPictureChoice: RoomOnePictureChoice? {
        guard RoomsSurface.isOn, roomIsThere,
              (roomPeopleSee.onePicture && !shareTarget.sharesNothing) || roomPictureLingers else { return nil }
        return RoomOnePictureChoice(layout: RoomPictureLayout.layout(roomPeopleSee.layout, own: roomPeopleSee.own))
    }

    /// The room has been closed: the picture, its third drawing and the share\u{2019}s overlap stop with everything else.
    func hushRoomPicture() {
        roomPictureTurn = RoomPictureTurn()
        roomPictureLingers = false
        program?.setOnePicture(nil)
    }

    /// The call takes your video small (under 720 lines), from the size in use. False while it asks for none.
    var roomCallVideoSmall: Bool {
        roomIsCall && (zoomChatClient.stageVideoSendSize?.height).map { $0 < 720 } == true
    }

    var roomPictureBlurry: Bool { roomPeopleSee.onePicture && roomCallVideoSmall }
}
