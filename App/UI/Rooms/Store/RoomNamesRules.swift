//
//  RoomNamesRules.swift
//  Greenroom Rooms
//
//  Who the Participants part and piece name, from the room's model: the participants who are here (`RoomPerson.tier`).
//  Nobody of the team, nobody waiting at the door, nobody only invited or away, and no address.
//
//  Pure; the tests compile this file as it is.
//

import Foundation

enum RoomNamesRules {
    /// `pictureID`: how the program knows somebody by a row's id (nil: it does not).
    static func people(_ m: RoomModel, pictureID: (String) -> UInt32?) -> [RoomPanelPerson] {
        m.participants.map { person in
            RoomPanelPerson(id: person.id, name: person.name,
                            picture: person.isYou ? SpeakerDwell.owner : pictureID(person.id),
                            hasSound: true,
                            muted: person.isYou ? !m.micOn : !person.micOn,
                            role: person.helperRole?.word,
                            isYou: person.isYou)
        }
    }
}
