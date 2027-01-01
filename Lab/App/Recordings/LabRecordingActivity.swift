//
//  LabRecordingActivity.swift
//
//  The Activity tab's rows (docs/specs/lab-web.md LW6, LW8): the pages visited, what was clicked and typed, and what went
//  wrong on a page, out of `web.json`, `activity.json` and `events.json`; and what was clicked most. The same rules as the
//  web page's (`server/lab/web/session/player-rules.js`). Only for people who can edit: the server gives nobody else these
//  files. Pure: Foundation only; tested.
//
import Foundation

struct LabActivityRow: Equatable, Identifiable {
    var id: Int
    var ms: Int
    var text: String
    /// An address, a number, a duration, or the key pressed.
    var detail: String = ""
}

struct LabClickedName: Equatable, Identifiable {
    var name: String
    var count: Int
    var id: String { name }
}

struct LabRecordingActivity: Equatable {
    var pages: [LabActivityRow] = []
    var inputs: [LabActivityRow] = []
    var problems: [LabActivityRow] = []
    var clicked: [LabClickedName] = []

    var isEmpty: Bool { pages.isEmpty && inputs.isEmpty && problems.isEmpty }

    /// The rows that hold every word.
    func matching(_ query: String) -> LabRecordingActivity {
        let words = query.lowercased().split(separator: " ")
        guard !words.isEmpty else { return self }
        func keep(_ rows: [LabActivityRow]) -> [LabActivityRow] {
            rows.filter { row in let hay = (row.text + " " + row.detail).lowercased(); return words.allSatisfy { hay.contains($0) } }
        }
        return LabRecordingActivity(pages: keep(pages), inputs: keep(inputs), problems: keep(problems), clicked: clicked)
    }

    private static func short(_ text: String?, _ max: Int) -> String {
        String((text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(max))
    }

    private static func address(_ url: String?, firstHost: String) -> (host: String, words: String) {
        guard let url, let c = URLComponents(string: String(url.prefix(500))), let raw = c.host else { return ("", "") }
        let host = raw.hasPrefix("www.") ? String(raw.dropFirst(4)) : raw
        var path = c.percentEncodedPath
        if let f = c.fragment, f.hasPrefix("/") { path += "#" + f }
        if firstHost.isEmpty { return (host, host + (path == "/" ? "" : path)) }
        return (host, host == firstHost ? (path.isEmpty ? "/" : path) : host + path)
    }

    static func build(web: [LabWebEvent], apps: [LabActivityEvent], keys: [(ms: Int, text: String)], plainClicks: [Int]) -> LabRecordingActivity {
        var out = LabRecordingActivity()
        var first = "", last: String?
        var names: [String] = []
        var n = 0
        func row(_ ms: Int, _ text: String, _ detail: String = "") -> LabActivityRow { n += 1; return LabActivityRow(id: n, ms: max(0, ms), text: text, detail: detail) }
        var anyClick = false
        for e in web.sorted(by: { $0.t < $1.t }) {
            switch e.kind {
            case "visit.start":
                let a = address(e.url, firstHost: first)
                if first.isEmpty { first = a.host }
                var title = short(e.title, 120)
                if let r = title.range(of: #"^\(\d+\)\s*"#, options: .regularExpression) { title.removeSubrange(r) }
                if e.url != last { out.pages.append(row(e.t, !title.isEmpty ? title : !a.words.isEmpty ? a.words : "A page", a.words)) }
                last = e.url
            case "click":
                let name = short(e.el?.name, 80)
                let what = name.isEmpty ? "" : "\u{201C}\(name)\u{201D}"
                if e.button == "key" {
                    let role = short(e.el?.role ?? e.el?.tag, 20)
                    out.inputs.append(row(e.t, "Used the keyboard on " + (what.isEmpty ? "a " + (role.isEmpty ? "control" : role) : what)))
                } else {
                    anyClick = true
                    if !name.isEmpty { names.append(name) }
                    out.inputs.append(row(e.t, what.isEmpty ? "Clicked the page" : "Clicked " + what))
                }
            case "health":
                if e.what == "request" { out.problems.append(row(e.t, "A request failed", e.status.map(String.init) ?? short(e.error, 40))) }
                else if e.what == "script" { out.problems.append(row(e.t, "Script error")) }
                else if e.what == "load", let status = e.status, status >= 400 { out.problems.append(row(e.t, "A page failed to load", String(status))) }
                else if e.what == "slow", let ms = e.ms { out.problems.append(row(e.t, "The page froze", String(format: "%.1f s", Double(ms) / 1000))) }
            default: break
            }
        }
        // Clicks in other apps, when the machine said what was clicked.
        for a in apps where a.kind == "element" {
            let name = short(a.name, 80), role = short(a.role, 20), app = short(a.app, 40)
            if !name.isEmpty { names.append(name) }
            anyClick = true
            out.inputs.append(row(a.t, "Clicked " + (name.isEmpty ? "a " + (role.isEmpty ? "control" : role) : "\u{201C}\(name)\u{201D}") + (app.isEmpty ? "" : " in " + app)))
        }
        // events.json: its clicks are listed only when nothing above says what was clicked.
        if !anyClick { for ms in plainClicks { out.inputs.append(row(ms, "Clicked")) } }
        for k in keys where !k.text.isEmpty { out.inputs.append(row(k.ms, "Pressed", short(k.text, 30))) }
        out.inputs.sort { $0.ms < $1.ms }
        out.problems.sort { $0.ms < $1.ms }
        out.clicked = most(names)
        return out
    }

    /// The names clicked most, at most `limit`, ties in the order first clicked.
    static func most(_ names: [String], limit: Int = 8) -> [LabClickedName] {
        var order: [String] = [], count: [String: Int] = [:]
        for name in names { if count[name] == nil { order.append(name) }; count[name, default: 0] += 1 }
        return order.enumerated().sorted { (-count[$0.element]!, $0.offset) < (-count[$1.element]!, $1.offset) }
            .prefix(limit).map { LabClickedName(name: $0.element, count: count[$0.element]!) }
    }

    /// From the three files' bytes; any of them may be missing or unreadable.
    static func read(web: Data?, activity: Data?, events: Data?) -> LabRecordingActivity {
        func list(_ data: Data?) -> [[String: Any]] {
            guard let data, let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let events = o["events"] as? [Any] else { return [] }
            return events.compactMap { $0 as? [String: Any] }
        }
        let raw = events.flatMap { try? JSONDecoder().decode(RecordingEvents.self, from: $0) }
        return build(web: list(web).compactMap(LabWebDecode.web), apps: list(activity).compactMap(LabWebDecode.activity),
                     keys: (raw?.keys ?? []).map { (ms: Int(($0.t * 1000).rounded()), text: $0.text) },
                     plainClicks: (raw?.clicks ?? []).map { Int(($0.t * 1000).rounded()) })
    }
}
