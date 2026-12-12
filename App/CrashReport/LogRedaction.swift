//
//  LogRedaction.swift
//  Greenroom
//
//  Takes people out of a log line before it leaves this Mac or goes into the
//  unified log: participant names, meeting topics, window titles, emails, join
//  links and passcodes, Zoom's ZAK and other tokens, meeting numbers, the Mac
//  user's name and the session folder's name (which is the meeting's name).
//
//  A pattern rule, not a promise: a name in a sentence nobody wrote a template
//  for would get through. That is why the crash prompt shows the whole text
//  before anything is sent. Quoted text is always taken out, because the app
//  quotes everything a person typed or named.
//
//  Pure: Foundation only, tested directly. Spec: docs/specs/crash-reports.md R3.
//
import Foundation

enum LogRedaction {
    private struct Rule {
        let regex: NSRegularExpression
        let template: String
        init(_ pattern: String, _ template: String, caseInsensitive: Bool = false) {
            regex = try! NSRegularExpression(
                pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : [])
            self.template = template
        }
    }

    /// In order. Quotes and addresses first, so the name templates below see
    /// text that is already half clean.
    private static let rules: [Rule] = [
        // Whatever the app quoted: topics, window titles, layout and file names.
        Rule("\u{201C}[^\u{201D}\n]*\u{201D}", "\u{201C}\u{2026}\u{201D}"),
        Rule(#"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#, "[email]"),
        // Join links, invite links, anything with a scheme.
        Rule(#"\b(?:https?|zoommtg|zoomus)://[^\s\x{201D}"')>\]]+"#, "[link]", caseInsensitive: true),
        // Passcodes, ZAK and tokens, written as key=value, key: value or "key":"value".
        Rule(#"\b(zak|token|access_token|refresh_token|id_token|authorization|client_secret|api[_-]?key|secret|passcode|password|passwd|pwd)(["']?\s*[:=]\s*)((?:bearer\s+)?(?:"[^"]*"|'[^']*'|\S+))"#,
             "$1$2[removed]", caseInsensitive: true),
        Rule(#"\bbearer\s+[A-Za-z0-9._~+/=\-]+"#, "Bearer [removed]", caseInsensitive: true),
        Rule(#"\beyJ[A-Za-z0-9_\-]{5,}\.[A-Za-z0-9_\-]{5,}\.?[A-Za-z0-9_\-]*"#, "[token]"),
        // Where things are: the Mac user and the session folder (named for the meeting).
        Rule(#"/Users/[^/\s]+"#, "/Users/[user]"),
        Rule(#"Documents/Greenroom/[^/]+/"#, "Documents/Greenroom/[session folder]/"),
        Rule(#"(Moved to Trash: )[^/]+/"#, "$1[session folder]/"),
        // People and windows, by the sentences the app writes them in.
        Rule(#"^((?:[A-Za-z ]{1,24}: )?)(.+?) is waiting to join"#, "$1[name] is waiting to join"),
        Rule(#"\b(Sent|Admitted|Removed|Muted|Unmuted|Spotlighted|Pinned|Unpinned|Renamed|Promoted) (?!everyone\b|all\b)(.+?)(?= back to the waiting room| from the meeting|\.(?:\s|$)|,| \x{2014}| user=|$)"#,
             "$1 [name]"),
        Rule(#"\b(grant|deny|request from|host for) (.+?)(?= user=)"#, "$1 [name]"),
        Rule(#"(Spotlight student: ).*$"#, "$1[name]"),
        Rule(#"\b(Created|Deleted|Opening) (.+?)(?=\. |\.$|\x{2026}|$)"#, "$1 [name]"),
        Rule(#"((?:Layout|Workspace) has view windows: ).*$"#, "$1[\u{2026}]"),
        Rule(#"(no picture from )(.+?)(?= \x{2014}|$)"#, "$1[window]"),
        Rule(#"^((?:[A-Za-z ]{1,24}: )?)(.+?) is on (another (?:display|desktop))"#, "$1[window] is on $3"),
        // Anything long and opaque is a key, an id or a hash.
        Rule(#"\b[A-Za-z0-9_\-]{32,}\b"#, "[token]"),
        // Meeting numbers.
        Rule(#"\b\d{9,11}\b"#, "[meeting id]"),
    ]

    /// A log line starts with its time, then a space. The time stays as it is
    /// and the rest is redacted, so a template can anchor on the start of the
    /// message.
    private static let stamped = try! NSRegularExpression(pattern: #"^(\d{4}-\d{2}-\d{2}T\S+ )(.*)$"#)

    static func redact(_ line: String) -> String {
        let whole = NSRange(line.startIndex..., in: line)
        if let m = stamped.firstMatch(in: line, range: whole),
           let head = Range(m.range(at: 1), in: line), let rest = Range(m.range(at: 2), in: line) {
            return String(line[head]) + redactMessage(String(line[rest]))
        }
        return redactMessage(line)
    }

    static func redactMessage(_ message: String) -> String {
        var text = message
        for rule in rules {
            text = rule.regex.stringByReplacingMatches(
                in: text, range: NSRange(text.startIndex..., in: text), withTemplate: rule.template)
        }
        return text
    }
}
