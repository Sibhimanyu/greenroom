//
//  RoomSessionsSendTeam.swift
//  Greenroom Rooms
//
//  Asking who helped in the room, once each time the Send card comes up and the recording has a library id.
//  A failed answer draws nothing.
//

import Foundation

extension RoomSender {
    private var teamKey: (key: String, session: String)? {
        guard let subject, !subject.received else { return nil }
        let backend = backend()
        guard let account = backend.account, let row = backend.record(for: subject.folder)?.sessionID else { return nil }
        return ("\(account) \(row)", row)
    }

    /// The team of the card that is up, by this account.
    var teamNow: [RoomSend.Teammate] {
        guard let asked = teamKey, teamFound?.key == asked.key else { return [] }
        return teamFound?.people ?? []
    }

    func lookForTeam() {
        guard let asked = teamKey, teamAsked != asked.key else { return }
        teamAsked = asked.key
        teamLooking = Task { [weak self] in
            guard let found = await self?.backend().team(sessionID: asked.session),
                  let self, self.teamAsked == asked.key else { return }
            self.teamFound = (asked.key, found)
            self.changed()
        }
    }
}
