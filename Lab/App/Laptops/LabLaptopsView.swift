//
//  LabLaptopsView.swift
//
//  The Laptops place on the model (docs/specs/lab-web.md LW10, drawings 03 to 11): it reads the labs (`LabLabsStore`) and
//  what this Mac knows of each laptop (`LabLaptopSessions`), hands `LabLaptopsPage` its values and does what is pressed.
//  Also the sheets that need the model: booking, my bookings, starting and creating a lab.
//
import AppKit
import SwiftUI

struct LabLaptopsView: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var model: LabModel
    @ObservedObject var fleet: LabControlRoomModel
    @ObservedObject var hub: LabDeviceHub
    @ObservedObject var labs: LabLabsStore
    @ObservedObject var laptops: LabLaptopSessions
    @ObservedObject var account: LabAccountStore
    @State private var renaming: LabTile?
    @State private var removing: LabTile?

    var body: some View {
        // Bookings begin and end while the page is on show.
        TimelineView(.periodic(from: .now, by: 20)) { time in
            let now = LabLaptopsRules.milliseconds(time.date)
            LabLaptopsPage(values: values(now: now), actions: actions(now: now))
        }
        .task {
            while !Task.isCancelled {
                await laptops.refresh()
                await labs.refresh()
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
        .sheet(item: $renaming) { tile in
            LabRenameSheet(current: tile.label, others: hub.machines.filter { $0.id != tile.id }.map(\.name)) { name in
                hub.rename(id: tile.id, to: name)
            } done: { renaming = nil }
        }
        .background(Color.clear.sheet(item: $removing) { tile in
            LabAskDialog(title: WifiDeviceRules.removeConfirmTitle(name: tile.label),
                         message: "It is forgotten here. To use it again it has to be added again.",
                         confirm: WifiDeviceRules.removeConfirmButton, destructive: true,
                         cancel: { removing = nil }, action: { hub.remove(id: tile.id); removing = nil })
        })
    }

    // MARK: Values

    private func values(now: Double) -> LabLaptopsValues {
        let org = labs.current
        let spans = labs.spans
        let running = laptops.rows.filter { $0.lab != nil && $0.phase != .idle }
        let screen = LabLaptopsRules.screen(signedIn: labs.signedIn, loaded: labs.loaded, failure: labs.failure, org: org,
                                            spans: spans, sessionRunning: !running.isEmpty, now: now)
        var v = LabLaptopsValues(screen: screen)
        v.labName = org?.name ?? ""
        v.isAdmin = org?.role.isAdmin == true
        v.hasBookings = spans.contains { $0.ends > now }
        v.offers = labs.offers
        v.signingIn = account.starting || account.linking != nil
        v.signInProblem = account.problem
        v.notice = model.notice
        v.hero = hero(spans: spans, running: running, now: now)
        let onTop = Set(onTop(spans: spans, running: running, now: now))
        let current = LabLaptopsRules.current(spans, now: now)
        let canBook = org.map { $0.role != .none } ?? false
        v.cards = (org?.laptops ?? []).filter { !onTop.contains($0.laptop) }.map { laptop in
            LabLaptopsRules.card(laptop, row: laptops.rows.first { $0.lab?.laptop == laptop.laptop },
                                 mine: current.first { $0.laptops.contains(laptop.laptop) }, canBook: canBook, now: now)
        }
        v.paired = laptops.rows.filter { $0.paired && ($0.lab == nil || org == nil) }.compactMap { mini($0.id) }
        v.thisMac = mini(LabThisMac.id)
        return v
    }

    /// The server's ids of the laptops the top of the page speaks of.
    private func onTop(spans: [LabSpan], running: [LabLaptopRow], now: Double) -> [String] {
        if let span = LabLaptopsRules.current(spans, now: now).first { return span.laptops }
        return running.compactMap { $0.lab?.laptop }
    }

    private func hero(spans: [LabSpan], running: [LabLaptopRow], now: Double) -> LabHeroValues? {
        let span = LabLaptopsRules.current(spans, now: now).first
        let next = LabLaptopsRules.next(spans, now: now).map { s in
            "\(LabLaptopsRules.day(s.starts)), \(LabLaptopsRules.clock(s.starts)) \u{00B7} \(LabLaptopsRules.names(s.names))"
        }
        let connected = running.first { $0.phase == .connected }
        let button = connected != nil ? "Go to session" : running.isEmpty ? "Start session" : "Connecting\u{2026}"
        if let span {
            let ids = Set(span.laptops)
            let kinds = (labs.current?.laptops ?? []).filter { ids.contains($0.laptop) }.map(\.kind)
            let subtitle = [Set(kinds).sorted().joined(separator: ", "), span.about].filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")
            // A laptop of this booking that is not ready is said with what it needs.
            let notReady = (labs.current?.laptops ?? []).filter { ids.contains($0.laptop) }.compactMap { laptop -> String? in
                let needs = LabPlatformCopy.needs(missing: laptop.missing)
                return needs.isEmpty ? nil : "\(laptop.name) is not ready. \(needs)."
            }
            var hero = LabHeroValues(title: "\(LabLaptopsRules.names(span.names)) \(span.names.count > 1 ? "are" : "is") yours until \(LabLaptopsRules.clock(span.ends))",
                                     subtitle: ([subtitle] + notReady).filter { !$0.isEmpty }.joined(separator: "\n"))
            hero.left = LabLaptopsRules.left(until: span.ends, now: now)
            hero.progress = LabLaptopsRules.progress(span, now: now)
            hero.next = next.map { "Next: \($0)" }
            hero.button = button
            hero.machine = connected?.id
            hero.badge = connected?.name ?? span.names.first ?? ""
            if running.isEmpty, startable(now: now).allSatisfy({ $0.why != nil }) { hero.why = startable(now: now).first?.why ?? "\(LabLaptopsRules.names(span.names)) can\u{2019}t be reached yet." }
            return hero
        }
        // A session with no booking behind it: an admin's.
        if let first = running.first {
            var hero = LabHeroValues(tag: "Your session, now", title: "\(LabLaptopsRules.names(running.map(\.name))) in your session", subtitle: "")
            hero.button = button
            hero.machine = connected?.id
            hero.badge = first.name
            return hero
        }
        guard let next else { return nil }
        var hero = LabHeroValues(title: "", subtitle: "")
        hero.next = "Your next booking: \(next)"
        return hero
    }

    /// The laptops I may use now, as the start sheet lists them.
    private func startable(now: Double, first: String? = nil) -> [LabStartLaptop] {
        let ids = LabLaptopsRules.startable(labs.current, spans: labs.spans, now: now)
        var rows = ids.compactMap { id in laptops.rows.first { $0.lab?.laptop == id } }
        // The one pressed is the one chosen.
        if let first, let i = rows.firstIndex(where: { $0.id == first }) { rows.insert(rows.remove(at: i), at: 0) }
        return rows.map { row in
            var why: String?
            let needs = LabPlatformCopy.needs(missing: labs.current?.laptops.first { $0.laptop == row.lab?.laptop }?.missing)
            if !needs.isEmpty {
                why = needs
            } else if !row.paired, !row.canStart {
                why = row.problem.map(LabLaptopsRules.words) ?? (row.nearby ? "It is not ready yet." : LabLaptopsRules.words(.notOnThisNetwork))
            }
            return LabStartLaptop(id: row.id, name: row.name, line: row.lab?.kind ?? "", why: why)
        }
    }

    private func mini(_ id: String) -> LabMiniValues? {
        guard let tile = fleet.tile(id) else { return nil }
        if id == LabThisMac.id {
            guard let state = hub.thisMac?.state, state != .notIncluded else { return nil }
            return LabMiniValues(id: id, name: tile.label, line: model.state(of: tile).word, action: "Open")
        }
        return LabMiniValues(id: id, name: tile.label, line: model.state(of: tile).word, action: "Open")
    }

    // MARK: Actions

    private func actions(now: Double) -> LabLaptopsActions {
        var a = LabLaptopsActions()
        a.signIn = { account.signIn() }
        a.book = { model.sheet = .book($0) }
        a.myBookings = { model.sheet = .myBookings }
        a.cancelRequest = { request in model.sheet = .cancelRequest(request) }
        a.createLab = { model.sheet = .createLab }
        a.openAdmin = { model.tab = .admin }
        a.start = { preferred in
            if let running = laptops.rows.first(where: { $0.lab != nil && $0.phase != .idle }) { openWindow.machine(running.id, model: model) }
            else { model.sheet = .start(startable(now: now, first: preferred)) }
        }
        a.openMachine = { openWindow.machine($0, model: model) }
        a.openMini = { openWindow.machine($0, model: model) }
        a.miniMenu = menu
        a.retry = { Task { await laptops.refresh(); await labs.refresh() } }
        a.accept = { place in write { try await labs.accept(place) } }
        a.refuse = { place in model.sheet = .refuse(place) }
        a.dismissNotice = { model.notice = nil }
        a.picture = { id in
            guard let tile = fleet.tile(id), tile.isConnected, tile.hasScreen || tile.stillImage != nil else { return nil }
            return AnyView(LabLivePicture(tile: tile))
        }
        return a
    }

    private func write(_ work: @escaping () async throws -> Void) {
        Task {
            do { try await work() } catch { model.notice = (error as? LabLabsError)?.errorDescription ?? "That did not work. Try again." }
        }
    }

    private func menu(_ id: String) -> [LabMenuRow] {
        guard let tile = fleet.tile(id) else { return [] }
        var rows = [LabMenuRow("Open") { openWindow.machine(id, model: model) }]
        if id != LabThisMac.id {
            if hub.canWake(id) { rows.append(LabMenuRow("Wake", unavailable: tile.isConnected ? "It is awake." : model.actions.wakeBlockReason(id)) { model.actions.wake(id) }) }
            rows.append(LabMenuRow("Rename\u{2026}") { renaming = tile })
            rows.append(LabMenuRow("Remove\u{2026}", unavailable: tile.recorded ? "It is being recorded." : nil) { removing = tile })
        }
        return rows
    }
}

/// A connected laptop's screen, small.
private struct LabLivePicture: View {
    @ObservedObject var tile: LabTile

    var body: some View {
        if let image = tile.stillImage { Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit) }
        else { LabPictureView(port: tile.screenPort) }
    }
}

// MARK: Sheets that need the model

/// The booking form, filled from the chosen lab.
struct LabBookingContainer: View {
    @ObservedObject var labs: LabLabsStore
    var preselect: String?
    let done: () -> Void
    /// Said on the Laptops page once it is done.
    var note: (String) -> Void = { _ in }

    var body: some View {
        let org = labs.current
        let list = org?.laptops ?? []
        LabBookingSheet(lab: org?.name ?? "", laptops: list.map { LabBookingLaptop(id: $0.laptop, name: $0.name, kind: $0.kind) },
                        asking: org?.role.isAdmin != true, preselect: preselect, send: { ask in
            do {
                let answer = try await labs.ask(ask)
                if answer.state == .asked { note("Asked. An admin answers by email.") }
                if let words = LabLaptopsRules.mailNote(answer.mail) { note(words) }
                return nil
            } catch let error as LabLabsError {
                var lines = [error.errorDescription ?? "That did not work. Try again."]
                if case .refused(_, _, _, let taken) = error {
                    lines += LabLaptopsRules.takenLines(taken, name: { id in list.first { $0.laptop == id }?.name ?? "" })
                }
                return lines.joined(separator: "\n")
            } catch { return "That did not work. Try again." }
        }, done: done)
    }
}

/// The main window's sheets for the Laptops place.
struct LabAppSheetView: View {
    @Environment(\.openWindow) private var openWindow
    let sheet: LabAppSheet
    @ObservedObject var model: LabModel
    @ObservedObject var labs: LabLabsStore

    private func done() { model.sheet = nil }

    var body: some View {
        switch sheet {
        case .book(let preselect):
            LabBookingContainer(labs: labs, preselect: preselect, done: done, note: { model.notice = $0 })
        case .myBookings:
            LabMyBookingsSheet(spans: labs.spans, book: { model.sheet = .book(nil) }, atOnce: labs.current?.role.isAdmin == true, cancel: { span in
                do { try await labs.cancel(request: span.request, bookings: span.bookings); return nil }
                catch { return (error as? LabLabsError)?.errorDescription ?? "That did not work. Try again." }
            }, done: done)
        case .cancelRequest(let request):
            LabAskDialog(title: "Cancel your request?", message: "The admins no longer see it.", confirm: "Cancel request",
                         destructive: true, cancel: done) {
                done()
                write { try await labs.cancel(request: request, bookings: []) }
            }
        case .refuse(let place):
            LabAskDialog(title: "Refuse the invitation?", message: "You can be invited again.", confirm: "Refuse", destructive: true, cancel: done) {
                done()
                write { try await labs.refuse(place) }
            }
        case .leaveLab:
            LabAskDialog(title: "Leave \(labs.current?.name ?? "the lab")?",
                         message: "Your bookings there are cancelled and you lose its laptops.", confirm: "Leave lab",
                         destructive: true, cancel: done) {
                done()
                if let place = labs.current?.place { write { try await labs.leave(place) } }
            }
        case .start(let list):
            LabStartSheet(laptops: list, start: { name, website, ids in
                done()
                model.startSession(name: name, website: website, ids: ids)
                if let first = ids.first { openWindow.machine(first, model: model) }
            }, cancel: done)
        case .createLab:
            LabCreateLabSheet(actions: createActions, close: { done(); Task { await labs.refresh() } })
        }
    }

    private var createActions: LabCreateLabActions {
        let client = labs.client
        return LabCreateLabActions(create: { try await labs.create(name: $0) }, claim: { try await client.claim($0, code: $1) },
                                   joining: { try await client.joining($0) }, add: { try await client.addPerson($0, $1) },
                                   copy: { text in NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) })
    }

    private func write(_ work: @escaping () async throws -> Void) {
        Task {
            do { try await work() } catch { model.notice = (error as? LabLabsError)?.errorDescription ?? "That did not work. Try again." }
        }
    }
}
