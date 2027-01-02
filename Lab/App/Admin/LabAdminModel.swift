//
//  LabAdminModel.swift
//
//  What the Admin screens hold and do: one lab, what was read for each tab, the dialog that is up and the word at the
//  foot. Destructive things go through `ask`. A read that fails keeps what is already shown.
//

import Foundation

/// The lab Admin is shown for, and who is looking.
struct LabAdminLab: Equatable {
    var place: String
    var name: String
    /// "owner" or "admin".
    var role: LabRole
    var myEmail: String
    var isOwner: Bool { role == .owner }
}

/// What the shell is told.
struct LabAdminEvents {
    /// How many requests wait, for the number on the Admin tab.
    var requestCount: (Int) -> Void = { _ in }
    var renamed: (String) -> Void = { _ in }
    /// This account has just deleted or left the lab (said before `gone`).
    var left: (String) -> Void = { _ in }
    /// The lab was deleted or left, or this account is no longer one of its admins: show something else.
    var gone: () -> Void = {}
    /// "Start session" on a laptop, by the lab's id of it (LA13): the shell's start step, or back into mine.
    var start: (String) -> Void = { _ in }
    /// Why it cannot be pressed, as far as this Mac knows.
    var startWhy: (String) -> String? = { _ in nil }
    /// A fresh look for laptops this Mac has not found.
    var lookAgain: () -> Void = {}
    /// "Lin has it from 16:00".
    var takenLater: (String) -> String? = { _ in nil }
}

enum LabAdminTab: String, CaseIterable, Identifiable {
    case requests, calendar, laptops, people, history
    var id: String { rawValue }
    var title: String { LabAdminRules.cap(rawValue) }
    var symbol: String {
        switch self {
        case .requests: return "tray"
        case .calendar: return "calendar"
        case .laptops: return "laptopcomputer"
        case .people: return "person.2"
        case .history: return "clock.arrow.circlepath"
        }
    }
}

/// "Are you sure", and what to do on yes. `run` answers nil when done, else what to say in the dialog.
struct LabAdminQuestion: Identifiable {
    let id = UUID()
    var ask: LabAdminRules.Ask
    /// Remove laptop: its name, whose unsent recordings the dialog says first.
    var unsentOn: String? = nil
    var run: @MainActor () async -> String?
}

enum LabAdminSheet: Identifiable {
    case question(LabAdminQuestion)
    case changeDates(LabAdminRequest)
    case addLaptop
    case renameLaptop(id: String, name: String)
    case addAdmin
    case schedule
    case change(LabAdminBooking)
    case give(LabAdminBooking)
    case handOver
    case settings
    case deleteLab

    var id: String {
        switch self {
        case .question(let q): return "question \(q.id)"
        case .changeDates(let q): return "dates " + q.request
        case .addLaptop: return "addLaptop"
        case .renameLaptop(let id, _): return "rename " + id
        case .schedule: return "schedule"
        case .change(let b): return "change " + b.booking
        case .give(let b): return "give " + b.booking
        case .addAdmin: return "addAdmin"
        case .handOver: return "handOver"
        case .settings: return "settings"
        case .deleteLab: return "deleteLab"
        }
    }
}

struct LabAdminToast: Equatable {
    var words: String
    var bad = false
    var id = UUID()
}

/// Where a tab's read stands. What was read stays in the model.
enum LabAdminRead: Equatable {
    case loading
    case ready
    case failed(String)
}

@MainActor
final class LabAdminModel: ObservableObject {
    @Published private(set) var lab: LabAdminLab
    let client: LabLabsClient
    private var place: String { lab.place }
    let events: LabAdminEvents
    var now: () -> LabMs

    @Published var tab: LabAdminTab = .requests
    @Published var sheet: LabAdminSheet?
    @Published var toast: LabAdminToast?
    @Published private(set) var reads: [LabAdminTab: LabAdminRead] = [:]
    /// A press is on its way: the buttons wait.
    @Published private(set) var busy = false

    @Published private(set) var requests: [LabAdminRequest] = []
    @Published var chosenRequest: String?
    /// What the last answer to a request did, in words.
    @Published var notice = ""
    /// The week of the chosen request, for the small calendar.
    @Published private(set) var requestWeek: [LabAdminBooking] = []

    @Published private(set) var week: LabMs
    @Published private(set) var bookings: [LabAdminBooking] = []
    /// What was in the way of the last Schedule or Change, until its sheet is changed.
    @Published private(set) var taken: [LabAdminTaken] = []

    @Published private(set) var laptops: [LabAdminLaptopInfo] = []
    @Published private(set) var joining: [LabAdminJoining] = []
    @Published private(set) var newest = ""
    /// This week's bookings for the "Now" column; nil: could not be read.
    @Published private(set) var thisWeek: [LabAdminBooking]?
    /// The laptop whose own page is open.
    @Published var openLaptop: String?
    /// What the open Remove laptop or Delete lab dialog knows of recordings not yet uploaded.
    @Published private(set) var unsent = LabUnsent.known(0)
    /// How long the dialog's button waits for that answer.
    var unsentWait: TimeInterval = 3
    private var unsentAsk = 0
    @Published private(set) var laptopPage: LabAdminLaptopPageData?

    @Published private(set) var people: [LabPerson] = []

    @Published private(set) var history: [LabAdminHistoryItem] = []
    @Published private(set) var historyNext: LabMs?

    init(lab: LabAdminLab, client: LabLabsClient, events: LabAdminEvents = LabAdminEvents(),
         now: @escaping () -> LabMs = { LabAdminRules.ms(Date()) }) {
        self.lab = lab
        self.client = client
        self.events = events
        self.now = now
        self.week = LabAdminRules.weekStart(now())
    }

    /// The shell knows the lab by what `GET /api/labs` said; this account's address is asked for once.
    func identify() async {
        guard lab.myEmail.isEmpty, let all = try? await client.labs() else { return }
        lab.myEmail = all.me.email
    }

    func say(_ words: String, bad: Bool = false) { toast = LabAdminToast(words: words, bad: bad) }

    func read(_ tab: LabAdminTab) -> LabAdminRead { reads[tab] ?? .loading }

    private func failed(_ tab: LabAdminTab, _ failure: LabLabsError) {
        // Not an admin any more, or the lab is gone.
        if failure.status == 404 { events.gone() }
        if reads[tab] == .ready { say(failure.words("Couldn’t read this again."), bad: true) }
        else {
            reads[tab] = .failed(failure.status == 404 ? "This lab was deleted, or you are no longer one of its admins."
                                 : failure.words("Couldn’t read this."))
        }
    }

    func load(_ tab: LabAdminTab) async {
        switch tab {
        case .requests: await loadRequests()
        case .calendar: await loadCalendar()
        case .laptops: if let id = openLaptop { await loadLaptop(id) } else { await loadLaptops() }
        case .people: await loadPeople()
        case .history: await loadHistory()
        }
    }

    func retry(_ tab: LabAdminTab) async {
        reads[tab] = .loading
        await load(tab)
    }

    /// One press at a time.
    private func press(_ work: () async -> String?) async -> String? {
        guard !busy else { return nil }
        busy = true
        defer { busy = false }
        return await work()
    }

    // MARK: Requests

    var request: LabAdminRequest? { requests.first { $0.request == chosenRequest } ?? requests.first }

    func loadRequests() async {
        switch await client.adminRequests(place) {
        case .success(let r):
            requests = r.requests
            events.requestCount(requests.count)
            if !requests.contains(where: { $0.request == chosenRequest }) { chosenRequest = requests.first?.request }
            reads[.requests] = .ready
            await loadRequestWeek()
        case .failure(let f): failed(.requests, f)
        }
    }

    func choose(_ request: String) async {
        chosenRequest = request
        requestWeek = []
        await loadRequestWeek()
    }

    private func loadRequestWeek() async {
        guard let q = request, let first = q.rows.map(\.starts).min() else { requestWeek = []; return }
        let from = LabAdminRules.weekStart(first)
        if case .success(let c) = await client.calendar(place, from: from), request?.request == q.request { requestWeek = c.bookings }
    }

    private static let answered = "Someone else already answered this request, or it was cancelled."

    /// Answers nil when something was booked, else what to say.
    func approve(_ q: LabAdminRequest, laptops: [String]? = nil, days: [LabSlot]? = nil) async -> String? {
        await press {
            switch await client.approve(place, request: q.request, laptops: laptops, days: days) {
            case .success(let body):
                notice = LabAdminRules.approvalWords(q, body)
                await loadRequests()
                return body.held.isEmpty ? "Nothing was booked: that time is taken." : nil
            case .failure(let f):
                if f.status == 404 { notice = Self.answered; await loadRequests(); return nil }
                if f.code == "not_waiting" { return "\(q.who) can no longer use labs. Decline the request." }
                return f.words("Couldn’t approve.")
            }
        }
    }

    func askDecline(_ q: LabAdminRequest) {
        sheet = .question(LabAdminQuestion(ask: .init(title: "Decline this request?", words: "\(q.who) gets an email that says no.", yes: "Decline", destructive: true)) { [weak self] in
            guard let self else { return nil }
            switch await client.decline(place, request: q.request) {
            case .success(let r): notice = "Declined \(q.who)." + LabAdminRules.mailWords(r.mail)
            case .failure(let f):
                if f.status != 404 { return f.words("Couldn’t decline.") }
                notice = Self.answered
            }
            await loadRequests()
            return nil
        })
    }

    // MARK: Calendar

    func loadCalendar() async {
        let at = week
        async let c = client.calendar(place, from: at)
        async let l = client.adminLaptops(place)
        async let p = client.adminPeople(place)   // who is an admin; without it the rest still shows
        let (bookingsRead, laptopsRead, peopleRead) = await (c, l, p)
        guard at == week else { return }   // a later week was asked for meanwhile
        if case .success(let r) = peopleRead { people = r.people }
        switch (bookingsRead, laptopsRead) {
        case (.success(let c), .success(let l)):
            bookings = c.bookings; laptops = l.laptops
            reads[.calendar] = .ready
        case (.failure(let f), _), (_, .failure(let f)): failed(.calendar, f)
        }
    }

    func show(week: LabMs) async {
        guard week != self.week else { return }
        self.week = week
        bookings = []
        await loadCalendar()
    }

    /// The calendar, and People when a host's booking was changed from there.
    private func reloadBookings() async {
        await loadCalendar()
        if tab == .people { await loadPeople() }
    }

    func isMine(_ email: String) -> Bool { !lab.myEmail.isEmpty && email.lowercased() == lab.myEmail.lowercased() }

    func laptopName(_ id: String) -> String { laptops.first { $0.laptop == id }?.name ?? "a laptop" }

    func askCancel(_ b: LabAdminBooking) {
        let lap = laptopName(b.laptop)
        let words = LabAdminRules.cancelWords(b, laptop: lap, me: lab.myEmail)
        sheet = .question(LabAdminQuestion(ask: .init(title: "Cancel this booking?", words: words, yes: "Cancel booking", destructive: true)) { [weak self] in
            guard let self else { return nil }
            switch await client.cancelBooking(place, request: b.request, booking: b.booking) {
            case .success(let r): say("Booking cancelled." + LabAdminRules.mailWords(r.mail), bad: r.mail == "not_sent")
            case .failure(let f) where f.code == "running":
                // It started before the press reached the server.
                await reloadBookings()
                Task { @MainActor in
                    self.askFree(b.laptop, name: lap, who: b.who, title: "Free up \(lap) instead?",
                                 words: "That booking is running now, so it cannot be cancelled. Freeing up the laptop ends it now.")
                }
                return nil
            case .failure(let f):
                if f.status != 404 { return f.words("Couldn’t cancel it.") }
                say("That booking had already ended, or was declined or cancelled.")
            }
            await reloadBookings()
            return nil
        })
    }

    func askFree(_ laptop: String, name: String, who: String, title: String? = nil, words: String? = nil) {
        let ask = LabAdminRules.Ask(title: title ?? "Free up \(name)?",
                                    words: words ?? "\(who.isEmpty ? "The person using it" : who) loses the laptop now. A recording that is running is finished first.",
                                    yes: "Free up")
        sheet = .question(LabAdminQuestion(ask: ask) { [weak self] in
            guard let self else { return nil }
            switch await client.freeUp(place, laptop) {
            case .success(let r): say("\(name) is free." + LabAdminRules.mailWords(r.mail), bad: r.mail == "not_sent")
            case .failure(let f):
                if f.status == 409 { say("\(name) is already free.") }
                else if f.status == 404 { say("Someone removed \(name).") }
                else { return f.words("Couldn’t free it up.") }
            }
            await load(tab)
            return nil
        })
    }

    // MARK: Laptops

    func loadLaptops() async {
        async let l = client.adminLaptops(place)
        async let c = client.calendar(place, from: LabAdminRules.weekStart(now()))
        let (list, cal) = await (l, c)
        switch list {
        case .success(let r):
            laptops = r.laptops; joining = r.joining ?? []; newest = r.newest ?? ""
            if case .success(let c) = cal { thisWeek = c.bookings } else { thisWeek = nil }
            reads[.laptops] = .ready
        case .failure(let f): failed(.laptops, f)
        }
    }

    var updateCount: Int { newest.isEmpty ? 0 : LabAdminRules.updatable(laptops).count }

    func open(laptop: String?) async {
        openLaptop = laptop
        laptopPage = nil
        reads[.laptops] = .loading
        await load(.laptops)
    }

    func loadLaptop(_ id: String) async {
        let result = await client.adminLaptop(place, id)
        guard openLaptop == id else { return }
        switch result {
        case .success(let page): laptopPage = page; reads[.laptops] = .ready
        case .failure(let f):
            if f.status == 404 {
                laptopPage = nil
                reads[.laptops] = .failed("It was removed from \(lab.name), or the address is wrong.")
            } else { failed(.laptops, f) }
        }
    }

    /// Seconds until the laptop tab reads itself again; 0: not by itself.
    var pace: Double {
        if openLaptop != nil {
            guard let page = laptopPage else { return 0 }
            return LabAdminRules.pace((page.requests ?? []).map { ($0.state, page.laptop.online) }, joining: false)
        }
        return LabAdminRules.pace(laptops.flatMap { p in (p.requests ?? []).map { ($0.state, p.online) } },
                                  joining: joining.contains { $0.state == "claimed" })
    }

    func askUpdateAll() {
        let due = LabAdminRules.updatable(laptops)
        guard !due.isEmpty else { return }
        let ask = LabAdminRules.Ask(title: "Update \(due.count) laptop\(due.count == 1 ? "" : "s")?",
                                    words: LabAdminRules.updateAllWords(due), yes: "Update all")
        sheet = .question(LabAdminQuestion(ask: ask) { [weak self] in
            guard let self else { return nil }
            switch await client.updateAll(place) {
            case .success(let r):
                let n = r.asked.count
                say(n > 0 ? "Asked \(n) laptop\(n == 1 ? "" : "s") to update." : "No laptop could be asked. Open one to see why.", bad: n == 0)
            case .failure(let f): return f.words("Couldn’t ask for the updates.")
            }
            await loadLaptops()
            return nil
        })
    }

    private func sendCare(_ verb: String, laptop: String, name: String) async -> String? {
        let result = await client.care(place, laptop, verb: verb)
        await loadLaptop(laptop)
        switch result {
        case .success:
            // A wake says on the page how it goes.
            if verb != "wake" { say(verb == "screen_on" ? "Asked \(name) to turn its screen on." : "Asked \(name) for \(LabAdminRules.verb(verb).a).") }
            return nil
        case .failure(let f): return f.status == 404 ? "This laptop was removed." : f.words("Couldn’t ask the laptop.")
        }
    }

    /// Reset, restart and Restart agent ask first; the others are sent at once.
    func care(_ verb: String, laptop: String, name: String) async {
        if let ask = LabAdminRules.ask(verb, laptop: name) {
            sheet = .question(LabAdminQuestion(ask: ask) { [weak self] in await self?.sendCare(verb, laptop: laptop, name: name) })
        } else if let said = await press({ await sendCare(verb, laptop: laptop, name: name) }) {
            say(said, bad: true)
        }
    }

    func cancelCare(_ id: String, laptop: String) async {
        _ = await press {
            switch await client.cancelCare(place, laptop, id: id) {
            case .success: say("Cancelled.")
            case .failure(let f): say(f.words("It is not waiting any more."), bad: true)
            }
            await loadLaptop(laptop)
            return nil
        }
    }

    func setStayOnline(_ on: Bool, laptop: String) async {
        _ = await press {
            if case .failure(let f) = await client.stayOnline(place, laptop, on) { say(f.words("That cannot be saved."), bad: true) }
            await loadLaptop(laptop)
            return nil
        }
    }

    func rename(laptop: String, to name: String) async -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return "Give the laptop a name." }
        switch await client.renameLaptop(place, laptop, to: name) {
        case .failure(let f) where f.status != 404: return f.words("Couldn’t rename.")
        default: await load(.laptops); return nil
        }
    }

    func askRemoveLaptop(_ id: String, name: String) {
        let ask = LabAdminRules.Ask(title: "Remove \(name) from the lab?",
                                    words: "It leaves \(lab.name) and its bookings are cancelled. To use it again you add it with a new code.",
                                    yes: "Remove", destructive: true)
        checkUnsent { [client, place] in try? await client.unsent(place, laptop: id) }
        sheet = .question(LabAdminQuestion(ask: ask, unsentOn: name) { [weak self] in
            guard let self else { return nil }
            if case .failure(let f) = await client.removeLaptop(place, id), f.status != 404 { return f.words("Couldn’t remove it.") }
            await open(laptop: nil)
            return nil
        })
    }

    // MARK: People

    func loadPeople() async {
        async let p = client.adminPeople(place)
        async let l = client.adminLaptops(place)
        let (peopleRead, laptopsRead) = await (p, l)
        switch peopleRead {
        case .success(let r):
            people = r.people
            if case .success(let l) = laptopsRead { laptops = l.laptops }
            reads[.people] = .ready
        case .failure(let f): failed(.people, f)
        }
    }

    var laptopNames: [String: String] { Dictionary(laptops.map { ($0.laptop, $0.name) }, uniquingKeysWith: { a, _ in a }) }

    /// Only admins are added (LA9).
    func addAdmin(email: String) async -> String? {
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard LabAdminRules.isEmail(email) else { return "Type one email address." }
        return await press {
            do {
                let r = try await client.addPerson(place, .init(email: email))
                let who = LabAdminRules.person(r.person.name, r.person.email)
                say("\(who) is asked to be an admin." + LabAdminRules.mailWords(r.mail), bad: r.mail == "not_sent")
                await loadPeople()
                return nil
            } catch let f as LabLabsError {
                return f.code == "already" ? "\(email) is already an admin, or has been asked." : f.words("Couldn’t add them.")
            } catch {
                return "Couldn’t add them."
            }
        }
    }

    /// One change to one person. nil: done, or the person is gone.
    private func change(_ p: LabPerson, role: String, done: String) async -> String? {
        switch await client.changePerson(place, email: p.email, role: role) {
        case .success(let r): say(done + LabAdminRules.mailWords(r.mail), bad: r.mail == "not_sent")
        case .failure(let f):
            if f.status == 404 { say("\(p.who) is no longer in the lab.") }
            else if f.code == "not_admin" { return "\(p.who) is not an admin any more." }
            else { return f.words("Couldn’t change that.") }
        }
        await loadPeople()
        return nil
    }

    func takeBackOffer(_ p: LabPerson) async {
        if let said = await press({ await change(p, role: p.role == .admin ? "admin" : "host", done: "The offer was taken back.") }) { say(said, bad: true) }
    }

    func offerOwnership(_ p: LabPerson) async -> String? {
        await press { await change(p, role: "owner", done: "\(p.who) was asked.") }
    }

    func askRemoveAdmin(_ p: LabPerson) {
        sheet = .question(LabAdminQuestion(ask: .init(title: "Remove \(p.who) as admin?", words: "They can no longer manage the lab. Bookings they hold stay.", yes: "Remove as admin", destructive: true)) { [weak self] in
            await self?.change(p, role: "host", done: "\(p.who) is no longer an admin.")
        })
    }

    func askRemove(_ p: LabPerson) {
        let ask = LabAdminRules.Ask(title: "Remove this person?",
                                    words: "\(p.who) loses access at once, also in a running session. Their bookings are cancelled.",
                                    yes: "Remove", destructive: true)
        sheet = .question(LabAdminQuestion(ask: ask) { [weak self] in
            guard let self else { return nil }
            switch await client.removePerson(place, email: p.email) {
            case .success: say("\(p.who) was removed.")
            case .failure(let f):
                if f.status != 404 { return f.words("Couldn’t remove them.") }
                say("Someone already removed them.")
            }
            await loadPeople()
            return nil
        })
    }

    // MARK: History

    func loadHistory() async {
        async let h = client.history(place)
        async let p = client.adminPeople(place)
        let (historyRead, peopleRead) = await (h, p)
        switch historyRead {
        case .success(let page):
            history = page.items; historyNext = page.next
            if case .success(let r) = peopleRead { people = r.people }
            reads[.history] = .ready
        case .failure(let f): failed(.history, f)
        }
    }

    func older() async {
        guard let before = historyNext else { return }
        _ = await press {
            switch await client.history(place, before: before) {
            case .success(let page): history += page.items; historyNext = page.next
            case .failure(let f): say(f.words("Couldn’t read more."), bad: true)
            }
            return nil
        }
    }

    /// The name somebody is known by here, else their email.
    func name(of email: String) -> String {
        LabAdminRules.person(people.first { $0.email.lowercased() == email.lowercased() }?.name, email)
    }

    // MARK: The lab

    func renameLab(_ name: String) async -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return "Give the lab a name." }
        return await press {
            do {
                let r = try await client.rename(place, to: name)
                lab.name = r.name
                events.renamed(r.name)
                say("Renamed.")
                return nil
            } catch {
                return (error as? LabLabsError)?.words("Couldn’t rename.") ?? "Couldn’t rename."
            }
        }
    }

    func askDeleteLab() {
        checkUnsent { [client, place] in try? await client.unsent(place) }
        sheet = .deleteLab
    }

    /// Asked once, as the dialog opens. A late answer still counts.
    private func checkUnsent(_ read: @escaping @Sendable () async -> Int?) {
        unsentAsk += 1
        let ask = unsentAsk
        unsent = .checking
        Task {
            let count = await read()
            if ask == unsentAsk { unsent = count.map(LabUnsent.known) ?? .unknown }
        }
        Task {
            try? await Task.sleep(nanoseconds: UInt64(unsentWait * 1_000_000_000))
            if ask == unsentAsk, unsent == .checking { unsent = .unknown }
        }
    }

    /// A question's words, with what is still to upload first.
    func words(of question: LabAdminQuestion) -> String {
        [question.unsentOn.flatMap { LabAdminRules.unsentWords(unsent, laptop: $0) }, question.ask.words]
            .compactMap { $0 }.joined(separator: "\n\n")
    }

    var deleteLabWords: String {
        let first = LabAdminRules.unsentWords(unsent, laptop: nil)
        var some = false
        if case .known(let n) = unsent { some = n > 0 }
        return [first, "Its laptops are unlinked and its bookings cancelled. \(some ? "Uploaded recordings" : "Recordings") stay with their hosts. "
                + "Type \(lab.name) to delete it."].compactMap { $0 }.joined(separator: "\n\n")
    }

    func deleteLab(typed: String) async -> String? {
        if typed != lab.name { return "That is not the lab’s name." }
        return await press {
            do {
                try await client.delete(place, name: typed)
            } catch let f as LabLabsError {
                if f.status == 409 { return "The lab’s name changed. Close this, and type the new name." }
                if f.status != 404 { return f.words("Couldn’t delete the lab.") }
            } catch {
                return "Couldn’t delete the lab."
            }
            sheet = nil
            events.left(place)
            events.gone()
            return nil
        }
    }

    /// An admin leaving. The owner hands over first.
    func askLeave() {
        guard !lab.isOwner else { return }
        let ask = LabAdminRules.Ask(title: "Leave \(lab.name)?", words: "Your bookings there are cancelled. To come back you have to ask again.",
                                    yes: "Leave", destructive: true)
        sheet = .question(LabAdminQuestion(ask: ask) { [weak self] in
            guard let self else { return nil }
            do {
                try await client.leave(place)
            } catch let f as LabLabsError {
                if f.status != 404 { return f.words("Couldn’t leave.") }
            } catch {
                return "Couldn’t leave."
            }
            events.left(place)
            events.gone()
            return nil
        })
    }

    // MARK: Schedule and give (LA8)

    func clearTaken() { if !taken.isEmpty { taken = [] } }

    /// nil: booked.
    func schedule(email: String, laptops chosen: [String], days: [LabSlot], about: String) async -> String? {
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard LabAdminRules.isEmail(email) else { return "Type one email address." }
        if let problem = laptopsProblem(chosen) { return problem }
        clearTaken()
        return await press {
            let answer = await client.schedule(place, email: email, laptops: chosen, days: days, about: about.trimmingCharacters(in: .whitespacesAndNewlines))
            return await booked(answer, days: days, done: "Scheduled", else: "Couldn’t schedule it.")
        }
    }

    /// nil: changed, or there is no booking left to change.
    func change(_ b: LabAdminBooking, laptops chosen: [String], days: [LabSlot], about: String) async -> String? {
        if let problem = laptopsProblem(chosen) { return problem }
        clearTaken()
        return await press {
            let answer = await client.change(place, request: b.request, laptops: chosen, days: days, about: about.trimmingCharacters(in: .whitespacesAndNewlines))
            if case .failure(let f) = answer {
                if f.error.status == 404 { await bookingGone(); return nil }
                if f.error.code == "changed" || f.error.code == "running" { await loadCalendar() }
            }
            return await booked(answer, days: days, done: "Changed", else: "Couldn’t change it.")
        }
    }

    private func laptopsProblem(_ chosen: [String]) -> String? {
        chosen.isEmpty ? "Choose at least one laptop." : chosen.count > 20 ? "Choose 20 laptops at most." : nil
    }

    private func booked(_ answer: Result<LabAdminScheduled, LabAdminBookFailure>, days: [LabSlot], done: String, else fallback: String) async -> String? {
        switch answer {
        case .success(let r):
            let told = r.mail == "sent" ? " \(LabAdminRules.person(r.name, r.email)) gets an email." : LabAdminRules.mailWords(r.mail)
            say(done + "." + told, bad: r.mail == "not_sent")
            // The week the booking starts in, when it is not the one on screen.
            if let first = days.map(\.starts).min(), LabAdminRules.weekStart(first) != week { await show(week: LabAdminRules.weekStart(first)) }
            else { await loadCalendar() }
            if tab == .people { await loadPeople() }
            return nil
        case .failure(let f):
            guard f.error.code == "taken" else { return f.error.words(fallback) }
            taken = f.taken
            return LabAdminRules.scheduleTaken(f.taken, done: done.lowercased(), nameOf: laptopName)
        }
    }

    private func bookingGone() async {
        say("That booking had already ended, or was cancelled or given on.", bad: true)
        await reloadBookings()
    }

    func give(_ b: LabAdminBooking, to email: String) async -> String? {
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard LabAdminRules.isEmail(email) else { return "Type one email address." }
        return await press {
            switch await client.give(place, request: b.request, to: email) {
            case .success(let r):
                let to = LabAdminRules.person(r.name, r.email)
                let told = [isMine(b.email) ? "" : b.who, isMine(r.email) ? "" : to].filter { !$0.isEmpty }
                let mailed = r.mail != "sent" ? LabAdminRules.mailWords(r.mail)
                    : told.isEmpty ? "" : " \(LabAdminRules.list(told)) \(told.count == 1 ? "gets" : "get") an email."
                say("Given to \(to)." + mailed, bad: r.mail == "not_sent")
                await reloadBookings()
                return nil
            case .failure(let f):
                if f.status == 404 {
                    await bookingGone()
                    return nil
                }
                if f.code == "changed" || f.code == "running" { await reloadBookings() }
                return f.words("Couldn’t give it.")
            }
        }
    }
}
