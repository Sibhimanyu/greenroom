//
//  PeopleFieldRules.swift
//  Greenroom
//
//  The pure side of the email box with live suggestions (PeopleField): when to look (a 200 ms pause; under two characters is "Recent" at
//  once), which rows the list shows and in what order, what ↑ ↓ Return Tab do, how typed or pasted text becomes chips, and the words.
//  Foundation only, tested in Tests/PeopleFieldRulesTests.swift.
//
import Foundation

enum PeopleFieldRules {
    // MARK: When to look

    static let debounce: TimeInterval = 0.2
    static let minSearch = 2
    static let maxRows = 8

    enum Lookup: Equatable {
        case recent
        case search(String)
    }

    /// Under two characters the service answers recent people only, so the box asks at once when focused.
    static func lookup(token: String) -> Lookup {
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count < minSearch ? .recent : .search(t)
    }

    /// How long to wait before asking: nothing for recent (a click into the box), the debounce for typing.
    static func delay(for lookup: Lookup) -> TimeInterval {
        if case .recent = lookup { return 0 }
        return debounce
    }

    /// The part being typed. Several-email boxes: after the last comma, semicolon or line break. One-email boxes: all of it.
    static func token(of text: String, several: Bool) -> String {
        guard several else { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let piece = text.split(omittingEmptySubsequences: false, whereSeparator: { ",;\n".contains($0) }).last.map(String.init) ?? text
        return piece.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: The list

    enum Row: Equatable, Identifiable {
        case person(PersonSuggestion)
        /// "Add meera@x.com": a full address that is not suggested still works.
        case add(String)
        /// "Connect WorkDrive to search your organisation".
        case connect
        /// "Type a name to find someone in your organisation": a line of help, never picked by Return, Tab or the arrow keys.
        case hint(String)

        /// Whether a click, Return or Tab can take this row.
        var isPickable: Bool { if case .hint = self { return false }; return true }

        var id: String {
            switch self {
            case .person(let p): return "p:" + p.id
            case .add(let e): return "a:" + e.lowercased()
            case .connect: return "connect"
            case .hint: return "hint"
            }
        }
    }

    /// The service ranks; the box shows recent people first (in the service's order), then the organisation's, without duplicates, you,
    /// or anyone already chosen, at most `maxRows`. Then "Add <typed address>" when it is a whole address nobody suggested, and last the
    /// connect row when the organisation could not be searched.
    static func rows(answer: DirectoryAnswer?, token: String, exclude: [String], own: String?) -> [Row] {
        guard let answer else { return [] }
        var skip = Set(exclude.map { $0.lowercased() })
        if let own, !own.isEmpty { skip.insert(own.lowercased()) }
        var seen = Set<String>()
        var people: [PersonSuggestion] = []
        for p in answer.people where !skip.contains(p.email.lowercased()) && seen.insert(p.email.lowercased()).inserted { people.append(p) }
        people = people.filter(\.recent) + people.filter { !$0.recent }
        var out: [Row] = people.prefix(maxRows).map { .person($0) }
        let typed = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if isEmail(typed), !skip.contains(typed), !seen.contains(typed) { out.append(.add(typed)) }
        if answer.org?.needsConnect == true { out.append(.connect) }
        // Focused with nothing typed, nobody recent, and the organisation searchable: say what the box can do.
        if out.isEmpty, answer.org == .ok, lookup(token: token) == .recent { out.append(.hint(typeANameHint)) }
        return out
    }

    /// Whether the list is worth opening: something to pick, or a way to connect.
    static func shows(rows: [Row], focused: Bool) -> Bool { focused && !rows.isEmpty }

    // MARK: Keys

    /// ↑ ↓ over a list that may hold a hint: only pickable rows count. Returns an index into `rows`, nil when nothing can be picked.
    static func moved(_ index: Int?, by step: Int, rows: [Row]) -> Int? {
        let pickable = rows.indices.filter { rows[$0].isPickable }
        guard !pickable.isEmpty else { return nil }
        let at = index.flatMap { pickable.firstIndex(of: $0) }
        guard let next = moved(at, by: step, count: pickable.count) else { return nil }
        return pickable[next]
    }

    /// ↑ ↓: from nothing, ↓ goes to the first row and ↑ to the last; they wrap.
    static func moved(_ index: Int?, by step: Int, count: Int) -> Int? {
        guard count > 0 else { return nil }
        guard let index else { return step >= 0 ? 0 : count - 1 }
        return ((index + step) % count + count) % count
    }

    /// Keep a highlight on a row that is still there (the list changed under it).
    static func clamped(_ index: Int?, count: Int) -> Int? {
        guard let index, count > 0 else { return nil }
        return min(index, count - 1)
    }

    enum Key { case returnKey, tab }

    enum Activation: Equatable {
        case pick(Row)
        /// Return with nothing highlighted: take what is typed (or, with nothing typed, submit the form).
        case takeTyped
        /// Tab with nothing highlighted: the key does what it always did.
        case passThrough
    }

    static func activation(key: Key, rows: [Row], highlighted: Int?) -> Activation {
        if let h = highlighted, rows.indices.contains(h), rows[h].isPickable { return .pick(rows[h]) }
        return key == .returnKey ? .takeTyped : .passThrough
    }

    /// Backspace in an empty box takes the last chip back.
    static func backspaceRemovesChip(text: String, chips: [String]) -> Bool { text.isEmpty && !chips.isEmpty }

    // MARK: Chips

    struct Commit: Equatable {
        var added: [String] = []
        /// What stays in the box: the piece still being typed, and any piece that is not an address.
        var leftover = ""
        var message: String?
    }

    /// Typed or pasted text into chips. `final` (Return, Add, leaving the box) takes the last piece too; while typing only the pieces
    /// closed by a comma, semicolon or line break (or a whole "Name <a@b.c>", or several addresses pasted with spaces) are taken.
    /// Addresses are lower-cased; ones already chosen, repeated, or yours are skipped.
    static func commit(_ text: String, existing: [String], own: String?, final: Bool) -> Commit {
        var pieces = text.split(omittingEmptySubsequences: false, whereSeparator: { ",;\n".contains($0) }).map(String.init)
        var rest = pieces.popLast() ?? ""
        if final || isComplete(rest) { pieces.append(rest); rest = "" }
        var have = Set(existing.map { $0.lowercased() })
        let me = own?.lowercased()
        var out = Commit()
        var bad: [String] = []
        var notes: [String] = []
        for piece in pieces {
            let trimmed = piece.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let found = addresses(in: trimmed)
            if found.isEmpty { bad.append(trimmed); continue }
            for e in found {
                if e == me { notes.append("\(e) is you."); continue }
                if have.insert(e).inserted { out.added.append(e) }
            }
        }
        // The piece still being typed keeps its trailing space ("Meera " on the way to "Meera Rao").
        let open = String(rest.drop(while: { $0.isWhitespace }))
        let stay = bad + (open.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : [open])
        out.leftover = stay.joined(separator: ", ")
        if !bad.isEmpty {
            notes.insert(bad.count == 1 ? "\u{201C}\(bad[0])\u{201D} is not an email address."
                                        : "These are not email addresses: \(bad.joined(separator: ", ")).", at: 0)
        }
        out.message = notes.first
        return out
    }

    /// A piece that is finished without a separator: "Meera <meera@x.com>", or several addresses with spaces between.
    static func isComplete(_ piece: String) -> Bool {
        let t = piece.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasSuffix(">"), t.contains("<") { return !addresses(in: t).isEmpty }
        let words = t.split(whereSeparator: \.isWhitespace)
        return words.count >= 2 && words.allSatisfy { isEmail(String($0)) }
    }

    /// The addresses in one piece: "a@b.c", "Name <a@b.c>", or words that are all addresses. A name alone has none.
    static func addresses(in piece: String) -> [String] {
        let t = piece.trimmingCharacters(in: .whitespacesAndNewlines)
        if let open = t.lastIndex(of: "<"), let close = t.lastIndex(of: ">"), open < close {
            let inner = String(t[t.index(after: open)..<close]).trimmingCharacters(in: .whitespaces)
            return isEmail(inner) ? [inner.lowercased()] : []
        }
        let words = t.split(whereSeparator: \.isWhitespace).map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "<>\"'()")) }
        if !words.isEmpty, words.allSatisfy({ isEmail($0) }) { return words.map { $0.lowercased() } }
        return []
    }

    static func isEmail(_ s: String) -> Bool {
        !s.contains(where: \.isWhitespace) && CrewInviteRules.isEmail(s)
    }

    // MARK: Words and avatars

    static let recentTag = "Recent"
    static let connectRow = "Connect WorkDrive to search your organisation"
    static let typeANameHint = "Type a name to find someone in your organisation"
    static let listLabel = "People suggestions"
    static func addRow(_ email: String) -> String { "Add \(email)" }

    /// Two letters: "Meera Rao" is MR; with no name, "meera.iyer@x.com" is MI and "ravi@x.com" is RA.
    static func initials(name: String?, email: String) -> String {
        let words = (name ?? "").split(whereSeparator: { $0.isWhitespace }).filter { $0.first?.isLetter == true }
        if words.count >= 2 { return String([words[0].first!, words[1].first!]).uppercased() }
        if words.count == 1 { return String(words[0].prefix(2)).uppercased() }
        let local = email.split(separator: "@").first.map(String.init) ?? email
        let parts = local.split(whereSeparator: { ".-_+ ".contains($0) }).filter { !$0.isEmpty }
        let letters = parts.count >= 2 ? String([parts[0].first!, parts[1].first!]) : String(local.prefix(2))
        return letters.isEmpty ? "?" : letters.uppercased()
    }

    /// What a row says to VoiceOver.
    static func spoken(_ row: Row) -> String {
        switch row {
        case .person(let p): return [p.name, p.email, p.recent ? recentTag : nil].compactMap { $0 }.joined(separator: ", ")
        case .add(let e): return addRow(e)
        case .connect: return connectRow
        case .hint(let t): return t
        }
    }
}
