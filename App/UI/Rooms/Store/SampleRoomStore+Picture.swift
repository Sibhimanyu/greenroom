//
//  SampleRoomStore+Picture.swift
//  Greenroom Rooms
//
//  "Participants see" in the sample store: what the Share menu shows of it, and its two presses.
//

import Foundation

extension SampleRoomStore {
    /// The row is there once somebody else is there to see it.
    static func withPeopleSee(_ model: RoomModel, _ state: SampleState, _ room: SavedRoom) -> RoomModel {
        guard model.people.count > 1 else { return model }
        var model = model
        model.peopleSee = RoomPeopleSeeShown(onePicture: state.onePicture == 1,
                                             layout: state.pictureLayout.isEmpty ? nil : state.pictureLayout,
                                             own: room.setup?.ownLayouts ?? [])
        return model
    }

    func withPicture(_ actions: RoomActions) -> RoomActions {
        var a = actions
        a.chooseOnePicture = { [weak self] on in self?.press { $0.onePicture = on ? 1 : 0 } }
        a.choosePictureLayout = { [weak self] word in self?.press { $0.pictureLayout = word ?? "" } }
        return a
    }
}
