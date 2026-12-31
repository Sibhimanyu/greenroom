//
//  RoomSessionsShared.swift
//  Greenroom Rooms
//
//  The rules for recordings that were not made here: what others shared with you and is not downloaded yet, which
//  one a link from the web names, and the list asked about after signing in. Foundation only, test-compiled.
//

import Foundation

extension RoomSessions {

    /// Sessions shared with you, with a video to download and none of it on this Mac. `localFolders`: the folders the
    /// list shows. `downloaded`: the folder each download went to, by session. `hidden`: taken off your list.
    static func sharedOnly(_ rows: [AccountRules.Row], localFolders: Set<String>, downloaded: [String: String],
                           hidden: Set<String>) -> [AccountRules.Row] {
        rows.filter { row in
            guard !row.mine, row.hasPackage, row.cloud?.gone != true, !hidden.contains(row.id) else { return false }
            return !(downloaded[row.id].map(localFolders.contains) ?? false)
        }
    }

    static func sharedRow(_ row: AccountRules.Row, now: Date = Date(), calendar: Calendar = .current) -> RoomRecording {
        let title = row.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let owner = row.ownerName.trimmingCharacters(in: .whitespacesAndNewlines)
        return RoomRecording(id: cloudPrefix + row.id, name: title.isEmpty ? "Recording" : title,
                             when: when(row.started, now: now, calendar: calendar),
                             length: length(row.cloud?.lengthSeconds) ?? "",
                             place: owner.isEmpty ? RoomRecordingPlace.sharedWithYou.words : "Shared by \(owner)",
                             cloudOnly: true)
    }

    /// The row the web's "Edit in Greenroom" names: what is on this Mac first, else the one to download. Nil when it
    /// has nothing to watch. `shares`: the session each folder is shared as. `downloaded`: as above.
    static func linked(_ id: String, rows: [AccountRules.Row], local: [RoomRecordingFile], shares: [String: String],
                       downloaded: [String: String], away: [AccountRules.Row]) -> String? {
        let row = rows.first { $0.id == id }
        let key = row?.mine == true ? row?.cloud?.key ?? "" : ""
        let here = local.filter {
            $0.libraryID == id || shares[$0.folder.path] == id || downloaded[id] == $0.folder.path
                || (!key.isEmpty && CarrierRules.packageKey(folderName: $0.folderName) == key)
        }
        // The newest of a folder that holds several.
        if let found = here.max(by: { $0.date < $1.date }) { return found.id }
        return away.contains { $0.id == id } ? cloudPrefix + id : nil
    }

    /// What is asked about, in the words of a row.
    static func adoption(_ waiting: [SessionLibraryRules.Pending], now: Date = Date(),
                         calendar: Calendar = .current) -> RoomAdoption? {
        guard !waiting.isEmpty else { return nil }
        return RoomAdoption(items: waiting.sorted { $0.started > $1.started }.map {
            RoomAdoption.Item(id: $0.id, name: $0.title, when: when($0.started, now: now, calendar: calendar))
        })
    }
}
