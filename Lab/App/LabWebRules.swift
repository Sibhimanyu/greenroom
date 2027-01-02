//
//  LabWebRules.swift
//
//  The pure rules of a website test as the control room runs it (docs/specs/lab.md R52, Agent/PROTOCOL.md 6.23 and 6.24):
//  which links are taken, what each machine's test is doing and the words for it, and reading the agent's events (the same
//  reader for the wire and for the files). The types of the take's files are in `LabWebTypes.swift`. Foundation only.
//
import Foundation

// MARK: What an agent lists

/// Names in `capabilities` that are not commands, so not cases of `LabCapability` (as `network.control` is not).
enum LabWebCapability {
    /// A website under test (6.23): without it the host never sends `web.open` or `web.close`.
    static let web = "web"
    /// The app in front and native clicks (6.24): the agent sends them by itself.
    static let activity = "activity"
}

// MARK: The link

enum LabWebLink {
    enum Check: Equatable {
        case ok(String)
        case refused(String)

        var url: String? { if case .ok(let url) = self { return url }; return nil }
        var reason: String? { if case .refused(let why) = self { return why }; return nil }
    }

    /// Said in Open a website or app (docs/specs/lab-words.md, "Web addresses").
    static let refusal = "That is not a web address. Use http or https, with no user name or password."
    static let longest = 2000

    /// http or https only; https is added to a bare address.
    static func check(_ typed: String) -> Check {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .refused("Type a web address.") }
        guard text.count <= longest, text.rangeOfCharacter(from: .whitespacesAndNewlines) == nil, !text.contains("\\") else { return .refused(refusal) }
        // A scheme is what stands before "://" at the start: one in the path or the query is not.
        if let split = text.range(of: "://"), !text[..<split.lowerBound].contains(where: { "/?#".contains($0) }) {
            let scheme = text[..<split.lowerBound].lowercased()
            guard scheme == "http" || scheme == "https" else { return .refused(refusal) }
            text = scheme + text[split.lowerBound...]
        } else {
            // "mailto:someone", "javascript:...", "file:/..." are refused; "localhost:3000" has a port, not a scheme.
            if let colon = text.firstIndex(of: ":") {
                let before = text[..<colon], after = text[text.index(after: colon)...]
                if !before.contains("/"), !before.contains("."), after.first?.isNumber != true { return .refused(refusal) }
            }
            text = "https://" + text
        }
        guard let parts = URLComponents(string: text), let host = parts.host, !host.isEmpty, URL(string: text) != nil,
              parts.user == nil, parts.password == nil else { return .refused(refusal) }
        return .ok(text)
    }

    /// The part of a link that is safe to show in a short line and to log: its host.
    static func host(_ url: String) -> String { URLComponents(string: url)?.host ?? "the website" }
}

// MARK: One machine's test

enum LabWebState: Equatable {
    /// Asked for; the machine has not said it is up.
    case opening
    case open
    /// The link dropped: the test is opened again, or taken up again, when the machine is back.
    case interrupted
    /// Chrome closed there, and not because it was asked from here.
    case closed
    case failed(String)

    /// The test is wanted: the machine keeps its full session.
    var isWanted: Bool {
        switch self {
        case .opening, .open, .interrupted: return true
        case .closed, .failed: return false
        }
    }
}

enum LabWebWords {
    static func state(_ state: LabWebState, host: String) -> String {
        switch state {
        case .opening: return "Opening \(host)\u{2026}"
        case .open: return "\(host) is open"
        case .interrupted: return "\(host): link lost, waiting"
        case .closed: return "\(host) was closed on the machine"
        case .failed(let why): return "\(host) did not open: \(why)"
        }
    }

    static func tooOld(_ name: String) -> String { "\(name) cannot open a website test. Its agent needs an update." }
    static func noSession(_ name: String) -> String { "No session is running on \(name). Open its window or start recording first." }
}

// MARK: What the agent says

/// What a connection passes on about a website test and the app in front. Times are host-clock seconds; the events still
/// carry the agent's clock (microseconds) in `t` and `of`, which the log turns into take time.
enum LabWebMessage: Equatable {
    /// A full session is running on a machine that can test websites. `fresh`: a new session, so the Chrome of the one
    /// before (if any) is gone.
    case ready(fresh: Bool)
    case state(testID: String, state: String, reason: String?)
    /// The machine ended the session by itself, and its test with it.
    case sessionLost
    case event(testID: String, event: LabWebEvent, host: Double, answeredHost: Double?)
    case activity(event: LabActivityEvent, host: Double)
}

/// Reads an event leniently: a field of an unexpected shape is left out, never the event, and a box or element that does
/// not read is left out of its list. Unknown kinds are kept, unknown fields ignored.
enum LabWebDecode {
    static func int(_ value: Any?) -> Int? {
        guard let n = value as? NSNumber else { return nil }
        let d = n.doubleValue
        return d.isFinite && abs(d) < 9e15 ? Int(d.rounded()) : nil
    }

    private static func bool(_ value: Any?) -> Bool? { (value as? NSNumber)?.boolValue }
    private static func doubles(_ value: Any?) -> [Double]? { (value as? [NSNumber])?.map(\.doubleValue) }

    private static func decoded<T: Decodable>(_ type: T.Type, _ value: Any?) -> T? {
        guard let value, JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    /// `path` comes as a list or as one string; the take keeps a list.
    private static func normalized(_ value: Any?) -> [String: Any]? {
        guard var o = value as? [String: Any] else { return nil }
        if let path = o["path"] as? String { o["path"] = [path] }
        return o
    }

    private static func element(_ value: Any?) -> LabWebElement? { decoded(LabWebElement.self, normalized(value)) }

    private static func box(_ value: Any) -> LabWebBox? {
        guard var o = value as? [String: Any], let el = normalized(o["el"]) else { return nil }
        o["el"] = el
        return decoded(LabWebBox.self, o)
    }

    /// nil without a time and a kind.
    static func web(_ o: [String: Any]) -> LabWebEvent? {
        guard let t = int(o["t"]), let kind = o["kind"] as? String else { return nil }
        func s(_ key: String) -> String? { o[key] as? String }
        var e = LabWebEvent(t: t, visit: s("visit") ?? "", kind: kind)
        e.tab = s("tab"); e.url = s("url"); e.title = s("title"); e.via = s("via"); e.from = s("from"); e.how = s("how")
        e.to = s("to"); e.page = doubles(o["page"]); e.rect = doubles(o["rect"]); e.screen = doubles(o["screen"]); e.on = bool(o["on"])
        e.box = element(o["box"])
        e.els = (o["els"] as? [Any])?.compactMap(box)
        e.el = element(o["el"]); e.at = doubles(o["at"]); e.xy = doubles(o["xy"]); e.button = s("button")
        e.n = int(o["n"]); e.active = bool(o["active"]); e.of = int(o["of"]); e.what = s("what"); e.ms = int(o["ms"])
        e.edits = int(o["edits"]); e.erased = int(o["erased"]); e.filled = bool(o["filled"]); e.status = int(o["status"])
        e.error = s("error"); e.host = s("host"); e.res = s("res"); e.name = s("name")
        return e
    }

    static func activity(_ o: [String: Any]) -> LabActivityEvent? {
        guard let t = int(o["t"]), let kind = o["kind"] as? String else { return nil }
        func s(_ key: String) -> String? { o[key] as? String }
        return LabActivityEvent(t: t, kind: kind, app: s("app"), id: s("id"), role: s("role"), name: s("name"), ctx: s("ctx"),
                                box: doubles(o["box"]), click: doubles(o["click"]), active: bool(o["active"]), on: bool(o["on"]))
    }
}
