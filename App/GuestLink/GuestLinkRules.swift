//
//  GuestLinkRules.swift
//  Greenroom Rooms
//
//  One link for everybody (plans/rooms/briefs/step20-L-design.md): the pure decisions, and `GuestLine`, the way a
//  room's people reach it (ARCHITECTURE.md item 5). The direct connection is the one kind written so far; the call's
//  people still reach the store as before. Foundation only; compiled by the tests.
//
import Foundation

/// Someone who came in through a line. `id` is the number the picture and the recording know them by.
struct GuestPerson: Equatable {
    var id: UInt32
    var key: String
    var name: String
    var micOn = true
    var cameraOn = false
    var sharing = false
    /// The host’s room is showing this screen; false while it waits.
    var shown = false
    /// Their page shows the host\u{2019}s asks. One from before never says so, and is offered none.
    var takesAsks = false
    /// Their page has a microphone and a camera to be asked about. It says so; until then, neither.
    var hasMic = false
    var hasCamera = false
    /// The phone that scanned the code on this Mac: your second camera, not one of the guests.
    var here = false
}

/// Someone at the door of a line.
struct GuestAtDoor: Equatable {
    var key: String
    var name: String
    /// Their browser can't reach this Mac: the call is their way in.
    var away = false
}

struct GuestChatMessage: Equatable {
    var id: String
    var name: String
    var text: String
    var at: Date? = nil
    var answers: GuestQuote? = nil
    /// Between this guest and the host: nobody else is ever sent it or shown it.
    var isPrivate = false
}

/// What a reply answers.
struct GuestQuote: Equatable {
    var name: String
    var text: String
}

@MainActor
protocol GuestLine: AnyObject {
    var people: [GuestPerson] { get }
    var waiting: [GuestAtDoor] { get }
    var chat: [GuestChatMessage] { get }
    func admit(_ key: String)
    func refuse(_ key: String)
    func remove(_ key: String)
    func mute(_ key: String)
    func send(_ text: String)
}

enum GuestLinkRules {

    /// The whole feature. Off everywhere until the page is deployed (plans/rooms/ONE-LINK-DEPLOY.md).
    static let flagKey = "rooms.oneLink"
    static func isOn(_ defaults: UserDefaults) -> Bool { defaults.bool(forKey: flagKey) }

    /// Only a Debug build uses the one link, against Development (or a local stand-in for a trial on one Mac).
    /// A Release build has no address for it, so it stays as today whatever the switch says.
    static func origin(isDebug: Bool, localTrial: String?, development: String) -> String? {
        guard isDebug else { return nil }
        if let localTrial, !localTrial.isEmpty { return localTrial }
        return development
    }

    /// The room's one link while the feature is on and the address is made; else today's link, untouched.
    static func shownLink(on: Bool, roomPage: String?, todays: String?) -> String? {
        on ? roomPage ?? todays : todays
    }

    static func page(origin: String, roomID: String) -> String { "\(origin)/room/#\(roomID)" }

    /// Numbers for direct guests, far above the call's own.
    static let firstID: UInt32 = 0x7F00_0000
    static func isDirect(_ id: UInt32) -> Bool { id >= firstID }
    static let maximum = 8

    /// The screen picture kept for a guest, for the moment theirs is shown: only while they share. One that
    /// arrives after they stopped is dropped.
    static func keptScreen<Picture>(_ kept: Picture?, arrived: Picture?, sharing: Bool) -> Picture? {
        sharing ? arrived ?? kept : nil
    }

    /// Whether the guest\u{2019}s screen the host put up is still the picture. Never over a share of the host\u{2019}s, and
    /// over a call guest\u{2019}s only the one that was up when it was put up.
    static func guestInPicture(hostShares: Bool, callShare: UInt32?, over: UInt32?) -> Bool {
        !hostShares && (callShare == nil || callShare == over)
    }

    /// A direct guest’s row. Stop sharing while they share; Show their screen while it waits; then their sound and
    /// their camera by how each is now. Turning either on, or the camera off, needs a page that takes asks.
    static func menu(micOn: Bool, sharing: Bool, shown: Bool, cameraOn: Bool = false, takesAsks: Bool = false,
                     hasMic: Bool = false, hasCamera: Bool = false) -> [RoomPersonMenu] {
        var menu: [RoomPersonMenu] = sharing ? (shown ? [.stopSharing] : [.showScreen, .stopSharing]) : []
        if micOn { menu.append(.mute) } else if takesAsks && hasMic { menu.append(.askUnmute) }
        if takesAsks { if cameraOn { menu.append(.stopVideo) } else if hasCamera { menu.append(.askVideo) } }
        return menu + [.message, .remove]
    }

    // MARK: A phone that scanned the code on this Mac (plans/rooms/briefs/day-28-phone-person-wire.md)

    /// How long the code on the Mac lets one phone in by itself.
    static let phoneCodeSeconds: TimeInterval = 5 * 60

    struct PhoneCode: Equatable {
        var code: String
        var until: Date
    }

    static func newPhoneCode() -> String {
        var random = SystemRandomNumberGenerator()
        return (0..<16).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max, using: &random)) }.joined()
    }

    /// The room's page, marked as scanned here. The camera page rides in the fragment, which no server is sent.
    static func phonePage(_ page: String, code: String, camera: String?) -> String {
        var link = "\(page)&phone=\(code)"
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        if let camera, let kept = camera.addingPercentEncoding(withAllowedCharacters: allowed) { link += "&cam=\(kept)" }
        return link
    }

    /// In without Let in: only the code now on this Mac, not yet used or old.
    static func mayEnterByCode(_ offered: String?, current: PhoneCode?, now: Date) -> Bool {
        guard let offered, let current else { return false }
        return offered == current.code && now < current.until
    }

    /// What a phone\u{2019}s knock comes to. `scan`: told to scan again. `taken`: another phone is the camera now.
    enum PhoneKnock: Equatable { case camera, scan, taken }
    /// A code just scanned always takes. One back by itself must still be known (`offered` is the key it brought, `keys`
    /// those not yet forgotten) and never puts a connected one out. `inUse`: the connected phone\u{2019}s key.
    static func phoneKnock(byCode: Bool, offered: String?, keys: [String], back: Bool, inUse: String?) -> PhoneKnock {
        if byCode { return .camera }
        // `back` is only for one that never got a key: a key that was forgotten was stopped here.
        if let offered { if !keys.contains(offered) { return .scan } } else if !back { return .scan }
        return inUse == nil || inUse == offered ? .camera : .taken
    }

    /// A phone that is your second camera is given a key, and is that camera again when it brings it back.
    static let phoneKeysKept = 4
    static func keptPhoneKeys(_ keys: [String], adding key: String) -> [String] {
        Array((keys.filter { $0 != key } + [key]).suffix(phoneKeysKept))
    }

    /// The camera the room keeps for it: the same every time it comes, and not the key itself.
    static func phoneUID(_ key: String) -> String {
        SecondCameraRules.guestPrefix + String(key.utf8.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }, radix: 16)
    }

    /// Its microphone, then stop using it, then a word to whoever holds it.
    static func phoneMenu(hasMic: Bool, micOn: Bool, takesPrivate: Bool) -> [RoomPersonMenu] {
        (hasMic ? [micOn ? .turnMicOff : .turnMicOn] : []) + [.stopCamera] + (takesPrivate ? [.message] : [])
    }

    /// What a page too old for pictures and videos reads in place of one.
    static func olderPageWords(_ name: String, _ kind: RoomChatMediaKind) -> String {
        let things = kind == .picture ? "pictures" : kind == .video ? "videos" : "files"
        return "\(RoomChatMediaRules.said(name, kind)). Reload this page to see \(things)."
    }

    /// Before the host's Let in a page may only try the connection: an offer that carries sound or picture is not answered.
    static func mayAnswer(sdp: String, admitted: Bool) -> Bool {
        admitted || !sdp.split(whereSeparator: \.isNewline).contains { $0.hasPrefix("m=audio") || $0.hasPrefix("m=video") }
    }

    /// A connection gone this long and the person leaves the list; their recording keeps what it has.
    static let lostSeconds: TimeInterval = 20

    static let blockSamples = 480   // 10 ms at 48 kHz

    /// When the next block is due, in seconds since the Mac started (never the clock on the wall: set back an hour,
    /// that would hold the sound for an hour). More than a tenth behind, the missed blocks are skipped.
    static func nextBeat(after previous: TimeInterval, now: TimeInterval) -> TimeInterval {
        max(previous + 0.01, now - 0.1)
    }

    /// Several voices as one, clipped. Short or missing blocks count as silence.
    static func mix(_ blocks: [[Int16]]) -> [Int16] {
        var out = [Int16](repeating: 0, count: blockSamples)
        for i in 0..<blockSamples {
            var sum = 0
            for block in blocks where i < block.count { sum += Int(block[i]) }
            out[i] = Int16(clamping: sum)
        }
        return out
    }

    /// What one direct guest hears: the host, every other direct guest, and whatever else plays for the room.
    /// Never their own voice.
    static func hears(_ guest: UInt32, host: [Int16], guests: [UInt32: [Int16]], other: [[Int16]] = []) -> [Int16] {
        mix([host] + guests.filter { $0.key != guest }.sorted { $0.key < $1.key }.map(\.value) + other)
    }

    /// The recorder's form: interleaved stereo Float.
    static func stereo(_ mono: [Int16]) -> [Float] {
        var out = [Float](repeating: 0, count: mono.count * 2)
        for (i, v) in mono.enumerated() { let f = Float(v) / 32768; out[2 * i] = f; out[2 * i + 1] = f }
        return out
    }

    /// A page that has not said a name is a try, not a person: it is let go after this long.
    static let unnamedSeconds: TimeInterval = 10
    /// How many may wait at the door at once: a whole class (the service's MAX_PENDING_KNOCKS).
    static let waitingCap = 40
    /// How many named people one room keeps at once, in or waiting.
    static let namedCap = maximum + waitingCap
    /// And how many connections at all, counting those still trying.
    static let connectionCap = namedCap + 8

    // MARK: Whose name it is

    /// Letters that read as Latin ones. Capitals first: some look like a different letter once lowered.
    private static let lookalikes: [Character: Character] = [
        "\u{410}": "a", "\u{412}": "b", "\u{415}": "e", "\u{41A}": "k", "\u{41C}": "m", "\u{41D}": "h", "\u{41E}": "o",
        "\u{420}": "p", "\u{421}": "c", "\u{422}": "t", "\u{423}": "y", "\u{425}": "x", "\u{405}": "s", "\u{406}": "l",
        "\u{430}": "a", "\u{435}": "e", "\u{43E}": "o", "\u{440}": "p", "\u{441}": "c", "\u{443}": "y", "\u{445}": "x",
        "\u{455}": "s", "\u{456}": "l", "\u{4BB}": "h", "\u{43D}": "h", "\u{442}": "t", "\u{501}": "d", "\u{51D}": "w",
        "\u{391}": "a", "\u{392}": "b", "\u{395}": "e", "\u{397}": "h", "\u{399}": "l", "\u{39A}": "k", "\u{39C}": "m",
        "\u{39D}": "n", "\u{39F}": "o", "\u{3A1}": "p", "\u{3A4}": "t", "\u{3A5}": "y", "\u{3A7}": "x",
        "\u{3B1}": "a", "\u{3BF}": "o", "\u{3C1}": "p", "\u{3C4}": "t", "\u{3C5}": "u", "\u{3BD}": "v", "\u{3B9}": "l",
        "\u{578}": "n", "\u{585}": "o", "\u{57D}": "u", "\u{570}": "h",
        "0": "o", "1": "l", "5": "s", "$": "s", "|": "l",
    ]

    /// A name as the eye takes it: no case, accents, spacing or punctuation, and look-alike letters as one.
    static func looksLike(_ name: String) -> String {
        let plain = name.precomposedStringWithCompatibilityMapping.folding(options: .diacriticInsensitive, locale: nil)
        let latin = String(plain.map { lookalikes[$0] ?? $0 }).lowercased()
        return String(latin.compactMap { c in
            let c = lookalikes[c] ?? (c == "i" ? "l" : c)
            return c.isLetter || c.isNumber ? c : nil
        })
    }

    /// Nobody is called "Host", "You" or by the host's own name: they are "Guest".
    static func guestName(_ name: String, hostNames: [String]) -> String {
        let seen = looksLike(name)
        let taken = (["Host", "You"] + hostNames).map(looksLike).filter { !$0.isEmpty }
        return seen.isEmpty || taken.contains(seen) ? "Participant" : name
    }

    /// What the call's chat passes on to direct guests: only what was written to everyone, never our own lines.
    static func mayForward(outgoing: Bool, privatePartner: UInt32) -> Bool { !outgoing && privatePartner == 0 }

    /// The service has answered, yes or a clear no. Not reached, busy or broken: it is said again.
    static func wasHeard(status: Int) -> Bool { status != 0 && status != 429 && status < 500 }
    static let retryNanoseconds: UInt64 = 5_000_000_000

    /// The call's address goes to pages only while the call is up.
    static func callAddress(callUp: Bool, joinURL: String?) -> String? { callUp ? joinURL : nil }

    /// Where a room's address is kept: one per service, so a local trial never overwrites the real one.
    static func bookKey(origin: String, room: UUID) -> String { "\(origin) \(room.uuidString)" }
    static func secretName(origin: String, room: UUID) -> String { "oneLink.\(room.uuidString).\(origin)" }

    static let fullWords = "Only \(maximum) participants can come in this way, so everyone is moving to a call."

    // MARK: Everyone in one place
    // The call's sound can't be had without telling its people they are recorded, so nobody is mixed across the two:
    // while nobody needs the call, guests connect directly; once it is up, everyone goes to it.

    /// How long a moved guest has before the host is told they haven't arrived.
    static let arriveSeconds: TimeInterval = 60

    static func movedNames(_ names: [String]) -> String { names.joined(separator: ", ") }
    static func lateWords(_ name: String) -> String { "\(name) hasn\u{2019}t arrived in the call. They can\u{2019}t hear you until they do." }

    /// The line under someone who can only come by the call, before the host presses.
    static func awayDetail(others: Int) -> String {
        others == 0 ? "Can\u{2019}t reach this Mac. Let in starts a call for them."
            : "Can\u{2019}t reach this Mac. Let in starts a call and moves everyone else into it too."
    }

    /// Guests who were sent to the call and are not there yet. They are matched by the name they gave, each arrival
    /// counting for one; someone already in the call under that name does not count.
    struct Move {
        struct Person: Equatable {
            var key: String
            var name: String
            var since: Date
            var late = false
        }
        private(set) var people: [Person] = []
        private var before: [String: Int] = [:]

        private static func plain(_ name: String) -> String {
            name.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        }
        private static func count(_ names: [String]) -> [String: Int] {
            names.reduce(into: [:]) { $0[plain($1), default: 0] += 1 }
        }

        mutating func add(key: String, name: String, at now: Date, alreadyThere: [String]) {
            guard !people.contains(where: { $0.key == key }) else { return }
            if people.isEmpty { before = Self.count(alreadyThere) }
            people.append(Person(key: key, name: name, since: now))
        }

        /// Takes off who is in the call now. True when someone arrived.
        mutating func arrived(_ callNames: [String]) -> Bool {
            var free = Self.count(callNames)
            for (name, n) in before { free[name, default: 0] -= n }
            let was = people.count
            people.removeAll { person in
                let name = Self.plain(person.name)
                guard free[name, default: 0] > 0 else { return false }
                free[name, default: 0] -= 1
                before[name, default: 0] += 1   // that place in the call is taken
                return true
            }
            return people.count != was
        }

        /// Who has just passed the minute; each is said once.
        mutating func overdue(at now: Date) -> [String] {
            var names: [String] = []
            for i in people.indices where !people[i].late && now.timeIntervalSince(people[i].since) >= GuestLinkRules.arriveSeconds {
                people[i].late = true
                names.append(people[i].name)
            }
            return names
        }

        mutating func dismiss(_ key: String) { people.removeAll { $0.key == key } }
        mutating func clear() { people = []; before = [:] }
    }

    /// A direct guest's line is put in the call's chat as the host's; the room shows it once, as theirs.
    static func isEcho(mine: Bool, text: String, echoes: [String]) -> Bool { mine && echoes.contains(text) }

    /// What asking to shut a room came to: done, or there was no such room. Nil is no answer.
    static func isShut(status: Int?) -> Bool { status == 200 || status == 404 }

    /// The kept addresses with one room's taken out.
    static func forgetting(_ book: [String: String], origin: String, room: UUID) -> [String: String] {
        var book = book
        book[bookKey(origin: origin, room: room)] = nil
        return book
    }

    /// Stamps for 10 ms blocks: counted from the first beat, not read from the clock at each (a thread wakes late by
    /// a few milliseconds, and a voice file allows one). A large gap starts the count again.
    struct BeatClock {
        private var start: Double?
        private var count = 0
        mutating func stamp(_ now: Double) -> Double {
            if let start {
                let due = start + Double(count) * 0.01
                if abs(now - due) <= 0.2 { count += 1; return due }
            }
            start = now
            count = 1
            return now
        }
    }

    /// A line from the page: what it may ask of the Mac over its channel.
    enum PageMessage: Equatable {
        case offer(String)
        case chat(String)
        /// A line for the host alone. A kind of its own, so a Mac that doesn't know it drops it rather than
        /// showing it to everyone.
        case privately(String, GuestQuote?)
        /// This page can show a private line. A page that never says it is sent none.
        case takesPrivate
        /// This page shows the host\u{2019}s asks and turns its camera off when told. Said apart from `private`: a Mac
        /// from before drops it.
        case takesAsks
        /// This page shows pictures and videos, and sends them.
        case takesFiles
        case screen(Bool)
        /// A chat line that answers another. An older page sends only `chat`.
        case reply(String, GuestQuote)
        /// What the page is sending just now: a guest may come without a camera or a microphone.
        case media(mic: Bool, camera: Bool, hasMic: Bool = false, hasCamera: Bool = false)
    }

    static func pageMessage(_ data: Data) -> PageMessage? {
        guard data.count <= 32_768, let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        switch o["type"] as? String {
        case "offer": return (o["sdp"] as? String).map(PageMessage.offer)
        case "hello":
            if o["asks"] as? Bool == true { return .takesAsks }
            if o["files"] as? Bool == true { return .takesFiles }
            return o["private"] as? Bool == true ? .takesPrivate : nil
        case "chat", "private":
            let text = (o["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            let line = String(text.prefix(500))
            if let answered = o["reply"] as? [String: Any], let name = answered["name"] as? String,
               let words = answered["text"] as? String, !words.isEmpty {
                let quote = GuestQuote(name: String(name.prefix(40)), text: String(words.prefix(120)))
                return o["type"] as? String == "private" ? .privately(line, quote) : .reply(line, quote)
            }
            return o["type"] as? String == "private" ? .privately(line, nil) : .chat(line)
        case "media":
            guard let mic = o["mic"] as? Bool, let camera = o["camera"] as? Bool else { return nil }
            return .media(mic: mic, camera: camera, hasMic: o["hasMic"] as? Bool ?? false, hasCamera: o["hasCamera"] as? Bool ?? false)
        case "screen": return (o["on"] as? Bool).map(PageMessage.screen)
        default: return nil
        }
    }
}

/// Who is talking, from the sound of direct guests and of the host beside them. The call makes that judgement inside
/// its own library, where its numbers can't be read, so these are the app's own (`SpeechActivity`): -50 dBFS, 80 ms
/// of it with gaps no longer than 250 ms. Then held for a second, so a pause for breath does not flicker.
struct GuestTalking {
    static let levelDB: Float = -50
    static let startSeconds = 0.08
    static let joinSeconds = 0.25
    static let holdSeconds = 1.0

    private struct Voice { var began: Double; var last: Double; var since: Double? }
    private var voices: [UInt32: Voice] = [:]

    static func isLoud(_ block: [Int16]) -> Bool {
        guard !block.isEmpty else { return false }
        let sum = block.reduce(Float(0)) { $0 + (Float($1) / 32_768) * (Float($1) / 32_768) }
        return 10 * log10(max(sum / Float(block.count), 1e-18)) > levelDB
    }

    /// One 10 ms block of someone's sound, taken at `now` seconds.
    mutating func hear(_ who: UInt32, _ block: [Int16], at now: Double) {
        guard Self.isLoud(block) else { return }
        var voice = voices[who] ?? Voice(began: now, last: now, since: nil)
        if voice.since == nil, now - voice.last > Self.joinSeconds { voice.began = now }
        voice.last = now
        // The block itself is 10 ms of the stretch; the rest is slack for the clock's fractions.
        if voice.since == nil, now - voice.began + 0.011 >= Self.startSeconds { voice.since = now }
        voices[who] = voice
    }

    mutating func forget(_ who: UInt32) { voices[who] = nil }

    /// Those talking at `now`, whoever started last first.
    mutating func talking(at now: Double) -> [UInt32] {
        voices = voices.filter { now - $0.value.last <= ($0.value.since == nil ? Self.joinSeconds : Self.holdSeconds) }
        return voices.compactMap { id, voice in voice.since.map { (id, $0) } }
            .sorted { ($1.1, $0.0) < ($0.1, $1.0) }.map(\.0)
    }
}
