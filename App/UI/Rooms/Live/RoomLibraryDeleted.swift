//
//  RoomLibraryDeleted.swift
//  Greenroom Rooms
//
//  The deleted rooms: which are offered, what is said of them, and the ids of those deleted for good. The ids are kept
//  in a file of their own, only ever added to, so no backup, older copy of the app or the web brings one back.
//  `RoomLibrary` drops them wherever rooms come from. Test-compiled.
//

import Foundation

extension RoomLibrary {
    static let goneName = "rooms.gone"

    /// The rooms deleted for good.
    var goneIDs: Set<UUID> {
        let text = (try? String(contentsOf: folder.appendingPathComponent(Self.goneName), encoding: .utf8)) ?? ""
        return Set(text.split(whereSeparator: \.isNewline).compactMap { UUID(uuidString: String($0)) })
    }

    /// Added to the ids of the rooms gone for good. False when they could not be written, or the file that is there
    /// could not be read: writing would lose what it says.
    func noteGone(_ ids: Set<UUID>) -> Bool {
        let url = folder.appendingPathComponent(Self.goneName)
        if FileManager.default.fileExists(atPath: url.path), (try? Data(contentsOf: url)) == nil { return false }
        let text = goneIDs.union(ids).map(\.uuidString).sorted().joined(separator: "\n") + "\n"
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (try? Data(text.utf8).write(to: url, options: .atomic)) != nil
    }

    /// The deleted rooms that are offered: never the open room, never your own.
    var offeredDeleted: [DeletedRoom] {
        deleted.filter { $0.room.id != openRoom && !$0.room.isPersonal && room($0.room.id) == nil }
    }

    /// The rows under "Recently deleted". Two rows that would read the same say the time as well.
    func deletedList(now: Date = Date(), calendar: Calendar = .current) -> [RoomsDeleted] {
        let shown = offeredDeleted
        let days = shown.map { Self.deletedLine($0.at, now: now, calendar: calendar) }
        return shown.indices.map { i in
            let room = shown[i].room
            let twin = shown.indices.contains { $0 != i && shown[$0].room.name == room.name && days[$0] == days[i] }
            return RoomsDeleted(id: room.id, name: room.name,
                                line: twin ? "\(days[i]), \(Self.formatted(shown[i].at, "H:mm", calendar))" : days[i],
                                photo: RoomWebCard.photo(of: room), cover: cover(of: room))
        }
    }

    /// "Deleted today", "Deleted yesterday", "Deleted 9 Dec".
    static func deletedLine(_ at: Date, now: Date, calendar: Calendar) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: at), to: calendar.startOfDay(for: now)).day ?? 0
        if days <= 0 { return "Deleted today" }
        return days == 1 ? "Deleted yesterday" : "Deleted \(formatted(at, "d MMM", calendar))"
    }

    private static func formatted(_ date: Date, _ pattern: String, _ calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }

    /// The question before rooms are deleted for good; nil when none of `ids` is offered. `pictures`: one of them
    /// has pictures of its own. `all`: asked from "Delete all for good".
    func forGoodQuestion(_ ids: [UUID], all: Bool) -> RoomDeleteQuestion? {
        let rooms = offeredDeleted.map(\.room).filter { ids.contains($0.id) }
        guard let first = rooms.first else { return nil }
        let many = rooms.count > 1
        let store = RoomPictureStore(appData: folder)
        let pictures = rooms.contains { store.hasAny($0.id) }
        let whose = many ? "Their" : "Its"
        let what = pictures ? "settings, \(many ? "their" : "its") own pictures" : "settings"
        var text = "\(whose) \(what) and \(many ? "their links" : "its link") go, and cannot be brought back."
        text += rooms.contains { !$0.sessionIDs.isEmpty }
            ? " \(whose) recordings stay in Recordings." : " No recordings are deleted."
        return RoomDeleteQuestion(title: many ? "Delete \(rooms.count) rooms for good?" : "Delete \(first.name) for good?",
                                  text: text, button: all ? "Delete all for good" : "Delete for good")
    }

    /// What the question before deleting a room says. Each part only when it is true.
    /// What deleting the room being used does now: it `stops` its recording, `ends` its meeting and disconnects
    /// these people.
    static func deleteWords(linkStops: Bool, recordings: Int, stops: Bool = false, ends: Bool = false,
                            disconnects: [String] = []) -> String {
        var parts: [String] = []
        let who = RoomRecordingRules.names(disconnects)
        let gone = "\(who) will be disconnected."
        if stops { parts.append("The recording is saved first.") }
        if ends {
            parts.append(who.isEmpty ? "The meeting ends." : "The meeting ends and \(gone)")
        } else if !who.isEmpty {
            parts.append(gone)
        }
        if linkStops { parts.append("Its room link stops working.") }
        if recordings == 1 { parts.append("Its recording stays in Recordings.") }
        if recordings > 1 { parts.append("Its \(recordings) recordings stay in Recordings.") }
        if linkStops || recordings > 0 { return parts.joined(separator: " ") }
        return (parts + ["The room\u{2019}s name and setup go."]).joined(separator: " ")
    }
}
