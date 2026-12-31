//
//  RoomSessionsScan.swift
//  Greenroom Rooms
//
//  Everything the recordings list needs from the disk, read in one pass off the main thread, and what the Watch
//  page says about one recording. Foundation only, test-compiled.
//

import Foundation

struct RoomRecordingsScan: Equatable {
    var files: [RoomRecordingFile] = []
    /// By folder path: the recording being written there.
    var markers: [String: TakeMarker] = [:]
    /// By folder path: the cloud link the person deleted.
    var deletedLinks: [String: String] = [:]
    /// Recordings whose sent link is still behind their edit.
    var owed: Set<URL> = []
    /// The cloud session noted beside a recording that has been shared (`RoomSender.follow`).
    var cloudMarks: [URL: String] = [:]
    /// Drives that hold a recordings folder and are not connected, by name.
    var awayDrives: [String] = []
    /// Sessions with no full video (`RoomHeld`).
    var held: [RoomHeldSession] = []
}

/// What the Watch page says under its picture.
struct RoomRecordingStory: Equatable {
    struct Question: Equatable {
        var seconds: Double
        var words: String
        var by = ""
    }
    var people: [String] = []
    var questions: [Question] = []
}

enum RoomSessionsScan {

    /// Every session folder of these recordings folders, those in "Shared" (what others sent) included.
    static func folders(in roots: [URL]) -> [URL] {
        func inside(_ folder: URL) -> [URL] {
            ((try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? [])
                .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
        }
        return roots.flatMap { root in
            inside(root).filter { $0.lastPathComponent != "Shared" } + inside(root.appendingPathComponent("Shared"))
        }
    }

    /// `roots`: also their loose videos. `busy`: folders being recorded or saved, never listed as having no video.
    static func scan(_ folders: [URL], roots: [URL] = [], busy: Set<String> = [],
                     isRecording: (URL) -> Bool) -> RoomRecordingsScan {
        var found = RoomRecordingsScan()
        let loose = Set(roots.map { $0.appendingPathComponent("clips").standardizedFileURL.path })
        found.held = roots.compactMap { RoomHeld.loose(in: $0) }
        for folder in folders {
            var files = RoomSessions.read(folder, isRecording: isRecording)
            guard !files.isEmpty else {
                if !busy.contains(folder.standardizedFileURL.path), !loose.contains(folder.standardizedFileURL.path),
                   let held = RoomHeld.read(folder) { found.held.append(held) }
                continue
            }
            for index in files.indices {
                files[index].people = people(of: files[index].file)
                found.cloudMarks[files[index].file] = try? String(contentsOf: RoomSender.sessionMark(of: files[index].file),
                                                                  encoding: .utf8)
                // Behind its edit, or a first link still waiting for it: both are resumed.
                if [RoomSender.owedMark(of: files[index].file), RoomSender.waitingMark(of: files[index].file),
                    RoomSender.unsentMark(of: files[index].file)]
                    .contains(where: { FileManager.default.fileExists(atPath: $0.path) })
                    || RoomShareEditedOnly.isOutdated(files[index].file) || editedWithoutVideo(files[index].file) {
                    found.owed.insert(files[index].file)
                }
            }
            let path = files[0].folder.path
            found.markers[path] = TakeMarkerStore.read(in: folder)
            found.deletedLinks[path] = SessionMetadata.load(in: folder).deletedCloudLink?.id
            found.files += files
        }
        return found
    }

    /// The folders holding a link that owes its edit, found without reading a single recording.
    static func owing(_ folders: [URL]) -> [URL] {
        folders.filter { folder in
            let edits = folder.appendingPathComponent("shared edit").path
            return ((try? FileManager.default.contentsOfDirectory(atPath: edits)) ?? [])
                .contains { $0.hasSuffix(".owed") || $0.hasSuffix(".waiting") || $0.hasSuffix(".unsent") } || RoomShareEditedOnly.hasOutdated(in: folder)
                || ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
                    .contains { RoomShareEditedOnly.isRecording($0) && editedWithoutVideo($0) }
        }
    }

    /// An edit file and no edited video: owed when the folder is in the cloud, which `RoomSender.resume` asks.
    private static func editedWithoutVideo(_ take: URL) -> Bool {
        let edits = [RoomEditStore.url(for: take), take.deletingPathExtension().appendingPathExtension("edit.json")]
        return edits.contains { FileManager.default.fileExists(atPath: $0.path) }
            && !FileManager.default.fileExists(atPath: RoomSender.editedFile(of: take).path)
    }

    /// The guests and laptops that were there while the recording ran, kept beside it.
    static let hereFile = "here.json"

    static func here(in folder: URL) -> [String] {
        (try? JSONDecoder().decode([String].self, from: Data(contentsOf: folder.appendingPathComponent(hereFile)))) ?? []
    }

    /// Adds names; nobody already there is taken off. Written only when there is somebody new.
    static func keepHere(_ names: [String], in folder: URL) {
        var all = here(in: folder)
        let new = names.filter { !$0.isEmpty && !all.contains($0) }
        guard !new.isEmpty else { return }
        for name in new where !all.contains(name) { all.append(name) }
        try? JSONEncoder().encode(all).write(to: folder.appendingPathComponent(hereFile), options: .atomic)
    }

    /// Who was there, you first, from the voices and pictures the recording kept; with no voice or picture of anybody
    /// else, from who was in the room and who wrote in the chat. Empty when it kept none of these.
    static func people(of recording: URL) -> [String] {
        var names: [String] = []
        var you = false
        for voice in VoiceStore.load(for: recording) where voice.beside != true {
            let stem = (voice.file as NSString).deletingPathExtension
            if SharedSoundRules.title(fromStem: stem) != nil { continue }
            if stem.hasSuffix(" (you)") { you = true } else { names.append(voice.name) }
        }
        names += PeopleStore.load(in: PeopleRules.folder(for: recording))?.people.map(\.name) ?? []
        if names.isEmpty {
            let folder = recording.deletingLastPathComponent()
            names = here(in: folder) + ChatLogStore.load(for: recording).filter { !$0.fromMe }.map(\.sender)
            // The recording is yours unless it was sent to you.
            if !names.isEmpty && folder.deletingLastPathComponent().lastPathComponent != "Shared" { you = true }
        }
        var seen: Set<String> = []
        names = names.filter { !$0.isEmpty && seen.insert($0).inserted }
        return (you ? ["You"] : []) + names
    }

    static func story(of recording: URL) -> RoomRecordingStory {
        let events = QuestionLogStore.load(for: recording)
        let end = events.map(\.t).max() ?? 0
        let questions = QuestionTrack.read(events, takeEnd: end).visible
            .map { RoomRecordingStory.Question(seconds: max(0, $0.firstTime ?? 0), words: $0.text,
                                               by: QuestionWords.asker($0)) }
            .sorted { $0.seconds < $1.seconds }
        return RoomRecordingStory(people: people(of: recording), questions: questions)
    }

    /// The feedback kept in a recording's folder, at its place in the file, earliest first. Marks are not feedback,
    /// and a line written with nothing recording has no place in it.
    static func feedback(in folder: URL) -> [RoomWatchDot] {
        ScreenroomNotesFile.load(in: folder)
            .filter { $0.by?.id != RoomMarks.authorID && $0.timedFrom != ScreenroomNote.timedFromSession }
            .map { note in
                let written = note.authorAndWords
                let mine = note.by == nil && written == nil || note.by?.id == CrewRules.hostId
                return RoomWatchDot(seconds: max(0, Double(note.atMs) / 1000), words: written?.text ?? note.text,
                                    isFeedback: true, by: mine ? "You" : written?.name ?? "")
            }
            .sorted { $0.seconds < $1.seconds }
    }

    /// Where each second of the file is in the edited recording, after its cuts and faster stretches; nil for one
    /// that was cut out. With no edit (only reactions drawn in) everything stays where it is.
    @MainActor static func moved(_ seconds: [Double], in take: URL, length: Double) -> [Double?] {
        guard !seconds.isEmpty, length > 0 else { return [] }
        guard RoomEditRender.hasEdit(take: take) else { return seconds.map { $0 } }
        let changes = RoomEditRender.rooms(for: take)
        let edit = RoomEditRender.compile(takeDuration: length, old: RoomEditRender.old(for: take, rooms: changes),
                                          changes: changes.changes)
        let timeline = RoomEditRender.timeline(of: edit, take: take, takeDuration: length)
        // The take is the first thing on the timeline, whatever was joined after it.
        return seconds.map { timeline.finalTime(forTimeline: timeline.sequence.timelineTime(segment: 0, source: $0)) }
    }

    /// The points on the line, moved the same way; one whose moment was cut out is left off.
    @MainActor static func moved(_ dots: [RoomWatchDot], in take: URL, length: Double) -> [RoomWatchDot] {
        zip(dots, moved(dots.map(\.seconds), in: take, length: length)).compactMap { dot, at in
            at.map { var moved = dot; moved.seconds = $0; return moved }
        }
    }

    /// "You and Maya." "3 questions." Both only when known.
    static func words(people: [String], questions: Int) -> String {
        var parts: [String] = []
        switch people.count {
        case 0: break
        case 1: parts.append(people[0] == "You" ? "Only you." : "\(people[0]).")
        case 2, 3, 4: parts.append("\(people.dropLast().joined(separator: ", ")) and \(people[people.count - 1]).")
        default: parts.append("\(people.prefix(3).joined(separator: ", ")) and \(people.count - 3) more.")
        }
        if questions > 0 { parts.append("\(RoomsWords.count(questions, "question")).") }
        return parts.joined(separator: " ")
    }
}
