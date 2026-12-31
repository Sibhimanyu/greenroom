//
//  RoomNameLink.swift
//  Greenroom Rooms
//
//  The one owner of rooms' own links (`/api/rooms/names`): what is being typed, what the service says of it, and
//  the name kept with each room, which `RoomChanger` writes. Foundation only, so the tests drive it.
//

import Foundation

@MainActor final class RoomNameLink {
    static let path = "/api/rooms/names"

    private let visit: RoomVisit
    private let changer: RoomChanger
    private let service: RoomCardService
    private let signIn: () -> RoomCardSignIn?
    /// Signed out for certain, not merely still asking who is in.
    private let signedOut: () -> Bool
    var changed: () -> Void = {}
    var pause: () async -> Void = { try? await Task.sleep(for: .milliseconds(450)) }

    private struct Editing {
        var draft: String
        var answer = RoomNamePage.Answer.nothing
        var busy = false
        /// Create was pressed before the service had answered: it is made as soon as the name is known to be free.
        var wanted = false
        /// Put there for the person, not typed.
        var offered = false
    }
    private var editing: [UUID: Editing] = [:]
    private var copied: UUID?
    private var base: String?
    /// What the service last said room links start with, for `RoomRunsOn.link`.
    static private(set) var saidBase: String?
    /// The names that still work beside the current one, by room.
    private var older: [String: [String]] = [:]
    private(set) var task: Task<Void, Never>?

    init(visit: RoomVisit, changer: RoomChanger, service: RoomCardService, signIn: @escaping () -> RoomCardSignIn?,
         signedOut: @escaping () -> Bool) {
        self.visit = visit
        self.changer = changer
        self.service = service
        self.signIn = signIn
        self.signedOut = signedOut
    }

    func page(_ id: UUID) -> RoomNamePage? {
        guard let room = visit.library.room(id) else { return nil }
        var page: RoomNamePage
        if signedOut() { return RoomNamePage(show: .signedOut) }
        let edit = editing[id]
        if let link = room.simpleLink, edit == nil {
            page = RoomNamePage(show: .made(url: link.url))
        } else {
            let draft = edit?.draft ?? RoomLinkName.clean(room.name)
            // Never a name with nothing said of it and nothing to press.
            page = RoomNamePage(show: .choosing(draft: draft, edit?.answer ?? (draft.isEmpty ? .nothing : .checking)))
            page.changing = room.simpleLink != nil
        }
        if let base { page.base = RoomLinkName.shown(base) }
        page.busy = edit?.busy == true || edit?.wanted == true
        page.copied = copied == id
        page.older = older[id.uuidString] ?? []
        return page
    }

    // MARK: Asking

    private func call(_ path: String, method: String = "POST", _ body: [String: String]? = nil)
        async -> (status: Int, o: [String: Any])? {
        guard let who = signIn() else { return nil }
        let data = body.flatMap { try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) }
        let answer = await service.call(path, method: method, body: data, token: who.token)
        // Somebody else by now: nobody\u{2019}s answer.
        guard signIn() == who else { return nil }
        return (answer.status, (try? JSONSerialization.jsonObject(with: answer.data)) as? [String: Any] ?? [:])
    }

    /// The service\u{2019}s names go to their rooms. A room it has none for loses its own.
    func refresh() async {
        if signedOut() {
            for room in visit.library.rooms where room.simpleLink != nil { changer.keepName(room.id, nil) }
            editing = [:]
            return changed()
        }
        guard let answer = await call(Self.path, method: "GET"), answer.status == 200,
              let base = answer.o["base"] as? String, let names = answer.o["names"] as? [[String: Any]] else { return }
        self.base = base
        Self.saidBase = base
        var current: [String: String] = [:]
        older = [:]
        for one in names {
            guard let room = (one["room"] as? String)?.uppercased(), let name = one["name"] as? String else { continue }
            if one["current"] as? Bool == true { current[room] = name } else { older[room, default: []].append(name) }
        }
        for room in visit.library.rooms {
            let link = current[room.id.uuidString].map { RoomSimpleLink(name: $0, url: base + $0) }
            if link != room.simpleLink { changer.keepName(room.id, link) }
        }
        changed()
    }

    /// The part came up: the name is looked at as it stands.
    func appeared(_ id: UUID) {
        // Looked at at once: the list of names can take its time, and says only whether there is one already.
        if editing[id] == nil, case .choosing(let draft, _)? = page(id)?.show {
            typed(id, draft)
            editing[id]?.offered = true
        }
        let looking = task
        task = Task { [weak self] in
            await self?.refresh()
            if let self, self.visit.library.room(id)?.simpleLink != nil, self.editing[id]?.offered == true, self.editing[id]?.busy != true {
                self.editing[id] = nil
                self.changed()
            }
            await looking?.value
        }
    }

    func typed(_ id: UUID, _ text: String) {
        let draft = RoomLinkName.typed(text)
        if editing[id]?.draft == draft, editing[id]?.answer != .nothing { return }
        let name = RoomLinkName.clean(draft)
        var edit = Editing(draft: draft)
        if name.isEmpty { edit.answer = .nothing }
        else if let why = RoomLinkName.problem(name) { edit.answer = .not(RoomLinkName.why(why)) }
        else { edit.answer = .checking }
        editing[id] = edit
        changed()
        guard edit.answer == .checking else { return }
        task = Task { [weak self] in
            await self?.pause()
            guard let self, self.editing[id]?.draft == draft else { return }
            await self.check(id, name, draft: draft)
        }
    }

    private func check(_ id: UUID, _ name: String, draft: String) async {
        let answer = await call(Self.path + "/check", ["name": name, "room": id.uuidString])
        guard editing[id]?.draft == draft else { return }
        if let answer, answer.status == 200, let free = answer.o["free"] as? Bool {
            editing[id]?.answer = free ? .free(moves: answer.o["from"] != nil)
                : .not(RoomLinkName.why(answer.o["why"] as? String), offers: answer.o["offers"] as? [String] ?? [])
        } else {
            editing[id]?.answer = .not(RoomLinkName.notNow)
        }
        changed()
        guard editing[id]?.wanted == true else { return }
        editing[id]?.wanted = false
        create(id)
    }

    // MARK: Presses

    /// Create, or an offer\u{2019}s pill: the name as typed becomes the room\u{2019}s.
    func create(_ id: UUID) {
        guard let edit = editing[id], !edit.busy, let room = visit.library.room(id) else { return }
        guard case .free = edit.answer else {
            if edit.answer == .checking { editing[id]?.wanted = true }
            // The service could not be reached: asked again.
            else if edit.answer == .not(RoomLinkName.notNow) {
                editing[id]?.answer = .nothing
                typed(id, edit.draft)
                editing[id]?.wanted = true
            }
            return changed()
        }
        let name = RoomLinkName.clean(edit.draft)
        editing[id]?.busy = true
        changed()
        task = Task { [weak self] in
            guard let self else { return }
            // The title is what the page shows while the room is closed.
            let answer = await self.call(Self.path, ["name": name, "room": id.uuidString, "title": room.name])
            if answer?.status == 200 {
                await self.refresh()
                // Refreshing failed: the name is taken all the same, so it is kept.
                if self.visit.library.room(id)?.simpleLink?.name != name {
                    let base = self.base ?? "https://greenroom.onslate.in/"
                    self.changer.keepName(id, RoomSimpleLink(name: name, url: base + name))
                }
                self.editing[id] = nil
            } else {
                self.editing[id]?.busy = false
                let why: String
                switch answer?.o["error"] as? String {
                // The service says which limit, in words.
                case "full"?: why = answer?.o["message"] as? String ?? RoomLinkName.notNow
                case let word?: why = RoomLinkName.why(word)
                case nil: why = RoomLinkName.notNow
                }
                self.editing[id]?.answer = .not(why, offers: answer?.o["offers"] as? [String] ?? [])
            }
            self.changed()
        }
    }

    func change(_ id: UUID) {
        guard let link = visit.library.room(id)?.simpleLink else { return }
        editing[id] = Editing(draft: link.name)
        changed()
    }

    func leave(_ id: UUID) {
        editing[id] = nil
        changed()
    }

    /// Asked first. The name stops at once and is freed.
    func remove(_ id: UUID, _ name: String) {
        task = Task { [weak self] in
            guard let self, await self.call(Self.path + "/remove", ["name": name])?.status == 200 else { return }
            if self.visit.library.room(id)?.simpleLink?.name == name { self.changer.keepName(id, nil) }
            self.older[id.uuidString]?.removeAll { $0 == name }
            self.editing[id] = nil
            await self.refresh()
            self.changed()
        }
    }

    /// The address a name of this room makes.
    func address(_ name: String) -> String { RoomLinkName.shown((base ?? "https://greenroom.onslate.in/") + name) }

    func didCopy(_ id: UUID) {
        copied = id
        changed()
    }
}
