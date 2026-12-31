//
//  RoomSessionsSendHeld.swift
//  Greenroom Rooms
//
//  An edit is owed until the cloud holds it: what tells that it does, what is kept beside the recording until then,
//  the link a moved folder takes with it, and why an edit could not be made.
//

import AVFoundation

extension RoomSender {

    // MARK: Whether the cloud holds the edit

    /// Kept from the moment the edited video is made until the cloud holds it, so a quit, a cancel or a failure
    /// forgets nothing. (`owedMark` goes earlier: with it there, a copy takes no video at all.)
    nonisolated static func unsentMark(of take: URL) -> URL {
        owedMark(of: take).deletingPathExtension().appendingPathExtension("unsent")
    }

    /// The edited video is made. A rename needs no free space, so a full disk keeps the mark.
    static func keepUnsent(_ take: URL) {
        let owed = owedMark(of: take), unsent = unsentMark(of: take)
        try? FileManager.default.removeItem(at: unsent)
        guard (try? FileManager.default.moveItem(at: owed, to: unsent)) == nil else { return }
        makeEditFolder(for: unsent)
        try? Data().write(to: unsent)
        try? FileManager.default.removeItem(at: owed)
    }

    /// Said by the mark while a copy the person stopped waits for them: nothing starts it again by itself.
    static func noteStopped(_ take: URL) { try? Data("stopped".utf8).write(to: unsentMark(of: take)) }

    static func wasStopped(_ take: URL) -> Bool { (try? Data(contentsOf: unsentMark(of: take))) == Data("stopped".utf8) }

    nonisolated static func isVideo(_ file: ShareFile) -> Bool {
        ["mp4", "mov", "m4v", "mkv"].contains((file.path as NSString).pathExtension.lowercased())
    }

    /// The edited videos already hashed, by path, size and when written: the card asks at each change.
    private static var hashed: [String: String] = [:]

    private static func hash(of edited: URL, size: Int64) -> String {
        let written = (try? FileManager.default.attributesOfItem(atPath: edited.path))?[.modificationDate] as? Date
        let key = "\(edited.path)|\(size)|\(written?.timeIntervalSinceReferenceDate ?? 0)"
        if let known = hashed[key] { return known }
        let made = ShareScanner.hash(edited, size: size)
        hashed[key] = made
        return made
    }

    /// Whether this file of a cloud copy is the edited video as it is on this Mac now.
    private static func isEdit(_ file: ShareFile, of take: URL) -> Bool {
        let edited = editedFile(of: take)
        guard file.path.precomposedStringWithCanonicalMapping
                == ("shared edit/" + edited.lastPathComponent).precomposedStringWithCanonicalMapping,
              let size = (try? FileManager.default.attributesOfItem(atPath: edited.path))?[.size] as? NSNumber,
              size.int64Value == file.size else { return false }
        return hash(of: edited, size: file.size) == file.hash
    }

    /// The copy finished, and its one video is the recording as it is edited now.
    static func cloudHolds(_ take: URL, _ record: ShareRecord?) -> Bool {
        guard let record, record.lastUpdated != nil, !record.jobOpen, !record.stopped, record.lastProblem == nil,
              !isBehind(take), !RoomShareEditedOnly.isOutdated(take) else { return false }
        let videos = record.uploaded.filter(isVideo)
        return videos.count == 1 && isEdit(videos[0], of: take)
    }

    /// There is an edited video, and the cloud holds some other one.
    static func holdsEarlier(_ take: URL, _ record: ShareRecord?) -> Bool {
        guard FileManager.default.fileExists(atPath: editedFile(of: take).path) else { return false }
        return record?.uploaded.contains { isVideo($0) && !isEdit($0, of: take) } == true
    }

    /// The card's button: a copy that was stopped or failed goes again only when the person says.
    func sendEdit() {
        guard let subject, card?.offersEdit == true else { return }
        if subject.received { return sendBack(subject) }
        wrong = nil
        // People an earlier run was still waiting to add go with it.
        if let account = backend().account, let held = Self.held(of: subject.file)[account], waiting[subject.file] == nil {
            waiting[subject.file] = (subject, account, held)
        }
        prepare(subject, after: 0)
    }

    /// "Try again" after a copy that failed: the same people, nobody added.
    func retry() {
        guard let subject, card?.offersRetry == true else { return }
        wrong = nil
        share(subject, [])
    }

    static let otherRecordingWords = "This shares its folder with a recording that has a link, and the link shows that "
        + "recording\u{2019}s edit only. This one is not sent with it. Save it as a file instead."

    /// The folder's cloud copy is this recording's edited video alone, whatever else has been recorded into the
    /// folder since: its link still follows its edit.
    func owns(_ subject: Subject) -> Bool {
        RoomShareEditedOnly.cloudIsEditedOnly(URL(fileURLWithPath: subject.folder))
            && FileManager.default.fileExists(atPath: Self.editedFile(of: subject.file).path)
    }

    /// The folder's cloud copy is some other recording's edit.
    func anothersCopy(_ subject: Subject) -> Bool {
        let folder = URL(fileURLWithPath: subject.folder)
        return subject.others > 0 && RoomShareEditedOnly.cloudIsEditedOnly(folder) && !owns(subject)
    }

    /// In the cloud, edited, and no video was ever made of the edit (it was edited before the copy existed).
    func neverMade(_ subject: Subject) -> Bool {
        guard let record = backend().record(for: subject.folder), !record.stopped,
              record.lastUpdated != nil || record.jobOpen, !subject.received,
              subject.others == 0, !FileManager.default.fileExists(atPath: Self.editedFile(of: subject.file).path)
        else { return false }
        return backend().isEdited(subject.file)
    }

    /// A copy that finished while the app is open, of a recording whose edit was never made.
    func catchUp(_ subject: Subject) {
        if neverMade(subject) { resume(subject) }
    }

    /// "Upload again": a new copy of the recording as it is edited now, for the people who have it. Only a press
    /// comes here. False when it could not start.
    @discardableResult func uploadAgain(_ subject: Subject) async -> Bool {
        let backend = backend(), file = subject.file
        guard backend.gone(folder: subject.folder).video,
              await backend.startNewCopy(folder: subject.folder, title: subject.name, length: subject.length) else { return false }
        wrong = nil
        failed[file] = nil
        unmade[file] = nil
        // A folder with other recordings has no edit of this one's to send.
        if (subject.others == 0 || owns(subject)) && isStale(subject) {
            markOwed(file)
            prepare(subject, after: 0)
        } else if !(await backend.update(folder: subject.folder)) {
            wrong = "The upload could not start. Try again."
        }
        changed()
        return true
    }

    /// What the edit was when it could not be made or sent: by itself it is tried again only once that changes.
    static func stamp(_ file: URL) -> String {
        let changed = (try? FileManager.default.attributesOfItem(atPath: RoomEditStore.url(for: file).path))?[.modificationDate]
        return RoomOldEdit.signature(file) + "|" + String((changed as? Date)?.timeIntervalSince1970 ?? 0)
    }

    // MARK: A moved or renamed folder

    nonisolated static func sessionMark(of take: URL) -> URL {
        owedMark(of: take).deletingPathExtension().appendingPathExtension("cloudid")
    }

    /// The record of `session` whose folder is really gone. One on a drive that is not connected takes the folder
    /// around it with it, and is not gone.
    nonisolated static func adoptable(_ session: String, among records: [ShareRecord], to folder: String) -> ShareRecord? {
        records.first { record in
            let parent = (record.folderPath as NSString).deletingLastPathComponent
            return record.sessionID == session && record.folderPath != folder && parent != "/Volumes"
                && ShareEngine.hasFolder(parent) && !listed(record.folderPath, in: parent)
        }
    }

    /// Whether the folder is there under exactly this name: on a disk that ignores letter case, a path asked for by
    /// its old name still "exists" after such a rename. A parent that can't be listed keeps its records.
    nonisolated private static func listed(_ path: String, in parent: String) -> Bool {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: parent) else { return true }
        let name = (path as NSString).lastPathComponent.precomposedStringWithCanonicalMapping
        return names.contains { $0.precomposedStringWithCanonicalMapping == name }
    }

    /// Keeps the session's id beside a recording that is in the cloud, and takes the record back when its folder
    /// has been moved. Records are kept by path.
    func follow(_ subject: Subject) {
        guard !subject.received else { return }
        let mark = Self.sessionMark(of: subject.file)
        if let session = backend().record(for: subject.folder)?.sessionID {
            guard kept[subject.file] != session else { return }
            kept[subject.file] = session
            Self.makeEditFolder(for: mark)
            try? Data(session.utf8).write(to: mark, options: .atomic)
        } else if let session = try? String(contentsOf: mark, encoding: .utf8),
                  backend().adopt(session: session, folder: subject.folder) {
            changed()
        }
    }

    /// After a read of the list. Only folders that are shared are followed: one with a share record that is not yet
    /// noted beside the recording, or with a note and no record (a folder moved or renamed since). The notes were read
    /// with the list, off the main thread.
    func followShared(_ all: [RoomRecordingFile], records: [String: ShareRecord], notes: [URL: String],
                      subject: (RoomRecordingFile) -> Subject) {
        for recording in all {
            if let session = records[recording.folder.path]?.sessionID {
                if notes[recording.file] == session { kept[recording.file] = session }
                if kept[recording.file] == session { continue }
            } else if notes[recording.file] == nil { continue }
            follow(subject(recording))
        }
    }

    // MARK: Why an edit could not be made

    /// Nil when there is nothing plain to say.
    nonisolated static func why(_ error: Error) -> String? {
        if let said = (error as? LocalizedError)?.errorDescription { return said.hasSuffix(".") ? said : said + "." }
        let found = error as NSError
        let under = found.userInfo[NSUnderlyingErrorKey] as? NSError
        for one in [found, under].compactMap({ $0 }) {
            switch (one.domain, one.code) {
            case (NSCocoaErrorDomain, NSFileWriteOutOfSpaceError), (NSPOSIXErrorDomain, Int(ENOSPC)),
                 (AVFoundationErrorDomain, AVError.diskFull.rawValue):
                return "There is not enough free space on this Mac."
            case (NSCocoaErrorDomain, NSFileWriteNoPermissionError), (NSCocoaErrorDomain, NSFileWriteVolumeReadOnlyError),
                 (NSPOSIXErrorDomain, Int(EACCES)), (NSPOSIXErrorDomain, Int(EROFS)):
                return "Greenroom is not allowed to write in this recording\u{2019}s folder."
            default: break
            }
        }
        return found.domain == AVFoundationErrorDomain ? found.localizedFailureReason : nil
    }
}
