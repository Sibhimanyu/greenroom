//
//  RoomSessions.swift
//  Greenroom Rooms
//
//  The rules of the recordings list: one row for each recording (one Record to Stop), whether its folder holds one
//  (every new one) or several (made before). Nothing is moved, renamed or rewritten to show them that way.
//  Foundation only, test-compiled. RoomSessionsReader says which folders there are.
//

import Foundation

/// One recording file.
struct RoomRecordingFile: Equatable {
    var file: URL
    var date: Date
    var bytes: Int64
    /// The name someone gave this recording.
    var name: String?
    /// The name its folder carries.
    var folderTitle: String?
    /// The web library's row for its folder.
    var libraryID: String? = nil
    /// Who was there, you first.
    var people: [String] = []
    /// Recovered after Greenroom closed in the middle of it.
    var endedEarly = false

    var id: String { file.path }
    var folder: URL { file.deletingLastPathComponent() }
    /// What a room keeps (`SavedRoom.sessionIDs`).
    var folderName: String { folder.lastPathComponent }
}

/// Where a recording is, from what the app already holds.
enum RoomRecordingPlace: Equatable {
    case thisMac
    case recordingNow
    case saving
    case copying(percent: Int)
    case cloud
    case waitingToCopy
    case copyStopped
    case shared(people: Int)
    case sharedWithYou
    case gettingReady
    /// A link to the whole folder, which an edit is not sent to.
    case sharedUnedited(Int)
    /// Deleted in WorkDrive, or on YouTube, not from here.
    case deletedFromCloud
    case deletedFromYouTube

    var isGone: Bool { self == .deletedFromCloud || self == .deletedFromYouTube }

    var words: String {
        switch self {
        case .thisMac: return "On this Mac"
        case .recordingNow: return "Recording now"
        case .saving: return "Still saving"
        case .copying(let percent): return "Uploading, \(percent)%"
        case .cloud: return "In your cloud"
        case .waitingToCopy: return "Waiting to upload"
        case .copyStopped: return "Upload did not finish"
        case .shared(let people): return "\(RoomsWords.count(people, "person", "people")) can watch"
        case .sharedWithYou: return "Shared with you"
        case .gettingReady: return "Getting your video ready"
        case .sharedUnedited(let people): return "\(RoomsWords.count(people, "person", "people")) can watch it without your edit"
        case .deletedFromCloud: return RoomGoneRules.cloudWords
        case .deletedFromYouTube: return RoomGoneRules.youtubeWords
        }
    }
}

/// What arrives after the files are listed.
struct RoomRecordingFacts: Equatable {
    var seconds: [URL: Double] = [:]
    var places: [URL: RoomRecordingPlace] = [:]
}

/// What Delete does to one recording: its whole folder when it is the only one there, else these files alone.
enum RoomRecordingRemoval: Equatable {
    case folder(URL)
    /// The recording first, then what belongs to it and to nothing else.
    case files([URL])
}

enum RoomSessions {

    // MARK: Reading a folder

    /// The folder's recordings, oldest first; empty for a folder that is gone or holds none. `isRecording` is the
    /// app's rule for which files count.
    static func read(_ folder: URL, isRecording: (URL) -> Bool) -> [RoomRecordingFile] {
        let keys: Set<URLResourceKey> = [.creationDateKey, .contentModificationDateKey, .fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])) ?? []
        let found = files.filter(isRecording)
        guard !found.isEmpty else { return [] }
        let metadata = SessionMetadata.load(in: folder)
        return found.map { file -> RoomRecordingFile in
            let values = try? file.resourceValues(forKeys: keys)
            return RoomRecordingFile(file: file,
                                     date: values?.creationDate ?? values?.contentModificationDate ?? .distantPast,
                                     bytes: Int64(values?.fileSize ?? 0),
                                     name: trimmed(metadata.name(for: file)), folderTitle: trimmed(metadata.title),
                                     libraryID: metadata.library?.id,
                                     endedEarly: metadata.recovered?[file.lastPathComponent] != nil)
        }.sorted { ($0.date, $0.file.lastPathComponent) < ($1.date, $1.file.lastPathComponent) }
    }

    private static func trimmed(_ text: String?) -> String? {
        let value = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? nil : value
    }

    /// `Hall talk - 2026-09-18 10-44` is `Hall talk`.
    static func plainName(_ folderName: String) -> String {
        guard let stamp = folderName.range(of: #" - \d{4}-\d{2}-\d{2} \d{2}-\d{2}( \(\d+\))?$"#, options: .regularExpression),
              stamp.lowerBound > folderName.startIndex else { return folderName }
        return String(folderName[..<stamp.lowerBound])
    }

    /// How many recordings each folder holds, by folder path: counted once for a whole list.
    static func counts(_ all: [RoomRecordingFile]) -> [String: Int] {
        var seen: Set<String> = []
        var counts: [String: Int] = [:]
        for recording in all where seen.insert(recording.id).inserted { counts[recording.folder.path, default: 0] += 1 }
        return counts
    }

    // MARK: Rows

    static func room(of recording: RoomRecordingFile, in rooms: [SavedRoom]) -> SavedRoom? {
        rooms.first { $0.sessionIDs.contains(recording.folderName) }
    }

    /// The recording's own name, else its folder's, else its room's.
    static func name(of recording: RoomRecordingFile, room: SavedRoom?) -> String {
        recording.name ?? recording.folderTitle ?? room?.name ?? plainName(recording.folderName)
    }

    static func row(_ recording: RoomRecordingFile, rooms: [SavedRoom], facts: RoomRecordingFacts,
                    now: Date = Date(), calendar: Calendar = .current) -> RoomRecording {
        row(recording, room: room(of: recording, in: rooms), facts: facts, now: now, calendar: calendar)
    }

    private static func row(_ recording: RoomRecordingFile, room: SavedRoom?, facts: RoomRecordingFacts,
                            now: Date, calendar: Calendar) -> RoomRecording {
        let place = facts.places[recording.file] ?? .thisMac
        return RoomRecording(id: recording.id, name: name(of: recording, room: room),
                             when: when(recording.date, now: now, calendar: calendar),
                             length: length(facts.seconds[recording.file]) ?? "",
                             place: place.words,
                             roomID: room?.id, roomName: room?.name, people: recording.people,
                             note: recording.endedEarly ? RoomShownRules.endedEarlyLine : nil,
                             gone: place.isGone, offersUploadAgain: place == .deletedFromCloud)
    }

    /// Each folder's room, found once for a whole list; the first room that keeps it, as `room(of:in:)` says.
    private static func byFolder(_ rooms: [SavedRoom]) -> [String: SavedRoom] {
        var index: [String: SavedRoom] = [:]
        for room in rooms {
            for folder in room.sessionIDs where index[folder] == nil { index[folder] = room }
        }
        return index
    }

    /// Every recording, newest first.
    static func rows(_ all: [RoomRecordingFile], rooms: [SavedRoom], facts: RoomRecordingFacts,
                     now: Date = Date(), calendar: Calendar = .current) -> [RoomRecording] {
        let index = byFolder(rooms)
        return all.map { ($0.date, row($0, room: index[$0.folderName], facts: facts, now: now, calendar: calendar)) }
            .sorted { ($0.0, $0.1.id) > ($1.0, $1.1.id) }.map(\.1)
    }

    // MARK: Only in the cloud

    /// The person's own sessions with a finished cloud copy and no recording on this Mac.
    static func cloudOnly(_ rows: [AccountRules.Row], local: [RoomRecordingFile]) -> [AccountRules.Row] {
        let keys = Set(local.map { CarrierRules.packageKey(folderName: $0.folderName) })
        let ids = Set(local.compactMap(\.libraryID))
        return rows.filter { row in
            guard row.mine, let cloud = row.cloud, cloud.ready else { return false }
            return !ids.contains(row.id) && !(keys.contains(cloud.key) && !cloud.key.isEmpty)
        }
    }

    static func cloudRow(_ row: AccountRules.Row, rooms: [SavedRoom], now: Date = Date(),
                         calendar: Calendar = .current) -> RoomRecording {
        if !row.mine { return sharedRow(row, now: now, calendar: calendar) }
        let key = row.cloud?.key ?? ""
        let room = key.isEmpty ? nil : rooms.first { $0.sessionIDs.contains { CarrierRules.packageKey(folderName: $0) == key } }
        // Nothing of it is on this Mac, so there is nothing to upload again.
        let video = row.cloud?.gone == true
        let place = video ? RoomGoneRules.cloudWords : row.youtubeGone ? RoomGoneRules.youtubeWords : "Only in your cloud"
        return RoomRecording(id: cloudPrefix + row.id, name: trimmed(row.title) ?? room?.name ?? "Recording",
                             when: when(row.started, now: now, calendar: calendar),
                             length: length(row.cloud?.lengthSeconds) ?? "", place: place,
                             roomID: room?.id, roomName: room?.name, cloudOnly: true, gone: video || row.youtubeGone,
                             watchable: !video)
    }

    static let cloudPrefix = "cloud:"

    /// Every kind, newest first.
    static func rows(_ all: [RoomRecordingFile], cloud: [AccountRules.Row], held: [RoomHeldSession] = [],
                     rooms: [SavedRoom], facts: RoomRecordingFacts, now: Date = Date(), calendar: Calendar = .current) -> [RoomRecording] {
        let index = byFolder(rooms)
        let local = all.map { ($0.date, row($0, room: index[$0.folderName], facts: facts, now: now, calendar: calendar)) }
        let away = cloud.map { ($0.started, cloudRow($0, rooms: rooms, now: now, calendar: calendar)) }
        let bare = RoomHeld.shown(held, besides: cloud.filter(\.mine))
            .map { ($0.date, RoomHeld.row($0, rooms: rooms, now: now, calendar: calendar)) }
        return (local + away + bare).sorted { ($0.0, $0.1.id) > ($1.0, $1.1.id) }.map { $0.1 }
    }

    /// "05:12", "1:02:40"; nil when not known.
    static func length(_ seconds: Double?) -> String? {
        guard let seconds, seconds.isFinite, seconds > 0 else { return nil }
        return RoomsClock.mmss(Int(seconds.rounded()))
    }

    /// "Today, 10:16", "Friday, 9:02", "2 December, 16:00", "2 December 2024, 16:00".
    static func when(_ date: Date, now: Date, calendar: Calendar) -> String {
        let ago = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        let day: String
        if ago == 0 { day = "Today" }
        else if ago == 1 { day = "Yesterday" }
        else if ago > 1 && ago < 7 { day = format(date, "EEEE", calendar) }
        else {
            let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
            day = format(date, sameYear ? "d MMMM" : "d MMMM yyyy", calendar)
        }
        return "\(day), \(format(date, "H:mm", calendar))"
    }

    /// Made once for each pattern and calendar: making one costs more than the row it is for.
    private static var formatters: [String: DateFormatter] = [:]

    private static func format(_ date: Date, _ pattern: String, _ calendar: Calendar) -> String {
        let key = "\(pattern)|\(calendar.identifier)|\(calendar.timeZone.identifier)"
        if let made = formatters[key] { return made.string(from: date) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = pattern
        formatters[key] = formatter
        return formatter.string(from: date)
    }

    // MARK: Delete

    /// `others` are the other recordings in the same folder; `clipExports` the clip files cut from a recording.
    static func removal(of take: URL, others: [URL], clipExports: (URL) -> [URL],
                        fileManager fm: FileManager = .default) -> RoomRecordingRemoval {
        guard !others.isEmpty else { return .folder(take.deletingLastPathComponent()) }
        func owned(_ recording: URL) -> [URL] {
            TakeFiles.owned(by: recording) + [PeopleRules.folder(for: recording)]
                // Its edited video and its link's marks: left there, the folder's cloud copy would still take them.
                + [RoomSender.editedFile(of: recording), RoomSender.owedMark(of: recording),
                   RoomSender.waitingMark(of: recording), RoomSender.anyoneMark(of: recording),
                   RoomSender.oldMark(of: recording), RoomSender.unsentMark(of: recording),
                   RoomSender.sessionMark(of: recording)]
                + [RoomJoined.folder(of: recording)]
                + DraftAside.copies(of: recording, fileManager: fm) + RoomOldEdit.setAside(of: recording, fileManager: fm)
                + clipExports(recording)
        }
        // Two files with one name and different endings share their side files: those stay.
        let kept = Set((others + others.flatMap(owned)).map { $0.standardizedFileURL.path })
        let mine = owned(take).filter { fm.fileExists(atPath: $0.path) && !kept.contains($0.standardizedFileURL.path) }
        return .files([take] + mine)
    }

    /// What these files and folders take on disk: all that is inside a folder, hidden files too.
    static func bytes(of removal: RoomRecordingRemoval, fileManager fm: FileManager = .default) -> Int64 {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
        func size(_ url: URL) -> Int64 {
            let values = try? url.resourceValues(forKeys: keys)
            return values?.isRegularFile == true ? Int64(values?.fileSize ?? 0) : 0
        }
        func all(_ url: URL) -> Int64 {
            guard let inside = fm.enumerator(at: url, includingPropertiesForKeys: Array(keys)) else { return size(url) }
            var total = size(url)
            for case let file as URL in inside { total += size(file) }
            return total
        }
        switch removal {
        case .folder(let folder): return all(folder)
        case .files(let files): return files.reduce(0) { $0 + all($1) }
        }
    }

    /// `inCloud`: its folder has a copy in the cloud. For one of several, updating that copy takes this one out of it
    /// (`ShareDiffRules.plan` removes what is no longer in the folder); until then it stays.
    static func deleteQuestion(name: String, when: String, removal: RoomRecordingRemoval,
                               inCloud: Bool = false, editedOnly: Bool = false,
                               watched: RoomStillWatched = .init(), savingCopy: Bool = false,
                               editorWork: Bool = false, usedBy: [String] = []) -> RoomDeleteQuestion {
        // Recordings that have this one in their edit (`RoomJoined`): they cannot be saved or sent with it gone.
        let used = usedBy.isEmpty ? nil
            : usedBy.count == 1 ? "\u{201C}\(usedBy[0])\u{201D} uses it and will lose that part."
            : "\(usedBy.count) other recordings use it and will lose that part."
        let stops = [savingCopy ? "The copy being saved is stopped." : nil,
                     editorWork ? "Anything the editor is still making with it stops." : nil]
            .compactMap { $0 }.joined(separator: " ")

        let date = when.hasPrefix("Today") || when.hasPrefix("Yesterday") ? when.prefix(1).lowercased() + when.dropFirst() : when
        var several = false
        if case .files = removal { several = true }
        let still = watched.deletingARecording(withOthers: several)
        let space = " The space comes back when the Trash is emptied."
        // Shared with people: short, with the two ways to delete.
        if watched.peopleMayWatch, let still {
            var text = "\(name), \(date), goes to the Trash.\(space)\n\n\(still)"
            if editedOnly && !several { text += "\n\nThe original goes with it: your cloud has only the edited video." }
            if let used { text += "\n\n" + used }
            if !stops.isEmpty { text += "\n\n" + stops }
            return RoomAskFirst.deleteRecording(text, shared: true)
        }
        var text = "\(name), \(date). It goes to the Trash"
        if case .folder = removal {
            text += ", with everything saved with it." + space
            if editedOnly {
                text += " The copy in your cloud holds only the edited video, so the original goes with this."
            } else if inCloud {
                text += " A copy in your cloud stays."
            }
        } else {
            text += ", with its chat, clips and edits. Your other recordings stay." + space
            if inCloud { text += " A copy in your cloud stays until you update that copy." }
        }
        if let still { text += " " + still }
        if let used { text += " " + used }
        if !stops.isEmpty { text += " " + stops }
        return RoomAskFirst.deleteRecording(text)
    }

    /// To the Trash, never unlinked. The recording goes first: if it cannot, nothing else does.
    /// A copy at `target`. What was there is replaced only once the new copy is whole, so a full disk, or a
    /// target that is the recording itself under another spelling, loses nothing.
    static func saveCopy(_ source: URL, to target: URL, fileManager fm: FileManager = .default) throws {
        guard fm.fileExists(atPath: target.path) else {
            // Half a copy left by a full drive would pass for a whole one.
            do { return try fm.copyItem(at: source, to: target) }
            catch {
                try? fm.removeItem(at: target)
                throw error
            }
        }
        let spare = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
        defer { try? fm.removeItem(at: spare) }
        let draft = spare.appendingPathComponent(target.lastPathComponent)
        try fm.copyItem(at: source, to: draft)
        _ = try fm.replaceItemAt(target, withItemAt: draft)
    }

    static func trash(_ files: [URL], fileManager fm: FileManager = .default) throws {
        guard let take = files.first else { return }
        try fm.trashItem(at: take, resultingItemURL: nil)
        for extra in files.dropFirst() { try? fm.trashItem(at: extra, resultingItemURL: nil) }
    }
}
