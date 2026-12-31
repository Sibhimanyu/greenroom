//
//  RoomSessionsAccount.swift
//  Greenroom Rooms
//
//  What the account brings to the list: recordings shared with you, the web's "Edit in Greenroom", the question
//  about what was made before signing in, and old feedback reports. App only.
//

import AppKit
import Combine

extension RoomSessionsReader {

    // MARK: Before signing in

    /// Nil unless there is something to ask about now.
    var adoption: RoomAdoption? {
        let library = SessionLibrary.shared
        guard library.sheetUp, AccountStore.shared.isSignedIn else { return nil }
        return RoomSessions.adoption(library.offered)
    }

    func followAccount(in bag: inout Set<AnyCancellable>) {
        SessionLibrary.shared.$sheetUp.map { _ in () }
            .merge(with: SessionLibrary.shared.$pending.map { _ in () })
            .dropFirst(2).receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.store.changed() }
            .store(in: &bag)
    }

    func fillAccount(_ a: inout RoomActions) {
        a.after.openReport = { [weak self] in self?.openReport($0) }
        a.after.closeReport = { [weak self] in
            self?.report = nil
            self?.store.changed()
        }
        a.after.addToAccount = { [weak self] ticked in
            SessionLibrary.shared.resolveSheet(ticked: ticked)
            self?.store.changed()
        }
        a.after.askAccountLater = { [weak self] in
            SessionLibrary.shared.sheetUp = false
            self?.store.changed()
        }
    }

    // MARK: Reports

    private func openReport(_ id: String) {
        let folder: URL, recording: URL?, name: String
        if let held = list.held(id) {
            (folder, recording, name) = (held.folder, held.videos.first, RoomHeld.row(held, rooms: store.rooms()).name)
        } else if let found = find(id) {
            (folder, recording, name) = (found.folder, found.file,
                                         RoomSessions.name(of: found, room: RoomSessions.room(of: found, in: store.rooms())))
        } else { return }
        Task.detached(priority: .userInitiated) {
            let read = RoomReports.read(folder, recording: recording, name: name)
            await MainActor.run { [weak self] in
                guard let self else { return }
                guard let read else { return self.store.say("That report could not be read.") }
                self.report = read
                self.store.changed()
            }
        }
    }

    // MARK: Shared with you

    /// The download of a session somebody shared, into "Shared" in the recordings folder.
    func downloadShared(_ row: AccountRules.Row) {
        askedDownload = row.id
        Task { [weak self] in
            let why = await ShareController.shared.downloadShared(row)
            guard let self else { return }
            if let why { self.store.say(why) }
            self.followSharing()
            self.store.changed()
        }
    }

    // MARK: "Edit in Greenroom" on the web

    /// Opens the recording of this library session, or says why it cannot.
    func openLibrary(_ id: String) {
        store.show(.recordings)
        guard AccountStore.shared.isSignedIn else {
            store.say("Sign in to Greenroom to open that recording.")
            store.signIn { [weak self] in self?.openLibrary(id) }
            return
        }
        Task { [weak self] in
            self?.list.need()
            await LibraryClient.shared.refresh()
            // The folders are read off the main thread.
            for _ in 0..<100 where self?.isRead == false { try? await Task.sleep(nanoseconds: 100_000_000) }
            guard let self else { return }
            self.gather()
            let library = LibraryClient.shared
            switch SessionLinkRules.step(signedIn: true, listLoaded: library.loaded, listProblem: library.listProblem,
                                         hasRow: library.rows.contains { $0.id == id }) {
            case .open:
                let share = ShareController.shared
                let shares = self.records(share).compactMapValues(\.sessionID)
                if let found = RoomSessions.linked(id, rows: library.rows, local: self.recordings, shares: shares,
                                                   downloaded: share.downloadedShares, away: self.away) {
                    self.open(found)
                } else {
                    self.store.say("There is no video of that one to watch yet.")
                }
            case .notShared:
                let email = AccountStore.shared.profile?.email ?? ""
                self.store.say("That recording is not shared with \(email.isEmpty ? "this account" : email).")
            case .signIn, .unreachable, .connectWorkDrive:
                self.store.say("Greenroom could not be reached. Check your connection, then try the link again.")
            }
        }
    }
}
