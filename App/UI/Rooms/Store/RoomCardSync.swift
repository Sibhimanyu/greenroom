//
//  RoomCardSync.swift
//  Greenroom Rooms
//
//  Which cards come in, which go out and what is let be (plans/rooms/briefs/day-27-rooms-on-the-web.md). Three ways,
//  field by field: the room here, the card on the web, and what both had last. Pure: rooms, the service's answers and
//  the time go in; `RoomCardLink` does what comes out. Nothing here erases a room. Tests: `Tests/RoomCardTests.swift`.
//

import Foundation

/// What this Mac remembers of one room's card. A room belongs to the account it was first seen signed in to.
struct RoomCardKept: Codable, Equatable {
    var account: String
    /// 0: not on the web.
    var rev = 0
    /// The card as the web had it, and as this Mac read the room, when the two last agreed. "name" is a value here.
    var theirs: [String: RoomJSON] = [:]
    var mine: [String: RoomJSON] = [:]
    /// When a change here was first seen and is still to be sent, ms.
    var changedAt: Int64? = nil
    /// Another Mac took it off the web: the room as it was then. Sent again only once it differs.
    var removed: [String: RoomJSON]? = nil
    /// "Control from the web" was off since it was taken off.
    var wasOff: Bool? = nil
    /// The web says it was deleted: not sent.
    var stopped: Bool? = nil
    /// Moved to the deleted rooms here because of that: never a second time.
    var gone: Bool? = nil
    /// Deleted here, and the web is still to be told.
    var deleting: Bool? = nil
    /// Turned away by the service: not sent again until it differs.
    var refused: [String: RoomJSON]? = nil
    /// The share link this Mac was given.
    var link: String? = nil
}

/// A room here, as the sync sees it.
struct RoomCardLocal: Equatable {
    var id: UUID
    var values: [String: RoomJSON]
    var webControl = true
    var isOpen = false
}

/// A card as the web has it.
struct RoomCardThere: Equatable {
    var id: UUID
    var values: [String: RoomJSON]
    var rev: Int
    var updated: Int64
    var shared = false
}

struct RoomCardList: Equatable {
    var cards: [RoomCardThere]
    var gone: [UUID]

    /// Nil when it is not the list: nothing is done with such an answer. A card that can\u{2019}t be read costs itself.
    static func read(_ data: Data) -> RoomCardList? {
        struct Card: Decodable {
            var room: String
            var card: RoomWebCard
            var rev: Int
            var updated: Double?
            var shared: Bool?
        }
        struct One: Decodable {
            let card: Card?
            init(from decoder: Decoder) throws { card = try? Card(from: decoder) }
        }
        struct All: Decodable {
            var cards: [One]
            var gone: [String]
        }
        guard let all = try? JSONDecoder().decode(All.self, from: data) else { return nil }
        return RoomCardList(
            cards: all.cards.compactMap(\.card).compactMap { card in
                guard let id = UUID(uuidString: card.room), card.rev > 0 else { return nil }
                return RoomCardThere(id: id, values: RoomCardSync.values(card.card), rev: card.rev,
                                     updated: Int64(card.updated ?? 0), shared: card.shared == true)
            },
            gone: all.gone.compactMap(UUID.init(uuidString:)))
    }
}

/// What the Mac is to do with what came.
enum RoomCardIncoming: Equatable {
    /// A room that is not here yet.
    case add(RoomCardThere)
    /// `values`: only what the web changed.
    case apply(RoomCardThere, values: [String: RoomJSON])
    /// Deleted on another Mac: to the deleted rooms.
    case remove(UUID)
}

/// A card to send: `POST /api/rooms/cards`.
struct RoomCardSend: Equatable {
    var id: UUID
    var base: Int
    var set: [String: RoomJSON]
    var name: String?
    /// The room as it was when this was made.
    var values: [String: RoomJSON]

    var body: Data {
        var o: [String: RoomJSON] = ["room": .string(id.uuidString), "base": .int(base), "set": .object(set)]
        if let name { o["name"] = .string(name) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(o)) ?? Data()
    }
}

struct RoomCardSync: Equatable {
    static let name = "name"
    var kept: [UUID: RoomCardKept] = [:]

    static func values(_ card: RoomWebCard) -> [String: RoomJSON] {
        var out = card.fields.filter { $0.value != .null }
        out[name] = .string(card.name)
        return out
    }

    /// `greenroom-rooms://room?id=<ROOM>`; nil for any other link.
    static func roomID(from url: URL, scheme: String) -> UUID? {
        guard url.scheme?.lowercased() == scheme, url.host?.lowercased() == "room" else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first { $0.name == "id" }?.value.flatMap(UUID.init(uuidString:))
    }

    private func ours(_ id: UUID, _ account: String) -> RoomCardKept? {
        kept[id].flatMap { $0.account == account ? $0 : nil }
    }

    // MARK: Your own room

    /// The web\u{2019}s own room, the same one on every Mac should it have two. Nil when it says none, or when this
    /// Mac\u{2019}s own room (or that one) belongs to another account, which keeps it.
    func webPersonal(_ list: RoomCardList, own: UUID?, account: String) -> UUID? {
        if let own, let k = kept[own], k.account != account { return nil }
        let marked = list.cards.filter { $0.values[RoomPersonal.field]?.flag == true }.map(\.id)
        guard let found = marked.min(by: { $0.uuidString < $1.uuidString }),
              kept[found].map({ $0.account == account }) != false else { return nil }
        return found
    }

    /// A card that is as a first room\u{2019}s is made. "Include me" comes from a Mac\u{2019}s old setting and says nothing.
    static func untouched(_ there: RoomCardThere, names: [String]) -> Bool {
        guard !there.shared, let title = there.values[name]?.word, names.contains(title) else { return false }
        let made = values(RoomWebCard.make(SavedRoom(id: there.id, name: title)))
        // Nor its picture, which is given, not chosen.
        // A card from before a switch says nothing of it.
        let older = ["autoAdmit", "saysRunsOn"].filter { there.values[$0] == nil }
        return Set(made.keys).union(there.values.keys).subtracting([RoomPersonal.field, "includeMe", "picture"] + older)
            .allSatisfy { made[$0] == there.values[$0] }
    }

    /// Never on the web, as far as this Mac knows.
    func neverSent(_ id: UUID) -> Bool { (kept[id]?.rev ?? 0) == 0 }

    /// Back from the deleted rooms: the web is not told it was deleted.
    mutating func broughtBack(_ id: UUID) { kept[id]?.deleting = nil }

    // MARK: What is here

    /// Rooms seen for the first time are this account\u{2019}s; deletions and changes are noted.
    mutating func look(_ locals: [RoomCardLocal], deleted: Set<UUID>, account: String, now: Int64) {
        for local in locals {
            var k = kept[local.id] ?? RoomCardKept(account: account)
            guard k.account == account else { continue }
            // Brought back before the web was told.
            k.deleting = nil
            if !local.webControl, k.removed != nil { k.wasOff = true }
            if k.rev > 0 {
                k.changedAt = changed(local.values, k.mine).isEmpty ? nil : k.changedAt ?? now
            }
            kept[local.id] = k
        }
        for id in deleted where ours(id, account).map({ $0.rev > 0 && $0.gone != true }) == true {
            kept[id]?.deleting = true
        }
    }

    /// Rooms whose web control is off and whose card is still on the web.
    func switchedOff(_ locals: [RoomCardLocal], account: String) -> [UUID] {
        locals.filter { !$0.webControl && (ours($0.id, account)?.rev ?? 0) > 0 && ours($0.id, account)?.stopped != true }.map(\.id)
    }

    /// Rooms deleted here that the web is still to hear of.
    func deletions(account: String) -> [UUID] {
        kept.filter { $0.value.account == account && $0.value.deleting == true }.keys.sorted { $0.uuidString < $1.uuidString }
    }

    mutating func toldOff(_ id: UUID) {
        guard var k = kept[id] else { return }
        (k.rev, k.theirs, k.mine, k.changedAt, k.link, k.removed, k.refused, k.wasOff) = (0, [:], [:], nil, nil, nil, nil, nil)
        kept[id] = k
    }

    mutating func toldDeleted(_ id: UUID) {
        guard var k = kept[id] else { return }
        (k.rev, k.deleting, k.gone, k.stopped, k.link) = (0, nil, true, true, nil)
        kept[id] = k
    }

    // MARK: What came

    private func changed(_ now: [String: RoomJSON], _ then: [String: RoomJSON]) -> Set<String> {
        Set(now.keys).union(then.keys).filter { now[$0] != then[$0] }
    }

    mutating func incoming(_ list: RoomCardList, locals: [RoomCardLocal], deleted: Set<UUID>,
                           account: String, now: Int64) -> [RoomCardIncoming] {
        var out: [RoomCardIncoming] = []
        let here = Dictionary(locals.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for there in list.cards {
            let k = kept[there.id]
            // Another account\u{2019}s room here: left alone, whatever this one says of it.
            if let k, k.account != account { continue }
            if k != nil {
                if !there.shared { kept[there.id]?.link = nil }
                // It is there again.
                kept[there.id]?.removed = nil
                kept[there.id]?.stopped = nil
            }
            if deleted.contains(there.id) || k?.deleting == true { continue }
            guard let local = here[there.id] else {
                out.append(.add(there))
                continue
            }
            // Off here, or open: what came waits, and nothing of it is taken as agreed.
            guard local.webControl, !local.isOpen, var k else { continue }
            let first = k.theirs.isEmpty
            var theirs = first ? Set(there.values.keys).subtracting(local.values.keys) : changed(there.values, k.theirs)
            var mine = first ? Set(local.values.keys).filter { local.values[$0] != there.values[$0] } : changed(local.values, k.mine)
            for key in theirs.intersection(mine) {
                if local.values[key] == there.values[key] { mine.remove(key) }
                // Both changed it: the later one. A first meeting keeps what is here.
                else if !first, there.updated > (k.changedAt ?? now) { mine.remove(key) }
                else { theirs.remove(key) }
            }
            // The first picture the web hears of is every copy\u{2019}s: one room never has two.
            if k.theirs["picture"] == nil, there.values["picture"] != nil { mine.remove("picture"); theirs.insert("picture") }
            let pair: Set<String> = ["audienceLayout", "audienceParts"]
            if !theirs.isDisjoint(with: pair) { theirs.formUnion(pair.intersection(there.values.keys)) }
            if first { k.mine = there.values }
            k.theirs = there.values
            k.rev = there.rev
            k.gone = nil
            kept[there.id] = k
            let values = there.values.filter { theirs.contains($0.key) }
            if !values.isEmpty { out.append(.apply(there, values: values)) }
        }
        for id in list.gone {
            guard let local = here[id], !local.isOpen, let k = ours(id, account), k.rev > 0, k.gone != true else { continue }
            out.append(.remove(id))
        }
        return out
    }

    /// What came was done. `after`: the room as it reads now. What the Mac could not take is not sent back over it.
    mutating func applied(_ there: RoomCardThere, _ values: [String: RoomJSON], after: [String: RoomJSON]) {
        guard var k = kept[there.id] else { return }
        for key in values.keys { k.mine[key] = after[key] }
        if changed(after, k.mine).isEmpty { k.changedAt = nil }
        kept[there.id] = k
    }

    mutating func added(_ there: RoomCardThere, after: [String: RoomJSON], account: String) {
        var mine = after
        // Made without a picture (by an older copy): the one given here is still to be sent.
        if there.values["picture"] == nil { mine["picture"] = nil }
        kept[there.id] = RoomCardKept(account: account, rev: there.rev, theirs: there.values, mine: mine)
    }

    mutating func removed(_ id: UUID) {
        kept[id]?.gone = true
        kept[id]?.stopped = true
        kept[id]?.link = nil
    }

    // MARK: What goes

    mutating func outgoing(_ locals: [RoomCardLocal], account: String) -> [RoomCardSend] {
        var out: [RoomCardSend] = []
        for local in locals where local.webControl {
            guard var k = ours(local.id, account), k.stopped != true, k.refused != local.values else { continue }
            if let was = k.removed {
                // Only turned on again here, or changed here, makes it again.
                guard k.wasOff == true || was != local.values else { continue }
                (k.removed, k.wasOff) = (nil, nil)
                kept[local.id] = k
            }
            var set: [String: RoomJSON] = [:]
            var name: String?
            var keys = k.rev == 0 ? Set(local.values.keys) : changed(local.values, k.mine)
            // Layouts left out because the card would be too long are not deleted ones.
            if local.values["ownLayouts"] == nil { keys.remove("ownLayouts") }
            for key in keys {
                if key == Self.name { name = local.values[key]?.word }
                else { set[key] = local.values[key] ?? .null }
            }
            guard k.rev == 0 || !set.isEmpty || name != nil else { continue }
            out.append(RoomCardSend(id: local.id, base: k.rev, set: set, name: name, values: local.values))
        }
        return out
    }

    /// The service took it, as `rev`.
    mutating func sent(_ send: RoomCardSend, rev: Int) {
        guard var k = kept[send.id] else { return }
        if send.base == 0 {
            (k.theirs, k.mine) = (send.values, send.values)
        } else {
            // Only what was sent is agreed: what the web changed meanwhile is still to come.
            for key in Set(send.set.keys).union(send.name == nil ? [] : [Self.name]) {
                k.theirs[key] = send.values[key]
                k.mine[key] = send.values[key]
            }
        }
        (k.rev, k.changedAt, k.refused) = (rev, nil, nil)
        kept[send.id] = k
    }

    /// 404 or 410 for a send, or one that will be turned away again.
    mutating func notTaken(_ send: RoomCardSend, status: Int) {
        guard var k = kept[send.id] else { return }
        switch status {
        case 404 where send.base > 0:
            (k.rev, k.theirs, k.mine, k.changedAt, k.link, k.removed) = (0, [:], [:], nil, nil, send.values)
        case 410: k.stopped = true
        case 400, 409, 413: k.refused = send.values
        default: return
        }
        kept[send.id] = k
    }
}

/// When the service may be asked again.
struct RoomCardBackOff: Equatable {
    static let longest: TimeInterval = 300
    private(set) var until: TimeInterval = 0
    /// 401, 403 or 426: nothing more until signed in again.
    private(set) var stoppedFor: String?
    private var failures = 0

    func allows(_ token: String, now: TimeInterval) -> Bool { token != stoppedFor && now >= until }

    mutating func answered(_ status: Int, _ data: Data, token: String, now: TimeInterval) {
        switch status {
        case 200: (failures, until, stoppedFor) = (0, 0, nil)
        case 401, 403, 426: stoppedFor = token
        case 429, 503:
            let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            until = now + min(Self.longest, max(1, (o?["retryMs"] as? Double ?? 10_000) / 1000))
        case 0, 500...599:
            failures += 1
            until = now + min(Self.longest, pow(2, Double(min(failures, 9))))
        default: break
        }
    }
}

/// The rooms page\u{2019}s once-a-minute look at the web: not while nobody can see the page (hidden, covered, the display
/// asleep), and at once as it is seen again if one was let pass.
struct RoomCardMinute {
    private(set) var missed = false

    /// The minute came round. True: look now.
    mutating func tick(onList: Bool, seen: Bool) -> Bool {
        guard onList else { return false }
        missed = !seen
        return seen
    }

    /// The window may be seen again. True: look now.
    mutating func shown(onList: Bool, seen: Bool) -> Bool {
        guard seen, missed else { return false }
        missed = false
        return onList
    }
}
