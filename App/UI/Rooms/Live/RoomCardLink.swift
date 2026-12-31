//
//  RoomCardLink.swift
//  Greenroom Rooms
//
//  The one owner of rooms on the web: does what `RoomCardSync` says, one sync at a time, and keeps what it
//  remembers in rooms-web.json. Rooms are changed through `RoomChanger` and `RoomLibrary` only, and none is erased
//  here. Signed out, nothing is sent. Foundation only, so the tests drive it with a made-up service.
//

import Foundation

@MainActor protocol RoomCardService: AnyObject {
    /// `status` 0: no answer.
    func call(_ path: String, method: String, body: Data?, token: String) async -> (status: Int, data: Data)
}

/// Who is signed in; `account` is the service\u{2019}s id for them.
struct RoomCardSignIn: Equatable {
    var account: String
    var token: String
}

/// What a press on Share came to.
enum RoomCardShare: Equatable {
    case link(String)
    case signedOut, webOff, otherAccount, notNow
}

@MainActor final class RoomCardLink {
    static let fileName = "rooms-web.json"
    static let path = "/api/rooms/cards"

    private let visit: RoomVisit
    private let changer: RoomChanger
    private let service: RoomCardService
    private let signIn: () -> RoomCardSignIn?
    private let now: () -> Int64
    private let uptime: () -> TimeInterval
    var publish: () -> Void = {}
    var log: (String) -> Void = { _ in }

    private(set) var sync = RoomCardSync()
    private var backOff = RoomCardBackOff()
    /// The rooms the web says are shared.
    private(set) var shared: Set<UUID> = []
    private var running: Task<Void, Never>?
    private var again = false
    private var saved: Data?
    /// The file is there and can\u{2019}t be read: nothing is sent, as whose rooms these are is not known.
    private var blind = false

    private var file: URL { visit.library.folder.appendingPathComponent(Self.fileName) }
    private var backup: URL { visit.library.folder.appendingPathComponent("rooms-web.backup.json") }

    init(visit: RoomVisit, changer: RoomChanger, service: RoomCardService, signIn: @escaping () -> RoomCardSignIn?,
         now: @escaping () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) },
         uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.visit = visit
        self.changer = changer
        self.service = service
        self.signIn = signIn
        self.now = now
        self.uptime = uptime
        read()
    }

    // MARK: What is remembered

    private struct File: Codable {
        var version = 1
        var rooms: [String: RoomCardKept]
    }

    private func read() {
        var unread = false
        for url in [file, backup] {
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            guard let data = try? Data(contentsOf: url),
                  let found = try? JSONDecoder().decode(File.self, from: data), found.version == 1 else {
                unread = true
                continue
            }
            sync.kept = Dictionary(found.rooms.compactMap { key, value in UUID(uuidString: key).map { ($0, value) } },
                                   uniquingKeysWith: { a, _ in a })
            saved = data
            return
        }
        blind = unread
    }

    private func save() {
        let file = File(rooms: Dictionary(uniqueKeysWithValues: sync.kept.map { ($0.key.uuidString, $0.value) }))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(file), data != saved else { return }
        try? FileManager.default.createDirectory(at: visit.library.folder, withIntermediateDirectories: true)
        if let saved { try? saved.write(to: backup, options: .atomic) }
        if (try? data.write(to: self.file, options: .atomic)) != nil { saved = data }
    }

    static let beforeName = "rooms.before-web.json"

    /// Once, before the web is first asked: the rooms as they were, beside the file.
    private func keepACopy() {
        guard saved == nil else { return }
        let folder = visit.library.folder, copy = folder.appendingPathComponent(Self.beforeName)
        guard !FileManager.default.fileExists(atPath: copy.path) else { return }
        try? FileManager.default.copyItem(at: folder.appendingPathComponent(RoomLibrary.fileName), to: copy)
    }

    // MARK: The rooms here

    var locals: [RoomCardLocal] {
        visit.library.rooms.map { room in
            RoomCardLocal(id: room.id, values: RoomCardSync.values(RoomWebCard.make(room)),
                          webControl: room.webControl != false, isOpen: room.id == visit.openID)
        }
    }

    /// Those gone for good too: the web is still to be told of them.
    private var deletedIDs: Set<UUID> { Set(visit.library.deleted.map(\.room.id)).union(visit.library.goneIDs) }

    private func take(_ id: UUID, _ values: [String: RoomJSON]) {
        guard let room = visit.library.room(id) else { return }
        let hasPicture = !RoomPictureStore(appData: visit.library.folder).pictures(of: id).isEmpty
        let changes = RoomWebCard.changes(name: values[RoomCardSync.name]?.word,
                                          fields: values.filter { $0.key != RoomCardSync.name }, in: room,
                                          hasPicture: hasPicture)
        guard !changes.isEmpty else { return }
        for refusal in changer.make(changes, in: id, confirmed: true)?.refused ?? [] {
            log("Rooms on the web: a change was left out (\(refusal.change.kind.rawValue)): \(refusal.reason)")
        }
    }

    private func now(_ id: UUID) -> [String: RoomJSON] {
        visit.library.room(id).map { RoomCardSync.values(RoomWebCard.make($0)) } ?? [:]
    }

    private func perform(_ incoming: RoomCardIncoming, account: String) {
        switch incoming {
        case .add(let there):
            guard let name = there.values[RoomCardSync.name]?.word,
                  !name.trimmingCharacters(in: .whitespaces).isEmpty,
                  visit.library.add(id: there.id, name: name) else { return }
            take(there.id, there.values)
            sync.added(there, after: now(there.id), account: account)
        case .apply(let there, let values):
            take(there.id, values)
            sync.applied(there, values, after: now(there.id))
        case .remove(let id):
            guard id != visit.openID, let room = visit.library.room(id) else { return }
            if visit.library.isOneOfTwo(room) { visit.library.letGo(id) }
            else if room.isPersonal { return }
            else { visit.library.delete(id) }
            sync.removed(id)
        }
    }

    // MARK: Syncing

    /// One at a time: asked while one runs, it runs once more after.
    func run() async {
        if let running {
            again = true
            await running.value
            return
        }
        let task = Task { [weak self] in
            repeat {
                self?.again = false
                await self?.once()
            } while self?.again == true
            self?.running = nil
        }
        running = task
        await task.value
    }

    /// The same person still: else what comes is nobody\u{2019}s here.
    private func call(_ who: RoomCardSignIn, _ path: String, method: String = "POST",
                      body: Data?) async -> (status: Int, data: Data)? {
        guard signIn() == who, backOff.allows(who.token, now: uptime()) else { return nil }
        let answer = await service.call(path, method: method, body: body, token: who.token)
        guard signIn() == who else { return nil }
        backOff.answered(answer.status, answer.data, token: who.token, now: uptime())
        return answer
    }

    private func body(_ id: UUID, _ more: [String: RoomJSON] = [:]) -> Data? {
        try? JSONEncoder().encode(more.merging(["room": .string(id.uuidString)]) { a, _ in a })
    }

    /// The cards of spare own rooms (`RoomPersonal.doubles`): never one of yours, and gone from the web unless
    /// something was chosen in it, here or elsewhere. Then it stays, as an ordinary room. False: signed out meanwhile.
    private func clearDoubles(_ list: inout RoomCardList, _ who: RoomCardSignIn) async -> Bool {
        let doubles = visit.library.doubles
        for i in list.cards.indices.reversed() where doubles.contains(list.cards[i].id) {
            let there = list.cards[i]
            if visit.library.room(there.id) == nil, RoomCardSync.untouched(there, names: visit.library.firstNames) {
                list.cards.remove(at: i)
                guard let answer = await call(who, Self.path + "/delete", body: body(there.id, ["double": .bool(true)]))
                else { return false }
                if answer.status == 200 { sync.toldDeleted(there.id); shared.remove(there.id); save() }
            } else if list.cards[i].values.removeValue(forKey: RoomPersonal.field) != nil {
                let unmark: [String: RoomJSON] = ["base": .int(there.rev), "double": .bool(true),
                                                  "set": .object([RoomPersonal.field: .null])]
                guard await call(who, Self.path, body: body(there.id, unmark)) != nil else { return false }
            }
        }
        return true
    }

    private func once() async {
        guard !blind, let who = signIn(), backOff.allows(who.token, now: uptime()) else { return }
        keepACopy()
        sync.look(locals, deleted: deletedIDs, account: who.account, now: now())
        save()
        for id in sync.deletions(account: who.account) {
            guard let answer = await call(who, Self.path + "/delete", body: body(id)) else { return }
            if answer.status == 200 { sync.toldDeleted(id); shared.remove(id); save() }
        }
        for id in sync.switchedOff(locals, account: who.account) {
            guard let answer = await call(who, Self.path + "/delete", body: body(id, ["off": .bool(true)])) else { return }
            if answer.status == 200 { sync.toldOff(id); shared.remove(id); save() }
        }
        guard let answer = await call(who, Self.path, method: "GET", body: nil), answer.status == 200 else { return }
        guard var list = RoomCardList.read(answer.data) else { return log("Rooms on the web: the list could not be read.") }
        shared = Set(list.cards.filter(\.shared).map(\.id))
        let before = visit.library.rooms
        guard await clearDoubles(&list, who) else { return }
        let own = sync.webPersonal(list, own: visit.library.personal?.id, account: who.account)
        // A Mac from before there were own rooms deleted it: back as it was.
        if let own, deletedIDs.contains(own) {
            visit.library.restore(own)
            sync.broughtBack(own)
        }
        for incoming in sync.incoming(list, locals: locals, deleted: deletedIDs, account: who.account, now: now()) {
            perform(incoming, account: who.account)
        }
        // One own room per person: the web\u{2019}s, over the one made here.
        if let own, visit.library.room(own) != nil, visit.library.personal?.id != own {
            let neverSent = visit.library.personal.map { sync.neverSent($0.id) } ?? true
            visit.library.takePersonal(own, neverSent: neverSent)
        }
        // What came may show which of two is the real one; the other\u{2019}s card goes on the next turn.
        if visit.library.heal() { again = true }
        save()
        if visit.library.rooms != before { publish() }
        for send in sync.outgoing(locals, account: who.account) {
            guard let answer = await call(who, Self.path, body: send.body) else { return }
            if answer.status == 200 {
                let o = (try? JSONSerialization.jsonObject(with: answer.data)) as? [String: Any]
                if let rev = o?["rev"] as? Int, rev > 0 { sync.sent(send, rev: rev) }
            } else {
                sync.notTaken(send, status: answer.status)
                log("Rooms on the web: a room was not taken (\(answer.status)).")
                // Busy or unreachable: the rest waits too.
                if [0, 429, 503].contains(answer.status) { break }
            }
            save()
        }
        save()
    }

    /// The room\u{2019}s card is on the web for whoever is signed in.
    func isOnWeb(_ id: UUID) -> Bool {
        guard let who = signIn(), let kept = sync.kept[id], kept.account == who.account else { return false }
        return kept.rev > 0 && kept.stopped != true && visit.library.room(id)?.webControl != false
    }

    // MARK: Sharing

    /// The link this Mac has for a room that is shared.
    func link(for id: UUID) -> String? {
        guard let who = signIn(), let kept = sync.kept[id], kept.account == who.account else { return nil }
        return kept.link
    }

    /// A new link; one given before stops.
    func share(_ id: UUID) async -> RoomCardShare {
        guard let who = signIn() else { return .signedOut }
        guard let room = visit.library.room(id), !blind else { return .notNow }
        if room.webControl == false { return .webOff }
        await run()
        guard let kept = sync.kept[id], kept.account == who.account else { return .otherAccount }
        guard kept.rev > 0, let answer = await call(who, "/api/rooms/share", body: body(id, ["on": .bool(true)])),
              answer.status == 200,
              let link = (try? JSONSerialization.jsonObject(with: answer.data) as? [String: Any])?["link"] as? String
        else { return .notNow }
        sync.kept[id]?.link = link
        shared.insert(id)
        save()
        return .link(link)
    }

    func stopSharing(_ id: UUID) async -> Bool {
        guard let who = signIn(), sync.kept[id]?.account == who.account,
              let answer = await call(who, "/api/rooms/share", body: body(id, ["on": .bool(false)])),
              answer.status == 200 else { return false }
        sync.kept[id]?.link = nil
        shared.remove(id)
        save()
        return true
    }
}
