//
//  LiveRoomGuestMail.swift
//  Greenroom Rooms
//
//  A participant or presenter invited by email, for the open room. The service sends it and keeps nothing; where it can't, the mail
//  program is opened with it written. The list is the visit's (`RoomGuestMailState`); what it says is
//  `RoomGuestMailRules`.
//

import AppKit

@MainActor final class LiveRoomGuestMail {
    /// The open room's name, its link ("" with none) and what the visit keeps; nil with no room.
    var read: (RoomRole) -> (name: String, link: String, state: RoomGuestMailState)? = { _ in nil }
    var write: (RoomGuestMailState) -> Void = { _ in }
    var changed: () -> Void = {}
    var open: (URL) -> Void = { NSWorkspace.shared.open($0) }

    /// Wired after the helpers: a row's presses come here when the row is a participant's or a presenter's.
    func wire(_ a: inout RoomActions) {
        a.guestInvite = { [weak self] in self?.send($0, .participant) }
        a.guestTyped = { [weak self] typed in self?.edit(.participant, redraw: false) { $0.draft = typed } }
        a.presenterInvite = { [weak self] in self?.send($0, .presenter) }
        a.presenterTyped = { [weak self] typed in self?.edit(.presenter, redraw: false) { $0.draft = typed } }
        let again = a.helperSendAgain, remove = a.helperWithdraw, copy = a.helperCopyLink
        a.helperSendAgain = { [weak self] id in
            if let row = RoomGuestMailRules.parts(of: id) { self?.sendAgain(row.email, row.role) } else { again(id) }
        }
        a.helperWithdraw = { [weak self] id in
            if let row = RoomGuestMailRules.parts(of: id) {
                self?.edit(row.role) { state in state.invites.removeAll { $0.email == row.email } }
            } else { remove(id) }
        }
        a.helperCopyLink = { [weak self] id in
            if let row = RoomGuestMailRules.parts(of: id) { self?.copyLink(id, row.role) } else { copy(id) }
        }
    }

    private func edit(_ role: RoomRole, redraw: Bool = true, _ body: (inout RoomGuestMailState) -> Void) {
        guard var state = read(role)?.state else { return }
        body(&state)
        write(state)
        if redraw { changed() }
    }

    private func send(_ typed: String, _ role: RoomRole) {
        guard var now = read(role) else { return }
        let parsed = CrewInviteRules.parseEmails(typed)
        if let why = CrewInviteRules.badEmailsLine(parsed.bad) ?? (parsed.good.isEmpty ? RoomHelperRules.typeAnEmail : nil) {
            now.state.draft = typed
            now.state.problem = why
            write(now.state)
            return changed()
        }
        let fresh = now.state.send(typed, to: parsed.good)
        write(now.state)
        changed()
        deliver(fresh, role, token: now.state.token)
    }

    private func sendAgain(_ email: String, _ role: RoomRole) {
        guard let token = read(role)?.state.token else { return }
        edit(role) { state in
            state.notes[RoomGuestMailRules.id(email, role)] = nil
            if let at = state.invites.firstIndex(where: { $0.email == email }) { state.invites[at].state = .sending }
        }
        deliver([email], role, token: token)
    }

    /// One person a call, one after another. An answer for a room that has closed lands nowhere.
    private func deliver(_ emails: [String], _ role: RoomRole, token: UUID?) {
        Task { @MainActor [weak self] in
            for email in emails {
                guard let self, let room = self.read(role), room.state.token == token else { return }
                self.edit(role) { state in
                    if let at = state.invites.firstIndex(where: { $0.email == email }) { state.invites[at].link = room.link }
                }
                let answer = await Self.ask(email: email, link: room.link, title: room.name, role: role)
                guard let now = self.read(role), now.state.token == token,
                      now.state.invites.contains(where: { $0.email == email }) else { continue }
                if answer == .mailApp,
                   let url = RoomGuestMailRules.mailto(email: email, from: AccountStore.shared.profile?.name ?? "",
                                                       room: now.name, link: now.link, role: role) {
                    self.open(url)
                }
                self.edit(role) { $0.finished(email, answer) }
            }
        }
    }

    private static func ask(email: String, link: String, title: String, role: RoomRole) async -> RoomGuestMailRules.Answer {
        guard let body = RoomGuestMailRules.body(email: email, link: link, title: title, role: role) else { return .failed(nil) }
        switch await AccountStore.shared.service.call(RoomGuestMailRules.path, method: "POST", json: body) {
        case .ok(let data): return RoomGuestMailRules.answer(status: 200, data)
        case .refused(let status, let data): return RoomGuestMailRules.answer(status: status, data)
        case .signedOut, .unreachable: return .failed(nil)
        }
    }

    private func copyLink(_ id: String, _ role: RoomRole) {
        guard let link = read(role)?.link, !link.isEmpty else { return }
        roomsCopy(link)
        edit(role) { $0.copied = id }
    }
}
