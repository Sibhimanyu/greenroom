//
//  RoomSessionsPresses.swift
//  Greenroom Rooms
//
//  What the list's, Watch's and Send's presses do.
//

import AppKit

extension RoomSessionsReader {

    // MARK: Presses

    func showList() {
        isListOpen = true
        store.show(.room)
        refresh()
    }

    /// Put the room's list away, as when another card is asked for.
    func hideList() { isListOpen = false }

    /// Watch, from the Saved card: the file may be newer than the last read.
    func watch(justSaved file: URL) {
        adopt(file)
        open(file.path)
    }

    private func adopt(_ file: URL) { if list.adopt(file) { gather() } }

    func fill(_ a: inout RoomActions) {
        a.showPastSessions = { [weak self] in self?.showList() }
        a.closeRecordings = { [weak self] in
            self?.isListOpen = false
            self?.store.changed()
        }
        a.watch = { [weak self] in self?.open($0) }
        fillSend(&a)
        youtube.fill(&a)
        fillClips(&a)
        fillAccount(&a)
        a.leaveWatch = { [weak self] in
            guard let self else { return }
            self.watchingAway = nil
            self.watchingHeld = nil
            self.watching = nil
            self.store.show(self.cameFrom)
        }
        a.renameRecording = { [weak self] in self?.rename($0, to: $1) }
        a.deleteRecording = { [weak self] in self?.deleter.ask($0) }
        a.showInFinder = { [weak self] id in
            if let held = self?.list.held(id) {
                // Loose videos are shown where they lie, not as the whole recordings folder.
                let target = held.loose ? held.videos.first ?? held.folder : held.folder
                return NSWorkspace.shared.activateFileViewerSelecting([target])
            }
            let file = self?.find(id)?.file ?? URL(fileURLWithPath: id)
            guard FileManager.default.fileExists(atPath: file.path) else { return }
            NSWorkspace.shared.activateFileViewerSelecting([file])
        }
        a.saveRecordingCopy = { [weak self] in self?.saveCopy($0) }
        a.stopSavingCopy = { RoomSaveCopy.app.stop(URL(fileURLWithPath: $0)) }
        a.copyRecordingLink = { [weak self] id in
            guard let self, let found = self.find(id) else { return "" }
            let link = self.link(found)
            let said = RoomShownRules.copyLink(link, copy: roomsCopy)
            // Gone since its row was made: the rows stop offering it.
            if link == nil { self.forgetRows() } else { self.linkCopied = true }
            self.store.changed()
            return said
        }
    }

    // MARK: Send

    private func fillSend(_ a: inout RoomActions) {
        a.openSend = { [weak self] in self?.openSend($0) }
        a.closeSend = { [weak self] in
            self?.sender.close()
            self?.store.changed()
        }
        a.sendAdd = { [weak self] in
            self?.sender.add($0)
            self?.followSharing()
            self?.gather()
        }
        a.sendRemove = { [weak self] in self?.sender.remove($0) }
        a.sendEdit = { [weak self] in self?.sender.sendEdit() }
        a.sendRetry = { [weak self] in
            self?.sender.retry()
            self?.followSharing()
            self?.store.changed()
        }
        a.sendUploadAgain = { [weak self] in
            guard let self, let subject = self.sender.subject else { return }
            self.uploadAgain(subject)
        }
        a.sendYouTubeAgain = { [weak self] in
            guard let self, let subject = self.sender.subject else { return }
            self.sender.close()
            self.youtube.open(subject.file.path)
        }
        a.uploadAgain = { [weak self] id in
            guard let self, let found = self.find(id) else { return }
            self.make(id)
            self.uploadAgain(self.subject(found))
        }
        a.sendTurnOff = { [weak self] in
            guard let self, let name = self.sender.subject?.name else { return }
            self.store.ask(RoomAskFirst.turnOffShare(name)) { [weak self] in self?.sender.turnOff() }
        }
        a.sendAnyone = { [weak self] on in
            guard let self, let name = self.sender.subject?.name else { return }
            guard !on else {
                self.sender.setAnyone(true)
                self.followSharing()
                return self.gather()
            }
            self.store.ask(RoomAskFirst.turnOffAnyone(name)) { [weak self] in self?.sender.setAnyone(false) }
        }
        a.sendCopyLink = { [weak self] in
            guard let self, let link = self.sender.link else { return }
            roomsCopy(link)
            self.sender.linkCopied = true
            self.store.changed()
        }
        a.sendSaveFile = { [weak self] in
            guard let self, let subject = self.sender.subject else { return }
            // While one is being saved the button says so, and stops it.
            if RoomSaveCopy.app.words(subject.file) != nil { return RoomSaveCopy.app.stop(subject.file) }
            guard self.sayHalfWritten(subject.file) else { return }
            // What is sent is the edited recording, so the file saved from here is too.
            let door = RoomsEditorDoor.shared
            if door.isEdited(subject.file) { return door.saveCopy(subject.file, subject.name) }
            self.saveCopy(subject.file.path)
        }
        a.sendConnect = { [weak self] in
            self?.sender.connect()
            self?.store.changed()
        }
        // Back from signing in, the card is up again for the same recording.
        a.sendSignIn = { [weak self] in
            guard let self else { return }
            let file = self.sender.subject?.file
            self.sender.close()
            self.store.changed()
            self.store.signIn { [weak self] in if let file { self?.openSend(file.path) } }
        }
        a.stopAnyoneLink = { [weak self] _ in self?.stopAwayLink() }
        a.downloadRecording = { [weak self] id in
            guard let self, let row = self.watchingAway, RoomSessions.cloudPrefix + row.id == id else { return }
            if !row.mine { return self.downloadShared(row) }
            guard let cloud = row.cloud else { return }
            self.askedDownload = row.id
            // Into the recordings folder, then an ordinary recording that already knows its cloud copy.
            ShareController.shared.downloadOwn(sessionID: row.id, title: row.title, cloud: cloud)
            self.followSharing()
            self.store.changed()
        }
        a.sendPart = { [weak self] source, range, name in self?.sendPart(source, range: range, name: name) }
        a.sendEditedPart = { [weak self] recording, edited, range, name in
            self?.sendPart(edited, range: range, name: name, roomOf: recording)
        }
    }

    /// When it cannot start, the card says why (sign in, connect).
    private func uploadAgain(_ subject: RoomSender.Subject) {
        Task { [weak self] in
            guard let self else { return }
            if await !self.sender.uploadAgain(subject), self.sender.subject == nil { self.openSend(subject.file.path) }
            self.followSharing()
            self.gather()
            self.store.changed()
        }
    }

    private func openSend(_ id: String) {
        if !id.hasPrefix(RoomSessions.cloudPrefix) { adopt(URL(fileURLWithPath: id)) }
        guard let found = find(id) else { return }
        make(id)
        sender.open(subject(found))
        checkGone(found)
        followSharing()
        store.changed()
    }

    func subject(_ found: RoomRecordingFile, among: [RoomRecordingFile]? = nil) -> RoomSender.Subject {
        .init(file: found.file,
              name: RoomSessions.name(of: found, room: RoomSessions.room(of: found, in: store.rooms())),
              length: facts.seconds[found.file],
              others: among.map { some in some.filter { $0.folder.path == found.folder.path && $0.id != found.id }.count }
                  ?? max(0, (list.counts[found.folder.path] ?? 1) - 1),
              received: facts.places[found.file] == .sharedWithYou)
    }

    private func sendPart(_ source: URL, range: ClosedRange<Double>, name: String, roomOf: URL? = nil) {
        let room = find((roomOf ?? source).path).flatMap { RoomSessions.room(of: $0, in: store.rooms()) }
        Task { [weak self] in
            do {
                // From the editor (`roomOf`), the source is a temporary video made for this.
                let directory = RoomsFolderRules.place(chosen: SessionFolders.recordingsDirectory,
                                                       needs: SessionRecorder.minimumFreeBytes * 3).folder
                let file = try await RoomSendPart.counted {
                    try await RoomSendPart.make(from: source, range: range, name: name, in: directory,
                                                removingSource: roomOf != nil)
                }
                guard let self else { return }
                if let room { self.store.keep(room.id, file.deletingLastPathComponent().lastPathComponent) }
                self.list.add(RoomSessions.read(file.deletingLastPathComponent(), isRecording: Self.isRecording)
                    .map { one in
                        var one = one
                        one.file = file
                        return one
                    })
                self.gather()
                RoomSendPart.arrived(from: roomOf, editing: RoomsEditorDoor.shared.editing,
                                     open: { self.openSend(file.path) }, say: self.store.say)
            } catch {
                self?.store.say("That part was not saved. The recording it comes from is unchanged.")
            }
        }
    }

    private func rename(_ id: String, to typed: String) {
        guard let found = find(id) else { return }
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != RoomSessions.name(of: found, room: RoomSessions.room(of: found, in: store.rooms())) else { return }
        // This recording alone; the web library only when it is the only one in its folder.
        sender.rename(found.file, to: name,
                      alone: !recordings.contains(where: { $0.folder.path == found.folder.path && $0.id != id }))
        list.rename(id, to: name)
        if watching?.id == id { watching?.name = name }
        store.changed()
    }

    private func saveCopy(_ id: String) {
        guard let found = find(id), sayHalfWritten(found.file) else { return }
        if let why = RoomEditRender.refusal(for: found.file) { return store.say(why + " Nothing was saved.") }
        if RoomSaveCopy.app.underWay(found.file) { return }
        let panel = NSSavePanel()
        let name = RoomSessions.name(of: found, room: RoomSessions.room(of: found, in: store.rooms()))
        panel.nameFieldStringValue = SessionFolders.sanitizedClassName(name) + "." + found.file.pathExtension
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let target = panel.url, target != found.file else { return }
        // The panel has already asked about replacing.
        RoomSaveCopy.app.copy(found.file, name: name, to: target)
    }

    /// A file still being recorded or saved would be copied broken. True when this one is whole.
    private func sayHalfWritten(_ file: URL) -> Bool {
        guard sender.isBeingWritten(file) else { return true }
        store.say("It is still being recorded or saved. Save a copy once that is done.")
        return false
    }

    func link(_ recording: RoomRecordingFile) -> String? {
        // A link to a deleted video says only that.
        if facts.places[recording.file] == .deletedFromCloud { return nil }
        if let open = RoomSender.anyone(of: recording.file), !open.link.isEmpty { return open.link }
        guard let record = ShareController.loaded?.record(for: recording.folder.path), record.lastUpdated != nil else { return nil }
        return ShareModalRules.pageLink(origin: QuestionsRules.serviceOrigin, sessionID: record.sessionID)
    }

    // MARK: Delete, for a room

    /// What goes on being watched of a room's recordings.
    func watched(_ files: [URL]) -> RoomStillWatched { sender.watched(files) }

    func stopSharing(_ files: [URL], thenDelete delete: @escaping () -> Void) {
        deleter.stopSharing(files, thenDelete: delete)
    }
}
