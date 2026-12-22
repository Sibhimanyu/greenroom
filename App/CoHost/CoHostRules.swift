//
//  CoHostRules.swift
//  Greenroom
//
//  Every decision of the co-host path on the Mac (docs/specs/stage-cohost.md C1 to C7), with no network and no AppKit:
//  the one console snapshot (`Snapshot`, the JSON of C7.5, built from the same values `StageConsoleModel` is built from),
//  the clock the page counts the take with, what an action from a co-host means (`decode`, `check`, staleness, the log
//  line, the note's words), the room (opened for the session code), the host calls' addresses and answers,
//  the sizes pictures must fit, and the words the console's Co-hosts section says. Foundation and CoreGraphics only; the
//  tests compile this file as it is. The plumbing is `CoHostService`.
//
import CoreGraphics
import Foundation

enum CoHostRules {

    // MARK: Limits (C7.6; the server enforces the same numbers)

    static let maxCoHosts = 3
    /// An action whose server time is older than this was queued while the Mac was away: refused, never applied late.
    static let staleMs: Int64 = 30_000
    static let previewMaxBytes = 80 * 1024
    static let previewWidth: CGFloat = 640
    static let thumbMaxBytes = 20 * 1024
    static let thumbWidth: CGFloat = 320
    /// The server refuses a snapshot over 64 KB; this leaves room for the envelope.
    static let stateMaxBytes = 60 * 1024
    static let maxQuestions = 100
    static let maxThumbs = 48
    /// A change is published this long after it settles (the server accepts one a 50 ms).
    static let publishDelay: TimeInterval = 0.15
    static let levelsInterval: TimeInterval = 0.25
    static let previewInterval: TimeInterval = 0.3
    static let pollInterval: TimeInterval = 1.0
    static let endAskTimeoutSec = 8
    /// JPEG qualities tried in turn until a picture fits its size.
    static let jpegQualities: [Double] = [0.7, 0.55, 0.4, 0.3, 0.2]

    // MARK: The presenter's live thumbnail (2026-12-17)

    /// How often the presenter's picture is looked at, and so the fastest a new thumbnail can be made.
    static let presenterThumbInterval: TimeInterval = 3
    /// The card the thumbnail belongs to (`OwnSlideRules.presenterID`): its key is `slide-presenter`.
    static let presenterThumbKey = thumbKey("slide", OwnSlideRules.presenterID)

    enum PresenterThumbStep: Equatable {
        /// Do nothing (nobody wants it, nothing new, or too soon).
        case wait
        /// Make a new thumbnail from the picture now.
        case make
        /// The picture is gone: drop the thumbnail so the card goes back to its labelled icon.
        case clear
    }

    /// One look at the presenter's picture. `wanted`: a console is showing it or a co-host is in (otherwise no work at all).
    /// `seq`: the feed's picture sequence; `lastSeq`/`lastAt`: what the last thumbnail was made from, and when (uptime seconds).
    static func presenterThumbStep(wanted: Bool, hasPicture: Bool, haveThumb: Bool, seq: UInt64, lastSeq: UInt64?,
                                   lastAt: TimeInterval?, now: TimeInterval) -> PresenterThumbStep {
        guard wanted else { return .wait }
        guard hasPicture else { return haveThumb ? .clear : .wait }
        if let lastSeq, lastSeq == seq, haveThumb { return .wait }   // nothing changed
        if let lastAt, now - lastAt < presenterThumbInterval, haveThumb { return .wait }
        return .make
    }

    // MARK: Addresses

    /// `<origin>/api/cohost/<code>/<path...>`, each part percent-encoded.
    static func url(origin: String, code: String, path: [String] = [], query: [(String, String)] = []) -> URL? {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
        var text = origin
        while text.hasSuffix("/") { text.removeLast() }
        text += "/api/cohost/" + ([code] + path).map { $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0 }.joined(separator: "/")
        guard var c = URLComponents(string: text) else { return nil }
        if !query.isEmpty { c.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) } }
        return c.url
    }

    /// The key a thumbnail is stored under: `layout-<id>` or `slide-<id>`, only `A-Za-z0-9_-`, at most 64 characters.
    static func thumbKey(_ prefix: String, _ id: String) -> String {
        let clean = String(id.unicodeScalars.map { s -> Character in
            (s.isASCII && (CharacterSet.alphanumerics.contains(s) || s == "-" || s == "_")) ? Character(s) : "_"
        })
        return String((prefix + "-" + clean).prefix(64))
    }

    // MARK: Whether it runs (C3, spec: only while a Stage session runs)

    /// Co-hosts join with the session code (the questions code), so there is nothing to invite: the service runs while a Stage
    /// session is up and its room is open.
    static func runs(sessionUp: Bool, questionsStarted: Bool, hasRoom: Bool) -> Bool {
        sessionUp && questionsStarted && hasRoom
    }

    // MARK: The room (joined by the session code; the Mac only opens it)

    enum OpenOutcome: Equatable { case ready, retry }

    /// `POST /<code>/open` is idempotent: any 2xx means the room is there. 403/404/5xx or no answer: try again (a wrong key is mended
    /// by `QuestionsService`, which makes a new room and a new code).
    static func openOutcome(status: Int) -> OpenOutcome { (200..<300).contains(status) ? .ready : .retry }

    /// A call the service answers 403 or 404 to: the room is gone or the key changed.
    static func isGone(status: Int) -> Bool { status == 403 || status == 404 }

    // MARK: The people (the server owns the list)

    struct Person: Equatable, Identifiable {
        var id: String
        var name: String
        /// `phone` or `desktop`.
        var kind: String
        /// "Ravi \u{00B7} phone".
        var label: String
        var connected: Bool
        /// `operator` or `moderator` (C10). A service that sends none (an older one) means operator: everyone could do everything.
        var role: String = CoHostRules.roleOperator
        /// L11: the session owner's own console from the web (the same person as the host). An operator the 2-operator cap does not count.
        var isOwner = false
    }

    /// A co-host waiting at the door.
    struct Request: Equatable, Identifiable {
        var id: String
        var label: String
        var name: String
        var kind: String
    }

    struct Listing: Equatable {
        var people: [Person] = []
        var requests: [Request] = []
        var watching = 0
    }

    private static func int(_ any: Any?) -> Int? {
        if let i = any as? Int { return i }
        if let d = any as? Double { return Int(d) }
        if let s = any as? String { return Int(s) }
        return nil
    }
    /// A JSON number with no fraction: not a string, not a boolean (JSON `true` arrives as an NSNumber that reads as 1).
    private static func wholeNumber(_ any: Any?) -> Int? {
        guard let n = any as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue == n.doubleValue.rounded() else { return nil }
        return n.intValue
    }
    private static func int64(_ any: Any?) -> Int64? { int(any).map(Int64.init) }
    private static func text(_ any: Any?, max: Int = 80) -> String? {
        guard let s = any as? String, !s.isEmpty, s.count <= max else { return nil }
        return s
    }

    private static func person(_ any: Any?) -> Person? {
        guard let o = any as? [String: Any], let id = text(o["id"], max: 64), let name = text(o["name"], max: 120) else { return nil }
        let kind = (o["kind"] as? String) == "phone" ? "phone" : "desktop"
        return Person(id: id, name: name, kind: kind, label: (o["label"] as? String) ?? "\(name) \u{00B7} \(kind)",
                      connected: (o["connected"] as? Bool) ?? false,
                      role: (o["role"] as? String) == roleModerator ? roleModerator : roleOperator,
                      isOwner: (o["owner"] as? Bool) == true)
    }

    private static func request(_ any: Any?) -> Request? {
        guard let o = any as? [String: Any], let id = text(o["id"], max: 64) else { return nil }
        let name = (o["name"] as? String) ?? ""
        let kind = (o["kind"] as? String) == "phone" ? "phone" : "desktop"
        let label = (o["label"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (name.isEmpty ? "Someone \u{00B7} \(kind)" : "\(name) \u{00B7} \(kind)")
        return Request(id: id, label: label, name: name, kind: kind)
    }

    /// `GET /<code>/cohosts`.
    static func decodeListing(_ data: Data) -> Listing? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let people = ((o["cohosts"] as? [Any]) ?? []).compactMap(person)
        let requests = ((o["knocks"] as? [Any]) ?? []).compactMap(request)
        return Listing(people: people, requests: requests, watching: int(o["watching"]) ?? 0)
    }

    /// The list after a `knock` or `knock-gone`: oldest first, a repeat changes nothing, at most five.
    static func applying(_ payload: HostEvent.Payload, to requests: [Request]) -> [Request] {
        switch payload {
        case .knock(let r):
            guard !requests.contains(where: { $0.id == r.id }), requests.count < 5 else { return requests }
            return requests + [r]
        case .knockGone(let id): return requests.filter { $0.id != id }
        default: return requests
        }
    }

    // MARK: What arrives from the service (the host's stream and its polling twin)

    struct HostEvent: Equatable {
        enum Payload: Equatable {
            case knock(Request)
            case knockGone(String)
            case joined(Person)
            case watching(Int)
            case action(Incoming)
            /// A crew note or message was written at the service (K3): the Mac pulls `records?after=`.
            case record
            /// A bucket of audience reactions closed (K9.4): the Mac pulls `reactions?after=`.
            case reactions
            /// The crew changed the five reactions or the switch (K9.4).
            case reactionSet(ReactionsRules.ChosenSet)
            /// Who put the question and the join card on the room screen, and the last things anyone did (a nudge: seq 0).
            case slot(CoHostConcurrency.SlotInfo)
            /// The invite list changed (anyone invited, resent, withdrew or joined; a nudge: seq 0): read the plan again.
            case invites
            case other
        }
        var seq: Int
        /// The server's clock, ms since 1970.
        var at: Int64
        var payload: Payload
        /// `{type:"title", data:{title, by}}`: an operator renamed the session. The payload is `.other` so older switches keep
        /// compiling; `CrewLink.handleTitle` reads this.
        var title: TitleChange? = nil
    }

    struct TitleChange: Equatable {
        var title: String
        var by: String
        /// The Mac's own host key made this change (`by.id == "host"`): the server echoing the Mac's rename back. Not applied again.
        var byHost = false
    }

    /// The name to send to the service after the host renamed the session on the Mac (K10): nil when nothing changed (the service
    /// already has it, or it came from there) or the name is blank.
    static func titleToSend(name: String, synced: String) -> String? {
        guard let t = renamedTitle(name), t != synced else { return nil }
        return t
    }

    /// The new session name from a title event: trimmed, at most 80 characters, nil when blank.
    static func renamedTitle(_ raw: String) -> String? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : String(t.prefix(80))
    }

    static func renameLog(title: String, by: String) -> String { "Session renamed to \(title) by \(by)" }

    /// One action from a co-host, decoded.
    struct Incoming: Equatable {
        var id: String
        /// The service's number for this action: the order the Mac applies them in.
        var seq: Int = 0
        /// The snapshot rev the co-host was looking at (for the log).
        var rev: Int
        var at: Int64
        var fromName: String
        var type: String
        var decoded: Decoded
    }

    /// `{seq,type,data,at}`: the stream's `data:` line and each entry of the polling answer.
    static func decodeHostEvent(_ data: Data, fallbackSeq: Int? = nil) -> HostEvent? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return hostEvent(o, fallbackSeq: fallbackSeq)
    }

    private static func hostEvent(_ o: [String: Any], fallbackSeq: Int?) -> HostEvent? {
        guard let seq = int(o["seq"]) ?? fallbackSeq, let type = o["type"] as? String else { return nil }
        let at = int64(o["at"]) ?? 0
        let d = (o["data"] as? [String: Any]) ?? [:]
        let payload: HostEvent.Payload
        switch type {
        case "knock": payload = request(d).map { .knock($0) } ?? .other
        case "knock-gone": payload = text(d["id"], max: 64).map { .knockGone($0) } ?? .other
        case "joined": payload = person(d).map { .joined($0) } ?? .other
        case "watching": payload = .watching(max(0, int(d["count"]) ?? 0))
        case "record": payload = .record
        case "reactions": payload = .reactions
        case "invites": payload = .invites
        case "slot": payload = .slot(CoHostConcurrency.decodeSlot(d))
        case "reactionSet": payload = ReactionsRules.decodeSet(d).map { .reactionSet($0) } ?? .other
        case "action":
            guard let id = text(d["id"], max: 64), let kind = d["type"] as? String else { payload = .other; break }
            let from = (d["from"] as? [String: Any]) ?? [:]
            let name = (from["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "A co-host"
            var args = d
            for k in ["id", "rev", "type", "from", "at"] { args.removeValue(forKey: k) }
            payload = .action(Incoming(id: id, seq: seq, rev: int(d["rev"]) ?? 0, at: int64(d["at"]) ?? at, fromName: name, type: kind,
                                       decoded: decode(type: kind, args: args)))
        case "title":
            payload = .other
            guard let raw = d["title"] as? String, let title = renamedTitle(raw) else { break }
            let who = d["by"] as? [String: Any]
            let name = ((who?["name"] as? String) ?? (d["by"] as? String)).flatMap { $0.isEmpty ? nil : $0 } ?? "a co-host"
            return HostEvent(seq: seq, at: at, payload: .other, title: TitleChange(title: title, by: name, byHost: who?["id"] as? String == "host"))
        default: payload = .other
        }
        return HostEvent(seq: seq, at: at, payload: payload)
    }

    /// `GET /<code>/host/actions`: `{events:[...], last}`.
    static func decodePoll(_ data: Data) -> (events: [HostEvent], last: Int?) {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return ([], nil) }
        let events = ((o["events"] as? [Any]) ?? []).compactMap { ($0 as? [String: Any]).flatMap { hostEvent($0, fallbackSeq: nil) } }
        return (events, int(o["last"]))
    }

    /// The error text of a service answer (`{error}`), or nil.
    static func errorText(_ data: Data) -> String? {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["error"] as? String
    }

    /// The server's clock against the Mac's: the smallest gap seen (the gap of an event that travelled fastest) is the offset,
    /// so a Mac whose clock is a minute out still applies fresh actions, and one that slept still refuses old ones.
    struct ClockSkew: Equatable {
        private(set) var floor: Int64?

        mutating func observe(macNow: Int64, serverAt: Int64) {
            let gap = macNow - serverAt
            if floor == nil || gap < floor! { floor = gap }
        }

        /// How long ago, by the server's clock, the action was queued.
        func ageMs(macNow: Int64, serverAt: Int64) -> Int64 {
            max(0, (macNow - serverAt) - (floor ?? (macNow - serverAt)))
        }

        func isStale(macNow: Int64, serverAt: Int64) -> Bool { ageMs(macNow: macNow, serverAt: serverAt) > staleMs }
    }

    // MARK: Actions (C7.4)

    /// What a co-host can ask for: one case per console action it may reach (`StageConsoleActions`).
    enum Command: Equatable {
        case record, togglePause, stopRecording, keepRecording
        case pickLayout(String)
        case toggleCamera(String)
        /// Set, never toggled: two people pressing the same thing both mean the same target.
        case setCamera(String, Bool)
        case setPaused(Bool)
        case setProjector(Bool)
        case usePresentation, stopPresenting
        /// Which presenter slot (1 to 4); nil is the one on air (or slot 1).
        case removePresenter(Int?)
        case goToSlide(Int)
        case setJoinCard(Bool)
        case clearQuestion, startFresh
        case question(QuestionAction, String)
        case addQuestion(String)
        case setEveryoneSees(Bool)
        case replyQuestion(String, String)
        case editQuestion(String, String)
        case allowKnock(String), declineKnock(String)
        case pickMic(String)
        case setMacSound(Bool)
        case toggleProjector
        /// Clip the last 1, 2 or 5 minutes (`ClipRules`): marks the recording, or cuts from the clip buffer.
        case clip(Int)
        case pickSlide(String), removeSlide(String)
        case note(String)
        case addSlide(uploadId: String, name: String, size: Int, mime: String)

        /// The session log's words after "Co-host Ravi: ".
        var logName: String {
            switch self {
            case .record: return "record"
            case .togglePause: return "pause or resume"
            case .stopRecording: return "stop recording"
            case .keepRecording: return "keep recording"
            case .pickLayout(let id): return "pick layout \(id)"
            case .toggleCamera(let id): return "camera on or off (\(id))"
            case .setCamera(let id, let on): return "camera \(on ? "on" : "off") (\(id))"
            case .setPaused(let on): return on ? "pause" : "resume"
            case .setProjector(let on): return "projector \(on ? "on" : "off")"
            case .usePresentation: return "put the slides in the recording"
            case .stopPresenting: return "stop the presenter\u{2019}s slides"
            case .removePresenter(let slot): return slot.map { "remove presenter \($0)" } ?? "remove the presenter"
            case .goToSlide(let to): return "go to slide \(to + 1)"
            case .setJoinCard(let on): return "join card \(on ? "on" : "off")"
            case .clearQuestion: return "clear the question"
            case .startFresh: return "start questions fresh"
            case .question(let a, _): return "question \(a.title.lowercased())"
            case .addQuestion: return "add a question"
            case .setEveryoneSees(let on): return "everyone sees all questions \(on ? "on" : "off")"
            case .replyQuestion: return "reply to a question"
            case .editQuestion: return "edit a question"
            case .allowKnock: return "allow the presenter"
            case .declineKnock: return "decline the presenter"
            case .pickMic(let id): return id.isEmpty ? "microphone: system default" : "pick microphone"
            case .setMacSound(let on): return "Mac sound \(on ? "on" : "off")"
            case .clip(let minutes): return "clip the last \(minutes) min"
            case .toggleProjector: return "projector on or off"
            case .pickSlide: return "pick slide"
            case .removeSlide: return "remove slide"
            case .note: return "note"
            case .addSlide(_, let name, _, _): return "add slide \(name)"
            }
        }
    }

    enum Decoded: Equatable {
        case command(Command)
        /// Not run: the words the co-host's page shows.
        case refused(String)
    }

    static let tooOld = "Too old"
    static let macOnlyError = "That needs the Mac."
    static let hostOnlyError = "Only the host can end the session."
    static let unknownActionError = "The Mac does not know that action."
    static let badArgumentsError = "The Mac could not read that."

    /// Actions a co-host cannot do (C4): they need the Mac's own screen or keyboard.
    static let macOnlyTypes: Set<String> = ["copyQuestionsLink", "addCamera", "commitNote", "dropSlides"]

    private static func word(_ args: [String: Any], _ key: String) -> String? {
        guard let s = args[key] as? String, !s.isEmpty, s.count <= 200 else { return nil }
        return s
    }

    /// A JSON boolean only: `1` and `0` also read as a Swift Bool, and the server refuses them.
    private static func flag(_ any: Any?) -> Bool? {
        guard let n = any as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return nil }
        return n.boolValue
    }
    /// The server's `ID_RE`: what a layout, question, knock or slide id may be.
    private static func ident(_ args: [String: Any], _ key: String) -> String? {
        guard let s = word(args, key), s.count <= 64,
              s.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_.:-".contains($0)) }) else { return nil }
        return s
    }

    /// An action's type and arguments (the wire names `questionId`, `knockId`, `cameraId`, `micId`, `slideId`) as a command.
    static func decode(type: String, args: [String: Any]) -> Decoded {
        func some(_ c: Command?) -> Decoded { c.map { .command($0) } ?? .refused(badArgumentsError) }
        if macOnlyTypes.contains(type) { return .refused(macOnlyError) }
        switch type {
        case "record": return .command(.record)
        case "togglePause": return .command(.togglePause)
        case "stopRecording": return .command(.stopRecording)
        case "keepRecording": return .command(.keepRecording)
        case "end": return .refused(hostOnlyError)   // owner, 2026-12-16: only the host ends the session
        case "pickLayout": return some(ident(args, "preset").map { .pickLayout($0) })
        case "toggleCamera": return some(word(args, "cameraId").map { .toggleCamera($0) })
        case "setCamera":
            guard let id = word(args, "cameraId"), let on = flag(args["on"]) else { return .refused(badArgumentsError) }
            return .command(.setCamera(id, on))
        case "setPaused": return some(flag(args["on"]).map { .setPaused($0) })
        case "setProjector": return some(flag(args["on"]).map { .setProjector($0) })
        case "usePresentation": return .command(.usePresentation)
        case "stopPresenting": return .command(.stopPresenting)
        case "removePresenter":
            guard let raw = args["slot"] else { return .command(.removePresenter(nil)) }
            guard let slot = wholeNumber(raw), (1...HotSwitchRules.maxPresenters).contains(slot) else { return .refused(badArgumentsError) }
            return .command(.removePresenter(slot))
        case "goToSlide": return some(wholeNumber(args["to"]).flatMap { (0...100_000).contains($0) ? .goToSlide($0) : nil })
        case "setJoinCard": return some(flag(args["on"]).map { .setJoinCard($0) })
        case "clearQuestion": return .command(.clearQuestion)
        case "startFresh": return .command(.startFresh)
        case "question":
            let action: QuestionAction?
            switch args["action"] as? String {
            case "show": action = .show
            case "hide": action = .hide
            case "answered": action = .answered
            case "remove": action = .remove
            case "reopen": action = .reopen
            case "restore": action = .restore
            default: action = nil
            }
            guard let action, let id = ident(args, "questionId") else { return .refused(badArgumentsError) }
            return .command(.question(action, id))
        case "setEveryoneSees": return some(flag(args["on"]).map { .setEveryoneSees($0) })
        case "replyQuestion":
            guard let id = ident(args, "questionId"), let t = args["text"] as? String, case .ok(let clean) = QuestionsRules.cleanReply(t) else { return .refused(badArgumentsError) }
            return .command(.replyQuestion(id, clean))
        case "editQuestion":
            guard let id = ident(args, "questionId"), let t = args["text"] as? String, case .ok(let clean) = QuestionsRules.cleanQuestion(t) else { return .refused(badArgumentsError) }
            return .command(.editQuestion(id, clean))
        case "addQuestion":
            guard let t = args["text"] as? String, case .ok(let clean) = QuestionsRules.cleanQuestion(t) else { return .refused(badArgumentsError) }
            return .command(.addQuestion(clean))
        case "allowKnock": return some(ident(args, "knockId").map { .allowKnock($0) })
        case "declineKnock": return some(ident(args, "knockId").map { .declineKnock($0) })
        case "pickMic":
            guard let id = args["micId"] as? String, id.count <= 200 else { return .refused(badArgumentsError) }
            return .command(.pickMic(id))
        case "setMacSound": return some(flag(args["on"]).map { .setMacSound($0) })
        case "clip":
            // Only the lengths the Mac offers: anything else is refused here, as the server refuses it too.
            guard let minutes = wholeNumber(args["minutes"]), ClipRules.isAllowed(minutes: minutes) else { return .refused(badArgumentsError) }
            return .command(.clip(minutes))
        case "toggleProjector": return .command(.toggleProjector)
        case "pickSlide": return some(ident(args, "slideId").map { .pickSlide($0) })
        case "removeSlide": return some(ident(args, "slideId").map { .removeSlide($0) })
        case "note":
            guard let t = args["text"] as? String else { return .refused(badArgumentsError) }
            let clean = t.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty || clean.count > 2000 ? .refused(badArgumentsError) : .command(.note(clean))
        case "addSlide":
            guard let uploadId = word(args, "uploadId"), let name = args["name"] as? String,
                  let size = int(args["size"]), let mime = args["mime"] as? String else { return .refused(badArgumentsError) }
            return .command(.addSlide(uploadId: uploadId, name: name, size: size, mime: mime))
        default: return .refused(unknownActionError)
        }
    }

    /// Whether what the command names exists on the Mac now, read from the snapshot the console and the co-hosts share.
    /// Nil: go ahead. Otherwise the words for the co-host's page.
    static func check(_ command: Command, against s: Snapshot) -> String? {
        switch command {
        case .pickLayout(let id):
            if id == "custom" { return "Custom is the layout you have now." }
            return s.layoutCards.contains { $0.id == id } ? nil : "That layout is not here any more."
        case .toggleCamera(let id), .setCamera(let id, _): return s.cameras.contains { $0.id == id } ? nil : "That camera is not available."
        case .removePresenter(let slot):
            // With several presenters each has its own card, so a named slot can be checked; a standby one counts.
            let cards = s.slideCards.filter(\.isPresenter)
            let there = slot.flatMap { n in cards.count >= 2 ? cards.contains { $0.id == HotSwitchRules.role(slot: n) } : nil } ?? s.presenter.connected
            return there ? nil : "There is no presenter to remove."
        case .clip: return s.clip.available ? nil : (s.clip.reason ?? ClipRules.bufferOffReason)
        case .goToSlide(let to):
            guard let slide = s.presenter.slide else { return "There are no slides to move through." }
            return (0..<slide.count).contains(to) ? nil : "That slide does not exist."
        case .replyQuestion(let id, _), .editQuestion(let id, _): return s.questions.contains { $0.id == id } ? nil : "That question is gone."
        case .question(_, let id): return s.questions.contains { $0.id == id } ? nil : "That question is gone."
        case .allowKnock(let id), .declineKnock(let id): return s.presenter.knock?.id == id ? nil : "That presenter is no longer waiting."
        case .pickMic(let id): return id.isEmpty || s.microphones.contains { $0.id == id } ? nil : "That microphone is not available."
        case .pickSlide(let id): return s.slideCards.contains { $0.id == id } ? nil : "That slide is gone."
        case .removeSlide(let id):
            guard let card = s.slideCards.first(where: { $0.id == id }) else { return "That slide is gone." }
            return card.isPresenter ? "The presenter\u{2019}s screen can\u{2019}t be removed." : nil
        default: return nil
        }
    }

    /// "Co-host Ravi: pick layout side-by-side" (C2.4).
    static func logLine(name: String, command: Command) -> String { "Co-host \(name): \(command.logName)" }
    static func refusedLogLine(name: String, type: String, why: String) -> String { "Co-host \(name): \(type) refused (\(why))" }

    /// A co-host's note, saved with its name so the report says who wrote it.
    static func noteText(name: String, text: String) -> String { "\(name) (co-host): \(text)" }


    // MARK: Roles (C10)

    static let roleOperator = "operator"
    static let roleModerator = "moderator"
    static let maxOperators = 2
    static let maxModerators = 15
    static let makeOperatorTitle = "Make operator"
    static let makeModeratorTitle = "Make moderator"

    /// Invited operators only: the owner's web console is not counted against the two (L11).
    static func operatorCount(_ people: [Person]) -> Int { people.filter { $0.role == roleOperator && !$0.isOwner }.count }
    /// An operator seat is free (at most two operators at once).
    static func canMakeOperator(_ people: [Person]) -> Bool { operatorCount(people) < maxOperators }
    /// The role Allow gives: a moderator unless the host chose "Make operator" (offered only while a seat is free).
    static func admitRole(makeOperator: Bool, people: [Person]) -> String {
        makeOperator && canMakeOperator(people) ? roleOperator : roleModerator
    }
    static func roleTitle(_ role: String) -> String { role == roleModerator ? "Moderator" : "Operator" }
    /// The button on a person's row: demote an operator, or promote a moderator (only while a seat is free). The owner's web console has none.
    static func roleChange(of person: Person, among people: [Person]) -> (role: String, title: String)? {
        if person.isOwner { return nil }
        if person.role == roleOperator { return (roleModerator, makeModeratorTitle) }
        return canMakeOperator(people) ? (roleOperator, makeOperatorTitle) : nil
    }
    static func admitBody(id: String, allow: Bool, role: String) -> Data? {
        var o: [String: Any] = ["id": id, "allow": allow]
        if allow { o["role"] = role == roleOperator ? roleOperator : roleModerator }
        return try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])
    }
    static func roleBody(id: String, role: String) -> Data? {
        try? JSONSerialization.data(withJSONObject: ["id": id, "role": role == roleOperator ? roleOperator : roleModerator], options: [.sortedKeys])
    }

    // MARK: The loop's watchdog and its log (K6.4)

    /// The host stream's keep-alive comes every 20 s: no event, no byte and no phase change for this long means the loop is stuck
    /// (a half-open connection that never delivers an error), so it is cancelled and started again.
    static let watchdogLimit: TimeInterval = 45
    static let watchdogTick: TimeInterval = 5

    static func watchdogExpired(lastActivity: TimeInterval, now: TimeInterval) -> Bool { now - lastActivity >= watchdogLimit }

    enum LoopPhase: String, Equatable {
        case openingRoom, roomReady, streamOpen, streamClosed, polling, waiting, restarted
    }

    /// One log line per phase change, so a silent loop cannot happen again.
    static func phaseLine(_ phase: LoopPhase, detail: String? = nil) -> String {
        let words: String
        switch phase {
        case .openingRoom: words = "opening the room"
        case .roomReady: words = "the room is ready"
        case .streamOpen: words = "the stream is open"
        case .streamClosed: words = "the stream closed"
        case .polling: words = "polling for actions"
        case .waiting: words = "waiting before trying again"
        case .restarted: words = "restarted by the watchdog"
        }
        guard let detail, !detail.isEmpty else { return "loop: \(words)" }
        return "loop: \(words) (\(detail))"
    }

    static func watchdogLine(silentFor: TimeInterval, phase: LoopPhase) -> String {
        phaseLine(.restarted, detail: "nothing heard for \(Int(silentFor)) s, last phase: \(phase.rawValue)")
    }

    // MARK: Acks (K6.1)

    /// Whether the Mac sends `{id, ok:true, received:true}` the moment an action arrives. OFF until the service tells a received-ack
    /// from the final one: today `POST /ack` takes ANY `ok:true` as the action's end (the page would stop waiting for the result).
    static let sendsReceivedAck = true

    // MARK: One ack per action, retried (LS4)

    /// The waits before the final ack is sent again.
    static let ackRetryDelays: [TimeInterval] = [1, 2, 4]

    /// Whether an ack's answer ends the retries: taken, or refused in a way another try cannot change. No answer, a server error, a busy
    /// server and an unknown action (the service restarted; the page asks again) are tried again.
    static func ackSettled(status: Int?) -> Bool {
        guard let status else { return false }
        return (200..<300).contains(status) || status == 400 || status == 401 || status == 403
    }

    /// Sends the final ack until it is taken, the delays run out, or the session changed. True when the service took it.
    @MainActor @discardableResult
    static func deliverAck(send: () async -> Int?, wait: (TimeInterval) async -> Void, sameSession: () -> Bool) async -> Bool {
        var delays = ackRetryDelays[...]
        while sameSession() {
            let status = await send()
            if ackSettled(status: status) { return (200..<300).contains(status ?? 0) }
            guard let delay = delays.popFirst() else { return false }
            await wait(delay)
        }
        return false
    }

    /// The actions this Mac has seen, by id, and what it answered: a repeated id runs nothing and is answered with what was said before.
    struct ActionMemory {
        enum Arrival: Equatable {
            /// Never seen: run it.
            case run
            /// Seen, not finished: say it is received.
            case running
            /// Finished: send this answer again.
            case answered(Data)
        }

        private var ids: [String] = []
        private var answers: [String: Data] = [:]

        func contains(_ id: String) -> Bool { ids.contains(id) }

        mutating func arrive(_ id: String) -> Arrival {
            if ids.contains(id) { return answers[id].map(Arrival.answered) ?? .running }
            ids.append(id)
            if ids.count > 300 {
                for old in ids.prefix(100) { answers[old] = nil }
                ids.removeFirst(100)
            }
            return .run
        }

        mutating func finish(_ id: String, answer: Data) { if ids.contains(id) { answers[id] = answer } }
    }

    static func ackBody(id: String, error: String? = nil, message: String? = nil, received: Bool = false) -> Data? {
        var o: [String: Any] = ["id": id, "ok": received ? true : error == nil]
        if received { o["received"] = true }
        else if let error { o["error"] = error }
        else if let message { o["message"] = message }
        return try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])
    }

    // MARK: Which actions run beside the queue (K6.2)

    /// Slow ones (the service answers over the network, or a file is fetched) must not hold up the console commands behind them.
    /// Console commands (record, pause, stop, layouts, slides, presenter, cameras, sound, projector) stay in arrival order (C2.6).
    static func runsBesideQueue(_ command: Command) -> Bool {
        switch command {
        case .addQuestion, .editQuestion, .replyQuestion, .setEveryoneSees, .clip, .addSlide: return true
        default: return false
        }
    }

    // MARK: Slides sent from a phone (C4: Add slide)

    /// The file extension the own-slides import accepts for an upload, from its name or else its type; nil when the Mac
    /// cannot make slides of it.
    static func uploadExtension(name: String, mime: String) -> String? {
        let ext = (name as NSString).pathExtension.lowercased()
        if OwnSlideRules.accepts(fileExtension: ext) { return ext }
        switch mime.lowercased() {
        case "image/jpeg": return "jpg"
        case "image/png": return "png"
        case "image/heic", "image/heif": return "heic"
        case "application/pdf": return "pdf"
        default: return nil
        }
    }
    static let unusableUploadError = "The Mac can\u{2019}t use that file. Send a JPEG, PNG, HEIC or PDF."

    /// The temp file name for an upload: its id keeps two uploads apart; the real name stays out of the path.
    static func uploadFileName(uploadId: String, name: String, ext: String) -> String {
        let base = OwnSlideRules.baseName(fileName: name)
        let safe = String(base.unicodeScalars.map { ($0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == " " || $0 == "-" || $0 == "_")) ? Character($0) : "_" }).prefix(60)
        return "\(uploadId.prefix(12))-\(safe).\(ext)"
    }

    // MARK: The take's clock (the page counts it: no ticking snapshots)

    struct TakeClock: Equatable {
        var startedAt: Int64
        var pausedAt: Int64?
    }

    /// The take's start (and where it paused), kept steady between snapshots so an unchanged take is an unchanged
    /// snapshot: the start moves only when it drifts by more than 1.5 s or the take paused or resumed.
    /// `pausedTotalMs`: the pauses that ended so far (the page's clock subtracts them from `takeStartedAt`, which is the real start, not a start moved
    /// by the pauses). `pausedAtHint`: when the open pause began (the moment of the transition, not of this snapshot).
    static func takeClock(previous: TakeClock?, nowMs: Int64, elapsedMs: Int64?, paused: Bool, pausedTotalMs: Int64 = 0, pausedAtHint: Int64? = nil) -> TakeClock? {
        guard let elapsedMs else { return nil }
        if paused {
            let at = pausedAtHint ?? previous?.pausedAt ?? nowMs
            let start = at - elapsedMs - pausedTotalMs
            if let p = previous, p.pausedAt != nil, abs(p.startedAt - start) < 1500 { return p }
            return TakeClock(startedAt: start, pausedAt: at)
        }
        let start = nowMs - elapsedMs - pausedTotalMs
        if let p = previous, p.pausedAt == nil, abs(p.startedAt - start) < 1500 { return p }
        return TakeClock(startedAt: start, pausedAt: nil)
    }

    // MARK: The snapshot (C7.5)

    struct EndAsk: Codable, Equatable {
        /// `stopRecording` or `endSession`.
        var kind: String
        var title: String, keep: String, confirm: String, detail: String
        var startedAt: Int64?
        var timeoutSec: Int

        func encode(to e: Encoder) throws {
            var c = e.container(keyedBy: CodingKeys.self)
            try c.encode(kind, forKey: .kind); try c.encode(title, forKey: .title); try c.encode(keep, forKey: .keep)
            try c.encode(confirm, forKey: .confirm); try c.encode(detail, forKey: .detail)
            try c.encode(startedAt, forKey: .startedAt); try c.encode(timeoutSec, forKey: .timeoutSec)
        }
    }

    struct SlidePosition: Codable, Equatable { var current: Int; var count: Int }
    struct KnockRef: Codable, Equatable {
        var id: String; var label: String
        /// The presenter page's browser ("Chrome 131 on macOS"); "" from an older page (the co-host page hides the line then).
        var browser: String = ""
    }

    struct Presenter: Codable, Equatable {
        /// `waiting`, `slides`, `streaming`, `stopped` or `disconnected`.
        var phase: String
        var text: String
        /// `live` or `quiet`.
        var tone: String
        var code: String?
        var slide: SlidePosition?
        var prevTarget: Int?
        var nextTarget: Int?
        var knock: KnockRef?
        var inRecording: Bool
        var tile: String
        /// A presenter is connected, in any phase (the Remove button, C4).
        var connected: Bool
        /// While video flows: "1920\u{00D7}1080 \u{00B7} 30 fps" (size and rate only), else null.
        var stats: String?

        func encode(to e: Encoder) throws {
            var c = e.container(keyedBy: CodingKeys.self)
            try c.encode(phase, forKey: .phase); try c.encode(text, forKey: .text); try c.encode(tone, forKey: .tone)
            try c.encode(code, forKey: .code); try c.encode(slide, forKey: .slide)
            try c.encode(prevTarget, forKey: .prevTarget); try c.encode(nextTarget, forKey: .nextTarget)
            try c.encode(knock, forKey: .knock); try c.encode(inRecording, forKey: .inRecording); try c.encode(tile, forKey: .tile)
            try c.encode(connected, forKey: .connected); try c.encode(stats, forKey: .stats)
        }
    }

    struct LayoutCard: Codable, Equatable {
        var id: String, title: String
        var selected: Bool
        var thumb: String?
        var thumbRev: Int

        func encode(to e: Encoder) throws {
            var c = e.container(keyedBy: CodingKeys.self)
            try c.encode(id, forKey: .id); try c.encode(title, forKey: .title); try c.encode(selected, forKey: .selected)
            try c.encode(thumb, forKey: .thumb); try c.encode(thumbRev, forKey: .thumbRev)
        }
    }

    struct SlideCard: Codable, Equatable {
        var id: String, title: String
        var onAir: Bool, isPresenter: Bool
        var thumb: String?
        var thumbRev: Int
        /// Hot switch (stage-webrtc S28): a presenter who is connected but not the one on air; only present (true) then.
        var standby: Bool? = nil
        /// The presenter's own name (the server names an auto section after the on-air presenter); only on presenter cards that have one.
        var name: String? = nil
        /// Which presenter slot (1 to 4) a presenter card is for, when there are several; the page sends it with a new section.
        var slot: Int? = nil

        func encode(to e: Encoder) throws {
            var c = e.container(keyedBy: CodingKeys.self)
            try c.encodeIfPresent(name, forKey: .name)
            try c.encodeIfPresent(slot, forKey: .slot)
            try c.encode(id, forKey: .id); try c.encode(title, forKey: .title); try c.encode(onAir, forKey: .onAir)
            try c.encode(isPresenter, forKey: .isPresenter); try c.encode(thumb, forKey: .thumb); try c.encode(thumbRev, forKey: .thumbRev)
            try c.encodeIfPresent(standby, forKey: .standby)
        }
    }

    struct ShownQuestion: Codable, Equatable { var id: String; var text: String; var name: String }
    struct Question: Codable, Equatable {
        var id: String, text: String, name: String
        var votes: Int
        var status: String
        var created: String
        /// The private reply, shown here so the team knows it was answered (never sent to the room).
        var reply: String
        /// When it was answered, as the Mac saw it: the wall time (ms) and the take's clock (seconds) when a take ran. The page words
        /// "Answered 12:48" itself (`questionCard`).
        var answeredAt: Int64?
        var answeredTake: Double?
        /// Since when the question on screen has been up (ms).
        var shownAt: Int64?
    }
    struct Camera: Codable, Equatable { var id: String; var name: String; var symbol: String; var on: Bool; var detail: String }
    struct Microphone: Codable, Equatable { var id: String; var name: String }
    struct Projector: Codable, Equatable {
        var title: String, compactTitle: String
        var lit: Bool, enabled: Bool
        var help: String
    }

    /// Whether the Clip tile works now and, when it does not, why (`ClipRules.availability`).
    struct Clip: Codable, Equatable {
        var available: Bool
        var reason: String?

        func encode(to e: Encoder) throws {
            var c = e.container(keyedBy: CodingKeys.self)
            try c.encode(available, forKey: .available); try c.encode(reason, forKey: .reason)
        }
    }

    struct Snapshot: Codable, Equatable {
        var macNow: Int64
        var sessionName: String
        /// The signed-in host's name, so the crew sees it instead of "Host"; left out when unknown.
        var hostName: String? = nil
        var recording: Bool, paused: Bool, countingDown: Bool, saving: Bool, takeBusy: Bool
        var takeStartedAt: Int64?
        var pausedAt: Int64?
        var pausedTotalMs: Int
        var recordHelp: String, pauseHelp: String, endHelp: String
        var endAsk: EndAsk?
        var presenter: Presenter
        var layoutCards: [LayoutCard]
        var cameraShape: String
        var slideCards: [SlideCard]
        var showJoinCard: Bool
        var everyoneSees: Bool
        var shownQuestion: ShownQuestion?
        var questions: [Question]
        var questionsNote: String?
        var questionsProblem: String?
        var questionsLink: String?
        var cameras: [Camera]
        var cameraNote: String?
        var microphones: [Microphone]
        var micSelection: String, micName: String
        var macSound: Bool, recordsMacSound: Bool
        /// R122: the Wi-Fi phone's microphone row (its voice name), null when none is sending.
        var phoneMic: String?
        var projector: Projector
        var notesSaved: Int
        var noteStamp: String
        var clip: Clip

        /// Whether two snapshots show the same thing (the Mac's clock reading is not a change).
        func sameAs(_ other: Snapshot) -> Bool {
            var a = self; a.macNow = other.macNow
            return a == other
        }

        // C7.5 lists every field and a missing one is `null`: the page can test `=== null`.
        func encode(to e: Encoder) throws {
            var c = e.container(keyedBy: CodingKeys.self)
            try c.encode(macNow, forKey: .macNow); try c.encode(sessionName, forKey: .sessionName)
            try c.encodeIfPresent(hostName, forKey: .hostName)
            try c.encode(recording, forKey: .recording); try c.encode(paused, forKey: .paused)
            try c.encode(countingDown, forKey: .countingDown); try c.encode(saving, forKey: .saving); try c.encode(takeBusy, forKey: .takeBusy)
            try c.encode(takeStartedAt, forKey: .takeStartedAt); try c.encode(pausedAt, forKey: .pausedAt)
            try c.encode(pausedTotalMs, forKey: .pausedTotalMs)
            try c.encode(recordHelp, forKey: .recordHelp); try c.encode(pauseHelp, forKey: .pauseHelp); try c.encode(endHelp, forKey: .endHelp)
            try c.encode(endAsk, forKey: .endAsk); try c.encode(presenter, forKey: .presenter)
            try c.encode(layoutCards, forKey: .layoutCards); try c.encode(cameraShape, forKey: .cameraShape)
            try c.encode(slideCards, forKey: .slideCards); try c.encode(showJoinCard, forKey: .showJoinCard); try c.encode(everyoneSees, forKey: .everyoneSees)
            try c.encode(shownQuestion, forKey: .shownQuestion); try c.encode(questions, forKey: .questions)
            try c.encode(questionsNote, forKey: .questionsNote); try c.encode(questionsProblem, forKey: .questionsProblem)
            try c.encode(questionsLink, forKey: .questionsLink)
            try c.encode(cameras, forKey: .cameras); try c.encode(cameraNote, forKey: .cameraNote)
            try c.encode(microphones, forKey: .microphones); try c.encode(micSelection, forKey: .micSelection)
            try c.encode(micName, forKey: .micName)
            try c.encode(macSound, forKey: .macSound); try c.encode(recordsMacSound, forKey: .recordsMacSound)
            try c.encode(phoneMic, forKey: .phoneMic)
            try c.encode(projector, forKey: .projector)
            try c.encode(notesSaved, forKey: .notesSaved); try c.encode(noteStamp, forKey: .noteStamp)
            try c.encode(clip, forKey: .clip)
        }
    }

    /// The Stage console model's values, as plain ones (the adapter is `StageConsoleModel.coHostInput`), so the snapshot and
    /// the console are made from the same things.
    struct Input {
        var sessionName = ""
        var hostName: String?
        var recording = false, paused = false, countingDown = false, saving = false, takeBusy = false
        var recordHelp = "", pauseHelp = "", endHelp = ""
        var endAsk: EndAskInput?
        var phase: PresentationRules.Phase = .waiting
        var code: String?
        var knock: Knock?
        var presentation = StageConsoleRules.presentationTile(.waiting, isSource: true)
        var layoutCards: [StageLayoutRules.Card] = []
        var cameraShape = "rounded"
        var slideCards: [OwnSlideRules.Card] = []
        var showJoinCard = false
        var everyoneSees = false
        var shownQuestion: AudienceQuestion?
        var questions: [AudienceQuestion] = []
        var moments = QuestionMoments()
        var questionsNote: String?, questionsProblem: String?, questionsLink: String?
        var cameras: [StageConsoleRules.CameraTile] = []
        var cameraNote: String?
        var presenterConnected = false
        var presenterStats: String?
        var microphones: [(id: String, name: String)] = []
        var micSelection = "", micName = ""
        var macSound = false, recordsMacSound = false
        var phoneMic: String?
        var projector = StageConsoleRules.projectorButton(open: false, displays: 1, mirrored: false)
        var notesSaved = 0
        var noteStamp = "0:00"
        var clip = ClipRules.Availability.ready
    }

    struct EndAskInput {
        var stopsRecording: Bool
        var title: String, keep: String, confirm: String, detail: String
        var startedAt: Date?
    }

    /// The first two parts of the Presenter card's stats line ("1920\u{00D7}1080 \u{00B7} 30 fps"); nil when no video flows.
    static func presenterStats(_ subtitle: String?) -> String? {
        guard let subtitle else { return nil }
        let parts = subtitle.components(separatedBy: " \u{00B7} ")
        return parts.count >= 2 ? parts[0...1].joined(separator: " \u{00B7} ") : nil
    }

    private static func ms(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }

    /// The console as C7.5 says it. `thumbs`: the thumbnail keys the service has uploaded, with their revisions (a card
    /// whose picture is not there names none, so the page never asks for what the server does not have).
    static func snapshot(_ i: Input, clock: TakeClock?, nowMs: Int64, thumbs: [String: Int], pausedTotalMs: Int64 = 0) -> Snapshot {
        let phaseName: String, slide: SlidePosition?
        switch i.phase {
        case .waiting: phaseName = "waiting"; slide = nil
        case .slides(let current, let count): phaseName = "slides"; slide = SlidePosition(current: current, count: count)
        case .streaming: phaseName = "streaming"; slide = nil
        case .stopped: phaseName = "stopped"; slide = nil
        case .disconnected: phaseName = "disconnected"; slide = nil
        case .connected: phaseName = "connected"; slide = nil
        case .reconnecting: phaseName = "reconnecting"; slide = nil
        }
        let who = StageConsoleRules.presenter(i.phase)
        let presenter = Presenter(
            phase: phaseName, text: who.text, tone: who.tone == .live ? "live" : "quiet", code: i.code, slide: slide,
            prevTarget: StageConsoleRules.slideTarget(i.phase, delta: -1), nextTarget: StageConsoleRules.slideTarget(i.phase, delta: 1),
            knock: i.knock.map { KnockRef(id: $0.id, label: $0.label, browser: StageKnockRules.browserLine(label: $0.label, browser: $0.browser) ?? "") }, inRecording: i.presentation.isSource, tile: i.presentation.detail,
            connected: i.presenterConnected, stats: i.presenterStats)

        let layouts = i.layoutCards.map { card -> LayoutCard in
            let key = thumbKey("layout", card.id)
            return LayoutCard(id: card.id, title: card.title, selected: card.selected,
                              thumb: thumbs[key] == nil ? nil : key, thumbRev: thumbs[key] ?? 0)
        }
        let slides = i.slideCards.map { card -> SlideCard in
            // The Mac uploads ONE live presenter picture (`slide-presenter`): it is the on-air presenter's, whichever slot that is.
            // A presenter who stands by has no picture here, only its name and "Standing by".
            let key = card.isPresenter ? presenterThumbKey : thumbKey("slide", card.id)
            let none = card.standby
            return SlideCard(id: card.id, title: card.title, onAir: card.onAir, isPresenter: card.isPresenter,
                             thumb: none || thumbs[key] == nil ? nil : key, thumbRev: none ? 0 : thumbs[key] ?? 0,
                             standby: card.isPresenter && card.standby ? true : nil,
                             name: card.isPresenter ? card.person : nil, slot: card.slot)
        }
        // Newest first, at most 100: a long list must still fit one snapshot.
        let questions = i.questions.sorted { $0.created > $1.created }.prefix(maxQuestions).map {
            Question(id: $0.id, text: $0.text, name: QuestionsRules.listName($0), votes: $0.votes, status: $0.status.rawValue, created: $0.created, reply: $0.reply,
                     answeredAt: i.moments.answered[$0.id].map { ms($0.at) }, answeredTake: i.moments.answered[$0.id]?.take,
                     shownAt: i.moments.shownSince[$0.id].map(ms))
        }
        let ask = i.endAsk.map {
            EndAsk(kind: $0.stopsRecording ? "stopRecording" : "endSession", title: $0.title, keep: $0.keep, confirm: $0.confirm,
                   detail: $0.detail, startedAt: $0.startedAt.map(ms), timeoutSec: endAskTimeoutSec)
        }
        return Snapshot(
            macNow: nowMs, sessionName: i.sessionName, hostName: i.hostName,
            recording: i.recording, paused: i.paused, countingDown: i.countingDown, saving: i.saving, takeBusy: i.takeBusy,
            takeStartedAt: clock?.startedAt, pausedAt: clock?.pausedAt, pausedTotalMs: Int(max(0, pausedTotalMs)),
            recordHelp: i.recordHelp, pauseHelp: i.pauseHelp, endHelp: i.endHelp, endAsk: ask,
            presenter: presenter, layoutCards: layouts, cameraShape: i.cameraShape, slideCards: slides,
            showJoinCard: i.showJoinCard, everyoneSees: i.everyoneSees,
            shownQuestion: i.shownQuestion.map { ShownQuestion(id: $0.id, text: $0.text, name: $0.name) },
            questions: Array(questions), questionsNote: i.questionsNote, questionsProblem: i.questionsProblem, questionsLink: i.questionsLink,
            cameras: i.cameras.map { Camera(id: $0.id, name: $0.name, symbol: $0.symbol, on: $0.on, detail: $0.detail) }, cameraNote: i.cameraNote,
            microphones: i.microphones.map { Microphone(id: $0.id, name: $0.name) }, micSelection: i.micSelection, micName: i.micName,
            macSound: i.macSound, recordsMacSound: i.recordsMacSound, phoneMic: i.phoneMic,
            projector: Projector(title: i.projector.title, compactTitle: i.projector.compactTitle, lit: i.projector.lit,
                                 enabled: i.projector.enabled, help: i.projector.help),
            notesSaved: i.notesSaved, noteStamp: i.noteStamp, clip: Clip(available: i.clip.available, reason: i.clip.reason))
    }

    /// The JSON body of `POST /state` for a snapshot, under the server's 64 KB: the oldest questions go first when it is long.
    static func encode(_ snapshot: Snapshot, rev: Int) -> Data? {
        var s = snapshot
        let encoder = JSONEncoder()
        while true {
            guard let state = try? encoder.encode(s) else { return nil }
            if state.count <= stateMaxBytes || s.questions.isEmpty {
                var body = Data("{\"rev\":\(rev),\"state\":".utf8)
                body.append(state)
                body.append(Data("}".utf8))
                return state.count <= stateMaxBytes ? body : nil
            }
            s.questions.removeLast(max(1, s.questions.count / 4))
        }
    }

    // MARK: Levels (C3.2: 4 a second, only while someone watches)

    /// A meter fraction as the page wants it: 0 to 1, two decimals.
    static func level(_ x: Double) -> Double { (max(0, min(1, x)) * 100).rounded() / 100 }

    /// Nil when nothing changed since the last one (a quiet room sends nothing).
    static func levelsBody(microphone: Double, macSound: Double?, phoneMic: Double? = nil, previousPhone: Double? = nil,
                           previous: (Double, Double?)?) -> Data? {
        let m = level(microphone), s = macSound.map(level), p = phoneMic.map(level)
        if let previous, previous.0 == m, previous.1 == s, previousPhone == p { return nil }
        var levels: [String: Double] = ["microphone": m]
        if let s { levels["macSound"] = s }
        if let p { levels["phoneMic"] = p }
        return try? JSONSerialization.data(withJSONObject: ["levels": levels], options: [.sortedKeys])
    }

    // MARK: The console's section

    /// What the Co-hosts section of the sidebar shows.
    struct Panel: Equatable {
        /// The session code co-hosts type ("483 920"), nil before the room has one.
        var code: String?
        /// The room at the service is open: knocks can arrive.
        var ready = false
        var requests: [Request] = []
        var people: [Person] = []
        var problem: String?
        /// "Allow owner remote control" (L11): on unless the host turned it off.
        var ownerControl = true
    }

    // MARK: The owner's console from the web (session-ledger.md L11)

    /// "Ada": the name once, how the owner's own console from the web shows in the list; everybody else keeps their label.
    static func personLabel(_ p: Person) -> String { p.isOwner ? p.name : p.label }
    /// The line under the name: "Owner \u{00B7} Here now", else "Operator \u{00B7} Here now".
    static func personRole(_ p: Person) -> String { p.isOwner ? "Owner" : roleTitle(p.role) }
    static let ownerControlTitle = "Allow owner remote control"
    static let ownerControlHelp = "Lets you open this session\u{2019}s console from the web, signed in as yourself, with no code. Turn it off and any web console is removed and none can open."
    static let ownerControlKey = "greenroom.allowOwnerRemoteControl"
    static func ownerRemoveHelp(_ name: String) -> String { "Closes \(name)\u{2019}s console on the web. It can be opened again from the web unless Allow owner remote control is off." }
    static func ownerControlBody(allow: Bool) -> Data? { try? JSONSerialization.data(withJSONObject: ["allow": allow], options: [.sortedKeys]) }
    /// What a stored setting means: on unless it was switched off (default on).
    static func ownerControlAllowed(stored: Bool?) -> Bool { stored ?? true }
    /// The list once the Mac switched remote control off: every web console of the owner is gone (the service removes them too).
    static func withoutOwner(_ people: [Person]) -> [Person] { people.filter { !$0.isOwner } }

    static let sectionTitle = "Crew"
    static let startingText = "Getting ready\u{2026}"
    static let nobodyText = "Nobody has joined yet. Invite them by email: the crew joins by invite, signed in."
    static let serviceHelp = "The crew connects through a hosted service, so they can be on any network."
    static let removeTitle = "Remove"
    static let unreachable = "Can\u{2019}t reach the co-host service. Trying again."
    static let didNotGoThrough = "That didn\u{2019}t go through. Check the connection."
    static let newCodeNote = "New code keeps co-hosts who are in."

    static func knockLine(_ label: String) -> String { "\(label) wants to co-host" }
    static func removeHelp(_ name: String) -> String { "Signs \(name) out and ends the access they got by joining. What you shared with them stays. Invite them again to let them back." }
    static func personDetail(_ p: Person) -> String { p.connected ? "Here now" : "Not connected" }
    /// The one status under the name: "Owner \u{00B7} on the web" for the owner's own console, else "Operator \u{00B7} Here now".
    static func personStatus(_ p: Person) -> String {
        p.isOwner ? personRole(p) + " \u{00B7} " + (p.connected ? "on the web" : "not connected") : personRole(p) + " \u{00B7} " + personDetail(p)
    }
    /// The owner's row says Disconnect (it closes the web console, which can open again); everybody else is removed.
    static func removeTitle(for p: Person) -> String { p.isOwner ? disconnectTitle : removeTitle }
    static let disconnectTitle = "Disconnect"

    /// "Three co-hosts are already in" is the server's own sentence; anything else is the generic one.
    static func problemText(status: Int, data: Data) -> String {
        if status == 409 || status == 429, let words = errorText(data), !words.isEmpty { return words }
        return didNotGoThrough
    }
}
