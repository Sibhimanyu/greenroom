//
//  RoomCardBeside.swift
//  Greenroom Rooms
//
//  The Mac behind rooms on the web (`RoomCardLink`): who is signed in, when to sync (signing in, the rooms page
//  showing, the app coming forward, two seconds after a change, each minute on the rooms page), the share sheet and
//  the room a link pointed at. Kept by the app\u{2019}s one visit.
//

import AppKit
import Combine
import SwiftUI

@MainActor final class RoomCardBeside: ObservableObject {
    struct Sheet: Equatable, Identifiable {
        var id: UUID
        var name: String
        var state: RoomShareSheet.State
    }

    static let notNow = "Greenroom can\u{2019}t make the link just now. Try again in a little while."
    static let webOff = "Turn on \u{201C}\(RoomSetupRules.webControl)\u{201D} in Room settings to share this room."
    static let otherAccount = "This room is kept for another account on this Mac."
    static let stillOn = "Sharing could not be stopped just now. The link still works. Try again in a little while."

    @Published var sheet: Sheet?
    @Published private(set) var marked: UUID?

    private unowned let store: LiveRoomStore
    private let link: RoomCardLink
    private let names: RoomNameLink
    private var bag = Set<AnyCancellable>()
    private var soon: Task<Void, Never>?
    private var minute: Timer?
    private var beat = RoomCardMinute()
    private var seen: [RoomCardLocal] = []
    private var seenDeleted: [UUID] = []

    static func of(_ store: LiveRoomStore) -> RoomCardBeside {
        if let kept = store.visit.cards as? RoomCardBeside { return kept }
        let made = RoomCardBeside(store)
        store.visit.cards = made
        return made
    }

    private init(_ store: LiveRoomStore) {
        self.store = store
        let service = RoomCardServiceClient()
        let signIn: () -> RoomCardSignIn? = {
            let account = AccountStore.shared
            guard account.isSignedIn, let token = account.token, let owner = account.owner?.id else { return nil }
            return RoomCardSignIn(account: "\(owner)", token: token)
        }
        link = RoomCardLink(visit: store.visit, changer: store.setup.changer, service: service, signIn: signIn)
        names = RoomNameLink(visit: store.visit, changer: store.setup.changer, service: service, signIn: signIn,
                             signedOut: { !AccountStore.shared.isSignedIn })
        names.changed = { [weak self] in self?.objectWillChange.send() }
        link.publish = { [unowned store] in
            store.setup.publishList()
            store.setup.redraw()
        }
        link.log = { [unowned store] in store.coordinator.log($0) }
        store.visit.shareRoom = { [weak self] in self?.share($0) }
        store.visit.libraryChanged = { [weak self] in
            self?.checkSoon()
        }
        AccountStore.shared.$owner.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.signInChanged() }.store(in: &bag)
        store.$page.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] page in if page == .rooms { self?.sync() } }.store(in: &bag)
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.sync() }.store(in: &bag)
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.beat.tick(onList: self.store.page == .rooms, seen: Self.isSeen) else { return }
                self.sync()
            }
        }
        NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)
            .sink { [weak self] _ in
                guard let self, self.beat.shown(onList: self.store.page == .rooms, seen: Self.isSeen) else { return }
                self.sync()
            }.store(in: &bag)
        RunLoop.main.add(timer, forMode: .common)
        minute = timer
    }

    private static var isSeen: Bool { MainWindow.current?.occlusionState.contains(.visible) == true }

    /// The open room, as the web is told it: only while its card is there.
    var openRoomOnWeb: String? {
        store.visit.openID.flatMap { link.isOnWeb($0) ? $0.uuidString : nil }
    }

    func sync() {
        store.lists.retireGone()
        Task { [link, names] in
            await link.run()
            await names.refresh()
        }
    }

    /// The "Room link" part\u{2019}s facts and presses.
    var roomNames: RoomNames {
        RoomNames(page: { [names] in names.page($0) }, appeared: { [names] in names.appeared($0) },
                  typed: { [names] in names.typed($0, $1) }, create: { [names] in names.create($0) },
                  change: { [names] in names.change($0) }, leave: { [names] in names.leave($0) },
                  remove: { [weak self] id, name in
                      guard let self else { return }
                      self.store.setup.ask(RoomAskFirst.removeRoomLink(self.names.address(name))) { [names = self.names] in
                          names.remove(id, name)
                      }
                      self.store.objectWillChange.send()
                  },
                  copy: { [weak self] id, url in
                      self?.copy(url)
                      self?.store.visit.handedOutLink(id)
                      self?.names.didCopy(id)
                  },
                  signIn: { [weak self] in self?.signIn() })
    }

    private var checking = false

    /// The library says it changed on many beats: every card is read once for a burst of them.
    private func checkSoon() {
        guard !checking else { return }
        checking = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.checking = false
            self?.changed()
        }
    }

    /// Two seconds after the last change to what a card holds.
    private func changed() {
        let now = link.locals, deleted = store.visit.library.deleted.map(\.room.id)
        guard now != seen || deleted != seenDeleted else { return }
        (seen, seenDeleted) = (now, deleted)
        soon?.cancel()
        soon = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.sync()
        }
    }

    private func signInChanged() {
        sync()
        // The sheet that asked for it carries on.
        if let sheet, sheet.state == .signedOut, AccountStore.shared.owner != nil { share(sheet.id) }
    }

    /// `greenroom-rooms://room`: the rooms page, with that room marked. It is not opened: that starts a call.
    func show(_ id: UUID) {
        store.actions.showRooms()
        Task { [weak self] in
            await self?.link.run()
            self?.marked = nil
            self?.marked = id
        }
    }

    // MARK: Sharing

    private func put(_ id: UUID, _ state: RoomShareSheet.State) {
        guard let name = store.visit.library.room(id)?.name else { return sheet = nil }
        sheet = Sheet(id: id, name: name, state: state)
    }

    /// Still asked for: a sheet closed meanwhile stays closed.
    private func answer(_ id: UUID, _ state: RoomShareSheet.State) {
        if sheet?.id == id { put(id, state) }
    }

    func share(_ id: UUID) {
        put(id, AccountStore.shared.isSignedIn ? .making : .signedOut)
        guard AccountStore.shared.isSignedIn else { return }
        Task { [weak self, link] in
            await link.run()
            if let had = link.link(for: id) { self?.answer(id, .link(had)) }
            else if link.shared.contains(id) { self?.answer(id, .shared) }
            else { await self?.make(id) }
        }
    }

    private func make(_ id: UUID) async {
        answer(id, .making)
        switch await link.share(id) {
        case .link(let made): answer(id, .link(made))
        case .signedOut: answer(id, .signedOut)
        case .webOff: answer(id, .cannot(Self.webOff))
        case .otherAccount: answer(id, .cannot(Self.otherAccount))
        case .notNow: answer(id, .cannot(Self.notNow))
        }
    }

    func makeNew(_ id: UUID) { Task { await make(id) } }

    func stop(_ id: UUID) {
        Task { [weak self, link] in
            if await link.stopSharing(id) { if self?.sheet?.id == id { self?.sheet = nil } }
            else { self?.answer(id, .cannot(Self.stillOn)) }
        }
    }

    func signIn() { AccountStore.shared.signIn() }

    func copy(_ link: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link, forType: .string)
    }
}

/// The sheet over the rooms, and the marked room for the list.
struct RoomCardsHost: ViewModifier {
    @ObservedObject var cards: RoomCardBeside

    func body(content: Content) -> some View {
        content
            .environment(\.roomsMarked, cards.marked)
            .environment(\.roomNames, cards.roomNames)
            .sheet(item: $cards.sheet) { sheet in
                RoomShareSheet(room: sheet.name, state: sheet.state, copy: cards.copy,
                               makeNew: { cards.makeNew(sheet.id) }, stop: { cards.stop(sheet.id) },
                               signIn: cards.signIn, close: { cards.sheet = nil })
                    .roomsBase()
            }
    }
}
