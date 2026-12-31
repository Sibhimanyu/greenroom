//
//  RoomNextPicture.swift
//  Greenroom Rooms
//
//  The live picture of the layout in Next, handed down by whoever hosts the panel; nil on sample data.
//

import SwiftUI

struct RoomsNextPicture { var make: @MainActor () -> AnyView }

extension EnvironmentValues {
    @Entry var roomsNextPicture: RoomsNextPicture?
}
