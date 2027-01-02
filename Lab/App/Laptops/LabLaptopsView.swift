//
//  LabLaptopsView.swift
//
//  Today on the model (docs/specs/lab-admin.md LA13, LA14): it reads the labs (`LabLabsStore`), what this Mac knows of
//  each laptop (`LabLaptopSessions`) and the recordings, hands `LabLaptopsPage` its values and does what is pressed.
//  Also the sheets that need the model: asking for a laptop, cancelling, starting, and the paired laptops.
//
import AppKit
import SwiftUI

struct LabLaptopsView: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var model: LabModel
    @ObservedObject var labs: LabLabsStore
    @ObservedObject var laptops: LabLaptopSessions
    @ObservedObject var account: LabAccountStore
    @ObservedObject var cloud: LabCloud
    @ObservedObject var recordings: LabRecordingsStore

    var body: some View {
        // Bookings begin and end while the page is on show.
        VStack(spacing: 0) {
            if let ended = laptops.ended, ended.takes?.isEmpty == false {
                LabEndedCard(ended: ended, me: laptops.myEmail, openWebsite: { LabLaptopSessions.websiteLive.map { _ = NSWorkspace.shared.open($0) } },
                             openRecordings: actions.allRecordings, close: { laptops.dismissEnded() })
                    .padding(.horizontal, 20).padding(.top, 12)
                    // Asked again while something is still going up.
                    .task {
                        while !Task.isCancelled, laptops.ended?.takes?.contains(where: LabLiveRecordRules.moving) == true {
                            try? await Task.sleep(nanoseconds: 5_000_000_000)
                            await laptops.refreshEnded()
                        }
                    }
            }
            TimelineView(.periodic(from: .now, by: 20)) { time in
                LabLaptopsPage(values: values(date: time.date), actions: actions)
            }
        }
        .task {
            while !Task.isCancelled {
                await laptops.refresh()
                await labs.refresh()
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
        .task(id: "\(account.signedIn) \(account.userID ?? "")") {
            await recordings.load()
        }
    }

    private static let join = "join:"

    // MARK: Values

    private func values(date: Date) -> LabLaptopsValues {
        let now = LabLaptopsRules.milliseconds(date)
        let org = labs.current
        let all = labs.orgs
        let running = laptops.rows.filter { $0.lab != nil && $0.phase != .idle }
        let screen = LabLaptopsRules.screen(signedIn: labs.signedIn, loaded: labs.loaded, failure: labs.failure, org: org,
                                            all: all, sessionRunning: !running.isEmpty)
        var v = LabLaptopsValues(screen: screen)
        v.now = now
        v.date = LabAdminRules.longDay(now)
        v.labName = org?.name ?? ""
        v.laptops = org?.laptops ?? []
        v.offers = labs.offers
        v.signingIn = account.starting || account.linking != nil
        v.signInProblem = account.problem
        v.notice = model.notice
        let books = all.filter { !$0.role.isAdmin }, runs = all.filter(\.role.isAdmin), several = all.count > 1
        v.cards = books.flatMap { lab in
            LabLaptopsRules.todayCards(LabLaptopsRules.spans(labs.mineByLab[lab.place] ?? []), laptops: lab.laptops, rows: laptops.rows, now: now).map { card in
                var card = card
                card.place = lab.place
                if several { card.line = "\(lab.name). \(card.line)" }
                return card
            }
        }
        let booksSpans = LabLaptopsRules.spans(books.flatMap { labs.mineByLab[$0.place] ?? [] })
        v.nothing = LabLaptopsRules.nothingLine(booksSpans, now: now)
        v.showLead = v.cards.isEmpty && !books.isEmpty && books.allSatisfy { labs.mineByLab[$0.place] != nil }
        v.askable = books.filter { !$0.laptops.isEmpty }.map { LabNamedLab(id: $0.place, name: $0.name) }
        v.leaves = all.filter { $0.role == .host || $0.role == .admin }.map { LabNamedLab(id: $0.place, name: $0.name) }
        v.bookings = LabLaptopsRules.myBookings(labs.mine).filter { !$0.held }.map { b in var b = b; b.place = org?.place ?? ""; return b }
        let shown = Set(v.cards.map(\.booking))
        v.lists = all.compactMap { lab in
            let title = several ? "My bookings in \(lab.name)" : "My bookings"
            guard let mine = labs.mineByLab[lab.place] else { return LabBookingsSection(id: lab.place, title: title, bookings: nil) }
            let lines = LabLaptopsRules.bookingLines(mine, shown: shown, place: lab.place)
            return lines.isEmpty ? nil : LabBookingsSection(id: lab.place, title: title, bookings: lines)
        }
        if let first = running.first {
            let host = laptops.snapshot?.host.name ?? ""
            let line = [first.lab?.lab ?? "", host.isEmpty ? "" : "hosted by \(host)", running.map(\.name).joined(separator: ", ")].filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")
            v.running = [LabTodayRow(id: first.id, name: model.liveName, line: line)]
        }
        // Sessions I am crew of and not in: join from here.
        v.running += laptops.others.filter { $0.session != laptops.sessionID }.map { s in
            LabTodayRow(id: Self.join + s.session, name: s.name,
                        line: [s.lab, "hosted by \(s.host)", s.laptops.joined(separator: ", ")].filter { !$0.isEmpty }.joined(separator: " \u{00B7} "))
        }
        v.booked = runs.map { lab in
            let names = Dictionary(lab.laptops.map { ($0.laptop, $0.name) }, uniquingKeysWith: { a, _ in a })
            let rows = labs.weekByLab[lab.place].map { week in
                LabLaptopsRules.bookedToday(week, now: now).map { booking in
                    LabTodayRow(id: booking.booking, name: booking.who,
                                line: "\(names[booking.laptop] ?? "Laptop"), \(LabLaptopsRules.clock(booking.starts)) to \(LabLaptopsRules.until(booking.ends))")
                }
            }
            return LabBookedSection(id: lab.place, title: runs.count > 1 ? "Booked today in \(lab.name)" : "Booked today", rows: rows)
        }
        v.recordings = model.recordingRows().filter(\.mine).sorted { $0.started > $1.started }.prefix(3)
            .map { model.recordingCard($0, now: date) }
        return v
    }

    // MARK: Actions

    private var actions: LabLaptopsActions {
        var a = LabLaptopsActions()
        a.signIn = { account.signIn() }
        a.ask = { model.sheet = .book($0) }
        a.askIn = { place in
            labs.select(place)
            model.sheet = .book(nil)
        }
        a.start = { card in
            labs.select(card.place)
            if let machine = card.machine { model.start(first: machine, open: openWindow) }
        }
        a.openMachine = { id in
            guard id.hasPrefix(Self.join) else { return openWindow.machine(id, model: model) }
            Task {
                await laptops.join(String(id.dropFirst(Self.join.count)))
                if let first = laptops.snapshot?.laptops.first.flatMap({ laptops.rowID($0.laptop) }) { openWindow.machine(first, model: model) }
                else { model.notice = laptops.refused ?? "No laptop of that session is connected now." }
            }
        }
        a.lookAgain = { model.hub.lookAgain() }
        a.openSystemSettings = LabSystemSettings.openLocalNetwork
        a.cancelCard = { card in
            labs.select(card.place)
            model.sheet = .cancelBooking(request: card.request, booking: card.booking, what: "\(card.name), \(card.line)")
        }
        a.cancelBooking = { line in
            labs.select(line.place)
            if let booking = line.booking {
                model.sheet = .cancelBooking(request: line.request, booking: booking, what: "\(line.names), \(line.when)")
            } else {
                model.sheet = .cancelRequest(line)
            }
        }
        a.openLaptops = { place in labs.select(place); model.adminGoTo = .laptops; model.tab = .admin }
        a.openRecording = { id in
            model.tab = .recordings
            model.recordingRows().first { $0.id == id }.map(model.open)
        }
        a.allRecordings = { model.openSession = nil; model.openCloud = nil; model.tab = .recordings }
        a.appearRecording = { id in
            let row = model.recordingRows().first { $0.id == id }
            if let copy = row?.cloud, row?.local == nil { Task { await recordings.loadPicture(copy) } }
        }
        a.leave = { place in labs.select(place); model.sheet = .leaveLab }
        a.retry = { Task { await laptops.refresh(); await labs.refresh() } }
        a.accept = { place in model.labWrite { try await labs.accept(place) } }
        a.refuse = { place in model.sheet = .refuse(place) }
        a.dismissNotice = { model.notice = nil }
        a.hoverNotice = { model.hoverNotice($0) }
        return a
    }
}

extension LabModel {
    /// A write to the lab whose failure is said at the top of Today.
    func labWrite(_ work: @escaping () async throws -> Void) {
        Task {
            do { try await work() } catch { notice = (error as? LabLabsError)?.errorDescription ?? "That did not work. Try again." }
        }
    }

    /// Start, from Today or Admin's Laptops: back into a session that is running, else the start step with `first` chosen.
    func start(first: String, open: OpenWindowAction) {
        if let running = laptops.rows.first(where: { $0.lab != nil && $0.phase != .idle }) { return open.machine(running.id, model: self) }
        sheet = .start(startable(first: first))
    }

    /// The laptops I may use now, as the start step lists them.
    func startable(first: String? = nil) -> [LabStartLaptop] {
        let now = LabLaptopsRules.milliseconds(Date())
        var ids = LabLaptopsRules.startable(labs.current, spans: labs.spans, now: now)
        // An admin may press a laptop the list of labs does not mark yet.
        if let first, let lab = laptops.rows.first(where: { $0.id == first })?.lab?.laptop, !ids.contains(lab) { ids.append(lab) }
        var rows = ids.compactMap { id in laptops.rows.first { $0.lab?.laptop == id } }
        // The one pressed is the one chosen.
        if let first, let i = rows.firstIndex(where: { $0.id == first }) { rows.insert(rows.remove(at: i), at: 0) }
        return rows.map { row in
            var why: String?
            let lab = labs.current?.laptops.first { $0.laptop == row.lab?.laptop }
            let needs = LabPlatformCopy.needs(missing: lab?.missing)
            if lab?.asleep == true {
                why = "Asleep"
            } else if !needs.isEmpty {
                why = needs
            } else if !row.paired, !row.canStart {
                why = row.problem.map(LabLaptopsRules.words) ?? (row.nearby ? "It is not ready yet." : LabLaptopsRules.words(.notOnThisNetwork))
            }
            let disk = row.lab?.freeBytes.flatMap { $0 <= LabWords.lowDiskFrom ? LabWords.left($0) : nil }
            let waiting = LabWords.waitingUpload(row.lab?.waiting)
            let line = [row.lab?.kind ?? "", disk ?? "", String(waiting.dropLast())].filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")
            return LabStartLaptop(id: row.id, name: row.name, line: line, why: why,
                                  note: row.lab.flatMap { takenLater($0.laptop, now: now) }, asked: row.id == first,
                                  tag: lab?.asleep == true ? "Asleep" : row.lab?.online == false ? "Not heard" : "Online")
        }
    }

    /// The laptops paired with this Mac by code that are not shown as the lab's.
    var pairedLaptops: [LabLaptopRow] { laptops.rows.filter { $0.paired && ($0.lab == nil || labs.current == nil) } }

    /// "Start session" on Admin's Laptops, by the lab's id of the laptop.
    func startLabLaptop(_ laptop: String, open: OpenWindowAction) {
        guard let row = laptops.rows.first(where: { $0.lab?.laptop == laptop }) else { return }
        if row.phase != .idle { return open.machine(row.id, model: self) }
        sheet = .start(startable(first: row.id))
    }

    /// Why Admin's "Start session" cannot be pressed: nil when it can.
    func startWhy(_ laptop: String) -> String? {
        guard let row = laptops.rows.first(where: { $0.lab?.laptop == laptop }) else { return "This Mac can\u{2019}t reach it yet." }
        switch row.problem {
        case .notOnThisNetwork?, .looking?, .localNetworkOff?: return row.paired ? nil : row.problem.map(LabLaptopsRules.words)
        default: return nil
        }
    }

    /// For an owner or admin: who has this laptop later today.
    func takenLater(_ laptop: String, now: Double = LabLaptopsRules.milliseconds(Date())) -> String? {
        guard labs.current?.role.isAdmin == true else { return nil }
        return LabLaptopsRules.takenLater(laptop, bookings: labs.weekBookings ?? [], me: labs.me?.email ?? "", now: now)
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
        LabBookingSheet(lab: org?.name ?? "", laptops: list.map { LabBookingLaptop(id: $0.laptop, name: $0.name, kind: LabLaptopsRules.bookingLine($0)) },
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
        case .cancelBooking(let request, let booking, let what):
            LabAskDialog(title: "Cancel this booking?", message: "\(what)", confirm: "Cancel booking",
                         destructive: true, cancel: done) {
                done()
                model.labWrite { try await labs.cancel(request: request, bookings: [booking]) }
            }
        case .cancelRequest(let booking):
            LabAskDialog(title: booking.held ? "Cancel this booking?" : "Cancel your request?",
                         message: "\(booking.names), \(booking.when). All of it is cancelled"
                            + (booking.held ? ", and somebody else can then book the time." : ". The admins will no longer see it."),
                         confirm: booking.held ? "Cancel booking" : "Cancel request", destructive: true, cancel: done) {
                done()
                model.labWrite { try await labs.cancel(request: booking.id, bookings: []) }
            }
        case .paired:
            LabPairedSheet(model: model, fleet: model.fleet, hub: model.hub, done: done)
        case .refuse(let place):
            LabAskDialog(title: "Refuse the invitation?", message: "You can be invited again.", confirm: "Refuse", destructive: true, cancel: done) {
                done()
                model.labWrite { try await labs.refuse(place) }
            }
        case .leaveLab:
            LabAskDialog(title: "Leave \(labs.current?.name ?? "the lab")?",
                         message: "Your bookings there are cancelled and you lose its laptops.", confirm: "Leave lab",
                         destructive: true, cancel: done) {
                done()
                if let place = labs.current?.place { model.labWrite { try await labs.leave(place) } }
            }
        case .start(let list):
            LabStartContainer(model: model, laptops: model.laptops, hub: model.hub, first: list.first?.id, done: done)
        }
    }
}

/// The laptops paired with this Mac by code: opened as before, woken, renamed and removed.
struct LabPairedSheet: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var model: LabModel
    @ObservedObject var fleet: LabControlRoomModel
    @ObservedObject var hub: LabDeviceHub
    let done: () -> Void
    @State private var renaming: LabTile?
    @State private var removing: LabTile?

    var body: some View {
        LabDialog(title: "Paired laptops", width: 560) {
            VStack(spacing: 8) {
                if model.pairedLaptops.isEmpty { Text("No paired laptops.").foregroundStyle(LabColor.muted) }
                ForEach(model.pairedLaptops.compactMap { fleet.tile($0.id) }) { tile in row(tile) }
            }
        } buttons: {
            Spacer()
            Button("Done", action: done).buttonStyle(.labPill(.main)).keyboardShortcut(.cancelAction)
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

    private func row(_ tile: LabTile) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Text(tile.label).font(.lab(.body, .semibold)).lineLimit(1).truncationMode(.middle).help(tile.label)
                Text(model.state(of: tile).word).font(.lab(.caption)).foregroundStyle(LabColor.muted)
            }
            Spacer(minLength: 8)
            if hub.canWake(tile.id) {
                Button("Wake") { model.actions.wake(tile.id) }.buttonStyle(.labPill(.white, .small))
                    .unavailable(because: tile.isConnected ? "It is awake." : model.actions.wakeBlockReason(tile.id))
            }
            Button("Rename\u{2026}") { renaming = tile }.buttonStyle(.labPill(.white, .small))
            Button { removing = tile } label: { Text("Remove\u{2026}").foregroundStyle(LabColor.red) }
                .buttonStyle(.labPill(.white, .small)).unavailable(because: tile.recorded ? "It is being recorded." : nil)
            Button("Open") { done(); openWindow.machine(tile.id, model: model) }.buttonStyle(.labPill(.main, .small))
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .labCard(corner: LabRadius.field)
    }
}

/// The start step, kept current: a laptop this Mac is still looking for can be picked once it is found.
struct LabStartContainer: View {
    @Environment(\.openWindow) private var openWindow
    let model: LabModel
    @ObservedObject var laptops: LabLaptopSessions
    @ObservedObject var hub: LabDeviceHub
    let first: String?
    let done: () -> Void

    var body: some View {
        let list = model.startable(first: first)
        LabStartSheet(laptops: list, needs: laptops.needs(rows: list.map(\.id)),
                      heading: [.owner, .admin].contains(model.labs.current?.role) ? "Laptops you can use now" : "Laptops booked now",
                      me: laptops.myEmail, start: { name, website, ids, crew in
            done()
            model.startSession(name: name, website: website, ids: ids, crew: crew)
            if let first = ids.first { openWindow.machine(first, model: model) }
        }, cancel: done, lookAgain: laptops.rows.contains { $0.problem == .notOnThisNetwork && list.map(\.id).contains($0.id) }
            ? { hub.lookAgain() } : nil)
    }
}
