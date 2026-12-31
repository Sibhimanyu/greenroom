//
//  RoomSessionsSender.swift
//  Greenroom Rooms
//
//  What the Send card shows and does, over a small door to the sharing that exists (`ShareController` in the app,
//  a stub in the tests). Test-compiled: no network, no window.
//

import Foundation

@MainActor final class RoomSender {
    struct Subject: Equatable {
        var file: URL
        var name: String
        var length: Double?
        /// Other recordings in the same folder: a link is to a folder.
        var others: Int
        /// Someone else's, downloaded here.
        var received: Bool
        var folder: String { file.deletingLastPathComponent().path }
    }

    var subject: Subject?
    /// How far a copy of a recording being saved is, in words.
    var copying: (URL) -> String? = { _ in nil }
    /// The Send card as last made; what is drawn. Giving it reads nothing.
    private(set) var shown: RoomSend?
    var wrong: String?
    var linkCopied = false
    /// Recordings whose Send is waiting to hear whether sharing can be reached.
    var looking: Set<URL> = []
    /// The longest a Send waits for that.
    var lookLimit: UInt64 = 5_000_000_000
    static let offlineWords = "No internet, so nothing was sent. Press Send again when you\u{2019}re back."
    let backend: () -> RoomSendBackend
    /// Something drawn changed without a press: an edit became ready, or did not.
    var changed: () -> Void = {}
    /// Something the person has to know with no card open: a video that could not be taken off its link.
    var warn: (String) -> Void = { _ in }
    /// The percent of an edit being written moved on, and nothing else.
    var progressed: (URL) -> Void = { _ in }
    /// How long an edit is left alone before it is made into a video, so a run of changes makes one.
    var settle: UInt64 = 3_000_000_000

    /// Edits being made into the video a link plays, by recording.
    var making: [URL: (run: UUID, task: Task<Void, Never>)] = [:]
    /// Edits handed over to go back to somebody else\u{2019}s recording.
    var sentBack: Set<URL> = []
    /// Whole per cent of the edit being written.
    var written: [URL: Int] = [:]
    /// People a first link waits for: they are added when the edited video is ready, and not before, and only by
    /// the account that added them.
    var waiting: [URL: (subject: Subject, account: String, emails: [String])] = [:]
    var failed: [URL: String] = [:]
    /// Held links already warned about, once each.
    private var warned: Set<URL> = []
    /// Waiting people, and an open link for anyone, that could not be written beside the recording.
    var unkept: Set<URL> = []
    var unmarked: [URL: Anyone] = [:]
    /// Session ids already written beside their recordings.
    var kept: [URL: String] = [:]
    /// Edits that could not be made or sent in this run, by what they were then (`stamp`).
    var unmade: [URL: String] = [:]
    /// "Anyone with the link" being turned on.
    var opening: [URL: (run: UUID, task: Task<Void, Never>)] = [:]
    /// Its turning off, under way.
    var closing: [URL: Task<Void, Never>] = [:]
    /// What is said of a recording only in the cloud, by its session.
    var away: [String: String] = [:]
    /// The team last asked for, by account and session, and the answer.
    var teamAsked: String?
    var teamFound: (key: String, people: [RoomSend.Teammate])?
    var teamLooking: Task<Void, Never>?

    init(backend: @escaping () -> RoomSendBackend) { self.backend = backend }

    var preparing: Set<URL> { Set(making.keys) }

    func isBeingWritten(_ file: URL) -> Bool { backend().isBeingWritten(file) }

    /// The signed-in account's waiting people, and nobody else's: what this run holds, and what an earlier one kept.
    func waitingEmails(_ file: URL) -> [String] {
        guard let account = backend().account else { return [] }
        let held = waiting[file]?.account == account ? waiting[file]?.emails ?? [] : []
        return held + (Self.held(of: file)[account] ?? []).filter { !held.contains($0) }
    }

    func open(_ subject: Subject) {
        self.subject = subject
        wrong = nil
        linkCopied = false
        // Asked again each time the card comes up: who has access may have changed.
        teamAsked = nil
        backend().refreshConnection()
        follow(subject)
        followAnyone(subject)
    }

    func close() { subject = nil }

    /// Something the card says may have changed: it is made again, once, however often it is then drawn.
    func remake() {
        lookForTeam()
        shown = card
    }

    func connect() { backend().connect() }

    /// One address or several. Nothing is sent when any of them is not one.
    func add(_ text: String) {
        guard let subject, card?.stage == .ready else { return }
        let (valid, invalid) = ShareEmailRules.parse(text)
        if let bad = invalid.first { wrong = "\u{201C}\(bad)\u{201D} is not an email address."; return }
        guard !valid.isEmpty else { return }
        wrong = nil
        // Not asked yet is not ready: looked at first. The typed address stays on the card until people are on it.
        guard backend().connection != .unknown else { return lookThenSend(subject, valid) }
        send(subject, valid)
    }

    func send(_ subject: Subject, _ valid: [String]) {
        let file = subject.file
        guard isStale(subject) else { return share(subject, valid) }
        // Nothing leaves this Mac until the edit is a video: the link must never play the recording without it.
        guard backend().account != nil else { wrong = "Still checking your account. Try again in a moment."; return }
        let already = waitingEmails(file)
        hold(subject, already + valid.filter { !already.contains($0) })
        if making[file] == nil { prepare(subject, after: 0) }
    }

    /// Whether what a link would play is not the recording as it is edited now.
    func isStale(_ subject: Subject) -> Bool {
        let file = subject.file
        let first = !linked(subject)
        // A first link also writes again over an edited video left from an earlier one, edited still or not.
        let written = FileManager.default.fileExists(atPath: Self.editedFile(of: file).path)
        let edited = backend().isEdited(file)
        return making[file] != nil || Self.isBehind(file) || RoomShareEditedOnly.isOutdated(file)
            || (edited && (first || !written)) || (first && written)
    }

    func share(_ subject: Subject, _ emails: [String]) {
        // A recording saved into the folder since the card was opened would go with it, not as anyone edited it.
        // (A copy that is this recording's edit alone takes nothing else.)
        let folder = subject.file.deletingLastPathComponent()
        if !owns(subject), FileManager.default.fileExists(atPath: Self.editedFile(of: subject.file).path),
           ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).contains(where: {
               $0 != subject.file.lastPathComponent && !$0.hasPrefix(".") && RoomShareEditedOnly.isRecording(folder.appendingPathComponent($0))
           }) {
            failed[subject.file] = "Another recording is in the same folder now, so nothing was sent."
            return
        }
        backend().share(folder: subject.file.deletingLastPathComponent(), title: subject.name, length: subject.length,
                        emails: emails)
    }

    /// A recording's edit changed. A link that exists, or one being made, gets the latest.
    func edited(_ subject: Subject) {
        sentBack.remove(subject.file)
        follow(subject)
        guard follows(subject) else { return }
        waiting[subject.file]?.subject = subject
        markOwed(subject.file)
        // Deleted from the cloud: the edit waits for "Upload again".
        guard !backend().gone(folder: subject.folder).video else { return }
        prepare(subject, after: settle)
    }

    // MARK: Editing (step 20 night 1, item 3: added by the Edit builder)

    /// A change was saved and the editor is still open: the link is behind from now, whichever way the page is left.
    /// What was being made is stale.
    func owe(_ subject: Subject) {
        follow(subject)
        guard follows(subject) else { return }
        making[subject.file]?.task.cancel()
        making[subject.file] = nil
        failed[subject.file] = nil
        // A first link still waiting has nothing to be behind; one being turned on must not open the earlier video.
        if linked(subject) || inCloud(subject) || opening[subject.file] != nil { markOwed(subject.file) }
        changed()
    }

    /// Someone has a link that will get this recording's edit.
    func holdsLink(_ subject: Subject) -> Bool { follows(subject) && linked(subject) }

    /// Why a link to this recording will not get its edit.
    func linkNote(_ subject: Subject) -> String? {
        guard linked(subject), !subject.received, subject.others > 0,
              !RoomShareEditedOnly.cloudIsEditedOnly(URL(fileURLWithPath: subject.folder)) else { return nil }
        return "The link to this shows its whole folder and is not updated with your edit. To stop people seeing what "
            + "you removed, turn the link off under Send."
    }

    private func linked(_ subject: Subject) -> Bool {
        !(backend().record(for: subject.folder)?.recipients.isEmpty ?? true) || anyoneOpen(subject.file) != nil
    }

    /// A cloud copy, or one going: invited from here or not (the web and another Mac invite too), it follows.
    private func inCloud(_ subject: Subject) -> Bool {
        guard let record = backend().record(for: subject.folder) else { return false }
        return record.lastUpdated != nil || (record.jobOpen && !record.stopped)
    }

    /// A folder with other recordings has no link of this one's to replace, unless the copy is its edit alone.
    private func follows(_ subject: Subject) -> Bool {
        (subject.others == 0 || owns(subject)) && !subject.received
            && (linked(subject) || inCloud(subject) || waiting[subject.file] != nil || opening[subject.file] != nil)
    }

    // MARK:

    /// A link that Greenroom was quit on before it was made, or before it caught up.
    func resume(_ subject: Subject) {
        follow(subject)
        guard making[subject.file] == nil else { return }
        guard backend().signedIn, let account = backend().account else { return }
        guard !backend().gone(folder: subject.folder).video else { return }
        let held = Self.held(of: subject.file)[account] ?? []
        // Made, never sent, and nothing is going to send it: not a copy that waits its turn, failed or was stopped.
        var unsent = false
        let mark = Self.unsentMark(of: subject.file)
        if FileManager.default.fileExists(atPath: mark.path), let record = backend().record(for: subject.folder) {
            if Self.cloudHolds(subject.file, record) { try? FileManager.default.removeItem(at: mark) }
            else { unsent = !record.jobOpen && !record.stopped }
        }
        if Self.wasStopped(subject.file), !Self.isBehind(subject.file),
           !RoomShareEditedOnly.isOutdated(subject.file) { return }
        // It failed in this run: it waits for a press or a new change.
        guard unmade[subject.file] != Self.stamp(subject.file) else { return }
        guard !held.isEmpty || unsent || Self.isBehind(subject.file) || neverMade(subject)
                || RoomShareEditedOnly.isOutdated(subject.file) else { return }
        waiting[subject.file] = held.isEmpty ? nil : (subject, account, held)
        edited(subject)
    }

    /// `going`: a copy of this folder was going when the edit was asked for, so one found stopped was stopped by
    /// the person since.
    func prepare(_ subject: Subject, after delay: UInt64, going: Bool? = nil) {
        let file = subject.file
        let record = backend().record(for: subject.folder)
        let going = going ?? (record.map { $0.jobOpen && !$0.stopped } ?? false)
        making[file]?.task.cancel()
        failed[file] = nil
        unmade[file] = nil
        let run = UUID()
        let task = Task { [weak self] in
            guard let self else { return }
            let draft = FileManager.default.temporaryDirectory.appendingPathComponent("room-send-\(UUID().uuidString).mp4")
            defer { try? FileManager.default.removeItem(at: draft) }
            var current: Bool { !Task.isCancelled && self.making[file]?.run == run }
            do {
                if delay > 0 { try await Task.sleep(nanoseconds: delay) }
                self.written[file] = nil
                let used = RoomOldEdit.signature(file)
                try await self.backend().writeEdit(of: file, to: draft) { [weak self] fraction in
                    Task { @MainActor in
                        let percent = Int(fraction * 100)
                        guard let self, self.making[file]?.run == run, percent > self.written[file] ?? 0 else { return }
                        self.written[file] = percent
                        self.progressed(file)
                    }
                }
                guard current else { return }
                // A copy that is going has already listed its files: wait, then send.
                await self.backend().whenIdle(subject.folder)
                guard current else { return }
                // The old editor saved while it was being written: this video may show what that hid.
                if RoomOldEdit.signature(file) != used { return self.prepare(subject, after: 0, going: going) }
                // A folder that has gone meanwhile is not made again.
                guard FileManager.default.fileExists(atPath: subject.folder) else {
                    return self.gaveUp(file, why: "Its folder is not on this Mac now.")
                }
                let target = Self.editedFile(of: file)
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                // The old one goes only once the new one is whole beside it: the drive may be full or gone.
                try RoomSessions.saveCopy(draft, to: target)
                // A plain copy keeps the recording's date: it was made now, after every change it answers.
                try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: target.path)
                try? Data(used.utf8).write(to: Self.oldMark(of: file), options: .atomic)
                // Not behind from here: what is sent next reads this.
                Self.keepUnsent(file)
                var sent = true
                // Stopped by the person while this waited: the card offers it, and nothing starts again by itself.
                let now = self.backend().record(for: subject.folder)
                let stopped = going && (now == nil || now?.stopped == true)
                if stopped {
                    Self.noteStopped(file)
                } else if self.waiting[file] != nil && self.backend().connection == .unknown {
                    // They stay on the card, with "Send your edit" to try again.
                    self.unmade[file] = Self.stamp(file)
                    self.failed[file] = Self.offlineWords
                } else if let first = self.waiting[file] {
                    // Someone else signed in meanwhile: their names stay in the file, for when they are back.
                    if first.account == self.backend().account {
                        self.share(first.subject, first.emails)
                        // Kept until sharing has them: refused, they stay on the card to be tried again.
                        if self.took(first.emails, in: first.subject.folder) { self.hold(first.subject, []) }
                    } else {
                        self.waiting[file] = nil
                    }
                } else if self.opening[file] != nil && self.backend().record(for: subject.folder)?.lastUpdated == nil {
                    // Never in the cloud: turning "anyone" on sends it.
                } else {
                    sent = await self.backend().update(folder: subject.folder)
                }
                guard current else { return }
                if !sent {
                    self.markOwed(file)
                    self.unmade[file] = Self.stamp(file)
                    self.failed[file] = "The edit could not be sent. The link plays the earlier version."
                }
                self.making[file] = nil
                self.changed()
                guard !stopped else { return }
                await self.backend().playEdit(folder: subject.folder)
                self.follow(subject)
                if Self.cloudHolds(file, self.backend().record(for: subject.folder)) {
                    try? FileManager.default.removeItem(at: Self.unsentMark(of: file))
                }
                self.changed()
            } catch {
                guard current else { return }
                if RoomJoined.why(file) != nil { return await self.holdOff(subject, run) }
                self.gaveUp(file, why: Self.why(error))
            }
        }
        making[file] = (run, task)
        changed()
    }

    private func gaveUp(_ file: URL, why: String?) {
        making[file] = nil
        unmade[file] = Self.stamp(file)
        failed[file] = ["The edit could not be made ready.", why,
                        waiting[file] != nil ? "Nothing was sent." : "The link plays what it did before."]
            .compactMap { $0 }.joined(separator: " ")
        changed()
    }

    /// A recording joined to this one changed (`RoomJoined`): what was sent may show what that one hides now. An
    /// edited copy's video is taken off (the folder's scan holds none); a copy of the recordings as made is left.
    private func holdOff(_ subject: Subject, _ run: UUID) async {
        let file = subject.file, folder = subject.folder
        var line = "Nothing was sent.", warning: String?
        if waiting[file] == nil {
            func playsVideo() -> Bool {
                backend().record(for: folder)?.uploaded.contains {
                    ["mov", "mp4", "m4v"].contains(($0.path as NSString).pathExtension.lowercased())
                } == true
            }
            if !RoomShareEditedOnly.cloudIsEditedOnly(URL(fileURLWithPath: folder)) {
                line = "The link still shows what was sent before. Turn the link off to stop that."
                warning = "its link still shows what was sent before"
            } else {
                if playsVideo(), await backend().update(folder: folder) { await backend().whenIdle(folder) }
                line = "Its video was taken off the link."
                if playsVideo() {
                    line = "The video could not be taken off the link, so people may still see it. Turn the link off."
                    warning = "the video could not be taken off its link, so people may still see it"
                }
            }
        }
        guard making[file]?.run == run else { return }
        making[file] = nil
        unmade[file] = Self.stamp(file)
        failed[file] = line
        if let warning, warned.insert(file).inserted {
            warn("\u{201C}\(subject.name)\u{201D}: \(warning). Turn the link off under Send.")
        }
        changed()
    }

    private func took(_ emails: [String], in folder: String) -> Bool {
        let there = Set((backend().record(for: folder)?.recipients ?? []).map { $0.lowercased() })
        return emails.allSatisfy { there.contains($0.lowercased()) }
    }

    /// For tests: returns when nothing is being made.
    func settled() async {
        while let task = opening.values.first?.task ?? closing.values.first ?? making.values.first?.task {
            await task.value
            await Task.yield()
        }
    }

    private func cancelMaking(_ file: URL) {
        making[file]?.task.cancel()
        making[file] = nil
        failed[file] = nil
    }

    /// The recording's link is going for good: every account's waiting people with it.
    private func stopMaking(_ file: URL) {
        cancelMaking(file)
        waiting[file] = nil
        try? FileManager.default.removeItem(at: Self.waitingMark(of: file))
    }

    // MARK: Delete and rename

    /// The recording is deleted: nothing more is made or sent for it.
    func forget(_ file: URL) {
        stopMaking(file)
        looking.remove(file)
        opening[file]?.task.cancel()
        opening[file] = nil
        if subject?.file == file { subject = nil }
    }

    /// What goes on being watched once these recordings, or their room, are deleted.
    func watched(_ files: [URL]) -> RoomStillWatched {
        var emails: Set<String> = []
        var web = 0
        var unknown = false
        for folder in Set(files.map { $0.deletingLastPathComponent().path }) {
            let found = backend().watchers(folder: folder)
            emails.formUnion(found.emails.map { $0.lowercased() })
            if let count = found.web { web = max(web, count) } else { unknown = true }
        }
        return RoomStillWatched(people: max(emails.count, web), anyone: files.contains { anyoneOpen($0) != nil },
                                unknown: unknown)
    }

    /// Stops every share of these recordings, then deletes. When one share cannot be stopped, nothing is deleted
    /// and why is returned.
    func stopSharing(_ files: [URL], thenDelete delete: () -> Void) async -> String? {
        for file in files {
            // Nothing is sent from here on. What was waiting is forgotten only when the delete goes ahead.
            making[file]?.task.cancel()
            making[file] = nil
            opening[file]?.task.cancel()
            opening[file] = nil
            guard await endAnyone(file) else { return "The link for anyone could not be turned off. Try again." }
        }
        do {
            for folder in Set(files.map { $0.deletingLastPathComponent().path }) {
                try await backend().stopSharing(folder: folder)
            }
        } catch {
            return ShareProblemRules.map(error: error).message
        }
        files.forEach(stopMaking)
        delete()
        return nil
    }

    /// `alone`: the only recording in its folder, so the web library's row is its own.
    func rename(_ file: URL, to name: String, alone: Bool) {
        SessionMetadata.setName(name, for: file)
        // What is still to be sent goes under the new name.
        if waiting[file] != nil { waiting[file]?.subject.name = name }
        if subject?.file == file { subject?.name = name }
        guard alone else { return }
        let folder = file.deletingLastPathComponent()
        backend().rename(folder: folder, to: name)
        // With an edit still to be sent, that send carries the name; an update now would not have the video.
        if making[file] == nil && waiting[file] == nil && !Self.isBehind(file) { backend().refreshDetails(folder: folder) }
    }

    /// Whether an update would send no video: every one it would hold is in the cloud as it is.
    nonisolated static func sendsNoVideo(_ current: [ShareFile], uploaded: [ShareFile]) -> Bool {
        current.allSatisfy { !["mov", "mp4", "mkv", "m4v"].contains(($0.path as NSString).pathExtension.lowercased())
            || uploaded.contains($0) }
    }

    func remove(_ email: String) {
        guard let subject else { return }
        let mine = waitingEmails(subject.file)
        if mine.contains(email) {
            let rest = mine.filter { $0 != email }
            // A link being turned on still waits for that video.
            if rest.isEmpty && opening[subject.file] == nil { cancelMaking(subject.file) }
            hold(waiting[subject.file]?.subject ?? subject, rest)
            return changed()
        }
        backend().remove(email, folder: subject.folder)
    }

    func turnOff() {
        guard let subject else { return }
        linkCopied = false
        looking.remove(subject.file)
        cancelMaking(subject.file)
        hold(subject, [])
        setAnyone(false)
        backend().turnOff(folder: subject.folder)
    }

    var link: String? {
        guard let subject else { return nil }
        if let open = anyoneOpen(subject.file), !open.link.isEmpty { return open.link }
        guard let record = backend().record(for: subject.folder), !record.recipients.isEmpty || record.lastUpdated != nil,
              let id = record.sessionID else { return nil }
        return backend().link(sessionID: id)
    }
}
