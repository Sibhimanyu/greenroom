//
//  QuestionsRules.swift
//  Greenroom
//
//  Audience questions in Stage mode (docs/specs/stage-mode.md S9): every decision with no network and no AppKit.
//  The API address, the join link, ordering Top/New, what each button does to the statuses (exactly one question is
//  shown at a time), how the JSON list is read, the retry delays, and the proportions of the two cards the room sees
//  (the presenter page's CSS and the Mac's own drawing both follow `StageCardLayout`). Foundation and CoreGraphics only.
//
import CoreGraphics
import Foundation

enum QuestionStatus: String, Codable, Equatable {
    case new, shown, answered, hidden
}

/// One row of the host's list (`GET /session/:code/questions`).
struct AudienceQuestion: Equatable, Identifiable {
    var id: String
    var text: String
    var name: String
    var votes: Int
    var status: QuestionStatus
    /// ISO-8601 from the server; the same format every time, so plain string order is time order.
    var created: String
    /// Set on this Mac for a question the host or a co-host typed in (the service keeps no author): "Host" or the co-host's
    /// name. Empty for the audience. Shown in the lists; never on a card (the card draws `name`, which is empty for these).
    var author: String = ""
    /// Set when someone on the crew added it from their page (K8): "Meera S · Moderator". The service tells (`author`); the Mac keeps
    /// it for the rest of the session. Empty for the audience and for the host's own. The lists read "Added by Meera S · Moderator".
    var addedBy: String = ""
    /// A room's own team wrote it ("host" or "crew"), and that helper's id. The service says both (rooms only).
    var team: String = ""
    var addedByID: String = ""
    /// The private reply the host or a co-host sent to whoever asked (only the host's list has it; S9.11).
    var reply: String = ""
    /// Its words were changed by the host or a co-host while this Mac was watching (the service keeps no flag; see `QuestionsService`).
    var edited: Bool = false
}

enum QuestionOrder: String, CaseIterable, Equatable {
    case top = "Top"
    case new = "New"
}

enum QuestionAction: Equatable {
    case show, hide, answered, remove
    /// Answered back to Open (Q1), and a deleted question back to Open (the Undo of Delete).
    case reopen, restore

    var title: String {
        switch self {
        case .reopen: return "Reopen"
        case .restore: return "Restore"
        case .show: return "Show"
        case .hide: return "Hide"
        case .answered: return "Answered"
        case .remove: return "Remove"
        }
    }
}

struct QuestionStatusChange: Equatable {
    var id: String
    var status: QuestionStatus
}

enum QuestionsRules {

    // MARK: Where the service lives (the one constant)

    /// THE address of the questions service: one constant, everything else (API base, the QR's direct link) is derived.
    /// Release builds use the Catalyst PRODUCTION AppSail app; Debug (test) builds use the DEVELOPMENT one. The two differ
    /// only by ".development" in the host. The same app serves the web pages too (server/questions/appsail/static.js), so
    /// this origin is also where the audience, presenter and co-host pages live.
    /// The website's own lookup is server/short-link/site/shared/api.js.
    static let productionOrigin = "https://greenroom.catalystappsail.in"
    static let developmentOrigin = "https://greenroom-50047860247.development.catalystappsail.in"

    /// The one decision, pure so it is tested: Debug builds talk to development, everything else to production.
    static func origin(isDebug: Bool) -> String { isDebug ? developmentOrigin : productionOrigin }

    static let serviceOrigin: String = {
        #if DEBUG
        return origin(isDebug: true)
        #else
        return origin(isDebug: false)
        #endif
    }()

    static let apiBase = URL(string: serviceOrigin + "/api/questions")!

    /// How often the list is read when the live stream is not working.
    static let pollInterval: TimeInterval = 4

    static let defaultTitle = "Stage"

    /// The session title: the meeting or take name, or "Stage".
    static func sessionTitle(_ name: String?) -> String {
        let t = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? defaultTitle : String(t.prefix(80))
    }

    // MARK: URLs

    /// The service's codes are six digits (one code for questions, presenters and co-hosts).
    static func isValidCode(_ code: String) -> Bool {
        code.count == 6 && code.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// `base` + path parts (+ query). Parts are percent-encoded one by one.
    static func url(base: URL = apiBase, path: [String], query: [(String, String)] = []) -> URL? {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
        var text = base.absoluteString
        while text.hasSuffix("/") { text.removeLast() }
        text += "/" + path.map { $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0 }.joined(separator: "/")
        guard var c = URLComponents(string: text) else { return nil }
        if !query.isEmpty { c.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) } }
        return c.url
    }

    static func sessionURL(_ code: String, _ leaf: String? = nil, base: URL = apiBase) -> URL? {
        url(base: base, path: ["session", code] + (leaf.map { [$0] } ?? []))
    }
    static func statusURL(_ id: String, base: URL = apiBase) -> URL? { url(base: base, path: ["question", id, "status"]) }

    /// The host of an origin, as shown to people: "https://greenroom.catalystappsail.in" -> "greenroom.catalystappsail.in".
    static func host(ofOrigin origin: String) -> String {
        origin.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
    }

    /// The short address shown as text (the audience page, /ask/): "Go to <host> and enter <CODE>". The service's own host.
    static let shortAddress = host(ofOrigin: serviceOrigin)

    /// What the QR code encodes: the audience page on the service's own origin, with the code after the `#`.
    /// `base` is unused now; it stays so callers did not have to change.
    static func joinLink(code: String, base: URL = apiBase) -> String {
        serviceOrigin + "/ask/#" + code
    }

    /// The address text on the join card: the short one with the audience page's path (`<host>/ask`); the
    /// code is shown separately in big letters.
    static func joinAddress(code: String = "", base: URL = apiBase) -> String { shortAddress + "/ask" }

    static func origin(of url: URL) -> String {
        var c = URLComponents()
        c.scheme = url.scheme; c.host = url.host; c.port = url.port
        return c.string ?? ""
    }

    // MARK: Reading the answers

    struct Listing: Equatable {
        var open: Bool
        var questions: [AudienceQuestion]
        /// "Everyone sees all questions" (S9.11): held by the service, so the console, the co-hosts and the audience pages agree.
        var everyoneSees = false
    }

    static func decodeSession(_ data: Data) -> (code: String, hostKey: String, teamCode: String)? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let code = o["code"] as? String, let key = o["hostKey"] as? String, !code.isEmpty, !key.isEmpty else { return nil }
        // An older service has no team code: presenters and co-hosts then use the one code, as they did.
        return (code, key, (o["teamCode"] as? String).flatMap { isValidCode($0) ? $0 : nil } ?? code)
    }

    static func decodeListing(_ data: Data) -> Listing? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rows = o["questions"] as? [[String: Any]] else { return nil }
        let qs: [AudienceQuestion] = rows.compactMap { r in
            let id: String
            if let s = r["id"] as? String { id = s } else if let n = r["id"] as? Int { id = String(n) } else { return nil }
            guard !id.isEmpty, let text = r["text"] as? String else { return nil }
            let votes = (r["votes"] as? Int) ?? Int((r["votes"] as? Double) ?? 0)
            return AudienceQuestion(id: id, text: text, name: (r["name"] as? String) ?? "", votes: max(votes, 0),
                                    status: (r["status"] as? String).flatMap(QuestionStatus.init(rawValue:)) ?? .new,
                                    created: (r["created"] as? String) ?? "", addedBy: addedByLabel(r["author"]),
                                    team: (r["team"] as? String) ?? "", addedByID: (r["author"] as? [String: Any])?["id"] as? String ?? "",
                                    reply: (r["reply"] as? String) ?? "")
        }
        return Listing(open: (o["open"] as? Bool) ?? true, questions: qs, everyoneSees: (o["everyoneSees"] as? Bool) ?? false)
    }

    /// A Server-Sent Events line: the event name when it is an `event:` line.
    static func eventName(ofLine line: String) -> String? {
        guard line.hasPrefix("event:") else { return nil }
        return line.dropFirst("event:".count).trimmingCharacters(in: .whitespaces)
    }

    // MARK: Questions the host or a co-host adds (docs/specs/stage-mode.md S9.10)

    /// The same limit as the audience page and the service (`server/questions/appsail/rules.js` MAX_QUESTION).
    static let maxQuestionLength = 280
    static let hostAuthor = "Host"
    static let addPlaceholder = "Add a question"
    static let addNotOpen = "Questions open when the session starts."
    static let addFailed = "That question didn\u{2019}t go through. Check the connection."
    static let addTooLong = "Keep it under \(maxQuestionLength) characters."

    enum QuestionInput: Equatable {
        case empty, tooLong
        case ok(String)
    }

    /// Control characters out, whitespace collapsed (the service does the same); empty text is ignored.
    static func cleanQuestion(_ raw: String) -> QuestionInput {
        let spaced = String(raw.unicodeScalars.map { $0.value < 0x20 || $0.value == 0x7f || $0.value == 0x2028 || $0.value == 0x2029 ? " " : Character($0) })
        let text = spaced.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        if text.isEmpty { return .empty }
        return text.count > maxQuestionLength ? .tooLong : .ok(text)
    }

    /// The author is the host's own name for it ("Host") or the co-host's name; a blank co-host name reads "Co-host".
    static func author(coHostName: String?) -> String {
        guard let name = coHostName else { return hostAuthor }
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "Co-host" : String(t.prefix(40))
    }

    /// The question's own device on the service: any valid id (8 to 64 letters, digits, `_`, `-`).
    /// A room's says so: the service marks its questions as the team's own.
    static func hostDeviceId(_ uuid: String, room: Bool = false) -> String { (room ? "room-host-" : "host-") + uuid.lowercased() }

    /// What goes to `POST /session`: `teamCode: true` asks the service for the second (team) code and private questions;
    /// without it a session has one code. New sessions start closed: Start Session opens them (`POST .../open`).
    static func createBody(title: String) -> [String: Any] { ["title": title, "teamCode": true] }

    /// What goes to `POST /session/:code/question`: the name stays empty so no card shows one.
    static func addBody(text: String, deviceId: String, name: String = "") -> [String: String] { ["text": text, "name": name, "deviceId": deviceId] }

    /// A call guest's name as the service takes it: one line, at most 40 characters as it counts them (it refuses more).
    static func askerName(_ raw: String) -> String {
        var name = raw.components(separatedBy: CharacterSet.controlCharacters.union(.whitespacesAndNewlines))
            .filter { !$0.isEmpty }.joined(separator: " ")
        while name.utf16.count > 40 { name.removeLast() }
        return name.trimmingCharacters(in: .whitespaces)
    }

    /// Whether a chat line can be made a question: questions are on, and a take runs or the service takes them any time.
    static func takesChatQuestion(sessionStarted: Bool, takesAnytime: Bool, asking: Bool, recording: Bool) -> Bool {
        sessionStarted && asking && (recording || takesAnytime)
    }

    /// What goes to `POST .../open`. A room asks to take questions whether or not anything records (`anytime`), and says
    /// whether its Questions are on. Every other session sends nothing, as before.
    static func openBody(room: Bool, asking: Bool) -> [String: Any] { room ? ["anytime": true, "questions": asking] : [:] }
    /// The service said it will. An older one says nothing, and takes questions only while a take runs.
    static func takesAnytime(_ data: Data) -> Bool { ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["anytime"] as? Bool == true }

    static func decodeCreatedId(_ data: Data) -> String? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        if let s = o["id"] as? String, !s.isEmpty { return s }
        if let n = o["id"] as? Int { return String(n) }
        return nil
    }

    /// The words when the service refuses (nil when it took the question).
    static func addOutcome(status: Int) -> String? {
        switch status {
        case 200..<300: return nil
        case 409: return addNotOpen
        case 429: return "Slow down a little, then try again."
        default: return addFailed
        }
    }

    /// "Meera S · Moderator" from the service's `author` `{id, name, role}`; empty when there is none or no name.
    static func addedByLabel(_ any: Any?) -> String {
        guard let o = any as? [String: Any], let name = (o["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return "" }
        return name + " \u{00B7} " + (o["role"] as? String == "operator" ? "Operator" : "Moderator")
    }

    /// Who is shown in the lists: "Added by Meera S · Moderator" for a crew question, the author when the host typed it, else the audience name.
    static func listName(_ q: AudienceQuestion) -> String {
        if !q.addedBy.isEmpty { return "Added by " + q.addedBy }
        return q.author.isEmpty ? q.name : q.author
    }

    /// Fills `addedBy` from what this Mac already learned (the service forgets authors when it restarts) and returns what it knows now.
    static func withCrewAuthors(_ all: [AudienceQuestion], known: [String: String]) -> (list: [AudienceQuestion], known: [String: String]) {
        var known = known
        let list = all.map { q -> AudienceQuestion in
            var m = q
            if !q.addedBy.isEmpty { known[q.id] = q.addedBy } else if let k = known[q.id] { m.addedBy = k }
            return m
        }
        return (list, known)
    }

    /// The list as the service sent it, with the authors this Mac knows.
    static func withAuthors(_ all: [AudienceQuestion], _ authors: [String: String]) -> [AudienceQuestion] {
        guard !authors.isEmpty else { return all }
        return all.map { q in
            guard let a = authors[q.id] else { return q }
            var m = q; m.author = a; return m
        }
    }

    // MARK: The team code (S9.14)

    /// What the console's Presenter QR carries: straight into presenting (the person still knocks, unless invited by email).
    static func presentLink(teamCode: String) -> String { serviceOrigin + "/present/#" + teamCode }

    /// Who a code link is for. The crew no longer joins with a code (crew-signin-only): only the presenter and the hop device do.
    enum TeamLinkRole: String, CaseIterable, Identifiable {
        case presenter = "Presenter"
        /// The hop device (docs/specs/stage-hop.md): opened from the Projector card, not from the code banner.
        case hop = "Hop device"
        /// The one the code banner shows a button for (the hop device's QR is opened from the Projector card).
        static var allCases: [TeamLinkRole] { [.presenter] }
        var id: String { rawValue }
        /// The console button that opens this role's QR.
        var qrButton: String { rawValue + " QR" }
        var qrHelp: String {
            switch self {
            case .presenter: return "Show a QR that opens straight into presenting."
            case .hop: return HopRules.showQRHelp
            }
        }
        /// The sheet's title.
        var sheetTitle: String {
            switch self {
            case .presenter: return "Invite a presenter"
            case .hop: return HopRules.sheetTitle
            }
        }
        var scanLine: String {
            switch self {
            case .presenter: return "Opens straight into presenting."
            case .hop: return HopRules.sheetScanLine
            }
        }
        func link(teamCode: String) -> String {
            switch self {
            case .presenter: return QuestionsRules.presentLink(teamCode: teamCode)
            case .hop: return HopRules.link(origin: serviceOrigin, teamCode: teamCode)
            }
        }
    }
    static let audienceLabel = "Audience"
    static let audienceHelp = "The code the audience types at \(shortAddress) to ask questions."
    static let audienceQRButton = "Audience QR"
    static let audienceQRHelp = "Show a QR that opens the questions page for the audience."
    static let audienceSheetTitle = "Audience questions"
    static let audienceScanLine = "Anyone can scan this to ask a question."
    static let audienceSheetHelp = "Opens the questions page with the code already in it."
    static let teamLabel = "Presenter code"
    static let oneCodeLabel = "Code"
    /// The team code to show beside the audience's, or nil when the service gave only one code (it does both jobs):
    /// the same number is never shown twice as if it were two.
    static func shownTeamCode(code: String?, teamCode: String?) -> String? { teamCode == code ? nil : teamCode }

    // MARK: Copying the codes (the console's banner)

    enum CodeKind { case audience, team }
    /// One thing a click or a menu entry puts on the clipboard.
    struct CopyChoice: Equatable { let title: String; let text: String }
    static let copiedLabel = "Copied"
    /// How long the label reads "Copied" before it goes back.
    static let copiedSeconds: Double = 1.5

    /// The code as typed: digits only, no grouping space.
    static func copyText(code: String) -> String { code.filter(\.isNumber) }
    static func copyAccessibilityLabel(_ kind: CodeKind) -> String { kind == .audience ? "Copy audience code" : "Copy presenter code" }
    static func copyHelp(_ kind: CodeKind) -> String { kind == .audience ? "Copy the audience code" : "Copy the presenter code" }
    /// A click copies the first choice; the right-click menu lists them all.
    static func copyChoices(_ kind: CodeKind, code: String) -> [CopyChoice] {
        let digits = copyText(code: code)
        switch kind {
        case .audience:
            return [CopyChoice(title: "Copy code", text: digits), CopyChoice(title: "Copy link", text: joinLink(code: digits))]
        case .team:
            return [CopyChoice(title: "Copy code", text: digits),
                    CopyChoice(title: "Copy presenter link", text: presentLink(teamCode: digits))]
        }
    }
    static let copyAddressChoice = CopyChoice(title: "Copy address", text: serviceOrigin)
    static let copyAddressHelp = "Copy the site address"
    static let teamQRStatus = "You will be asked to let them in."
    static let teamHelp = "For presenters only. The crew joins by invite, not with a code. It is never on the audience screen or in the recording."

    // MARK: Private questions and replies (S9.11)

    static let everyoneSeesTitle = "Everyone sees all questions"
    static let everyoneSeesHelp = "Off: each person sees only their own questions and your replies to them. On: everyone sees every question and can vote."
    static let maxReplyLength = 500
    static let replyTitle = "Reply"
    static let editReplyTitle = "Edit reply"
    static let replyPlaceholder = "Reply to the person who asked"
    static let replyHelp = "Only the person who asked sees this reply. Empty takes it back."

    enum ReplyInput: Equatable {
        case tooLong
        /// Empty text takes a reply back.
        case ok(String)
    }

    static func cleanReply(_ raw: String) -> ReplyInput {
        let spaced = String(raw.unicodeScalars.map { $0.value < 0x20 || $0.value == 0x7f || $0.value == 0x2028 || $0.value == 0x2029 ? " " : Character($0) })
        let text = spaced.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return text.count > maxReplyLength ? .tooLong : .ok(text)
    }

    static func replyURL(_ id: String, base: URL = apiBase) -> URL? { url(base: base, path: ["question", id, "reply"]) }
    static func settingsURL(_ code: String, base: URL = apiBase) -> URL? { sessionURL(code, "settings", base: base) }
    static func settingsBody(everyoneSees: Bool) -> [String: Any] { ["everyoneSees": everyoneSees] }
    static func replyBody(_ text: String) -> [String: Any] { ["text": text] }

    // MARK: Editing a question's words (Q1.9)

    static let editTitle = "Edit"
    static let editEmpty = "A question cannot be empty."
    static let editFailed = "That edit didn\u{2019}t go through. Check the connection."
    static let editPlaceholder = "The question"
    static let editedMark = "Edited"
    static func editURL(_ id: String, base: URL = apiBase) -> URL? { url(base: base, path: ["question", id, "edit"]) }
    static func editBody(_ text: String) -> [String: Any] { ["text": text] }

    /// The list with one question's words replaced.
    static func editing(id: String, to text: String, in all: [AudienceQuestion]) -> [AudienceQuestion] {
        all.map { q in
            guard q.id == id else { return q }
            var q = q
            q.text = text
            return q
        }
    }

    /// Ids whose words differ between two lists (a question in both).
    static func editedIDs(from old: [AudienceQuestion], to new: [AudienceQuestion]) -> Set<String> {
        let was = Dictionary(old.map { ($0.id, $0.text) }, uniquingKeysWith: { a, _ in a })
        return Set(new.filter { q in was[q.id].map { $0 != q.text } ?? false }.map(\.id))
    }

    static func markingEdited(_ all: [AudienceQuestion], _ ids: Set<String>) -> [AudienceQuestion] {
        guard !ids.isEmpty else { return all }
        return all.map { q in
            guard ids.contains(q.id), !q.edited else { return q }
            var m = q; m.edited = true; return m
        }
    }

    /// The line under a question that has a reply, in the host's and co-hosts' lists.
    static func repliedLine(_ reply: String) -> String { "Replied: " + reply }

    // MARK: The list

    /// Not hidden; answered ones last; then Top = most votes (newest first on a tie), New = newest first.
    static func ordered(_ all: [AudienceQuestion], by order: QuestionOrder) -> [AudienceQuestion] {
        let live = all.filter { $0.status != .hidden }
        func before(_ a: AudienceQuestion, _ b: AudienceQuestion) -> Bool {
            if (a.status == .answered) != (b.status == .answered) { return b.status == .answered }
            if order == .top, a.votes != b.votes { return a.votes > b.votes }
            if a.created != b.created { return a.created > b.created }
            return a.id > b.id
        }
        return live.sorted(by: before)
    }

    /// What the Questions card shows (owner, 2026-12-16): only when everyone can see all questions can people vote, so only
    /// then are there a Top / New switch and vote counts. Off: newest first, no votes. The person's last choice is kept
    /// by the view and comes back when the setting does.
    struct ListView: Equatable {
        var showsSwitch: Bool
        var order: QuestionOrder
        var showsVotes: Bool
    }
    static func listView(everyoneSees: Bool, choice: QuestionOrder) -> ListView {
        everyoneSees ? ListView(showsSwitch: true, order: choice, showsVotes: true)
                     : ListView(showsSwitch: false, order: .new, showsVotes: false)
    }

    /// The question the room sees. When the service reports several shown (a race between presses, or two hosts) the
    /// one this Mac pressed last (`preferring`) wins; otherwise the newest.
    static func shown(in all: [AudienceQuestion], preferring id: String? = nil) -> AudienceQuestion? {
        let marked = all.filter { $0.status == .shown }
        if let id, let mine = marked.first(where: { $0.id == id }) { return mine }
        return marked.max { ($0.created, $0.id) < ($1.created, $1.id) }
    }

    /// The buttons a row offers.
    static func actions(for status: QuestionStatus) -> [QuestionAction] {
        switch status {
        case .new: return [.show, .answered, .remove]
        case .shown: return [.hide, .answered, .remove]
        case .answered: return [.show, .remove]
        case .hidden: return []
        }
    }

    /// A row shows ONE main button (Show or Hide) and a "\u{2026}" menu with the rest, so the asker and the votes fit.
    static func rowActions(for status: QuestionStatus) -> (primary: QuestionAction?, menu: [QuestionAction]) {
        let all = actions(for: status)
        guard let first = all.first else { return (nil, []) }
        return (first, Array(all.dropFirst()))
    }

    enum TeamCodeChange: Equatable { case none, followInPlace, restart }
    /// What the presenter link and the co-host room do when the team code they hold is no longer the session's: the SAME session
    /// (same host key) only has a new way in, so they carry on and learn the new code; another session starts over.
    static func teamCodeChange(heldKey: String?, heldCode: String?, nowKey: String, nowCode: String) -> TeamCodeChange {
        guard let heldKey, let heldCode else { return .restart }
        if heldKey != nowKey { return .restart }
        return heldCode == nowCode ? .none : .followInPlace
    }

    static func teamCodeURL(_ code: String, base: URL = apiBase) -> URL? { sessionURL(code, "team-code", base: base) }
    static func decodeTeamCode(_ data: Data) -> String? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let c = o["teamCode"] as? String, isValidCode(c) else { return nil }
        return c
    }

    /// What a button changes. Exactly one question is shown: showing one puts the one on screen back to new; Hide puts
    /// it back to new too; Answered and Remove (= hidden) take it off screen by moving it on.
    static func changes(_ action: QuestionAction, id: String, in all: [AudienceQuestion]) -> [QuestionStatusChange] {
        guard let q = all.first(where: { $0.id == id }) else { return [] }
        switch action {
        case .show:
            if q.status == .shown, all.filter({ $0.status == .shown }).count == 1 { return [] }
            return all.filter { $0.status == .shown && $0.id != id }.map { QuestionStatusChange(id: $0.id, status: .new) }
                + [QuestionStatusChange(id: id, status: .shown)]
        case .hide: return q.status == .shown ? [QuestionStatusChange(id: id, status: .new)] : []
        case .answered: return q.status == .answered ? [] : [QuestionStatusChange(id: id, status: .answered)]
        case .remove: return q.status == .hidden ? [] : [QuestionStatusChange(id: id, status: .hidden)]
        case .reopen: return QuestionLogRules.reopenChanges(id: id, in: all)
        case .restore: return QuestionLogRules.restoreChanges(id: id, in: all)
        }
    }

    /// "Clear": whatever is shown goes back to new.
    static func clearChanges(in all: [AudienceQuestion]) -> [QuestionStatusChange] {
        all.filter { $0.status == .shown }.map { QuestionStatusChange(id: $0.id, status: .new) }
    }

    static func applying(_ changes: [QuestionStatusChange], to all: [AudienceQuestion]) -> [AudienceQuestion] {
        all.map { q in
            var q = q
            if let c = changes.last(where: { $0.id == q.id }) { q.status = c.status }
            return q
        }
    }

    // MARK: Retrying

    /// The wait after `failures` failed reads in a row: 4 s while things work (and for the first miss), then doubling to 30 s.
    static func retryDelay(failures: Int) -> TimeInterval {
        guard failures > 0 else { return pollInterval }
        return min(pollInterval * pow(2, Double(failures)), 30)
    }

    /// A quiet stream is dead after this long. The service sends a keep-alive every 20 s (server/questions/appsail/bus.js), so 60 s
    /// is three missed beats; a stream that hung after a Wi-Fi change then costs a minute, not the hour it used to.
    static let streamIdleTimeout: TimeInterval = 60

    /// The Mac's network changed or came back: the next attempt is at once, from the shortest wait (stage-mode S18.2).
    static func failuresAfterNetworkChange(_ failures: Int, reconnects: Bool) -> Int { reconnects ? 0 : failures }

    /// A reply that will never get better: the session is gone, expired, or the key is wrong.
    static func isFatal(status: Int) -> Bool { status == 403 || status == 404 }

    // MARK: Words

    static let emptyListText = "No questions yet."

    /// Stage's Questions button (stage-mode S9.4): "3 new" while questions wait to be read, else the count, else "None yet".
    static func chipValue(_ all: [AudienceQuestion]) -> String {
        let waiting = all.filter { $0.status == .new }.count
        if waiting > 0 { return "\(waiting) new" }
        return all.isEmpty ? "None yet" : "\(all.count) asked"
    }
    static func joinHint(code: String?) -> String {
        code == nil ? "Getting your code\u{2026}" : "Everyone can scan the join card or open the address."
    }

    // MARK: Before the session starts (docs/specs/stage-mode.md S14.7)

    /// What the pop-out and the console say in the list's place until Start Session opens the room.
    static let waitingText = "Questions open when the session starts."

    /// The list (order, Clear, rows) only exists once the session has started.
    static func showsList(sessionStarted: Bool) -> Bool { sessionStarted }

    /// "Start fresh" clears a list that does not exist before the session starts, so it is hidden until then.
    static func showsStartFresh(sessionStarted: Bool) -> Bool { sessionStarted }

    /// What a stored room's check (`GET /session/:code/questions`, which answers 200 even while closed) means for entering
    /// Stage: 2xx the room works and stays closed; 403 or 404 it is not ours any more (make a new one); else try again.
    enum CheckOutcome: Equatable { case usable, newRoom, retry }

    static func checkOutcome(status: Int) -> CheckOutcome {
        if (200..<300).contains(status) { return .usable }
        return isFatal(status: status) ? .newRoom : .retry
    }

    // MARK: The room (docs/specs/stage-webrtc.md S12.6 to S12.9)

    /// Where the Mac keeps its room: the code and its host key, in the Keychain through `SecretStore`.
    static let roomCodeKey = "stageRoomCode"
    static let roomHostKeyKey = "stageRoomHostKey"

    /// What `POST /session/:code/open` answered, as the Mac acts on it: 2xx the visit began; 403 or 404 the room is not
    /// ours any more (wrong key, unknown or expired), so make a new one; anything else (offline, 5xx) try again later.
    enum OpenOutcome: Equatable { case opened, newRoom, retry }

    static func openOutcome(status: Int) -> OpenOutcome {
        if (200..<300).contains(status) { return .opened }
        return isFatal(status: status) ? .newRoom : .retry
    }

    /// A stored room is used only when both halves are there and the code looks like one.
    static func storedRoom(code: String?, hostKey: String?) -> (code: String, hostKey: String)? {
        guard let code, let hostKey, !hostKey.isEmpty, isValidCode(code) else { return nil }
        return (code, hostKey)
    }

    static func decodeOpen(_ data: Data) -> Bool {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["open"] as? Bool == true
    }

    static let startFreshTitle = "Start fresh"
    static let startFreshHelp = "Clears the list for a new talk. The code stays the same."
    static let startFreshFailed = "That didn\u{2019}t go through. Check the connection."
    static let codeLine = StageKnockRules.codeLine
}

// MARK: - The two cards the room sees

/// What is on the projector (and in the recording): at most one question, and the join card. One value; the presenter
/// page and the Mac's own drawing both show exactly this.
struct StageCards: Equatable {
    struct Question: Equatable {
        var text: String
        var name: String
        /// A room team's question with no name: its card has no name line.
        var noAskerLine = false
    }
    struct Join: Equatable {
        var address: String
        var code: String
        /// PNG of the QR code (black on white, quiet zone included).
        var qrPNG: Data?
    }
    var question: Question?
    var join: Join?

    var isEmpty: Bool { question == nil && join == nil }
}

/// The look, as fractions of the picture (width `W`, height `H`), shared by `present.css` (vw/vh) and
/// `StageCardDrawing`. Rects are in a bottom-left origin (CoreGraphics). Change both together (S9.8).
enum StageCardLayout {
    // Scrim behind the join card: the whole slot, black at this alpha (the slide stays faintly visible).
    static let scrimAlpha: CGFloat = 0.55
    /// How dark the picture behind the cards is now: a question and the join card dim it alike (owner, 2026-12-16), once, not
    /// twice, with both up; and one question crossing into the next (two half-seen cards) keeps it dark, with no blink.
    static func scrim(cardAlphas: [CGFloat]) -> CGFloat { scrimAlpha * min(1, cardAlphas.reduce(0, +)) }

    // Question card: top centre (owner, 2026-12-17), white, a lime bar on the left edge.
    static let questionWidth: CGFloat = 0.64        // of W
    static let questionTop: CGFloat = 0.03          // of H
    static let questionPadX: CGFloat = 0.02         // of W
    static let questionPadY: CGFloat = 0.02         // of W
    static let questionBar: CGFloat = 0.005         // of W, the lime bar inside the left edge
    static let questionHeader: CGFloat = 0.019      // of W, height of the pill row
    static let questionHeaderGap: CGFloat = 0.010   // of W, pill row to the question
    static let questionNameGap: CGFloat = 0.006     // of W
    static let questionMark: CGFloat = 0.016        // of W, mark height
    static let pillFont: CGFloat = 0.011            // of W
    static let pillPadX: CGFloat = 0.007            // of W
    static let pillGap: CGFloat = 0.006             // of W, mark to pill
    static let questionFont: CGFloat = 0.024        // of W
    static let questionNameFont: CGFloat = 0.014    // of W
    static let questionMaxLines = 6
    static let cornerRadius: CGFloat = 0.014        // of W (question card)
    static let joinCornerRadius: CGFloat = 0.016    // of W

    // Shadow under both cards.
    static let shadowAlpha: CGFloat = 0.25
    static let shadowBlur: CGFloat = 0.025          // of W
    static let shadowOffset: CGFloat = 0.006        // of W, downward

    // Join card: centred, big. 32% rather than 34% so it stays under 80% of H at 16:9.
    static let joinWidth: CGFloat = 0.32            // of W
    static let joinPad: CGFloat = 0.024             // of W
    static let joinHeader: CGFloat = 0.028          // of W, the mark + "Ask a question" row
    static let joinMark: CGFloat = 0.028            // of W
    static let joinLabelFont: CGFloat = 0.024       // of W
    static let joinAddressFont: CGFloat = 0.015     // of W
    static let joinCodeFont: CGFloat = 0.042        // of W
    static let joinGap: CGFloat = 0.008             // of W
    static let joinCodeLineHeight: CGFloat = 1.1    // of the code font

    /// Line heights as multiples of the font size.
    static let lineHeight: CGFloat = 1.3

    /// How much a one-line text is scaled so it fits its room: 1 when it fits already.
    static func fit(needs: CGFloat, room: CGFloat) -> CGFloat {
        guard needs > room, needs > 0, room > 0 else { return 1 }
        return room / needs * 0.99
    }

    static func joinHeight(width W: CGFloat) -> CGFloat {
        let pad = joinPad * W, gap = joinGap * W
        let inner = joinWidth * W - 2 * pad
        return pad + joinHeader * W + gap + inner + gap
            + joinAddressFont * W * lineHeight + gap + joinCodeFont * W * joinCodeLineHeight + pad
    }

    static func joinRect(in size: CGSize) -> CGRect {
        let w = joinWidth * size.width, h = joinHeight(width: size.width)
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    /// The question card for a text that needs `contentHeight` points (text plus name line).
    static func questionRect(in size: CGSize, contentHeight: CGFloat) -> CGRect {
        let w = questionWidth * size.width
        let h = questionHeader * size.width + questionHeaderGap * size.width + contentHeight + 2 * questionPadY * size.width
        return CGRect(x: (size.width - w) / 2, y: size.height - questionTop * size.height - h, width: w, height: h)
    }
}

/// What a room's recording may keep of the questions (day 16): what was asked with nothing recording is stored nowhere,
/// unless the recording shows it.
enum RoomQuestionStorage {
    /// A take starts: what its log begins with, and the ids it must not hold.
    static func begin(_ all: [AudienceQuestion], onScreen: String?, room: Bool)
        -> (seeded: [AudienceQuestion], unstored: Set<String>) {
        guard room else { return (all, []) }
        return (all.filter { $0.id == onScreen }, Set(all.map(\.id).filter { $0 != onScreen }))
    }

    /// What happens to a waiting one is dropped until it is put on screen or answered; from then on it is logged.
    static func keeping(_ events: [QuestionLogEvent], unstored: Set<String>)
        -> (events: [QuestionLogEvent], unstored: Set<String>) {
        let used = events.filter { $0.event == .shown || $0.event == .answered }.map(\.id)
        let left = unstored.subtracting(used)
        return (events.filter { !left.contains($0.id) }, left)
    }
}
