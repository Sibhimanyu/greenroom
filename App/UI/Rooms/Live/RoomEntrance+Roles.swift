//
//  RoomEntrance+Roles.swift
//  Greenroom Rooms
//
//  The door\u{2019}s presses that give somebody a role, change it or take it back.
//

import Foundation

extension RoomEntrance {
    // MARK: Somebody in the call made a Moderator or an Operator

    /// True when the press was about somebody\u{2019}s role and has been seen to.
    func helperPress(_ person: String, _ entry: RoomPersonMenu) -> Bool {
        let row = shown()?.people.first { $0.id == person }
        let presence = row?.presence
        switch entry {
        case .makeOperator, .makeModerator:
            let role: RoomRole = entry == .makeOperator ? .operatorRole : .moderator
            startWaiting(person, .init(kind: role == .operatorRole ? .operatorRole : .moderator, name: row?.name ?? ""))
            if person.hasPrefix("crew:") {
                changeRole(String(person.dropFirst("crew:".count)), to: role)
            } else if presence?.role != nil, let seat = presence?.crewID {
                changeRole(seat, to: role)
            } else {
                pick(row, role)
            }
        case .sendLinkAgain:
            if let role = presence?.sent { pick(row, role) }
        case .takeBack, .makeParticipant:
            if let presence {
                startWaiting(person, .init(kind: .takeBack, name: row?.name ?? ""))
                engine.roomHelperCode?.unpick(presence.ref)
            }
        default:
            return false
        }
        return true
    }

    func changeRole(_ seat: String, to role: RoomRole) {
        if roleChanges.room != visit.openID { roleChanges = (visit.openID, [:]) }
        roleChanges.wanted[seat] = role
        engine.setRoomCrew(seat, operator: role == .operatorRole)
    }

    func sayRoleChanges() {
        guard roleChanges.room == visit.openID, !roleChanges.wanted.isEmpty else { return }
        for person in shown()?.people ?? [] {
            let seat = person.presence?.crewID
                ?? (person.id.hasPrefix("crew:") ? String(person.id.dropFirst("crew:".count)) : nil)
            guard let seat, let role = person.helperRole, roleChanges.wanted[seat] == role else { continue }
            roleChanges.wanted[seat] = nil
            tellPage(seat, RoomPickRules.roleNote(role))
        }
    }

    func pick(_ row: RoomPerson?, _ role: RoomRole) {
        guard canAct, let row, let ref = row.presence?.ref, let room = shown()?.room.name, let id = visit.openID else {
            if let row { visit.state.presses.answered(row.id, role == .operatorRole ? .operatorRole : .moderator) }
            return
        }
        let kind: RoomWaitKind = role == .operatorRole ? .operatorRole : .moderator
        let made: (String?, String?) -> Void = { [weak self] link, why in
            guard let self, self.visit.isStillOpen(id) else { return }
            guard let link else {
                self.couldNot(row.id, kind, row.name, words: why)
                return self.redraw()
            }
            self.visit.state.presses.answered(row.id, kind)
            // Found again by who they are: a rejoin gives them another row.
            let now = self.shown()?.people.first { $0.presence?.ref == ref }?.presence?.callID
            if now.map({ self.tell($0, RoomPickRules.message(role: role, room: room, link: link)) }) != true {
                self.copy(link)
                self.toast(RoomPickRules.notSent)
            }
            self.redraw()
        }
        if engine.roomHelperCode?.pick(ref: ref, name: row.name, role: role, done: made) != true {
            couldNot(row.id, kind, row.name)
        }
    }
}
