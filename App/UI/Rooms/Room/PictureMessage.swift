//
//  PictureMessage.swift
//  Greenroom Rooms
//
//  A message where the picture would be, and the one problem, said above it.
//

import SwiftUI

/// Opening, camera blocked, waiting for a share.
struct PictureMessage: View {
    let notice: RoomPictureNotice
    let actions: RoomActions

    var body: some View {
        RoomsPictureMessage(icon: notice.kind == .cameraBlocked ? RoomsSymbol.camera : nil,
                            title: notice.title, text: notice.text, button: notice.button,
                            buttonIsMain: notice.kind == .cameraBlocked, action: press,
                            second: notice.second, secondAction: actions.carryOnWithoutCamera)
    }

    private func press() {
        switch notice.kind {
        case .cameraBlocked:
            if notice.button == RoomCameraTrouble.tryAgain { actions.retryOpen() } else { actions.openCameraSettings() }
        case .waitingForShare: actions.showMyCamera()
        case .failed: actions.retryOpen()
        case .opening, .gettingCallReady, .cameraOff: break
        }
    }
}
