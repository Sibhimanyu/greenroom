//
//  RoomLibraryList.swift
//  Greenroom Rooms
//
//  What the rooms\u{2019} page is told of the library: the words, the large room, and each room\u{2019}s own picture.
//  Test-compiled.
//

import Foundation

extension RoomLibrary {
    /// The room\u{2019}s own picture for its card; nil when it has none, or its file has gone: then its one of the ten shows.
    func cover(of room: SavedRoom) -> URL? {
        guard let id = room.setup?.cover else { return nil }
        let url = RoomPictureStore.covers(appData: folder).pictures(of: room.id).first { $0.id == id }?.url
        return url.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    var covers: [UUID: URL] {
        Dictionary(rooms.compactMap { room in cover(of: room).map { (room.id, $0) } }, uniquingKeysWith: { a, _ in a })
    }

    // MARK: The list's words

    /// The large room: the last used, else your own.
    var next: SavedRoom {
        rooms.filter { $0.lastUsed != nil }.max { $0.lastUsed! < $1.lastUsed! } ?? personal ?? rooms[0]
    }

    static func line(_ room: SavedRoom, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let used = room.lastUsed else { return room.unusedLine }
        if calendar.isDate(used, inSameDayAs: now) { return "Last used today" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "d MMM"
        return "Last used \(formatter.string(from: used))"
    }

    var list: RoomsList {
        let big = next
        let used = big.lastUsed == nil ? "Ready when you are."
            : "Set up the way you left it. \(Self.line(big))."
        return RoomsList(isFirstTime: rooms.count == 1, isMany: rooms.count > 5,
                         next: RoomsNext(room: big, when: "", setUp: used, tags: []),
                         cards: (rooms.filter(\.isPersonal) + rooms.filter { !$0.isPersonal }).filter { $0.id != big.id }.map { RoomsCard(room: $0, line: Self.line($0)) }, covers: covers)
    }
}
