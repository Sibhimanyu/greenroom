//
//  RoomMarks.swift
//  Greenroom Rooms
//
//  "Mark this moment": a line in the recording's own notes.jsonl, at its place in the file. It is an ordinary
//  note by the author "mark", so the old readers show it too, and `times` picks the marks out.
//

import Foundation

enum RoomMarks {
    static let authorID = "mark"
    static let words = "Marked this moment"

    @discardableResult
    static func add(atMs: Int, in folder: URL, at date: Date = Date()) -> Bool {
        var note = ScreenroomNote(atMs: max(0, atMs), text: words, markedAt: date)
        note.by = NoteAuthor(id: authorID, name: "You", role: "host")
        return ScreenroomNotesFile.append(note, in: folder)
    }

    /// The marked moments of a recording's folder, in seconds into the file, earliest first.
    static func times(in folder: URL) -> [Double] {
        ScreenroomNotesFile.load(in: folder).filter { $0.by?.id == authorID }.map { Double($0.atMs) / 1000 }.sorted()
    }
}
