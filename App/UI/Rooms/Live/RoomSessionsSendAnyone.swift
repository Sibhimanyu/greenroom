//
//  RoomSessionsSendAnyone.swift
//  Greenroom Rooms
//
//  "Anyone with the link": turned on only once the cloud holds what may be seen, turned off before anything that
//  would lose its address.
//

import Foundation

extension RoomSender {

    // MARK: Anyone with the link

    func setAnyone(_ on: Bool) {
        guard let subject else { return }
        linkCopied = false
        let file = subject.file
        guard on else {
            guard closing[file] == nil else { return }
            opening[file]?.task.cancel()
            opening[file] = nil
            closing[file] = Task { [weak self] in
                await self?.endAnyone(file)
                self?.closing[file] = nil
                self?.changed()
            }
            return changed()
        }
        guard backend().anyoneOffered, card?.stage == .ready, opening[file] == nil, closing[file] == nil,
              anyoneOpen(file) == nil else { return }
        wrong = nil
        failed[file] = nil
        let stale = isStale(subject)
        let run = UUID()
        let account = backend().account
        let task = Task { [weak self] in
            guard let self else { return }
            // Signing into another account ends it: nothing is sent under that one.
            var current: Bool { !Task.isCancelled && self.opening[file]?.run == run && self.backend().account == account }
            defer {
                if self.opening[file]?.run == run { self.opening[file] = nil }
                self.changed()
            }
            // Nothing leaves this Mac until the edit is a video, and a change saved meanwhile is made again.
            var make = stale, delay: UInt64 = 0
            repeat {
                if make || Self.isBehind(file) {
                    if self.making[file] == nil { self.prepare(subject, after: delay) }
                    while current, let going = self.making[file]?.task { await going.value; await Task.yield() }
                    guard current, self.failed[file] == nil else { return }
                    (make, delay) = (false, self.settle)
                    if Self.isBehind(file) { continue }
                }
                // Also a copy that still holds an earlier video: nobody new is let at that one.
                let copy = self.backend().record(for: subject.folder)
                if copy?.lastUpdated == nil || Self.holdsEarlier(file, copy) { self.share(subject, []) }
                await self.backend().whenIdle(subject.folder)
                guard current else { return }
            } while Self.isBehind(file)
            let record = self.backend().record(for: subject.folder)
            guard let record, let session = record.sessionID, !record.jobOpen, record.lastUpdated != nil else {
                self.failed[file] = "It is not in your cloud yet, so the link is not on. Try again."
                return
            }
            if Self.holdsEarlier(file, record) {
                self.failed[file] = "Your edit is not in your cloud yet, so the link is not on. Try again."
                return
            }
            do {
                let link = try await self.backend().anyoneOn(sessionID: session)
                let open = Anyone(session: session, link: link)
                // Switched off, deleted or signed over while the address was being made.
                guard current else { return await self.callBack(open, of: subject, run: run) }
                do { try Self.mark(open, of: file) } catch {
                    // Nothing would remember it after a quit: it goes off again.
                    self.failed[file] = "The link could not be turned on. Try again."
                    await self.callBack(open, of: subject, run: run)
                }
            } catch {
                if current { self.failed[file] = "The link could not be turned on. Try again." }
                // Called off with the request on its way: the service may have opened it all the same.
                else { await self.callBack(Anyone(session: session, link: ""), of: subject, run: run) }
            }
        }
        opening[file] = (run, task)
        changed()
    }

    /// Closes a link nobody wants any more, on a task of its own: the one asking is cancelled, and a cancelled
    /// request is never sent. A later turning on owns the link instead. One that cannot be closed is marked, so the
    /// card shows it on; a folder that has been deleted is not made again.
    private func callBack(_ open: Anyone, of subject: Subject, run: UUID) async {
        let file = subject.file
        guard opening[file] == nil || opening[file]?.run == run else { return }
        let off = Task { try await backend().anyoneOff(sessionID: open.session) }
        guard case .failure = await off.result, FileManager.default.fileExists(atPath: subject.folder) else { return }
        if (try? Self.mark(open, of: file)) == nil { unmarked[file] = open }
        failed[file] = "Could not turn it off. Try again."
    }

    /// Off at once. False when the service did not hear it: the address still works, and the card says so.
    @discardableResult func endAnyone(_ file: URL) async -> Bool {
        guard let open = anyoneOpen(file) else { return true }
        do {
            try await backend().anyoneOff(sessionID: open.session)
            try? FileManager.default.removeItem(at: Self.anyoneMark(of: file))
            unmarked[file] = nil
            failed[file] = nil
            return true
        } catch {
            failed[file] = "Could not turn it off. Try again."
            return false
        }
    }

    /// The service is what knows whether anyone can watch: a link turned on from another Mac shows here, and can be
    /// turned off; one turned off elsewhere stops showing.
    func followAnyone(_ subject: Subject) {
        let file = subject.file
        // Asked even with the switch off: a link another Mac opened still has to be closable here.
        guard backend().signedIn, let session = backend().record(for: subject.folder)?.sessionID else { return }
        Task { [weak self] in
            guard let self, let on = await self.backend().anyoneState(sessionID: session),
                  self.opening[file] == nil, self.closing[file] == nil else { return }
            let mark = Self.anyoneMark(of: file)
            if on, self.anyoneOpen(file) == nil {
                // Only a hash of the address is kept, so there is none to copy.
                Self.makeEditFolder(for: mark)
                let open = Anyone(session: session, link: "")
                if (try? Self.mark(open, of: file)) == nil { self.unmarked[file] = open }
                if self.subject?.file == file { self.wrong = Self.elsewhereWords }
            } else if !on, self.anyoneOpen(file) != nil {
                try? FileManager.default.removeItem(at: mark)
                self.unmarked[file] = nil
            } else { return }
            self.changed()
        }
    }

    static let elsewhereWords = "Anyone\u{2019}s link was turned on from another Mac, so its address isn\u{2019}t here. Turn it off and on for a new one."

    // A recording that is only in the cloud has no folder to mark: the service alone says.

    static let stillOpenWords = "Anyone with its link can still watch it."
    static let notStoppedWords = "The link could not be turned off. Anyone with it can still watch. Try again when you are online."
    /// What the page of such a recording says about its link; nil when there is none.
    func awayLine(session: String) -> String? { away[session] }

    func lookAway(session: String) async {
        guard backend().signedIn, let on = await backend().anyoneState(sessionID: session) else { return }
        away[session] = on ? Self.stillOpenWords : nil
    }

    func stopAway(session: String) async {
        do {
            try await backend().anyoneOff(sessionID: session)
            away[session] = nil
        } catch {
            away[session] = Self.notStoppedWords
        }
    }
}
