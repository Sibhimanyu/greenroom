//
//  RoomPastQuestions.swift
//  Greenroom Rooms
//
//  "Past questions": every question asked in a room, kept on this Mac until its owner deletes it (day 30). One file a
//  room, `PastQuestions/<room>.json` in the app's support folder. The book is read and written as plain JSON, so what a
//  newer app added to it survives. Device ids are never in it. Foundation only.
//

import Foundation

/// One question, as kept or as the live list has it.
struct RoomPastQuestion: Equatable, Identifiable {
    var id: String
    var words: String
    var name = ""
    /// "audience", or the helper\u{2019}s role: "host", "operator", "moderator", "helper".
    var by = "audience"
    /// ISO-8601, as the service sends it.
    var asked = ""
    var votes = 0
    /// "waiting", "shown", "answered", or "hidden": the team removed it, so it is not kept.
    var state = "waiting"
    var reply = ""
}

/// One room\u{2019}s file.
struct RoomPastBook {
    /// A code seen again within this is the same opening: a rejoin, or the app started again.
    static let sameOpening: TimeInterval = 24 * 3600

    private var root: [String: Any] = ["version": 1, "openings": [Any]()]

    init() {}

    /// nil: damaged.
    init?(data: Data) {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              object["openings"] is [Any] else { return nil }
        root = object
    }

    var data: Data? { try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys]) }

    private var sessions: [Any] {
        get { root["openings"] as? [Any] ?? [] }
        set { root["openings"] = newValue }
    }
    private var deletedIDs: Set<String> { Set(root["deleted"] as? [String] ?? []) }

    /// Every question kept. One with no time of its own has its opening\u{2019}s.
    var questions: [RoomPastQuestion] {
        sessions.compactMap { $0 as? [String: Any] }.flatMap { session in
            (session["questions"] as? [Any] ?? []).compactMap { any -> RoomPastQuestion? in
                guard let q = any as? [String: Any], let id = q["id"] as? String, let words = q["words"] as? String else { return nil }
                let asked = q["asked"] as? String ?? ""
                return RoomPastQuestion(id: id, words: words, name: q["name"] as? String ?? "", by: q["by"] as? String ?? "audience",
                                        asked: asked.isEmpty ? session["opened"] as? String ?? "" : asked,
                                        votes: q["votes"] as? Int ?? 0, state: q["state"] as? String ?? "waiting",
                                        reply: q["reply"] as? String ?? "")
            }
        }
    }

    /// The live list of the opening `code`, taken in. A question that is missing from it stays: only a removal
    /// (`hidden`) removes. True when the book changed.
    mutating func keep(_ live: [RoomPastQuestion], code: String, now: Date) -> Bool {
        let gone = deletedIDs
        let removed = Set(live.filter { $0.state == "hidden" }.map(\.id))
        var left = live.filter { $0.state != "hidden" && !gone.contains($0.id) }
        var list = sessions
        var changed = false
        var touched: Set<Int> = []
        for i in list.indices {
            guard var session = list[i] as? [String: Any], let rows = session["questions"] as? [Any] else { continue }
            var kept: [Any] = []
            for row in rows {
                guard var q = row as? [String: Any], let id = q["id"] as? String else { kept.append(row); continue }
                if removed.contains(id) { touched.insert(i); continue }
                if let at = left.firstIndex(where: { $0.id == id }) {
                    let before = q
                    Self.write(left.remove(at: at), into: &q)
                    if !NSDictionary(dictionary: before).isEqual(to: q) { touched.insert(i) }
                }
                kept.append(q)
            }
            session["questions"] = kept
            list[i] = session
        }
        if !left.isEmpty {
            let opening = list.lastIndex { any in
                guard let session = any as? [String: Any], session["code"] as? String == code,
                      let at = Self.date(session["at"] as? String) else { return false }
                return now.timeIntervalSince(at) < Self.sameOpening
            }
            let i = opening ?? list.count
            if opening == nil { list.append(["code": code, "opened": Self.text(now), "questions": [Any]()] as [String: Any]) }
            var session = list[i] as? [String: Any] ?? [:]
            session["questions"] = (session["questions"] as? [Any] ?? []) + left.map { one -> Any in
                var q: [String: Any] = ["id": one.id]
                Self.write(one, into: &q)
                return q
            }
            list[i] = session
            touched.insert(i)
        }
        for i in touched {
            guard var session = list[i] as? [String: Any] else { continue }
            session["at"] = Self.text(now)
            list[i] = session
            changed = true
        }
        if changed { sessions = list.filter { !Self.isEmpty($0) } }
        return changed
    }

    /// Deleted by the owner: their words go, and the ids are remembered so the live list cannot put them back.
    mutating func delete(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        root["deleted"] = deletedIDs.union(ids).sorted()
        sessions = sessions.map { any -> Any in
            guard var session = any as? [String: Any], let rows = session["questions"] as? [Any] else { return any }
            session["questions"] = rows.filter { !ids.contains(($0 as? [String: Any])?["id"] as? String ?? "") }
            return session
        }.filter { !Self.isEmpty($0) }
    }

    private static func isEmpty(_ session: Any) -> Bool {
        ((session as? [String: Any])?["questions"] as? [Any])?.isEmpty == true
    }

    private static func write(_ one: RoomPastQuestion, into q: inout [String: Any]) {
        q["words"] = one.words
        q["name"] = one.name
        // After the app starts again the service no longer says which helper it was: what was known stays.
        let vague = one.by == "audience" || one.by == "helper"
        if !vague || q["by"] == nil || q["by"] as? String == "audience" { q["by"] = one.by }
        if !one.asked.isEmpty { q["asked"] = one.asked }
        q["votes"] = one.votes
        q["state"] = one.state
        q["reply"] = one.reply.isEmpty ? nil : one.reply
    }

    static func text(_ date: Date) -> String { formatter(.withFractionalSeconds).string(from: date) }

    static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        return formatter(.withFractionalSeconds).date(from: text) ?? formatter([]).date(from: text)
    }

    private static func formatter(_ extra: ISO8601DateFormatter.Options) -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = ISO8601DateFormatter.Options.withInternetDateTime.union(extra)
        return formatter
    }
}

/// The files themselves.
struct RoomPastFiles {
    static let folderName = "PastQuestions"
    let folder: URL

    init(appData: URL) { folder = appData.appendingPathComponent(Self.folderName, isDirectory: true) }

    func url(_ room: UUID) -> URL { folder.appendingPathComponent("\(room.uuidString).json") }

    /// nil: there is a file that could not be read, so nothing may be written over it. A damaged one is set aside.
    func read(_ room: UUID, now: Date = Date()) -> RoomPastBook? {
        let file = url(room)
        guard FileManager.default.fileExists(atPath: file.path) else { return RoomPastBook() }
        guard let data = try? Data(contentsOf: file) else { return nil }
        if let book = RoomPastBook(data: data) { return book }
        let aside = folder.appendingPathComponent("\(room.uuidString).damaged-\(Int(now.timeIntervalSince1970)).json")
        return (try? FileManager.default.moveItem(at: file, to: aside)) == nil ? nil : RoomPastBook()
    }

    func write(_ data: Data, _ room: UUID) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: url(room), options: .atomic)
    }

    /// The room is gone for good: its file, and any set aside.
    func remove(_ room: UUID) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.hasPrefix(room.uuidString) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }
}

/// One day of the screen.
struct RoomPastDay: Equatable, Identifiable {
    var id: String
    /// "Today", "Yesterday", "9 Dec".
    var title: String
    var questions: [RoomPastQuestion]
}

/// The "Past questions" panel.
struct RoomPastPage: Equatable {
    var room: String
    /// Newest day first; inside a day most votes first.
    var days: [RoomPastDay]
    /// The room is open and people can ask, so one can be put back in today\u{2019}s list.
    var canAsk = false
    /// Put back since the panel opened.
    var askedAgain: Set<String> = []

    var total: Int { days.reduce(0) { $0 + $1.questions.count } }
    var searches: Bool { total > RoomPastRules.searchesAbove }
}

enum RoomPastRules {
    static let title = "Past questions"
    static let searchesAbove = 15
    static let nothingFound = "No question has those words."

    static func days(_ questions: [RoomPastQuestion], now: Date, calendar: Calendar) -> [RoomPastDay] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        let today = calendar.startOfDay(for: now)
        let grouped = Dictionary(grouping: questions) {
            calendar.startOfDay(for: RoomPastBook.date($0.asked) ?? .distantPast)
        }
        return grouped.keys.sorted(by: >).map { day in
            let ago = calendar.dateComponents([.day], from: day, to: today).day ?? 0
            formatter.dateFormat = calendar.isDate(day, equalTo: now, toGranularity: .year) ? "d MMM" : "d MMM yyyy"
            let title = ago == 0 ? "Today" : ago == 1 ? "Yesterday" : formatter.string(from: day)
            let list = grouped[day, default: []].sorted { $0.votes == $1.votes ? $0.asked > $1.asked : $0.votes > $1.votes }
            return RoomPastDay(id: String(Int(day.timeIntervalSince1970)), title: title, questions: list)
        }
    }

    static func matching(_ days: [RoomPastDay], _ search: String) -> [RoomPastDay] {
        let text = search.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return days }
        return days.compactMap { day in
            var day = day
            day.questions = day.questions.filter {
                $0.words.localizedCaseInsensitiveContains(text) || $0.name.localizedCaseInsensitiveContains(text)
            }
            return day.questions.isEmpty ? nil : day
        }
    }

    /// "Ravi, 3 votes, Answered": only what there is.
    static func line(_ q: RoomPastQuestion) -> String {
        [q.name, q.votes > 0 ? RoomsWords.count(q.votes, "vote") : "", q.state == "answered" ? "Answered" : ""]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// "Copy all".
    static func text(_ days: [RoomPastDay]) -> String {
        days.map { day in
            ([day.title] + day.questions.map { q in
                let line = Self.line(q)
                return line.isEmpty ? "- \(q.words)" : "- \(q.words) (\(line))"
            }).joined(separator: "\n")
        }.joined(separator: "\n\n")
    }
}

extension RoomAskFirst {
    private static let pastGoes = "from this Mac, and cannot be brought back."

    static let deletePast = RoomDeleteQuestion(title: "Delete this question?",
                                               text: "Its words and votes go \(pastGoes)", button: "Delete")

    static func deletePastDay(_ count: Int) -> RoomDeleteQuestion {
        RoomDeleteQuestion(title: count == 1 ? "Delete this day\u{2019}s question?" : "Delete this day\u{2019}s \(count) questions?",
                           text: "\(count == 1 ? "It goes" : "They go") \(pastGoes)", button: "Delete")
    }

    static func deleteAllPast(_ count: Int, room: String) -> RoomDeleteQuestion {
        RoomDeleteQuestion(title: "Delete all past questions of \(room)?",
                           text: "\(count == 1 ? "1 question goes" : "\(count) questions go") \(pastGoes)", button: "Delete all")
    }
}
