//
//  RoomWebMachine.swift
//  Greenroom Rooms
//
//  What an open room tells the rooms web app, and when (`POST /api/rooms/here`; the contract is in
//  plans/rooms/reports/d26-webapp.md). Pure: facts, answers and the time go in, what to do comes out.
//  `RoomWebLink` does it. Tests: `Tests/RoomWebTests.swift`.
//

import Foundation

enum RoomWebRecording: String { case off, on, paused }

struct RoomWebFacts: Equatable {
    /// The device token; nil when not signed in. Never logged.
    var account: String? = nil
    /// Which opening of a room this is; nil with no room open.
    var opening: Int? = nil
    /// Room settings, "Control from the web".
    var allowed = true
    var name = ""
    /// When the room opened, ms.
    var since: Int64 = 1
    var recording = RoomWebRecording.off
    var recordingMs = 0
    var people = 1
    /// The library row, only once the console behind it is ready; "" before.
    var session = ""
    /// The saved room this is, in capitals; nil while its card is not on the web.
    var saved: String? = nil
    /// The call\u{2019}s address, for the room\u{2019}s own link to lead to; nil with no call anyone can join. Never logged.
    var join: String? = nil
    /// Control from the web is off, but the room has a link of its own: told for that alone.
    var linkOnly = false
}

enum RoomWebAnswer: Equatable {
    case ok(control: Bool, closed: Bool, superseded: Bool, badSession: Bool)
    /// 400: the same body would be refused again.
    case bad
    case signedOut
    /// 403: not a linked Mac.
    case forbidden
    case updateRequired
    /// 429 or 503.
    case wait(seconds: Double)
    /// 500, no answer, no network.
    case failed

    static func of(status: Int, data: Data) -> RoomWebAnswer {
        let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        func yes(_ key: String) -> Bool { o[key] as? Bool == true }
        switch status {
        case 200..<300:
            guard yes("ok") else { return .failed }
            return .ok(control: yes("control"), closed: yes("closed"), superseded: yes("superseded"), badSession: yes("badSession"))
        case 400: return .bad
        case 401: return .signedOut
        case 403: return .forbidden
        case 426: return .updateRequired
        case 429, 503:
            let ms = (o["retryMs"] as? NSNumber)?.doubleValue ?? 10_000
            // Never longer: the service drops a code helper after 2 minutes without a word from this Mac.
            return .wait(seconds: min(60, max(1, ms / 1000)))
        default: return .failed
        }
    }
}

struct RoomWebMachine {
    enum Effect: Equatable {
        /// One call, held by the service. An answer to any earlier call no longer counts.
        case send(call: Int, body: Data, account: String)
        case cancel
        /// Sent once, not waited for, in the name the room was told in.
        case close(body: Data, account: String)
        /// Somebody pressed Control this room.
        case connect(opening: Int)
        case stopConnect
        /// The account\u{2019}s row was ended or deleted under the open room: let go of it and of what was made for it.
        case forget(session: String)
    }

    /// The part of a message whose change is worth a call of its own (the recording's running time is not).
    private struct Shape: Equatable {
        var name: String, recording: RoomWebRecording, people: Int, session: String, connecting: Bool, failed: String, saved: String?, join: String?, linkOnly: Bool
    }

    private struct Current {
        var opening: Int
        var account: String
        var linkOnly = false
        var id: String
        var seq = 0
        /// Something has gone out under `id`, so the service is owed a goodbye.
        var told = false
        /// The service has answered for `id`, so it knows the room.
        var heard = false
        var inFlight: Int? = nil
        var sent: Shape? = nil
        var waitUntil = -Double.infinity
        var failures = 0
        var connecting = false
        var failed = ""
        /// A session the service would not take: not named again.
        var badSession = ""
        /// Nothing more for this opening (401, 403, 426).
        var stopped = false
        var refused: Shape? = nil
    }

    /// The message\u{2019}s names, as the service reads them.
    private enum Field: String { case room, seq, name, since, recording, recordingMs, people, session, connecting, failed, saved, join, linkOnly, closed, off }

    static let gap: TimeInterval = 1
    static let peopleBatch: TimeInterval = 5
    static let longestBackOff: TimeInterval = 30

    private var current: Current?
    private var calls = 0
    /// Kept across rooms: one call a second is the person's, not the room's.
    private var sentAt = -Double.infinity
    private var peopleSentAt = -Double.infinity
    private let newID: () -> String

    init(newID: @escaping () -> String = { UUID().uuidString }) { self.newID = newID }

    /// The id the open room is told under, for the tests.
    var roomID: String? { current?.id }
    var heardRoom: String? { current.flatMap { $0.heard ? $0.id : nil } }

    mutating func step(_ facts: RoomWebFacts, now: TimeInterval) -> [Effect] {
        var effects: [Effect] = []
        let linkOnly = !facts.allowed && facts.linkOnly
        let live = (facts.allowed || linkOnly) && facts.account != nil && facts.opening != nil
        if let c = current, !live || c.opening != facts.opening || c.account != facts.account || c.linkOnly != linkOnly {
            // Only the switch, with the same room open: the service is told it was turned off.
            effects += close(switchedOff: !facts.allowed && !c.linkOnly && c.opening == facts.opening && c.account == facts.account)
        }
        guard live, let opening = facts.opening, let account = facts.account else { return effects }
        if current == nil { current = Current(opening: opening, account: account, linkOnly: linkOnly, id: newID()) }
        guard var c = current, !c.stopped else { return effects }

        let session = linkOnly || facts.session == c.badSession ? "" : facts.session
        // An invite, or our own connecting, has got there.
        if !session.isEmpty { c.connecting = false; c.failed = "" }
        let shape = Shape(name: String(facts.name.prefix(80)), recording: facts.recording, people: min(1000, max(0, facts.people)),
                          session: session, connecting: c.connecting, failed: c.failed, saved: facts.saved, join: facts.join, linkOnly: linkOnly)
        var due = now - sentAt >= Self.gap && shape != c.refused
        if c.inFlight != nil {
            // The held call is given up only for news; who is here is gathered for a few seconds.
            var news = c.sent
            news?.people = shape.people
            let changed = news != shape || (c.sent?.people != shape.people && now - peopleSentAt >= Self.peopleBatch)
            due = due && changed
        } else {
            due = due && now >= c.waitUntil
        }
        if due {
            if c.inFlight != nil { effects.append(.cancel) }
            calls += 1
            c.seq += 1
            if c.sent?.people != shape.people { peopleSentAt = now }
            c.inFlight = calls
            c.sent = shape
            sentAt = now
            c.told = true
            effects.append(.send(call: calls, body: Self.body(c.id, c.seq, facts, shape), account: account))
        }
        current = c
        return effects
    }

    mutating func answered(_ call: Int, _ answer: RoomWebAnswer, now: TimeInterval) -> [Effect] {
        // A late answer, for a call given up or a room since closed.
        guard var c = current, c.inFlight == call else { return [] }
        c.inFlight = nil
        var effects: [Effect] = []
        switch answer {
        case .ok(let control, let closed, _, let badSession):
            c.failures = 0
            c.waitUntil = now
            c.refused = nil
            c.heard = !closed
            // Sent in one call.
            if let said = c.sent?.failed, !said.isEmpty, said == c.failed { c.failed = "" }
            var named = c.sent?.session ?? ""
            if badSession, !named.isEmpty {
                c.badSession = named
                effects.append(.forget(session: named))
                // Gone: a press in the same answer makes a new one.
                named = ""
            }
            if closed {
                c.id = newID()
                c.seq = 0
                c.told = false
                c.sent = nil
                c.waitUntil = now + 2
            } else if control, !c.linkOnly, !c.connecting, named.isEmpty {
                c.connecting = true
                c.failed = ""
                effects.append(.connect(opening: c.opening))
            }
        case .bad:
            c.refused = c.sent
        case .signedOut, .forbidden, .updateRequired:
            c.stopped = true
            if c.connecting { c.connecting = false; effects.append(.stopConnect) }
        case .wait(let seconds):
            c.waitUntil = now + seconds
        case .failed:
            c.failures += 1
            c.waitUntil = now + min(Self.longestBackOff, pow(2, Double(min(c.failures, 8))))
        }
        current = c
        return effects
    }

    /// Connecting did not work: said in the next call.
    mutating func connectFailed(opening: Int, _ words: String) {
        guard current?.opening == opening, current?.connecting == true else { return }
        current?.connecting = false
        current?.failed = String(words.prefix(160))
    }

    /// The Mac woke, or the network came back: the held call is dead and nothing is waited out.
    mutating func wake() -> [Effect] {
        guard var c = current else { return [] }
        let held = c.inFlight != nil
        c.inFlight = nil
        c.failures = 0
        c.waitUntil = -.infinity
        current = c
        return held ? [.cancel] : []
    }

    /// The room, the switch or the sign-in is going.
    mutating func close(switchedOff: Bool = false) -> [Effect] {
        guard let c = current else { return [] }
        current = nil
        var effects: [Effect] = []
        if c.inFlight != nil { effects.append(.cancel) }
        if c.connecting { effects.append(.stopConnect) }
        var goodbye: [String: Any] = [Field.room.rawValue: c.id, Field.closed.rawValue: true]
        if switchedOff { goodbye[Field.off.rawValue] = true }
        if c.told, let body = try? JSONSerialization.data(withJSONObject: goodbye, options: [.sortedKeys]) {
            effects.append(.close(body: body, account: c.account))
        }
        return effects
    }

    private static func body(_ id: String, _ seq: Int, _ facts: RoomWebFacts, _ shape: Shape) -> Data {
        var o: [Field: Any] = [
            .room: id, .seq: seq, .name: shape.name, .since: max(1, facts.since), .recording: shape.recording.rawValue,
            .recordingMs: shape.recording == .off ? 0 : min(48 * 3_600_000, max(0, facts.recordingMs)),
            .people: shape.people, .session: shape.session, .connecting: shape.connecting, .failed: shape.failed,
        ]
        if let saved = shape.saved { o[.saved] = saved }
        if let join = shape.join { o[.join] = join }
        if shape.linkOnly { o[.linkOnly] = true }
        func written() -> Data {
            let named = Dictionary(uniqueKeysWithValues: o.map { ($0.key.rawValue, $0.value) })
            return (try? JSONSerialization.data(withJSONObject: named, options: [.sortedKeys])) ?? Data()
        }
        // 2,000 characters at most; only a name of odd characters could get near it.
        var data = written()
        if data.count > 2000 {
            o[.name] = String(shape.name.prefix(20))
            data = written()
        }
        return data
    }
}
