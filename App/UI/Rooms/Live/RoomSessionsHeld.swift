//
//  RoomSessionsHeld.swift
//  Greenroom Rooms
//
//  Sessions with no full video, as the everyday app left them: clips, notes, chat, a transcript, a report or links.
//  Each is one row of the list. Also the videos lying loose in a recordings folder itself, from before every session
//  had a folder. Read only for folders that hold no recording. Foundation only, test-compiled.
//

import Foundation

struct RoomHeldSession: Equatable {
    var folder: URL
    var date: Date
    /// The name in its session.json.
    var title: String? = nil
    var libraryID: String? = nil
    /// Its videos the player opens.
    var videos: [URL] = []
    /// "2 clips", "Notes and chat".
    var holds: String
    /// The loose videos of a recordings folder: that folder is never deleted.
    var loose = false

    var id: String { RoomHeld.prefix + folder.path }
    var folderName: String { folder.lastPathComponent }
}

enum RoomHeld {
    static let prefix = "held:"
    static func isHeld(_ id: String) -> Bool { id.hasPrefix(prefix) }

    static let looseName = "Earlier recordings"
    static let looseDelete = "Delete these in Finder."

    private static let videoTypes: Set<String> = ["mov", "mp4", "mkv", "m4v"]
    /// Videos the player here does not open.
    static func opens(_ file: URL) -> Bool { file.pathExtension.lowercased() != "mkv" }

    private static let keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey, .creationDateKey,
                                                    .contentModificationDateKey]

    private static func list(_ folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                       options: [.skipsHiddenFiles])) ?? [])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func values(_ url: URL) -> URLResourceValues? { try? url.resourceValues(forKeys: keys) }
    private static func isVideo(_ url: URL) -> Bool {
        videoTypes.contains(url.pathExtension.lowercased()) && values(url)?.isDirectory == false
    }
    private static func isClip(_ url: URL) -> Bool {
        url.lastPathComponent.hasPrefix("Clip ") || url.lastPathComponent.hasPrefix("Replay ")
    }

    /// A folder with no recording in it. nil when it is empty, holds only the app\u{2019}s own small files, or is still
    /// being filled: a take under way, or a download (`.part`).
    static func read(_ folder: URL) -> RoomHeldSession? {
        let files = list(folder)
        guard !files.contains(where: { $0.pathExtension == "part" }), !RoomDeleteRules.beingRecorded(folder) else { return nil }
        var clips: [URL] = [], other: [URL] = [], found: [URL] = []
        var notes = false, chat = false, transcript = false, questions = false, report = false, links = false
        for file in files {
            let name = file.lastPathComponent
            if isVideo(file) {
                if isClip(file) { clips.append(file) } else { other.append(file) }
                continue
            }
            if name == "clips", values(file)?.isDirectory == true {
                clips += list(file).filter(isVideo)
                continue
            }
            // An empty list in a file is two characters.
            guard (values(file)?.fileSize ?? 0) > 2, values(file)?.isDirectory == false else { continue }
            if name == "notes.jsonl" { notes = true }
            else if name == "chat.jsonl" || [".chat.txt", ".chat.json", ".chat.jsonl"].contains(where: name.hasSuffix) { chat = true }
            else if name == "transcript.txt" || name == "analysis-transcript.txt" { transcript = true }
            else if name.hasSuffix(".questions.json") || name.hasSuffix(".questions.jsonl") { questions = true }
            else if name == "analysis.json" || name == "report.md" { report = true }
            else if name == "cues.txt" { links = true }
            else { continue }
            found.append(file)
        }
        var metadata: SessionMetadata?
        if files.contains(where: { $0.lastPathComponent == SessionMetadata.fileName }) {
            metadata = SessionMetadata.load(in: folder)
            links = links || metadata?.links.isEmpty == false
        }
        let rest = [(notes, "notes"), (chat, "chat"), (transcript, "transcript"), (questions, "questions"),
                    (report, "report"), (links, "links")].filter(\.0).map(\.1)
        let holds = words(videos: other.count, clips: clips.count, rest: rest)
        guard !holds.isEmpty else { return nil }
        let videos = clips + other
        let title = metadata?.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let made = values(folder)
        return RoomHeldSession(folder: folder,
                               date: made?.creationDate ?? made?.contentModificationDate
                                   ?? (videos + found).compactMap { values($0)?.creationDate }.min() ?? .distantPast,
                               title: title?.isEmpty == false ? title : nil, libraryID: metadata?.library?.id,
                               videos: videos.filter(opens), holds: holds)
    }

    /// The videos in a recordings folder itself and in its own `clips` folder, as one row.
    static func loose(in root: URL) -> RoomHeldSession? {
        let top = list(root)
        let here = top.filter(isVideo)
        let clips = here.filter(isClip)
            + (top.contains { $0.lastPathComponent == "clips" } ? list(root.appendingPathComponent("clips")).filter(isVideo) : [])
        let takes = here.filter { !isClip($0) }
        let videos = takes + clips
        guard !videos.isEmpty else { return nil }
        return RoomHeldSession(folder: root,
                               date: videos.compactMap { values($0)?.contentModificationDate }.max() ?? .distantPast,
                               title: looseName, videos: videos.filter(opens),
                               holds: words(videos: takes.count, clips: clips.count, rest: []), loose: true)
    }

    /// "2 clips", "Notes and chat", "2 clips, notes and chat". Empty for nothing.
    static func words(videos: Int, clips: Int, rest: [String]) -> String {
        var parts: [String] = []
        if videos > 0 { parts.append(RoomsWords.count(videos, "video")) }
        if clips > 0 { parts.append(RoomsWords.count(clips, "clip")) }
        parts += rest
        guard let last = parts.last else { return "" }
        let text = parts.count == 1 ? last : "\(parts.dropLast().joined(separator: ", ")) and \(last)"
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    // MARK: Rows

    static func name(of held: RoomHeldSession, room: SavedRoom?) -> String {
        held.title ?? room?.name ?? RoomSessions.plainName(held.folderName)
    }

    static func row(_ held: RoomHeldSession, rooms: [SavedRoom], now: Date = Date(),
                    calendar: Calendar = .current) -> RoomRecording {
        let room = held.loose ? nil : rooms.first { $0.sessionIDs.contains(held.folderName) }
        let shared = held.folder.deletingLastPathComponent().lastPathComponent == "Shared"
        return RoomRecording(id: held.id, name: name(of: held, room: room),
                             when: RoomSessions.when(held.date, now: now, calendar: calendar),
                             place: (shared ? RoomRecordingPlace.sharedWithYou : .thisMac).words,
                             roomID: room?.id, roomName: room?.name,
                             deleteBlocked: held.loose ? looseDelete : nil,
                             watchable: !held.videos.isEmpty, holds: held.holds)
    }

    /// Its videos, as the Watch page lists clips.
    static func clipRows(_ held: RoomHeldSession) -> [RoomClipRow] {
        held.videos.map {
            RoomClipRow(id: $0.path, at: "", length: "", file: $0, title: $0.deletingPathExtension().lastPathComponent)
        }
    }

    /// Those the cloud does not already list: a session is one row.
    static func shown(_ held: [RoomHeldSession], besides cloud: [AccountRules.Row]) -> [RoomHeldSession] {
        guard !cloud.isEmpty else { return held }
        let ids = Set(cloud.map(\.id))
        let keys = Set(cloud.compactMap { $0.cloud?.key }.filter { !$0.isEmpty })
        return held.filter {
            !($0.libraryID.map(ids.contains) ?? false) && !keys.contains(CarrierRules.packageKey(folderName: $0.folderName))
        }
    }

    static func deleteQuestion(name: String, when: String, inCloud: Bool) -> RoomDeleteQuestion {
        let date = when.hasPrefix("Today") || when.hasPrefix("Yesterday") ? when.prefix(1).lowercased() + when.dropFirst() : when
        return RoomDeleteQuestion(title: "Delete this folder?",
                                  text: "\(name), \(date). Its folder goes to the Trash, with everything saved in it."
                                      + " The space comes back when the Trash is emptied."
                                      + (inCloud ? " A copy in your cloud stays." : ""),
                                  button: "Delete")
    }

    static func deleteVideoQuestion(_ name: String) -> RoomDeleteQuestion {
        RoomDeleteQuestion(title: "Delete this video?", text: "\u{201C}\(name)\u{201D} goes to the Trash.", button: "Delete")
    }
}
