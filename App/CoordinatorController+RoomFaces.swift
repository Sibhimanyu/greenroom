//
//  CoordinatorController+RoomFaces.swift
//  Greenroom Rooms
//
//  With the camera off, refused or missing, you are a tile like anyone else without one: your initials on your
//  colour, in the picture that is shown, sent and recorded. Everything here is nothing outside a room.
//
import AppKit
import SwiftUI

extension CoordinatorController {
    /// You in your colour and guests in theirs, as the room's people list draws them.
    var roomFaces: RoomFaces {
        func colour(_ value: Color) -> FaceTile.Colour {
            let c = NSColor(value).usingColorSpace(.sRGB) ?? .gray
            return FaceTile.Colour(red: c.redComponent, green: c.greenComponent, blue: c.blueComponent)
        }
        let name = AccountStore.shared.profile.flatMap(AccountRules.hostName) ?? NSFullUserName()
        var named: [String: FaceTile.Colour] = [:]
        for guest in (roomReading.members.filter { !$0.isMyself } + oneLinkMembers) {
            named[guest.name] = colour(RoomPersonColours.shared.tint(for: guest.name).color)
        }
        return RoomFaces(ownerName: name.isEmpty ? "You" : name, you: colour(RoomPersonColours.you.color),
                         guest: colour(Brand.wheat), ink: colour(Brand.ink), named: named,
                         ground: colour(Brand.quiet), deep: colour(Brand.quietDeep), talking: colour(Brand.live))
    }

    /// Your camera box keeps its place in a room with the camera off, so that a shared screen never pushes you out.
    var roomLayoutShown: StageLayoutRules.Layout? {
        guard roomIsOpen && cameraIsOff else { return stageLayoutShown }
        return stageLayoutState.layout(cameras: ["room.you"])
    }

    /// The Stage's own picture and the call's camera channel, which are not drawn from the room's people.
    func applyRoomFace(_ stage: StageCompositor) {
        let faces = roomIsOpen ? roomFaces : nil
        let mine = faces.map { FaceTile(initials: FaceTile.initials($0.ownerName), colour: $0.you, ink: $0.ink) }
        stage.showWhenEmpty(mine)
        channelCompositor(.cameraOnly, for: stage)?.showWhenCameraOff(mine)
    }
}
