//
//  LabLiveModels.swift
//
//  The one session of the website and the Mac (server/lab/API-live.md; docs/specs/lab-crew.md CR39 step 2): what the
//  server says, and the rules that are read from it. Pure: Foundation only; tested in Lab/Tests/LabLiveModelsTests.swift.
//
import Foundation

enum LabLiveRole: String, Codable, Equatable, CaseIterable {
    case host, operating = "operator", moderator

    var title: String { self == .host ? "Host" : self == .operating ? "Operator" : "Moderator" }
    /// Control, record, stop, next tester, tester's name, sections.
    var mayDrive: Bool { self != .moderator }
    /// Invite, roles, remove, answer who asks to join, end.
    var isHost: Bool { self == .host }
}

struct LabLivePerson: Codable, Equatable {
    var email: String
    var name: String
}

struct LabLiveCrew: Codable, Equatable, Identifiable {
    var email: String
    var name: String
    var role: LabLiveRole
    var here: Bool?
    var starter: Bool?
    var id: String { email }
}

struct LabLiveKnock: Codable, Equatable, Identifiable {
    var email: String
    var name: String
    var id: String { email }
}

struct LabLiveRec: Codable, Equatable {
    /// `off`, `starting`, `on` or `stopping`.
    var state: String
    var take: Int?
    var since: Double?
    var problem: String?
    var asked: Double?
}

struct LabLiveSection: Codable, Equatable, Identifiable {
    var id: Int
    var n: Int
    var name: String
    var from: Double
}

struct LabLiveLaptop: Codable, Equatable, Identifiable {
    var laptop: String
    var name: String
    var kind: String?
    var connected: Bool
    var lostAt: Double?
    var tester: String?
    var round: Int?
    var rec: LabLiveRec?
    var sections: [LabLiveSection]?
    var control: LabLivePerson?
    var ask: LabLivePerson?
    var talk: LabLivePerson?
    var finishing: String?
    var asleep: Bool?
    var screenOff: Bool?
    var locked: Bool?
    var onBattery: Bool?
    var freeBytes: Double?
    var id: String { laptop }
}

struct LabLiveLeft: Codable, Equatable {
    var laptop: String
    var name: String
    var reason: String
    var by: String?
}

struct LabLiveSnapshot: Codable, Equatable {
    struct You: Codable, Equatable {
        var email: String
        var role: LabLiveRole
        var starter: Bool?
        var mayTakeOver: Bool?
        var mayTakeBack: Bool?
    }
    struct Host: Codable, Equatable {
        var email: String
        var name: String
        var away: Bool?
    }
    var session: String
    var place: String
    var lab: String
    var name: String
    var website: String?
    var started: Double
    var you: You
    var host: Host
    var crew: [LabLiveCrew]
    var knocks: [LabLiveKnock]?
    var laptops: [LabLiveLaptop]
    var left: [LabLiveLeft]?
    /// The recordings that have finished, with where each is on its way to WorkDrive.
    var recordings: [LabLiveTake]?
}

struct LabLiveMessage: Codable, Equatable, Identifiable {
    var n: Int
    /// `chat` or `note`.
    var kind: String
    var text: String
    var email: String
    var name: String
    var laptop: String?
    var laptopName: String?
    var tester: String?
    var take: Int?
    var t: Double?
    var at: Double
    var `private`: Bool?
    var to: LabLivePerson?
    var id: Int { n }
}

struct LabLiveUpload: Codable, Equatable {
    var state: String
    var percent: Double?
    var why: String?
    var offline: Bool?
    var removed: Bool?
    var recording: String?
}

struct LabLiveTake: Codable, Equatable {
    var take: Int
    var laptop: String
    var laptopName: String
    var tester: String?
    var started: Double?
    var ended: Double?
    var owner: LabLivePerson?
    var upload: LabLiveUpload?
}

struct LabLiveEnded: Codable, Equatable {
    var session: String?
    var name: String?
    var lab: String?
    var reason: String?
    var takes: [LabLiveTake]?
}

/// `GET /:session` and `/changes`.
struct LabLiveAnswer: Decodable, Equatable {
    var n: Int?
    var h: String?
    var every: Double?
    var now: Double?
    var state: LabLiveSnapshot?
    var items: [LabLiveMessage]?
    var ended: LabLiveEnded?
    /// For somebody who holds the link and is not crew: `outside`, `asked` or `declined`.
    var you: String?
}

/// `GET /api/labs/live`.
struct LabLiveSummary: Decodable, Equatable, Identifiable {
    var session: String
    var place: String
    var lab: String
    var name: String
    var host: String
    var role: LabLiveRole
    var started: Double
    var laptops: [String]
    var id: String { session }
}

/// `GET /api/labs/live/laptops?place=`.
struct LabLiveChoices: Decodable, Equatable {
    struct Choice: Decodable, Equatable {
        var laptop: String
        var name: String
        var kind: String?
        var online: Bool
        var ready: Bool
        var why: String
        var until: Double?
        var bonjour: String?
        var mac: Bool?
    }
    var laptops: [Choice]
    /// False: as host I could start a session and no recording.
    var workdrive: Bool?
    var uploads: Bool?
}

/// `POST /:session/mac-permit`.
struct LabMacPermit: Decodable, Equatable {
    struct Laptop: Decodable, Equatable {
        var laptop: String
        var name: String
        var fingerprint: String
        var bonjour: String
    }
    var permit: String
    var person: String
    var role: LabLiveRole
    var laptop: Laptop
}

enum LabLiveRules {
    /// The line under the note or message field, in the website's words (CR49).
    static func sayNote(chat: Bool, private isPrivate: Bool, recording: Bool) -> String {
        if chat && isPrivate { return "Private. Not saved, gone when the session ends." }
        if chat && recording { return "The crew sees this. Saved with the recording. The tester never sees it." }
        if recording { return "The tester never sees it." }
        if !chat { return "Notes written now are not saved with a recording. The tester never sees them." }
        return "The crew sees this. Not recording, so it is not saved. The tester never sees it."
    }

    /// A note with one of the Mac's tags, as words the whole crew reads.
    static func note(_ text: String, tag: String?) -> String {
        guard let tag else { return text }
        return text.isEmpty ? tag : tag + ": " + text
    }

    /// The line over a note or a message, as the website writes it. `time` is when it was written, in words.
    static func meta(_ m: LabLiveMessage, me: String, time: String) -> (lead: String, rest: String) {
        if m.private == true {
            let from = m.email == me ? "You" : m.name, to = m.to?.email == me ? "you" : m.to?.name ?? "one person"
            return ("\(from) to \(to)", "\(time), private")
        }
        let join = { (words: [String?]) in words.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " \u{00B7} ") }
        guard m.kind == "note" else { return (m.name, join([time, m.laptopName])) }
        let lead = m.t.map { $0 >= 0 ? LabConsoleRules.clock(ms: Int($0 * 1000)) : time } ?? time
        return (lead, join([m.laptopName, m.tester, m.name]))
    }

    /// Whether the host may change or remove this person: never the starter, never themselves.
    static func mayChange(_ person: LabLiveCrew, you: LabLiveSnapshot.You) -> Bool {
        you.role.isHost && person.starter != true && person.email != you.email
    }

    /// Which of the side panel's segments a role has (CR47).
    static func panels(_ role: LabLiveRole?) -> [LabPanelTab] {
        role == .moderator ? [.crew, .heatmap] : LabPanelTab.allCases
    }

    /// A session id goes into a route.
    static func isID(_ s: String) -> Bool { !s.isEmpty && s.count <= 40 && s.allSatisfy { $0.isASCII && ($0.isNumber || $0.isLetter) } }

    /// The choices of one lab, as the rows are made of.
    static func laptops(_ choices: [LabLiveChoices.Choice], place: String, lab: String) -> [LabServerLaptop] {
        choices.map { c in
            LabServerLaptop(place: place, lab: lab, laptop: c.laptop, name: c.name, kind: c.kind ?? "", online: c.online,
                            ready: c.ready && c.mac != false, why: c.why.isEmpty && c.mac == false ? "old_agent" : c.why,
                            until: c.until ?? 0, bonjour: c.bonjour ?? "")
        }
    }

    /// What is done to the connections: the server's laptops against those linked (laptop id to the role the link has).
    struct Change: Equatable {
        var join: [String] = []
        var drop: [String] = []
        /// The role changed: the laptop has closed the link, connect again with a new permit.
        var rejoin: [String] = []
    }

    static func change(_ snapshot: LabLiveSnapshot?, linked: [String: LabLiveRole], away: Set<String>) -> Change {
        var c = Change()
        guard let snapshot else { c.drop = linked.keys.sorted(); return c }
        let there = Set(snapshot.laptops.map(\.laptop))
        c.drop = linked.keys.filter { !there.contains($0) }.sorted()
        for l in snapshot.laptops where !away.contains(l.laptop) {
            if let role = linked[l.laptop] {
                if role != snapshot.you.role { c.rejoin.append(l.laptop) }
            } else if l.connected {
                c.join.append(l.laptop)
            }
        }
        return c
    }

    /// New messages onto the ones had, each once, in order.
    static func merge(_ have: [LabLiveMessage], _ new: [LabLiveMessage]) -> [LabLiveMessage] {
        guard !new.isEmpty else { return have }
        let ns = Set(new.map(\.n))
        return (have.filter { !ns.contains($0.n) } + new).sorted { $0.n < $1.n }
    }

    /// Chat not yet seen, from others.
    static func unread(_ messages: [LabLiveMessage], after seen: Int, me: String) -> Int {
        messages.filter { $0.kind == "chat" && $0.n > seen && $0.email != me }.count
    }

    /// Why a laptop left, as the Mac's rows word it. nil: nothing is wrong.
    static func problem(left reason: String) -> LabLaptopProblem? {
        switch reason {
        case "time": return .bookingOver
        case "freed", "removed", "lab": return .accessTaken
        default: return nil
        }
    }
}
