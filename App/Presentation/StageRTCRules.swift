//
//  StageRTCRules.swift
//  Greenroom
//
//  The pure decisions of the presenter's WebRTC path (docs/specs/stage-webrtc.md): what a signal looks like and which
//  ones are believed, how the server's event stream and polling answer are read, what the three data channels say, the
//  upload that arrives as chunks, the slide pictures that leave as chunks, and the little state machine of the host's
//  connection. Foundation only, so the test target compiles this file as it is; no WebRTC type appears here.
//
import Foundation

// MARK: - Signals

/// One message of the signalling service (`POST /api/stage/<code>/signal`, SSE event `signal`).
struct StageSignal: Equatable {
    enum Payload: Equatable {
        case offer(sdp: String)
        case answer(sdp: String)
        /// An `RTCIceCandidateInit` (`candidate`, `sdpMid`, `sdpMLineIndex`, `usernameFragment`). The page sends no
        /// end-of-candidates marker, so an empty candidate is never one.
        case ice(candidate: String, sdpMid: String?, sdpMLineIndex: Int, usernameFragment: String?)
        case bye
        case joined
        /// A presenter asks to be let in (S12.11): the service's `id` and a cleaned label ("Maya", "Chrome on Windows").
        /// `browser` is the page's own words for its browser ("Chrome 131 on macOS"), "" from an older page.
        /// `hop`: the knock is a hop device's (docs/specs/stage-hop.md), not a presenter's.
        case knock(id: String, label: String, browser: String = "", hop: Bool = false)
        /// A waiting knock ended without an answer from this Mac (expired, or the page left).
        case knockGone(id: String)
    }

    /// Who the signal came from: the presenter's page, or the hop device's (the service marks the hop device's `from: "hop"`).
    enum Source: Equatable { case presenter, hop }

    var payload: Payload
    /// The service's sequence number, when it sends one (polling resumes after the newest).
    var seq: Int?
    var from: Source = .presenter
    /// Which presenter slot a presenter's signal came from, 1 to 4 (the service marks slots 2 to 4 `from: "presenter2"` and so on;
    /// slot 1 and an old service carry no mark). Always 1 for the hop device's. See `HotSwitchRules`.
    var slot: Int = 1
    /// A `joined`: the service\u{2019}s short names for the pass, and for the one it takes over from.
    var pass: String? = nil
    var was: String? = nil
    /// A `bye`: they pressed Leave. A reload or a closed tab says no such thing.
    var goodbye = false
}

enum StageSignalRules {
    /// Seconds of silence after which the host's signal stream counts as dead (the service's keep-alive is every 5 s).
    static let streamIdleTimeout: TimeInterval = 45
    static let maxSDPBytes = 200_000
    static let maxCandidateBytes = 2_000

    /// A signal the host acts on, or nil: not JSON, not meant for the host, an unknown type, or a payload that is
    /// missing, too long or the wrong shape. `fallbackSeq` is the SSE `id:` line.
    static func decode(_ data: Data, fallbackSeq: Int? = nil) -> StageSignal? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return decode(object: obj, fallbackSeq: fallbackSeq)
    }

    static func decode(object obj: [String: Any], fallbackSeq: Int? = nil) -> StageSignal? {
        // The service's shape, in the stream and in the polling answer alike: {"seq":3,"to":"host","type":..,"data":{..}}.
        if let to = obj["to"] as? String, to != "host" { return nil }
        guard let type = obj["type"] as? String else { return nil }
        let seq = intValue(obj["seq"]) ?? fallbackSeq
        let body = obj["data"] as? [String: Any] ?? [:]
        let fromText = obj["from"] as? String
        let from: StageSignal.Source = fromText == "hop" ? .hop : .presenter
        let slot = from == .hop ? 1 : (fromText.flatMap { HotSwitchRules.slot(role: $0) } ?? 1)
        switch type {
        case "joined":
            return StageSignal(payload: .joined, seq: seq, from: from, slot: slot,
                               pass: body["pass"] as? String, was: body["was"] as? String)
        case "bye":
            return StageSignal(payload: .bye, seq: seq, from: from, slot: slot,
                               goodbye: body["why"] as? String == "left")
        case "knock":
            guard let id = knockID(body["id"]) else { return nil }
            return StageSignal(payload: .knock(id: id, label: StageKnockRules.cleanLabel(body["label"] as? String),
                                               browser: StageKnockRules.cleanBrowser(body["browser"] as? String),
                                               hop: (body["kind"] as? String) == "hop"), seq: seq, from: from, slot: slot)
        case "knock-gone":
            guard let id = knockID(body["id"]) else { return nil }
            return StageSignal(payload: .knockGone(id: id), seq: seq, from: from, slot: slot)
        case "offer", "answer":
            guard let sdp = body["sdp"] as? String, !sdp.isEmpty, sdp.utf8.count <= maxSDPBytes else { return nil }
            return StageSignal(payload: type == "offer" ? .offer(sdp: sdp) : .answer(sdp: sdp), seq: seq, from: from, slot: slot)
        case "ice":
            // RTCIceCandidateInit from `candidate.toJSON()`. `sdpMid` and `sdpMLineIndex` may each be null.
            guard let candidate = body["candidate"] as? String, !candidate.isEmpty, candidate.utf8.count <= maxCandidateBytes else { return nil }
            let index = intValue(body["sdpMLineIndex"]) ?? 0
            guard (0..<64).contains(index) else { return nil }
            return StageSignal(payload: .ice(candidate: candidate, sdpMid: body["sdpMid"] as? String, sdpMLineIndex: index,
                                             usernameFragment: body["usernameFragment"] as? String), seq: seq, from: from, slot: slot)
        default: return nil
        }
    }

    /// The body of a signal the Mac sends to the presenter (or, with `hop`, to the hop device). `slot` picks which of the
    /// presenters let in (1 to 4; the service addresses slot 1 as `presenter`, the others `presenter2` ...).
    static func encode(_ payload: StageSignal.Payload, hop: Bool = false, slot: Int = 1) -> Data {
        var obj: [String: Any] = ["to": hop ? "hop" : HotSwitchRules.role(slot: slot)]
        switch payload {
        case .offer(let sdp): obj["type"] = "offer"; obj["data"] = ["type": "offer", "sdp": sdp]
        case .answer(let sdp): obj["type"] = "answer"; obj["data"] = ["type": "answer", "sdp": sdp]
        case .ice(let candidate, let mid, let index, let ufrag):
            obj["type"] = "ice"
            var d: [String: Any] = ["candidate": candidate, "sdpMLineIndex": index]
            if let mid { d["sdpMid"] = mid }
            if let ufrag = ufrag ?? usernameFragment(in: candidate) { d["usernameFragment"] = ufrag }
            obj["data"] = d
        case .bye: obj["type"] = "bye"; obj["data"] = [String: Any]()
        case .joined: obj["type"] = "joined"; obj["data"] = [String: Any]()
        case .knock, .knockGone:
            // Server-made only (S12.13): the Mac never sends them; an empty `bye`-shaped body keeps this total.
            obj["type"] = "bye"; obj["data"] = [String: Any]()
        }
        return (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])) ?? Data("{}".utf8)
    }

    /// The body of the host's `kick` for the hop device: its page hears `bye` with this reason (`removed`, `ended`).
    static func kickHopBody(reason: HopRules.EndReason) -> Data {
        (try? JSONSerialization.data(withJSONObject: ["role": "hop", "reason": reason.rawValue], options: [.sortedKeys])) ?? Data("{}".utf8)
    }

    /// The body of the host's `kick` for one presenter slot: that page hears `bye` with the reason (`removed`, `room-screen`).
    /// Slot 1 sends no role (an older service means slot 1 too).
    static func kickPresenterBody(slot: Int, reason: String) -> Data {
        var obj: [String: Any] = ["reason": reason]
        if slot != 1 { obj["role"] = HotSwitchRules.role(slot: slot) }
        return (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])) ?? Data("{}".utf8)
    }

    /// The polling answer, exactly as the service sends it: `{"signals":[{"seq","to","type","data"}], "last":<seq>}`.
    /// `last` is the service's newest sequence number (the next `after=`); without it the newest signal's is used.
    /// A signal that cannot be read is skipped (its sequence number still counts).
    static func decodePoll(_ data: Data) -> (signals: [StageSignal], newestSeq: Int?) {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let list = obj["signals"] as? [Any] else { return ([], nil) }
        var found: [StageSignal] = []
        var newest = intValue(obj["last"])
        for item in list {
            guard let o = item as? [String: Any] else { continue }
            if let seq = intValue(o["seq"]) { newest = max(newest ?? seq, seq) }
            if let s = decode(object: o) { found.append(s) }
        }
        return (found, newest)
    }

    /// The `ufrag` of a candidate line ("candidate:1 1 udp 2122 10.0.0.2 5000 typ host generation 0 ufrag abcd network-id 1").
    static func usernameFragment(in candidate: String) -> String? {
        let words = candidate.split(separator: " ")
        guard let i = words.firstIndex(of: "ufrag"), words.index(after: i) < words.endIndex else { return nil }
        return String(words[words.index(after: i)])
    }

    /// A knock id as the service sends it (a string, or a number): non-empty, at most 64 characters.
    private static func knockID(_ any: Any?) -> String? {
        let text: String?
        if let s = any as? String { text = s } else if let i = any as? Int { text = String(i) } else { text = nil }
        guard let id = text?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty, id.count <= 64 else { return nil }
        return id
    }

    private static func intValue(_ any: Any?) -> Int? {
        if let i = any as? Int { return i }
        if let d = any as? Double { return Int(d) }
        if let s = any as? String { return Int(s) }
        return nil
    }

    // MARK: Addresses and bodies

    /// `<origin>/api/stage` + parts, each percent-encoded.
    static func url(origin: String, path: [String], query: [(String, String)] = []) -> URL? {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
        var text = origin
        while text.hasSuffix("/") { text.removeLast() }
        text += "/api/stage/" + path.map { $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0 }.joined(separator: "/")
        guard var c = URLComponents(string: text) else { return nil }
        if !query.isEmpty { c.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) } }
        return c.url
    }

    /// `{"id":..,"allow":true|false}` for `POST /api/stage/<code>/admit` (S12.13).
    /// `slot` (1 to 4) says which presenter slot an allowed presenter takes; left out for slot 1, and for a decline.
    /// `mode` (S29): the Room screen mode, told to the service with the answer so the page hears it before any step.
    static func admitBody(id: String, allow: Bool, slot: Int? = nil, mode: RoomScreenChoice.Mode? = nil) -> Data {
        var obj: [String: Any] = ["id": id, "allow": allow]
        if let mode { obj["mode"] = mode.rawValue }
        if allow, let slot, slot != 1 { obj["slot"] = slot }
        return (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])) ?? Data("{}".utf8)
    }

    /// The admit answer after which a knock leaves the list: it worked (2xx), or the service no longer knows it (404:
    /// expired or answered elsewhere). Anything else (offline, 403) leaves it so the person can press again.
    static func admitRemovesKnock(status: Int) -> Bool { (200..<300).contains(status) || status == 404 }

    /// `{"mode":"share"|"room"}` for `POST /api/stage/<code>/mode` (S29). `laptop` (day 31): the audience screen would go
    /// on the next presenter's laptop.
    static func modeBody(_ mode: RoomScreenChoice.Mode, laptop: Bool? = nil) -> Data {
        var body: [String: Any] = ["mode": mode.rawValue]
        if let laptop { body["laptop"] = laptop }
        return (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])) ?? Data("{}".utf8)
    }

    static func sessionBody(audienceCode: String) -> Data {
        (try? JSONSerialization.data(withJSONObject: ["code": audienceCode])) ?? Data("{}".utf8)
    }

    /// `{"presenterCode":"483920"}` -> the code, only when it looks like one (six digits).
    static func decodePresenterCode(_ data: Data) -> String? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let code = obj["presenterCode"] as? String, isPlausibleCode(code) else { return nil }
        return code
    }

    static func isPlausibleCode(_ code: String) -> Bool {
        code.count == 6 && code.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// The code as shown big: "483 920" (groups of three).
    static func displayCode(_ code: String) -> String {
        guard code.count > 3 else { return code }
        var out = ""
        for (i, ch) in code.enumerated() { if i > 0, i % 3 == 0 { out.append(" ") }; out.append(ch) }
        return out
    }

    /// The two public STUN servers of the contract; no TURN this round.
    static let iceServerURLs = ["stun:stun.l.google.com:19302", "stun:stun1.l.google.com:19302"]

    /// A reply that will not get better by waiting: the code is unknown, expired or the key is wrong.
    static func isGone(status: Int) -> Bool { status == 403 || status == 404 || status == 410 }

    /// Waits between tries while the service cannot be reached: 1, 2, 4, 8, 16, then 30 seconds.
    static func retryDelay(failures: Int) -> TimeInterval {
        guard failures > 0 else { return 1 }
        return min(pow(2, Double(failures - 1)), 30)
    }

    /// The Mac's network changed or came back (`NetworkChangeRules.Change.reconnects`): the next attempt is made at once, so the
    /// wait starts from its shortest again. Without it the count carries on (stage-mode S18.2).
    static func failuresAfterNetworkChange(_ failures: Int, reconnects: Bool) -> Int { reconnects ? 0 : failures }

    /// A connection that has been failing this long gets a line for the host (S18.4); a blip shorter than this does not.
    static let outageWarnAfter: TimeInterval = 5
    static func outageIsLong(since started: TimeInterval?, now: TimeInterval) -> Bool {
        guard let started else { return false }
        return now - started >= outageWarnAfter
    }

    /// Polling cadence while the live stream is down (a negotiation needs answers within about a second), and how long
    /// to poll before trying the stream again.
    static let pollInterval: TimeInterval = 1

    /// The service (or a proxy in front of it) closes the live stream now and then, about every 45 s now (owner, 2026-12-15: the log
    /// showed "stream closed" every ~63 s and "listening" again ~17 s later, after a polling spell). A stream that was open for at
    /// least `healthyStream` seconds and was then closed by the other end is simply reopened after `reconnectAfterClose`, with no
    /// polling spell in between (the reopened stream replays what it missed: `after=<seq>`). A stream that dies at once is a real
    /// failure and goes the slow way.
    static let healthyStream: TimeInterval = 5
    static let reconnectAfterClose: TimeInterval = 0.2
    static func isHealthyClose(openFor seconds: TimeInterval) -> Bool { seconds >= healthyStream }
    static let pollsBeforeStreamRetry = 15

    /// ICE that has not connected after this long is called out as "not on the same Wi-Fi?".
    static let connectGiveUpSeconds: TimeInterval = 25
}

// MARK: - Knocks

/// One presenter waiting at the door (docs/specs/stage-webrtc.md S12).
struct Knock: Equatable, Identifiable {
    var id: String
    var label: String
    /// "Chrome 131 on macOS" as the page sent it; "" for an old page (nothing is shown then).
    var browser: String = ""
    /// A hop device's knock (docs/specs/stage-hop.md): it asks to show the Projector, not to present.
    var isHop: Bool = false
}

enum StageKnockRules {
    /// The service holds at most 5 pending knocks per code; so does the list.
    static let maxWaiting = 5
    static let fallbackLabel = "Someone"

    /// The label as shown: trimmed, one line, at most 40 characters; "Someone" when nothing is left.
    static func cleanLabel(_ raw: String?) -> String {
        let t = (raw ?? "").split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        return t.isEmpty ? fallbackLabel : String(t.prefix(40))
    }

    /// The browser label as shown: trimmed, one line, at most 40 characters; "" when there is none (an old page).
    static func cleanBrowser(_ raw: String?) -> String {
        let t = (raw ?? "").split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        return String(t.prefix(40))
    }

    /// The small line under the name: the browser, or nil when there is none or the name already says it
    /// (a knock without a name is labelled "Chrome on Windows" by the service).
    static func browserLine(label: String, browser: String) -> String? {
        let b = cleanBrowser(browser)
        return b.isEmpty || label.localizedCaseInsensitiveContains(b) ? nil : b
    }

    /// The list after `signal`: a knock joins at the end (oldest first, a repeat of an id changes nothing, a sixth
    /// is not shown); `knock-gone` takes its id out. Every other signal leaves the list as it is.
    static func applying(_ payload: StageSignal.Payload, to knocks: [Knock]) -> [Knock] {
        switch payload {
        case .knock(let id, let label, let browser, let hop):
            guard !knocks.contains(where: { $0.id == id }), knocks.count < maxWaiting else { return knocks }
            return knocks + [Knock(id: id, label: label, browser: browser, isHop: hop)]
        case .knockGone(let id): return removing(id, from: knocks)
        default: return knocks
        }
    }

    static func removing(_ id: String, from knocks: [Knock]) -> [Knock] { knocks.filter { $0.id != id } }

    /// The presenters at the door and the hop devices at the door are two lists: each has its own card and its own words.
    static func presenters(_ knocks: [Knock]) -> [Knock] { knocks.filter { !$0.isHop } }
    static func hopDevices(_ knocks: [Knock]) -> [Knock] { knocks.filter(\.isHop) }

    // MARK: Words

    static func wantsToPresent(_ label: String) -> String { "\(label) wants to present" }
    static let allow = "Allow"
    static let decline = "Decline"
    /// The Presenter dock button's value while somebody waits.
    static let chipValue = "Knocking"
    static func chipValue(base: String, knocks: [Knock]) -> String { knocks.isEmpty ? base : chipValue }
    static let codeLine = "Presenters and the audience use this code at \(QuestionsRules.shortAddress)."
    static let renewTitle = "Make a new code?"
    static let renewMessage = "The old code stops working for anyone new. Presenters and co-hosts already let in stay."
    static let renewConfirm = "New code"
    static let renewCancel = "Cancel"
    static let renewButton = "New code\u{2026}"
    static let renewHelp = "Makes a new code for the presenter and the audience. The old code stops working and a presenter who is connected is disconnected."
}

// MARK: - Server-Sent Events

/// Reads an event stream line by line. The caller splits lines itself (`AsyncBytes.lines` may drop the blank line that
/// ends an event).
struct SSEParser {
    struct Event: Equatable { var name: String; var data: String; var id: String? }
    private var name = "message"
    private var data: [String] = []
    private var id: String?

    /// Feed one line; returns an event when a blank line closes it.
    mutating func feed(_ line: String) -> Event? {
        if line.isEmpty {
            defer { name = "message"; data = []; id = nil }
            guard !data.isEmpty else { return nil }
            return Event(name: name, data: data.joined(separator: "\n"), id: id)
        }
        if line.hasPrefix(":") { return nil }
        let field: String, value: String
        if let colon = line.firstIndex(of: ":") {
            field = String(line[..<colon])
            var rest = line[line.index(after: colon)...]
            if rest.first == " " { rest = rest.dropFirst() }
            value = String(rest)
        } else { field = line; value = "" }
        switch field {
        case "event": name = value
        case "data": data.append(value)
        case "id": id = value
        default: break
        }
        return nil
    }
}

// MARK: - The data channels

enum StageControlMessage: Equatable {
    case hello(mode: String)
    case goTo(Int)
    /// S13.4: the presenter pressed Stop.
    case stop
    /// The presenter's tab lost (or got back) the big screen while it shows the slides: `{"type":"room","state":"lost"|"ok"}`.
    case room(lost: Bool)
    /// S27: the presenter's capture went quiet (a hidden window: the track `mute`d) or is back: `{"type":"quiet","on":true|false}`.
    case quiet(on: Bool)
    /// B (owner 2026-12-20): the shared display went away (unplugged, the capture ended or muted) or is back: `{"type":"screen","state":"none"|"live"}`.
    /// `none` makes the screen slot black at once, in the recording and on the Projector; `live` lets frames through again.
    case screen(live: Bool)
    /// How the page shares (`kind`: greenroomTab, otherTab, screen, pdf, none); see `CardOwnerRules`.
    case share(CardOwnerRules.ShareKind)
    /// What the page's encoder is doing (every 5 s while it sends video).
    case stats(StagePageStats)
    /// Which road the picture takes from now on (S15): `data` (steady H.264 on the "video" channel) or `track`.
    case video(PresenterVideoPath)
    /// S17: a round-trip probe; the Mac answers `pong` with the same id.
    case ping(Int)
    /// S17: the page's finished connection check.
    case check(ConnectionCheckRules.Result)
    /// How long each step of the first start took on the page (once per share).
    case timing(PageTiming)
    /// The picture's rectangle inside the shared screen (black bars trimmed), as fractions; the full frame when there is no crop.
    case crop(CGRect)
    /// S29: the page asks for `caps` (it just connected or reconnected, or has not heard them yet): `{"type":"capsPlease"}`. Always answered.
    case capsPlease
    /// Day 13: what the page can say about showing the audience screen itself: `{"type":"big","can":true,"second":false,"state":"plug"}`.
    case big(StageBigReport)
    /// Day 29: "Hide my screen" (`{"type":"hidden","hidden":true}`): the picture that comes is the page\u{2019}s logo card. Rooms only.
    case hidden(Bool)
    /// Day 27: the chat with the room (`StageChatRules`).
    case chat(StageChatWord)
    /// Day 29, a room: the line for the audience screen\u{2019}s picture (`RoomLaptopSend`).
    case audience(StagePictureWord)
    case unknown

    static func parse(_ text: String) -> StageControlMessage {
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
              let type = obj["type"] as? String else { return .unknown }
        switch type {
        case "hello":
            let mode = obj["mode"] as? String ?? ""
            return mode == "pdf" || mode == "stream" ? .hello(mode: mode) : .unknown
        case "goto":
            let n = (obj["slide"] as? Int) ?? Int((obj["slide"] as? Double) ?? -1)
            return n >= 0 && n < 100_000 ? .goTo(n) : .unknown
        case "stop": return .stop
        case "capsPlease": return .capsPlease
        case "big":
            guard let can = obj["can"] as? Bool, let second = obj["second"] as? Bool,
                  let state = (obj["state"] as? String).flatMap(StageBigReport.State.init(rawValue:)) else { return .unknown }
            return .big(StageBigReport(can: can, second: second, state: state, cards: obj["cards"] as? Bool ?? false,
                                       why: (obj["why"] as? String).flatMap(StageBigReport.Why.init(rawValue:)),
                                       picture: obj["picture"] as? Bool ?? false, shape: StageBigReport.shape(obj),
                                       click: obj["click"] as? Bool ?? false))
        case "picture": return StagePictureWord(obj).map { .audience($0) } ?? .unknown
        case "hidden": return (obj["hidden"] as? Bool).map { .hidden($0) } ?? .unknown
        case "room":
            switch obj["state"] as? String {
            case "lost": return .room(lost: true)
            case "ok": return .room(lost: false)
            default: return .unknown
            }
        case "screen":
            switch obj["state"] as? String {
            case "none": return .screen(live: false)
            case "live": return .screen(live: true)
            default: return .unknown
            }
        case "quiet":
            guard let on = obj["on"] as? Bool else { return .unknown }
            return .quiet(on: on)
        case "share": return .share(CardOwnerRules.ShareKind(wire: obj["kind"] as? String ?? ""))
        case "stats": return .stats(StagePageStats(obj))
        case "video":
            guard let path = (obj["path"] as? String).flatMap(PresenterVideoPath.init(rawValue:)) else { return .unknown }
            return .video(path)
        case "ping":
            guard let id = (obj["id"] as? NSNumber)?.intValue else { return .unknown }
            return .ping(id)
        case "check": return ConnectionCheckRules.parseCheck(obj).map { .check($0) } ?? .unknown
        case "chat-can", "chat", "chat-ack": return StageChatRules.parse(obj).map { .chat($0) } ?? .unknown
        case "timing": return .timing(PageTiming(obj))
        case "crop":
            func num(_ k: String) -> Double { (obj[k] as? NSNumber)?.doubleValue ?? .nan }
            return .crop(StageCropRules.validated(x: num("x"), y: num("y"), w: num("w"), h: num("h")))
        default: return .unknown
        }
    }
}

/// Day 13 (plans/rooms/briefs/day-13-screen-on-their-laptop.md): a presenter's laptop and the audience screen.
struct StageBigReport: Equatable {
    enum State: String, Equatable { case idle, plug, ready, blocked, reshare, live, left }
    /// The browser can drive a second screen.
    var can: Bool
    /// A second screen is plugged into the laptop.
    var second: Bool
    var state: State
    /// The page draws the cards a room sends (`cards`); an older one never says it.
    var cards = false
    /// Why it is not up: their own Stop showing, or the display pulled out. An older page never says.
    enum Why: String, Equatable { case stopped, unplugged }
    var why: Why? = nil
    /// Day 29: the page can show this Mac\u{2019}s audience picture round its own screen. An older one never says it.
    var picture = false
    /// The pixels of the display it would be on; nil unless said and sensible.
    var shape: CGSize? = nil
    /// The window there waits for one click of theirs to fill the display (`click`). An older page never says it.
    var click = false

    static func shape(_ obj: [String: Any]) -> CGSize? {
        guard let w = (obj["width"] as? NSNumber)?.doubleValue, let h = (obj["height"] as? NSNumber)?.doubleValue,
              w >= 320, h >= 320, w <= 16384, h <= 16384 else { return nil }
        return CGSize(width: w, height: h)
    }
}

/// Day 29: what the page says about the second line: its offer, and its candidates.
enum StagePictureWord: Equatable {
    case offer(String)
    case ice(candidate: String, mid: String?, line: Int)

    init?(_ obj: [String: Any]) {
        if let sdp = obj["offer"] as? String, !sdp.isEmpty, sdp.utf8.count < 200_000 { self = .offer(sdp) }
        else if let ice = obj["ice"] as? [String: Any], let c = ice["candidate"] as? String {
            self = .ice(candidate: c, mid: ice["sdpMid"] as? String, line: (ice["sdpMLineIndex"] as? NSNumber)?.intValue ?? 0)
        } else { return nil }
    }
}

/// One chat line beside the slides on their big screen.
struct StageSideLine: Equatable {
    var name: String
    var text: String
}

/// What a room wants of one laptop. nil where there is no room: nothing about it is said.
struct StageBigWish: Equatable {
    /// The host chose this laptop.
    var want = false
    /// Goes up by one for each "Remind".
    var ask = 0
    var chat: [StageSideLine] = []
    /// The join card and the shown question, for this laptop\u{2019}s page to draw.
    var cards = RoomOverlayRules.Show()
    /// What the room's recording takes, for this laptop's page.
    var room = StageRoomFacts()
}

/// Day 18: facts only a room says to a laptop, inside `caps` as `room`. A page told none keeps its old words.
struct StageRoomFacts: Equatable {
    /// The host is recording.
    var recording = false
    /// This laptop's screen is the one the room is shown.
    var shown = false
    /// Its screen is in the picture being recorded.
    var taken = false
    /// The room keeps its last five minutes. Its page is told: nobody else tells this laptop.
    var keeps = false

    /// `screenDrawn`: the recording's own layout (when it has one) draws a shared screen at all.
    static func make(recording: Bool, keeps: Bool = false, shown: Bool, separate: Bool, mode: RoomRecordingMode) -> StageRoomFacts {
        let screenDrawn = !separate || mode == .auto || mode == .screenOnly || mode == .screenAndSpeaker
            || mode == .screenAndMe || mode == .meCorner
        return StageRoomFacts(recording: recording, shown: shown, taken: recording && shown && screenDrawn, keeps: keeps)
    }
}

/// Everything the Mac says on `control` (and `slides`), as text.
enum StageControlWords {
    static func json(_ obj: [String: Any]) -> String {
        let d = (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: d, as: UTF8.self)
    }
    static func loaded(count: Int) -> String { json(["type": "loaded", "count": max(0, count)]) }
    static func error(_ message: String) -> String { json(["type": "error", "message": message]) }
    static func png(n: Int, size: Int) -> String { json(["type": "png", "n": n, "size": size]) }
    /// Said once when `control` opens: this Mac can decode the steady video on the "video" channel (S15), takes sharp stills on
    /// the "still" channel (S16) and answers the connection check (S17: `ping` on `control`, filler on "probe").
    /// S18: `fps` is the frame rate the Mac wants (60 while its Projector is open and the connection is great, else 30).
    /// `projector` says whether the Projector window is open and drawing the presenter (the page then walks a share-only flow);
    /// it is separate from `fps`, because a weak link drops fps to 30 with the Projector still open.
    /// `reason` ("noDisplay": the room screen is not showing yet; "off": the host hid it) explains a Projector that is not showing, and with
    /// the room screen on This Mac or a hop device `projector` stays true so the presenter is never sent to the HDMI steps (S27, H12).
    /// Hot switch (docs/specs/stage-webrtc.md S28): `standby` is present only while the Mac draws the room screen and several presenters
    /// may be in: true for a presenter that stands by (its page sends a small slow picture), false for the one on air. nil leaves it out
    /// (the presenter's laptop drives the room screen, or an older page ignores it).
    /// `mode` ("share" | "room", S29) says which flow the page guides; `seq` numbers each caps this link sends so a page ignores a stale one.
    static func capsAsking(fps: Int, projector: Bool = false, reason: String? = nil, standby: Bool? = nil, mode: String? = nil, seq: Int? = nil,
                           big: StageBigWish? = nil, sound: Bool = false) -> String {
        // "noDisplay" with either flag; "off" (the host hid the window while This Mac is chosen) only with `projector` true.
        let why = (reason == "noDisplay" || (projector && reason == "off")) ? #","reason":"\#(reason ?? "")""# : ""
        let role = standby.map { ",\"standby\":\($0)" } ?? ""
        let modeWord = (mode == "share" || mode == "room") ? ",\"mode\":\"\(mode ?? "")\"" : ""
        let seqWord = seq.map { ",\"seq\":\($0)" } ?? ""
        let bigWord = big.map { ",\"big\":{\"want\":\($0.want),\"ask\":\($0.ask)}" } ?? ""
        let roomWord = big.map { ",\"room\":{\"recording\":\($0.room.recording),\"shown\":\($0.room.shown),\"taken\":\($0.room.taken)\($0.room.keeps ? ",\"keeps\":true" : "")}" } ?? ""
        // Only a room has a `big` wish, so only a room says it can chat.
        let chatWord = big == nil ? "" : ",\"chat\":true,\"files\":true"
        // Day 27: this Mac takes a laptop\u{2019}s computer sound (a room).
        let soundWord = sound ? ",\"sound\":true" : ""
        return #"{"type":"caps","check":true,"fps":\#(fps == 60 ? 60 : 30),"projector":\#(projector)\#(why),"still":true,"videoData":true\#(role)\#(modeWord)\#(seqWord)\#(bigWord)\#(roomWord)\#(chatWord)\#(soundWord)}"#
    }
    static let caps = capsAsking(fps: ProjectorPacing.normalFPS)

    /// The newest six, cut to what the page draws. An empty list clears the column.
    static func side(_ chat: [StageSideLine]) -> String {
        json(["type": "side", "chat": chat.suffix(6).map { ["name": String($0.name.prefix(40)), "text": String($0.text.prefix(200))] }])
    }
}

/// S29: what one `caps` said, and whether the next one must go out. A new page link starts from nothing (`last` nil).
struct CapsSnapshot: Equatable {
    var fps: Int
    var open: Bool
    var projector: Bool
    var reason: String
    var standby: Bool?
    var mode: RoomScreenChoice.Mode
    var bigWant: Bool? = nil
    var bigAsk = 0
    var room: StageRoomFacts? = nil
}

enum StageCapsRules {
    /// Day 13: in a room (`wish`) a laptop only shares until it says its audience screen is really live, before it has
    /// said anything too. Outside one, `everyday`.
    static func mode(_ everyday: RoomScreenChoice.Mode, wish: StageBigWish?, report: StageBigReport?) -> RoomScreenChoice.Mode {
        guard let wish else { return everyday }
        return wish.want && report?.can == true && report?.state == .live ? .room : .share
    }

    /// An explicit ask from the page (`force`) is ALWAYS answered, even when nothing changed; otherwise only a first caps or a change goes.
    static func shouldSend(last: CapsSnapshot?, now: CapsSnapshot, force: Bool) -> Bool { force || last == nil || last != now }

    /// Why this caps goes, for the Mac log: "page asked", "first", "mode share -> room", or "changed".
    static func why(last: CapsSnapshot?, now: CapsSnapshot, force: Bool) -> String {
        guard let last else { return force ? "page asked" : "first" }
        if last.mode != now.mode { return "mode \(last.mode.rawValue) -> \(now.mode.rawValue)" }
        return force && last == now ? "page asked" : "changed"
    }
}

enum StageChunking {
    static let maxChunk = 16 * 1024

    /// The byte ranges a payload of `count` bytes leaves in, each at most `maxChunk`.
    static func ranges(count: Int, chunk: Int = maxChunk) -> [Range<Int>] {
        guard count > 0, chunk > 0 else { return [] }
        return stride(from: 0, to: count, by: chunk).map { $0..<min($0 + chunk, count) }
    }
}

struct StageSlideRequest: Equatable {
    var n: Int
    var width: Int

    /// `{"type":"slide","n":k,"w":px}`; the width is kept to the sane range of `PresentationRules.requestedWidth`.
    static func parse(_ text: String) -> StageSlideRequest? {
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
              obj["type"] as? String == "slide" else { return nil }
        let n = (obj["n"] as? Int) ?? Int((obj["n"] as? Double) ?? -1)
        guard n >= 0, n < 100_000 else { return nil }
        let w = (obj["w"] as? Int) ?? Int((obj["w"] as? Double) ?? 1920)
        return StageSlideRequest(n: n, width: min(max(w, 64), 4096))
    }
}

// MARK: - The upload

/// Reassembles one upload: a text header, binary chunks, a text `end`. It holds no bytes; the caller writes each chunk
/// where it likes and is told what to do next.
struct StageUploadAssembler {
    static let maxBytes = 200 * 1024 * 1024
    static let maxName = 255

    enum Step: Equatable {
        case nothing
        /// Open a file for `name`; chunks follow.
        case begin(name: String, size: Int)
        case write
        /// All the bytes the header promised arrived.
        case finished(received: Int)
        /// Stop, delete what was written, and tell the presenter this.
        case reject(String)
    }

    private(set) var expected = 0
    private(set) var received = 0
    private(set) var name = ""
    private(set) var isOpen = false

    /// A text message of the `upload` channel.
    mutating func receive(text: String) -> Step {
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
              let type = obj["type"] as? String else { return .nothing }
        switch type {
        case "file":
            if isOpen { reset(); return .reject("Another file was still coming. Try again.") }
            let size = (obj["size"] as? Int) ?? Int((obj["size"] as? Double) ?? -1)
            guard size > 0 else { return .reject("The file is empty.") }
            guard size <= Self.maxBytes else { return .reject("That file is over \(Self.maxBytes / 1024 / 1024) MB. Export a smaller PDF.") }
            let raw = (obj["name"] as? String) ?? "deck.pdf"
            expected = size; received = 0; isOpen = true
            name = String(raw.split(separator: "/").last.map(String.init)?.prefix(Self.maxName) ?? "deck.pdf")
            return .begin(name: name, size: size)
        case "end":
            guard isOpen else { return .nothing }
            let got = received, want = expected
            reset()
            return got == want ? .finished(received: got) : .reject("The file did not arrive whole. Try again.")
        default: return .nothing
        }
    }

    /// A binary message of the `upload` channel, `count` bytes.
    mutating func receive(binary count: Int) -> Step {
        guard isOpen else { return .nothing }
        received += count
        if received > expected { reset(); return .reject("The file was bigger than it said.") }
        return .write
    }

    /// The channel closed or the presenter left halfway.
    mutating func reset() { expected = 0; received = 0; name = ""; isOpen = false }
}

// MARK: - The host's connection

enum StageRTCRules {
    /// ICE has to stay `disconnected` this long before the "reconnecting" card shows on air (S18.5). Shorter blips hold the frame.
    static let reconnectCardGrace: TimeInterval = 3
}

/// What the Mac knows of the presenter, in one value (spec S11: one presenter at a time).
enum StageHostLink {
    enum State: Equatable {
        /// No presenter code yet (not in Stage, no questions session, or the service is not answering).
        case noCode
        /// A code is out; nobody has connected.
        case waiting
        /// A presenter joined or offered; ICE has not finished.
        case connecting
        case connected
    }

    enum Event: Equatable {
        case codeReady, codeLost
        case presenterJoined, offerReceived
        case iceConnected, iceDisconnected, iceFailed
        case bye
    }

    static func reduce(_ state: State, _ event: Event) -> State {
        switch (state, event) {
        case (_, .codeLost): return .noCode
        case (_, .codeReady): return .waiting
        case (.noCode, _): return .noCode
        case (_, .presenterJoined): return .connecting
        case (.waiting, .offerReceived): return .connecting
        case (.connecting, .iceConnected): return .connected
        case (.connected, .iceDisconnected): return .connecting
        case (.connecting, .iceFailed), (.connected, .iceFailed): return .waiting
        case (.connecting, .bye), (.connected, .bye): return .waiting
        default: return state
        }
    }

    /// The panel's words for the first line once a code is out; nil when `PresentationRules.statusText` speaks.
    static func statusOverride(link: State, feedIsWaiting: Bool) -> String? {
        link == .connecting && feedIsWaiting ? "Connecting\u{2026}" : nil
    }
}

// MARK: - Presenter video stats (session log and the console)

/// The page's `{"type":"stats"}`: what its encoder sends. `limit` is Chrome's qualityLimitationReason
/// ("none", "bandwidth", "cpu", "other").
struct StagePageStats: Equatable {
    var width = 0, height = 0
    var fps = 0.0
    var limit = "none"
    var sentKbps = 0.0
    var encoder = ""
    var scale = 1.0
    /// What the browser really captured (track settings, frames seen), next to what the encoder was set to.
    var captureWidth = 0, captureHeight = 0
    var captureFPS = 0.0
    var surface = ""
    var configuredWidth = 0, configuredHeight = 0
    var latency = "", bitrateMode = ""
    /// The page says the window it captures is small.
    var small = false

    init() {}
    init(_ obj: [String: Any]) {
        func num(_ k: String) -> Double { (obj[k] as? NSNumber)?.doubleValue ?? 0 }
        width = Int(num("w")); height = Int(num("h")); fps = num("fps"); sentKbps = num("kbps")
        limit = obj["limit"] as? String ?? "none"; encoder = obj["encoder"] as? String ?? ""
        scale = max(1, num("scale"))
        small = (obj["small"] as? NSNumber)?.boolValue ?? false
        if let c = obj["capture"] as? [String: Any] {
            func cn(_ k: String) -> Double { (c[k] as? NSNumber)?.doubleValue ?? 0 }
            captureWidth = Int(cn("w")); captureHeight = Int(cn("h")); captureFPS = cn("fps"); surface = c["surface"] as? String ?? ""
            configuredWidth = Int(cn("cfgW")); configuredHeight = Int(cn("cfgH"))
            latency = c["latency"] as? String ?? ""; bitrateMode = c["mode"] as? String ?? ""
        }
    }

    /// "capture 640x413@30 window, encoder set to 640x412 quality/variable" for the log; nil when the page said nothing.
    var captureWords: String? {
        guard captureWidth > 0 || configuredWidth > 0 else { return nil }
        var s = "capture \(captureWidth)x\(captureHeight)"
        if captureFPS > 0 { s += "@\(Int(captureFPS.rounded()))" }
        if !surface.isEmpty { s += " " + surface }
        if configuredWidth > 0 {
            s += ", encoder set to \(configuredWidth)x\(configuredHeight)"
            if !latency.isEmpty { s += " \(latency)/\(bitrateMode)" }
        }
        if small { s += ", small window" }
        return s
    }
}

/// The page's `{"type":"timing"}`: milliseconds from "code entered" to each step of the first start.
struct PageTiming: Equatable {
    var ms: [String: Int] = [:]
    var pair = "", path = ""
    static let order: [(key: String, word: String)] = [("knock", "knock sent"), ("allowed", "allowed"), ("ice", "connected"), ("channels", "channels open"),
                                                         ("picked", "share picked"), ("hello", "hello"), ("firstFrame", "first frame"), ("config", "encoder ready"), ("firstEncoded", "first encoded")]
    init(_ obj: [String: Any]) {
        if let m = obj["ms"] as? [String: Any] { for (k, v) in m { if let n = (v as? NSNumber)?.intValue { ms[k] = n } } }
        pair = obj["pair"] as? String ?? ""; path = obj["path"] as? String ?? ""
    }
    /// One log line: "Presenter timing (page, from the code): knock sent 0.1 s, allowed 3.0 s, connected 3.4 s (host/host), ...".
    var logLine: String {
        func t(_ n: Int) -> String { n >= 1000 ? String(format: "%.1f s", Double(n) / 1000) : "\(n) ms" }
        let parts = Self.order.compactMap { item in ms[item.key].map { "\(item.word) \(t($0))" + (item.key == "ice" && !pair.isEmpty ? " (\(pair))" : "") } }
        return "Presenter timing (page, from the code): " + (parts.isEmpty ? "no marks" : parts.joined(separator: ", ")) + (path.isEmpty ? "" : ", \(path) path")
    }
}

/// Times the first start on the Mac: from the presenter joining to the first picture (and from the share's `hello`).
struct FirstPictureClock: Equatable {
    var joinedAt: Double
    var helloAt: Double?
    var logged = false
    init(joinedAt: Double) { self.joinedAt = joinedAt }
    /// The presenter said hello (a new share): the next picture is its first.
    mutating func hello(now: Double) { helloAt = now; logged = false }
    /// A picture reached the feed; the line to log the first time after a hello, else nil.
    mutating func picture(now: Double) -> String? {
        guard !logged, let hello = helloAt else { return nil }
        logged = true
        return String(format: "Presenter timing (Mac): join to first picture %.2f s, hello to first picture %.2f s", now - joinedAt, now - hello)
    }
}

/// One reading of the Mac's inbound video (RTCPeerConnection stats, inbound-rtp video plus the selected candidate pair).
struct PresenterVideoSample: Equatable {
    var width = 0, height = 0
    var fps = 0.0
    var bytes = 0.0
    var packetsLost = 0.0
    var jitter = 0.0
    var decoder = "", codec = ""
    var pairType = "", localNetwork = "", remoteNetwork = ""
    var rtt: Double?
    var availableIncoming: Double?
}

enum PresenterVideoStatsRules {
    /// One stats entry as the WebRTC report gives it.
    struct Entry { var id: String; var type: String; var values: [String: Any] }

    private static func num(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }

    /// Reads a report into one sample; nil when no inbound video is in it.
    static func sample(from entries: [Entry]) -> PresenterVideoSample? {
        guard let inbound = entries.first(where: { $0.type == "inbound-rtp" && ($0.values["kind"] as? String ?? $0.values["mediaType"] as? String) == "video" }) else { return nil }
        let v = inbound.values
        var s = PresenterVideoSample()
        s.width = Int(num(v["frameWidth"]) ?? 0); s.height = Int(num(v["frameHeight"]) ?? 0)
        s.fps = num(v["framesPerSecond"]) ?? 0; s.bytes = num(v["bytesReceived"]) ?? 0
        s.packetsLost = num(v["packetsLost"]) ?? 0; s.jitter = num(v["jitter"]) ?? 0
        s.decoder = v["decoderImplementation"] as? String ?? ""
        if let codecID = v["codecId"] as? String, let codec = entries.first(where: { $0.id == codecID }) {
            s.codec = codec.values["mimeType"] as? String ?? ""
        }
        let byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let selected = (entries.first(where: { $0.type == "transport" })?.values["selectedCandidatePairId"] as? String).flatMap { byID[$0] }
            ?? entries.first(where: { $0.type == "candidate-pair" && ($0.values["nominated"] as? NSNumber)?.boolValue == true && $0.values["state"] as? String == "succeeded" })
        if let pair = selected {
            s.rtt = num(pair.values["currentRoundTripTime"]); s.availableIncoming = num(pair.values["availableIncomingBitrate"])
            if let l = (pair.values["localCandidateId"] as? String).flatMap({ byID[$0] }) {
                s.pairType = l.values["candidateType"] as? String ?? ""; s.localNetwork = l.values["networkType"] as? String ?? ""
            }
            if let r = (pair.values["remoteCandidateId"] as? String).flatMap({ byID[$0] }) {
                let t = r.values["candidateType"] as? String ?? ""
                s.pairType = s.pairType.isEmpty ? t : s.pairType + (t.isEmpty || t == s.pairType ? "" : "/" + t)
                s.remoteNetwork = r.values["networkType"] as? String ?? ""
            }
        }
        return s
    }

    /// Received kilobits per second from two byte counts `seconds` apart; 0 when it cannot be told.
    static func kbps(bytesBefore: Double, bytesNow: Double, seconds: Double) -> Double {
        guard seconds > 0, bytesNow >= bytesBefore else { return 0 }
        return (bytesNow - bytesBefore) * 8 / 1000 / seconds
    }

    /// "Mbps" above 1000 kbps, else kbps.
    static func rate(kbps: Double) -> String {
        kbps >= 1000 ? String(format: "%.1f Mbps", kbps / 1000) : String(format: "%.0f kbps", kbps)
    }

    /// The one session-log line (prefix "Presenter video:").
    static func logLine(_ s: PresenterVideoSample, kbps: Double, lostDelta: Double, page: StagePageStats?) -> String {
        var parts = ["got \(s.width)x\(s.height)@\(Int(s.fps.rounded())) \(rate(kbps: kbps))", "lost \(Int(lostDelta))", String(format: "jitter %.0f ms", s.jitter * 1000)]
        if !s.codec.isEmpty { parts.append(s.codec) }
        if !s.decoder.isEmpty { parts.append("decoder " + s.decoder) }
        if !s.pairType.isEmpty {
            var net = "path " + s.pairType
            let nets = [s.localNetwork, s.remoteNetwork].filter { !$0.isEmpty }
            if !nets.isEmpty { net += " (" + nets.joined(separator: "/") + ")" }
            parts.append(net)
        }
        if let rtt = s.rtt { parts.append(String(format: "rtt %.0f ms", rtt * 1000)) }
        if let a = s.availableIncoming { parts.append("available " + rate(kbps: a / 1000)) }
        if let p = page {
            var sent = "sent \(p.width)x\(p.height)@\(Int(p.fps.rounded()))"
            switch p.limit {
            case "bandwidth": sent += " limited by bandwidth"
            case "cpu": sent += " limited by cpu"
            case "other": sent += " limited (other)"
            default: break
            }
            if p.sentKbps > 0 { sent += " " + rate(kbps: p.sentKbps) }
            if p.scale > 1 { sent += String(format: " scaled 1/%.1f", p.scale) }
            if !p.encoder.isEmpty { sent += " encoder " + p.encoder }
            parts.append(sent)
            if let c = p.captureWords { parts.append(c) }
        }
        parts.append("media track (\(PresenterVideoPath.track.word))")
        return "Presenter video: " + parts.joined(separator: ", ")
    }

    /// The picture's size as it reaches the feed, logged once per size.
    static func feedLine(width: Int, height: Int) -> String { "Presenter video: picture reaching the feed is \(width)x\(height)" }
}
