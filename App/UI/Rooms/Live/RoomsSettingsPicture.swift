//
//  RoomsSettingsPicture.swift
//  Greenroom Rooms
//
//  The picture of yourself on the Settings page when no room is open: the camera with your look on it
//  (`CameraLookPreview`). App only.
//

import SwiftUI

/// Your camera as it may be shown, mirror-wise. Empty until the first finished picture.
struct RoomsLookPicture: View {
    @ObservedObject var look: CameraLookPreview

    var body: some View {
        if let picture = look.picture {
            Image(decorative: picture, scale: 1).resizable().scaledToFit().scaleEffect(x: -1)
        }
    }
}
