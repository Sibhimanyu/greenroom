//
//  RoomModelMaking+People.swift
//  Greenroom Rooms
//
//  Who is in the room and at its door.
//

import Foundation

extension RoomModel {
    /// The one list: you, your phones, laptops, the call's people and helpers. Direct guests are added by the one
    /// link afterwards. A name gets its colour the first time it is listed, so the order here matters.
    static func people(_ facts: RoomScreenFacts, shownHold: RoomShownHold, colours: inout RoomPersonColours) -> [RoomPerson] {
        let presenting = facts.shareKind == .presentation
        var list = [RoomPerson(id: "you", name: "You", tint: .sage, place: "This Mac", isYou: true,
                               cameraOn: !facts.cameraIsOff, isSharing: facts.sharing)]
        if facts.devicesAsked {
            for phone in facts.phones where phone.connected {
                let heard = phone.micTurnedOn && facts.micIsOn && facts.phoneVoice == PhoneMicRules.voiceName(cardName: phone.name)
                list.append(RoomPerson(id: phone.uid, name: phone.name, tint: .oat, place: "Phone",
                                       isYourDevice: true, micOn: heard, cameraOn: phone.onStage,
                                       menu: [phone.onStage ? .stopCamera : .useCamera,
                                              phone.micTurnedOn ? .turnMicOff : .turnMicOn, .remove]))
            }
        }
        for laptop in facts.laptopAsked ? facts.laptops : [] {
            let onAir = presenting && laptop.slot == facts.onAirSlot
            let dropped = laptop.slot == facts.reconnectingSlot
            let name = laptop.name.isEmpty ? "Presenter" : laptop.name
            list.append(RoomPerson(id: "laptop:\(laptop.slot)", name: name,
                                   tint: colours.tint(for: name), place: dropped ? "Presenter, reconnecting" : laptop.hidden ? RoomLaptopWords.screenHidden
                                       : onAir ? "Presenter, sharing" : "Presenter",
                                   micOn: false, cameraOn: false, isSharing: onAir,
                                   // Only a screen that is arriving can be shown.
                                   menu: (onAir ? [.stopShowing] : !shownHold.holds(.laptopScreen(laptop.slot),
                                                                                  facts.picturedSlots.contains(laptop.slot))
                                       ? [] : [.showScreen])
                                       + (facts.chatSlots.contains(laptop.slot) ? [.message] : []) + [.remove],
                                   sound: facts.laptopSound[laptop.slot]))
        }
        for laptop in facts.laptopAsked ? facts.laptopsAway : [] {
            let name = laptop.name.isEmpty ? "Presenter" : laptop.name
            list.append(RoomPerson(id: "laptop:\(laptop.slot)", name: name, tint: colours.tint(for: name),
                                   place: "Presenter \u{00B7} Away", micOn: false, cameraOn: false, menu: [.remove],
                                   away: RoomPersonAway()))
        }
        for guest in facts.isCall ? facts.callGuests : [] {
            list.append(RoomPerson(id: "zoom:\(guest.id)", name: guest.name, tint: colours.tint(for: guest.name), place: RoomRole.participant.word,
                                   isRemote: true, micOn: !guest.isMuted && guest.hasJoinedAudio, cameraOn: guest.videoOn,
                                   menu: RoomPersonMenu.devices(hasSound: guest.hasJoinedAudio, muted: guest.isMuted,
                                                                cameraOn: guest.videoOn)
                                       + (guest.videoOn ? showOnly(guest.id, isCall: facts.isCall, shots: facts.shots) : [])
                                       + [.message, .remove]))
        }
        for member in facts.crewAsked ? facts.crew : [] {
            // You, on the web: not somebody to be given a role.
            if member.isOwner {
                list.append(RoomPerson(id: "crew:\(member.id)", name: member.name, tint: colours.tint(for: member.name), pass: .crew,
                                       place: "You, controlling from the web", isYourDevice: true, menu: [.remove]))
                continue
            }
            let isOperator = member.role == CoHostRules.roleOperator
            let word = (isOperator ? RoomRole.operatorRole : .moderator).word
            list.append(RoomPerson(id: "crew:\(member.id)", name: member.name, tint: colours.tint(for: member.name), pass: .crew,
                                   place: word,
                                   menu: [.message, isOperator ? .makeModerator : .makeOperator, .remove],
                                   runTaken: isOperator ? nil : facts.runTaken))
        }
        // Told yes with the helper code, and not in yet.
        for person in facts.helperCode?.shownJoining ?? [] {
            list.append(RoomPerson(id: "joining:\(person.person)", name: person.who,
                                   tint: colours.tint(for: person.who), pass: .crew, place: RoomHelperCodeRules.joining,
                                   micOn: false, cameraOn: false, menu: [.remove]))
        }
        // Let in by you and away: the yes holds, so Remove stays.
        for person in facts.helperCode?.away ?? [] {
            list.append(RoomPerson(id: "away:\(person.person)", name: person.who,
                                   tint: colours.tint(for: person.who), pass: .crew, place: "\(person.role.word) \u{00B7} Away",
                                   micOn: false, cameraOn: false, menu: [.remove],
                                   away: RoomPersonAway(role: person.role, ref: person.ref)))
        }
        return list
    }

    /// The lines only the presenters\u{2019} part of the room has: a dropped connection, and their service in trouble.
    static func presenterLines(_ facts: RoomScreenFacts) -> [RoomProblem] {
        guard facts.laptopAsked else { return [] }
        var lines: [RoomProblem] = []
        if let dropped = facts.laptops.first(where: { $0.slot == facts.reconnectingSlot }) {
            let name = dropped.name.isEmpty ? "Presenter" : dropped.name
            lines.append(RoomProblem(kind: .presenterLost, text: "\(name)\u{2019}s connection dropped. Waiting for them to come back.",
                                     button: "OK", away: "A presenter\u{2019}s connection dropped."))
        }
        if let words = facts.presenterProblem {
            lines.append(RoomProblem(kind: .presenterService, text: words, button: "OK", away: words))
        }
        return lines
    }

    /// "Record only them", where the call's picture has a shot of that one person.
    static func showOnly(_ id: UInt32, isCall: Bool, shots: Set<String>) -> [RoomPersonMenu] {
        (isCall || GuestLinkRules.isDirect(id)) && shots.contains("one-\(id)") ? [.showOnly] : []
    }

    /// Laptops and helpers asking to come in.
    static func knocks(_ facts: RoomScreenFacts) -> [RoomKnock] {
        var knocks: [RoomKnock] = []
        if facts.laptopAsked {
            knocks = facts.laptopKnocks.filter { !$0.isHop }.map {
                RoomKnock(id: "laptop:\($0.id)", name: $0.label, detail: "Wants to present from a laptop")
            }
        }
        if facts.crewAsked {
            knocks += facts.crewRequests.map {
                RoomKnock(id: "crew:\($0.id)", name: $0.name.isEmpty ? $0.label : $0.name, detail: "Wants to join as a moderator")
            }
        }
        knocks += RoomHelperCodeRules.knocks(facts.helperCode, runTaken: facts.runTaken)
        return knocks
    }

    /// What needs the one link's people in the list first: their "Record only them", and who at the door was told
    /// "Not now". `door` is a copy; the store keeps what it comes to.
    mutating func seatDirectGuests(_ directIDs: [String: UInt32], facts: RoomScreenFacts, door: inout RoomDoor) {
        for i in people.indices where people[i].id.hasPrefix("direct:") {
            guard let id = directIDs[people[i].id] else { continue }
            var menu = people[i].menu ?? []
            // With their camera off a picture of them alone shows nothing.
            guard people[i].cameraOn else { continue }
            menu.insert(contentsOf: Self.showOnly(id, isCall: facts.isCall, shots: facts.shots),
                        at: menu.firstIndex(of: .message) ?? 0)
            people[i].menu = menu
        }
        // Told "Not now", however they came: still waiting, quietly.
        waiting = door.sort(&knocks)
    }
}

extension RoomModel {
    /// Your second camera is one more in the list while it has a tile: there, with a picture, and your camera on. A phone already
    /// listed is marked, never listed twice.
    mutating func addSecondCamera(_ facts: RoomScreenFacts) {
        let second = Self.secondCamera(room, cameras: facts.cameras, away: [], main: facts.mainCameraID)
        guard second.isThere, !facts.cameraIsOff, facts.secondPicture == .there, let uid = second.chosen else { return }
        if let at = people.firstIndex(where: { $0.id == uid }) {
            people[at].isSecondCamera = true
            people[at].cameraOn = true
            people[at].menu = people[at].menu?.map { $0 == .useCamera ? .stopCamera : $0 }
            return
        }
        let after = people.firstIndex(where: \.isYou).map { $0 + 1 } ?? people.endIndex
        people.insert(RoomPerson(id: RoomSecondCameraRules.person, name: second.name, tint: .oat, place: "Your second camera",
                                 isYourDevice: true, isSecondCamera: true, micOn: false, cameraOn: true,
                                 menu: [.stopCamera]), at: after)
    }
}
