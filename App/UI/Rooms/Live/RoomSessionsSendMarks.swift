//
//  RoomSessionsSendMarks.swift
//  Greenroom Rooms
//
//  What `RoomSender` keeps beside a recording, so that quitting forgets nothing: the edited video, who waits for it,
//  a link that is behind, a link open to anyone.
//

import Foundation

extension RoomSender {
    /// The edited video, beside the recording and out of the list's way. The service plays a video named "edited"
    /// instead of the recording.
    nonisolated static func editedFile(of take: URL) -> URL {
        take.deletingLastPathComponent().appendingPathComponent("shared edit", isDirectory: true)
            .appendingPathComponent(take.deletingPathExtension().lastPathComponent + " edited.mp4")
    }

    /// People a first link still waits for, kept here so that quitting does not forget them.
    nonisolated static func waitingMark(of take: URL) -> URL {
        owedMark(of: take).deletingPathExtension().appendingPathExtension("waiting")
    }

    /// Kept while anyone with the link can watch: the address, and whose it is, so it can be turned off.
    struct Anyone: Codable, Equatable { var session: String; var link: String }

    /// What the old editor's files said when the edited video was made (`RoomOldEdit.signature`).
    nonisolated static func oldMark(of take: URL) -> URL {
        owedMark(of: take).deletingPathExtension().appendingPathExtension("old")
    }

    nonisolated static func anyoneMark(of take: URL) -> URL {
        owedMark(of: take).deletingPathExtension().appendingPathExtension("anyone")
    }

    nonisolated static func anyone(of take: URL) -> Anyone? {
        (try? Data(contentsOf: anyoneMark(of: take))).flatMap { try? JSONDecoder().decode(Anyone.self, from: $0) }
    }

    static let unkeptWords = "They could not be kept on this Mac. Keep Greenroom open until your edit is ready, "
        + "or free some space."

    /// Open to anyone: by the mark, or by what this run knows when the mark could not be written.
    func anyoneOpen(_ file: URL) -> Anyone? { Self.anyone(of: file) ?? unmarked[file] }

    /// This account's list for one recording; another account's stays as it is, in the file and nowhere else.
    func hold(_ subject: Subject, _ emails: [String]) {
        guard let account = backend().account else { return }
        waiting[subject.file] = emails.isEmpty ? nil : (subject, account, emails)
        let mark = Self.waitingMark(of: subject.file)
        var all = Self.held(of: subject.file)
        all[account] = emails.isEmpty ? nil : emails
        unkept.remove(subject.file)
        guard !all.isEmpty else { try? FileManager.default.removeItem(at: mark); return }
        Self.makeEditFolder(for: mark)
        do {
            try JSONEncoder().encode(all).write(to: mark, options: .atomic)
        } catch {
            if !emails.isEmpty { unkept.insert(subject.file) }
            // A list left from before must not bring back somebody who was removed.
            if Self.held(of: subject.file)[account]?.contains(where: { !emails.contains($0) }) == true {
                try? FileManager.default.removeItem(at: mark)
            }
        }
    }

    /// Who is waiting, by the account that added them.
    static func held(of take: URL) -> [String: [String]] {
        (try? Data(contentsOf: waitingMark(of: take)))
            .flatMap { try? JSONDecoder().decode([String: [String]].self, from: $0) } ?? [:]
    }

    /// Whether the link is behind the edit: the mark is there from the moment a change is saved until it is sent.
    static func isBehind(_ take: URL) -> Bool { FileManager.default.fileExists(atPath: owedMark(of: take).path) }

    /// Kept while the link is behind the edit, so that quitting does not leave it behind for good.
    nonisolated static func owedMark(of take: URL) -> URL {
        editedFile(of: take).deletingLastPathComponent()
            .appendingPathComponent("." + take.deletingPathExtension().lastPathComponent + ".owed")
    }

    /// Never the recording's own folder: one that has gone is not made again, and the write after this fails.
    static func makeEditFolder(for mark: URL) {
        try? FileManager.default.createDirectory(at: mark.deletingLastPathComponent(), withIntermediateDirectories: false)
    }

    static func mark(_ open: Anyone, of file: URL) throws {
        let mark = anyoneMark(of: file)
        Self.makeEditFolder(for: mark)
        try JSONEncoder().encode(open).write(to: mark, options: .atomic)
    }

    func markOwed(_ file: URL) {
        let mark = Self.owedMark(of: file)
        Self.makeEditFolder(for: mark)
        try? Data().write(to: mark)
    }
}
