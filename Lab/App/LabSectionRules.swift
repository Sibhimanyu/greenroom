//
//  LabSectionRules.swift
//
//  Sections in recordings of real people (docs/specs/lab-web.md LW9): nothing is prepared, a host adds a section while
//  recording and names it for the task. Pure (Foundation only): one laptop's sections in the running take, what Add,
//  rename, remove and Stop do to them, and the take's `.tasks.json`. The file and the upload keep the stored names from
//  LW8 (`tasks`: `name`, `n`, `from`, `to`), so older recordings and uploads still open.
//  `Lab/Tests/LabSectionRulesTests.swift` drives all of it. The tester's laptop is never told anything about sections.
//
import Foundation

/// One section on one laptop, in seconds from the take's zero (pauses already taken out, so a pause freezes it).
struct LabSectionTime: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    /// The section's number. A removed one's number is not handed to another.
    var n: Int
    var from: Double
    /// nil while it runs, and in the file of a take that never closed.
    var to: Double? = nil
}

/// A finished stretch, as the upload and the player take it.
struct LabSectionSpan: Codable, Equatable {
    var name: String
    var n: Int
    var from: Double
    var to: Double
}

/// One laptop's sections in one take: `Take N.<Device>.tasks.json`.
struct LabSectionRun: Codable, Equatable {
    /// The server keeps this many, and names this long (`lab-rules.js`, which counts UTF-16 units).
    static let maxSections = 100
    static let maxName = 200
    /// An Add this soon after the last began (a double press, or a second one during a pause) means that one.
    static let sameMoment = 0.4

    var v = 1
    var sections: [LabSectionTime] = []

    enum CodingKeys: String, CodingKey {
        case v
        case sections = "tasks"
    }

    var running: LabSectionTime? { sections.last.flatMap { $0.to == nil ? $0 : nil } }
    var isEmpty: Bool { sections.isEmpty }
    var isFull: Bool { sections.count >= Self.maxSections }
    func section(_ id: String) -> LabSectionTime? { sections.first { $0.id == id } }

    static func defaultName(_ n: Int) -> String { "Section \(n)" }

    /// One line, no control characters, at most `maxName` long. nil: nothing is left.
    static func clean(_ raw: String) -> String? {
        let spaced = String(String.UnicodeScalarView(raw.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : $0 }))
        var out = spaced.trimmingCharacters(in: .whitespacesAndNewlines)
        while out.utf16.count > maxName { out.removeLast() }
        out = out.trimmingCharacters(in: .whitespacesAndNewlines)
        return out.isEmpty ? nil : out
    }

    static func rounded(_ seconds: Double) -> Double { (max(0, seconds) * 1000).rounded() / 1000 }

    /// Begins a section at `seconds`, ending the one before. Returns the one to name now, nil when the recording holds
    /// no more.
    mutating func add(at seconds: Double, id: String = UUID().uuidString) -> String? {
        let at = Self.rounded(seconds)
        if let running, at - running.from < Self.sameMoment { return running.id }
        guard !isFull else { return nil }
        end(at: at)
        let n = (sections.map(\.n).max() ?? 0) + 1
        sections.append(LabSectionTime(id: id, name: Self.defaultName(n), n: n, from: max(at, sections.last?.to ?? 0)))
        return id
    }

    /// Ends the running section. Never before it began.
    mutating func end(at seconds: Double) {
        guard let i = sections.indices.last, sections[i].to == nil else { return }
        sections[i].to = max(sections[i].from, Self.rounded(seconds))
    }

    /// An empty name is the default one, "Section 2". True when the name changed.
    @discardableResult
    mutating func rename(_ id: String, to raw: String) -> Bool {
        guard let i = sections.firstIndex(where: { $0.id == id }) else { return false }
        let name = Self.clean(raw) ?? Self.defaultName(sections[i].n)
        guard sections[i].name != name else { return false }
        sections[i].name = name
        return true
    }

    /// Its time goes to the section before it (still running, if the removed one was), or to none.
    mutating func remove(_ id: String) {
        guard let i = sections.firstIndex(where: { $0.id == id }) else { return }
        let removed = sections.remove(at: i)
        if i > 0 { sections[i - 1].to = removed.to }
    }

    /// In order, none overlapping, none empty. A section still open (the app never got to Stop) ends where the take does.
    func spans(takeEnd: Double) -> [LabSectionSpan] {
        var after = 0.0
        return sections.compactMap { s in
            let from = max(after, s.from), to = min(s.to ?? takeEnd, takeEnd > 0 ? takeEnd : .infinity)
            guard to > from else { return nil }
            after = to
            return LabSectionSpan(name: s.name, n: s.n, from: from, to: to)
        }
    }

    // MARK: The file

    /// Written whole after every change, so a crash loses nothing. An empty run leaves no file.
    func save(to url: URL, fileManager fm: FileManager = .default) {
        guard !isEmpty else { try? fm.removeItem(at: url); return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func load(from url: URL) -> LabSectionRun? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(LabSectionRun.self, from: $0) }
    }
}

/// One section of one laptop.
struct LabSectionRef: Equatable {
    var device: String
    var id: String
}

/// The name field that is open.
struct LabSectionNaming: Equatable {
    /// Which view asked: the field opens there and nowhere else (a machine window and its full screen both watch).
    var surface: UUID
    /// One, or one for each recording after "Add to all recordings": they get the same name.
    var refs: [LabSectionRef]
    var draft: String
    /// The default name, shown while the field is empty.
    var placeholder: String
    var isNew: Bool
}
