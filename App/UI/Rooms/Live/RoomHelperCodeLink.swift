//
//  RoomHelperCodeLink.swift
//  Greenroom Rooms
//
//  The one owner of the helper code of the open room (`POST /api/rooms/helpers`). Nothing is asked until a page
//  that shows the code opens; from then one call is held until the room closes, and a press gives it up to be sent.
//  Anything that cannot be fetched is not there: no code, nobody at the door. It invites nobody, shares nothing and
//  keeps nothing. Foundation only, so the tests drive it with a made-up Mac and service.
//

import Foundation

struct RoomHelperCodeFacts: Equatable {
    /// The device token; nil when not signed in. Never logged.
    var account: String? = nil
    /// Which opening of a room this is; nil with no room open.
    var opening: Int? = nil
    /// The id the web has been told this room under; nil until it has (Control from the web off, offline).
    var room: String? = nil
    /// "Control from the web" is off for this room.
    var off = false
}

@MainActor protocol RoomHelperCodeService: AnyObject {
    /// `status` 0: no answer.
    func helpers(_ body: Data, account: String) async -> (status: Int, data: Data)
}

@MainActor protocol RoomHelperCodeHost: AnyObject {
    var helperFacts: RoomHelperCodeFacts { get }
    /// Somebody was let in: the room is connected for them as for Control this room, if it is not yet. Nil: done;
    /// else why not, in one sentence.
    func helperConnect() async -> String?
    func helperSay(_ words: String)
}

@MainActor final class RoomHelperCodeLink {
    private weak var host: RoomHelperCodeHost?
    private let service: RoomHelperCodeService
    private let now: () -> TimeInterval

    var waits: RoomWaits?
    private var facts = RoomHelperCodeFacts()
    private var wanted = false
    private var listing: RoomHelperCode?
    private var queue: [RoomHelperCodeRules.Command] = []
    private var flight: (call: Int, command: RoomHelperCodeRules.Command?)?
    private var held: Task<Void, Never>?
    private var calls = 0
    private var waitUntil = -TimeInterval.infinity
    private var failures = 0
    private var misses = 0
    /// Asks already answered here: their cards are gone at once.
    private var answered: Set<String> = []
    /// Yeses that could not be carried out, by ask, and the sends each has had.
    private var failed: Set<String> = []
    private var tries: [String: Int] = [:]
    /// People whose yes is being taken back.
    private var cancelled: Set<String> = []
    /// Who waits to hear the link of a pick, the refs whose link is out, and those being taken back.
    private var pickWaiting: [String: (_ link: String?, _ why: String?) -> Void] = [:]
    private var sent: Set<String> = []
    private var unpicked: Set<String> = []
    private var been: Set<String> = []
    private var connecting = false
    private var connectTries = 0
    private var connectAt = -TimeInterval.infinity
    /// Counts `forget`: a connection asked for before it says nothing after it.
    private var generation = 0

    static let gap: TimeInterval = 1
    /// No such room there, or an older service with no such route.
    static let noRoute: TimeInterval = 30
    /// A room only just opened may not be known there yet: asked again this soon, this often, before `noRoute`.
    static let soon: TimeInterval = 2
    static let soonTries = 5
    /// How often a yes is sent, or its room connected, before the card comes back; and the wait between connections.
    static let tries = 3
    static let again: TimeInterval = 5

    init(host: RoomHelperCodeHost, service: RoomHelperCodeService,
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.host = host
        self.service = service
        self.now = now
    }

    /// The code and the door as they are; nil while there is none to show.
    var page: RoomHelperCode? {
        guard var page = listing else { return nil }
        page.asks.removeAll { answered.contains($0.ask) }
        page.joining.removeAll { cancelled.contains($0.person) || answered.contains($0.ask) }
        page.away.removeAll { cancelled.contains($0.person) }
        page.picks.removeAll { unpicked.contains($0.ref) }
        for i in page.picks.indices { page.picks[i].wasIn = been.contains(page.picks[i].ref) }
        page.failed = failed
        page.changing = flight?.command == .newCode || queue.contains(.newCode)
        return page
    }

    /// What the page says in the code's place; nil with a code, or signed out (the page says that itself).
    var missing: String? {
        guard listing == nil, facts.account != nil, facts.opening != nil else { return nil }
        if facts.off { return RoomHelperCodeRules.webIsOff }
        return failures > 0 || misses > Self.soonTries ? RoomHelperCodeRules.notNow : RoomHelperCodeRules.getting
    }

    /// A page that shows the code opened.
    func want() {
        guard !wanted else { return }
        wanted = true
        if listing == nil { waits?.begin(.helperCode) }
        beat()
    }

    /// Try again, pressed: the pause after no answer is not waited out.
    func askAgain() {
        waitUntil = -.infinity
        want()
        beat()
    }

    func answer(person: String, ask: String, role: RoomRole?) {
        // Gone already (answered on the web, or a new code): nothing is sent and nothing is said.
        let isBack = failed.contains(ask) && page?.joining.contains(where: { $0.ask == ask }) == true
        guard isBack || page?.asks.contains(where: { $0.person == person && $0.ask == ask }) == true else { return }
        failed.remove(ask)
        tries[ask] = nil
        connectTries = 0
        connectAt = -.infinity
        answered.insert(ask)
        press(.answer(person: person, ask: ask, role: role))
    }

    /// Overtakes every answer still waiting: those asks and yeses were for the old code.
    func newCode() {
        guard listing != nil else { return }
        queue.removeAll { command in
            guard case .answer(_, let ask, _) = command else { return command == .newCode }
            answered.remove(ask)
            return true
        }
        press(.newCode)
    }

    func letBack(_ person: String) {
        guard listing != nil else { return }
        listing?.removed.removeAll { $0.person == person }
        queue.removeAll { $0 == .letBack(person) }
        press(.letBack(person))
    }

    /// Remove on someone still joining, or away: their yes is taken back.
    func cancel(_ person: String) {
        guard let listing, (listing.joining + listing.away).contains(where: { $0.person == person }) else { return }
        queue.removeAll { command in
            if case .answer(person, _, _) = command { return true }
            return command == .cancel(person)
        }
        cancelled.insert(person)
        press(.cancel(person))
    }

    /// A link for somebody in the call. `done` hears it, or nil when it could not be made, with the service\u{2019}s reason if
    /// it gave one. False: there is no room on the service to ask, and nothing was sent.
    func pick(ref: String, name: String, role: RoomRole, done: @escaping (_ link: String?, _ why: String?) -> Void) -> Bool {
        wanted = true
        beat()
        guard facts.account != nil, facts.room != nil else { return false }
        queue.removeAll { if case .pick(ref, _, _) = $0 { return true }; return $0 == .unpick(ref) }
        unpicked.remove(ref)
        been.remove(ref)
        pickWaiting[ref] = done
        press(.pick(ref: ref, name: name, role: role))
        return true
    }

    /// Their link stops, and the service ends a seat made from it: no removal is sent besides.
    func unpick(_ ref: String) {
        wanted = true
        // First, so that a link not yet started forgets nothing of this press.
        beat()
        queue.removeAll { if case .pick(ref, _, _) = $0 { return true }; return $0 == .unpick(ref) }
        pickWaiting[ref] = nil
        sent.remove(ref)
        been.remove(ref)
        unpicked.insert(ref)
        press(.unpick(ref))
    }

    /// The network is back, or the Mac woke: nothing waits out its backoff, and a held call is made afresh.
    func wake() {
        if let flight, flight.command == nil { giveUp() }
        failures = 0
        misses = 0
        waitUntil = -.infinity
        connectAt = -.infinity
        beat()
    }

    private func press(_ command: RoomHelperCodeRules.Command) {
        queue.append(command)
        waitUntil = -.infinity
        beat()
    }

    /// Twice a second while a room is open, and once after it closes.
    func beat() {
        guard let host else { return }
        let next = host.helperFacts
        if next.opening != facts.opening {
            forget()
            // Asked for in one opening, not carried to the next.
            if facts.opening != nil { wanted = false }
        } else if next.account != facts.account || next.room != facts.room {
            forget()
        }
        facts = next
        guard wanted, let account = facts.account, let room = facts.room else { return }
        connect()
        if let flight {
            // The held call is given up only for a press.
            guard flight.command == nil, !queue.isEmpty else { return }
            giveUp()
        }
        guard now() >= waitUntil else { return }
        send(room: room, account: account)
    }

    /// Someone told yes has no seat: the room is connected for them, whether or not the yes was heard here. Tried
    /// three times, then their card comes back.
    private func connect() {
        // A link that is out needs the room connected as much as a yes does.
        guard !connecting, now() >= connectAt, let page, !page.shownJoining.isEmpty || !page.picks.isEmpty,
              let host else { return }
        connecting = true
        let asked = generation
        Task { [weak self] in
            let why = await host.helperConnect()
            guard let self, asked == self.generation else { return }
            self.connected(why)
        }
    }

    private func connected(_ why: String?) {
        connecting = false
        guard let why else {
            connectTries = 0
            connectAt = now() + Self.noRoute
            return
        }
        connectTries += 1
        connectAt = now() + Self.again
        guard connectTries >= Self.tries else { return }
        connectTries = 0
        failed.formUnion(listing?.joining.map(\.ask) ?? [])
        host?.helperSay(why)
    }

    private func giveUp() {
        held?.cancel()
        held = nil
        flight = nil
    }

    private func forget() {
        giveUp()
        generation += 1
        listing = nil
        queue = []
        answered = []
        failed = []
        cancelled = []
        let waiting = pickWaiting.values
        pickWaiting = [:]
        sent = []
        unpicked = []
        been = []
        tries = [:]
        connecting = false
        connectTries = 0
        connectAt = -.infinity
        failures = 0
        misses = 0
        waitUntil = -.infinity
        waiting.forEach { $0(nil, nil) }
    }

    private func send(room: String, account: String) {
        let command = queue.isEmpty ? nil : queue.removeFirst()
        calls += 1
        let call = calls
        flight = (call, command)
        waitUntil = now() + Self.gap
        let body = RoomHelperCodeRules.body(room: room, seen: listing?.seen, command: command)
        held = Task { [weak self, service] in
            let answer = await service.helpers(body, account: account)
            guard let self, !Task.isCancelled else { return }
            self.answered(call, status: answer.status, data: answer.data)
        }
    }

    private func answered(_ call: Int, status: Int, data: Data) {
        guard let flight, flight.call == call else { return }
        self.flight = nil
        held = nil
        var picking: String? = nil
        if case .pick(let ref, _, _)? = flight.command { picking = ref }
        if status == 200, let read = RoomHelperCodeRules.listing(data) {
            took(read)
            if let picking {
                pickWaiting.removeValue(forKey: picking)?(read.picked?.ref == picking ? read.picked?.link : nil, nil)
            }
            return
        }
        // A link that was not made is not tried again by itself: the host is told, and presses again.
        let waiting = picking.flatMap { pickWaiting.removeValue(forKey: $0) }
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        // 409 says why: too many links are waiting.
        defer { waiting?(nil, status == 409 ? body?["error"] as? String : nil) }
        // Refused: only this press goes. What it asked about is read again.
        if status == 409 || status == 400 {
            refused(flight.command, why: body?["error"] as? String)
            return
        }
        // Not heard: the press stays first in line until it is taken or overtaken.
        if let command = flight.command, picking == nil { keep(command) }
        let pressed = !queue.isEmpty || !failed.isEmpty
        switch status {
        case 429, 503:
            waitUntil = now() + min(120, max(1, (body?["retryMs"] as? Double ?? 10_000) / 1000))
        case 404, 401, 403, 426:
            if !pressed { listing = nil }
            misses += 1
            waitUntil = now() + (status == 404 && misses <= Self.soonTries ? Self.soon : Self.noRoute)
        default:
            if !pressed { listing = nil }
            failures += 1
            waitUntil = now() + min(Self.noRoute, pow(2, Double(min(failures, 8))))
        }
    }

    private func took(_ read: RoomHelperCode) {
        failures = 0
        misses = 0
        listing = read
        waits?.end(.helperCode)
        let asks = Set(read.asks.map(\.ask)), joining = Set(read.joining.map(\.ask))
        // What is still to be sent stays off the screen.
        let waiting = Set(queue.compactMap { command -> String? in
            if case .answer(_, let ask, _) = command { return ask }
            return nil
        })
        answered = answered.intersection(asks).union(waiting)
        failed.formIntersection(asks.union(joining))
        cancelled.formIntersection((read.joining + read.away).map(\.person))
        unpicked.formIntersection(read.picks.map(\.ref))
        for pick in read.picks where !unpicked.contains(pick.ref) {
            if !pick.isIn { sent.insert(pick.ref); continue }
            been.insert(pick.ref)
            if sent.remove(pick.ref) != nil { host?.helperSay(RoomPickRules.joined(pick.name, pick.role)) }
        }
        sent.formIntersection(read.picks.map(\.ref))
        been.formIntersection(read.picks.map(\.ref))
        connect()
        if !queue.isEmpty {
            waitUntil = -.infinity
            beat()
        }
    }

    private func refused(_ command: RoomHelperCodeRules.Command?, why: String?) {
        // That ask going is an answer given elsewhere, and settles quietly. The places filling is said.
        if why == RoomHelperCodeRules.placesTaken, case .answer(_, let ask, _)? = command {
            answered.remove(ask)
            host?.helperSay(RoomHelperCodeRules.placesTaken)
        }
        listing?.seen = ""
        waitUntil = -.infinity
        beat()
    }

    /// A yes is tried three times, then its card comes back. Everything else until it is taken.
    private func keep(_ command: RoomHelperCodeRules.Command) {
        if case .answer(_, let ask, let role) = command {
            guard !queue.contains(.newCode) else { return }
            if role != nil {
                tries[ask, default: 0] += 1
                if tries[ask, default: 0] >= Self.tries {
                    tries[ask] = nil
                    answered.remove(ask)
                    failed.insert(ask)
                    return
                }
            }
        }
        // A later press of the same kind has taken its place.
        if !queue.contains(command) { queue.insert(command, at: 0) }
    }
}
