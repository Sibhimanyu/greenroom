//
//  LabAdminSheets.swift
//
//  Admin's dialogs: the question before something is taken away, changing an asked time, Schedule and Give, people,
//  a laptop's name, and the lab's settings.
//
import SwiftUI

struct LabAdminSheetView: View {
    @ObservedObject var model: LabAdminModel
    let sheet: LabAdminSheet

    var body: some View {
        Group {
            switch sheet {
            case .question(let q): LabAdminQuestionSheet(model: model, question: q)
            case .changeDates(let q): LabAdminChangeDatesSheet(model: model, request: q)
            case .addLaptop: LabAdminAddLaptopSheet(model: model)
            case .renameLaptop(let id, let name):
                LabAdminNameSheet(model: model, title: "Rename laptop", label: "Laptop name", value: name, yes: "Rename") {
                    await model.rename(laptop: id, to: $0)
                }
            case .schedule: LabAdminScheduleSheet(model: model)
            case .change(let booking): LabAdminScheduleSheet(model: model, booking: booking)
            case .give(let booking): LabAdminGiveSheet(model: model, booking: booking)
            case .addPerson: LabAdminAddPersonSheet(model: model)
            case .changeAccess(let p): LabAdminAccessSheet(model: model, person: p)
            case .handOver: LabAdminHandOverSheet(model: model)
            case .settings: LabAdminSettingsSheet(model: model)
            case .deleteLab:
                LabAdminNameSheet(model: model, title: "Delete \(model.lab.name)?", label: "Type the lab’s name to delete it", value: "", yes: "Delete lab",
                                  message: model.deleteLabWords,
                                  destructive: true, waiting: model.unsent == .checking) { await model.deleteLab(typed: $0) }
            }
        }
        .labBase()
    }
}

private struct LabAdminSaid: View {
    let words: String

    var body: some View {
        if !words.isEmpty {
            Text(words).font(.lab(.small, .semibold)).foregroundStyle(LabColor.amber).fixedSize(horizontal: false, vertical: true)
                .onAppear { LabAnnounce.post(words) }
                .id(words)
        }
    }
}

private struct LabAdminField: View {
    let label: String
    var hint = ""
    @Binding var text: String
    var focus = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            (Text(label).font(.lab(.small, .semibold)) + Text(hint.isEmpty ? "" : " " + hint).font(.lab(.small)).foregroundStyle(LabColor.muted))
            TextField("", text: $text).textFieldStyle(.lab(height: 44)).focused($focused).accessibilityLabel(label)
        }
        .onAppear { if focus { focused = true } }
    }
}

/// Cancel and one action that may take a moment and may come back with words.
private struct LabAdminButtons: View {
    let model: LabAdminModel
    let yes: String
    var destructive = false
    /// The dialog is still reading something it says before the button.
    var waiting = false
    let run: () async -> String?
    @Binding var said: String
    @State private var working = false

    var body: some View {
        Spacer()
        Button("Cancel") { model.sheet = nil }.buttonStyle(.labPill()).keyboardShortcut(.cancelAction)
        Button(yes) {
            working = true
            let before = model.sheet?.id
            Task {
                let answer = await run()
                working = false
                if let answer { said = answer }
                // The action may have put another dialog up.
                else if model.sheet?.id == before { model.sheet = nil }
            }
        }
        .buttonStyle(.labPill(destructive ? .stop : .main))
        .disabled(working || waiting)
    }
}

struct LabAdminQuestionSheet: View {
    @ObservedObject var model: LabAdminModel
    let question: LabAdminQuestion
    @State private var said = ""

    var body: some View {
        LabDialog(title: question.ask.title, message: model.words(of: question)) {
            LabAdminSaid(words: said)
        } buttons: {
            LabAdminButtons(model: model, yes: question.ask.yes, destructive: question.ask.destructive,
                            waiting: question.unsentOn != nil && model.unsent == .checking, run: question.run, said: $said)
        }
    }
}

struct LabAdminNameSheet: View {
    let model: LabAdminModel
    let title: String
    let label: String
    @State var value: String
    let yes: String
    var message: String? = nil
    var destructive = false
    var waiting = false
    let run: (String) async -> String?
    @State private var said = ""

    var body: some View {
        LabDialog(title: title, message: message) {
            LabAdminField(label: label, text: $value, focus: true)
            LabAdminSaid(words: said)
        } buttons: {
            LabAdminButtons(model: model, yes: yes, destructive: destructive, waiting: waiting, run: { await run(value) }, said: $said)
        }
    }
}

struct LabAdminChangeDatesSheet: View {
    let model: LabAdminModel
    let request: LabAdminRequest
    @State private var chosen: Set<String>
    @State private var from: LabMs
    @State private var to: LabMs
    @State private var start: Int
    @State private var end: Int
    @State private var noEndDate = false
    @State private var said = ""

    init(model: LabAdminModel, request: LabAdminRequest) {
        self.model = model
        self.request = request
        let starts = request.rows.map(\.starts)
        let first = request.rows.first
        _chosen = State(initialValue: Set(request.rows.map(\.laptop)))
        _from = State(initialValue: LabAdminRules.dayStart(starts.min() ?? model.now()))
        _to = State(initialValue: LabAdminRules.dayStart(starts.max() ?? model.now()))
        _start = State(initialValue: first.map { LabAdminRules.minutes($0.starts) } ?? 9 * 60)
        _end = State(initialValue: first.map { LabAdminRules.minutes($0.ends) } ?? 17 * 60)
    }

    var body: some View {
        let laptops = LabAdminRules.unique(request.rows.map(\.laptop))
        LabDialog(title: "Change dates", message: "\(request.who) gets an email with the new dates.", width: 600) {
            if laptops.count > 1 {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Laptops").font(.lab(.small, .semibold))
                    LabAdminFlow(spacing: 8) {
                        ForEach(laptops, id: \.self) { id in
                            LabAdminChip(title: request.rows.first { $0.laptop == id }?.laptopName ?? "Laptop", on: binding(id))
                        }
                    }
                }
            }
            HStack(alignment: .top, spacing: 10) {
                LabAdminDateField(label: "From", day: $from)
                LabAdminDateField(label: "To", day: $to)
                LabAdminHoursField(start: $start, end: $end)
            }
            .onChange(of: from) { _, new in if to < new { to = new } }
            Toggle("No end date", isOn: $noEndDate).toggleStyle(.labSwitch)
            LabAdminSaid(words: said)
        } buttons: {
            LabAdminButtons(model: model, yes: "Approve these dates", run: approve, said: $said)
        }
    }

    private func binding(_ id: String) -> Binding<Bool> {
        Binding(get: { chosen.contains(id) }, set: { if $0 { chosen.insert(id) } else { chosen.remove(id) } })
    }

    private func approve() async -> String? {
        let ids = LabAdminRules.unique(request.rows.map(\.laptop)).filter { chosen.contains($0) }
        if ids.isEmpty { return "Choose at least one laptop." }
        switch LabAdminRules.days(from: from, to: to, startMinute: start, endMinute: end, now: model.now()) {
        case .failure(let problem): return problem.words
        case .success(let days): return await model.approve(request, laptops: ids, days: days, noEndDate: noEndDate)
        }
    }
}

/// Schedule for somebody, or with `booking` (a row of it) change its time or laptops: the same sheet, the person fixed
/// and the present values filled in.
struct LabAdminScheduleSheet: View {
    @ObservedObject var model: LabAdminModel
    private let booking: LabAdminBooking?
    @State private var email: String
    @State private var chosen: Set<String>
    @State private var from: LabMs
    @State private var to: LabMs
    @State private var start: Int
    @State private var end: Int
    @State private var about: String
    @State private var said = ""
    /// Dates and hours nobody touched stay as they are, also days left out between two others and hours that differ.
    @State private var touched = false

    init(model: LabAdminModel, booking: LabAdminBooking? = nil, email: String = "", chosen: Set<String> = [], from: LabMs? = nil,
         to: LabMs? = nil, hours: (Int, Int) = (10 * 60, 13 * 60), about: String = "") {
        self.model = model
        self.booking = booking
        let tomorrow = LabAdminRules.addDays(LabAdminRules.dayStart(model.now()), 1)
        let was = booking?.whole?.days.sorted { $0.starts < $1.starts } ?? []
        let first = was.first.map { LabAdminRules.dayStart($0.starts) } ?? from ?? max(tomorrow, model.week)
        var times = hours
        if let slot = was.first {
            let end = LabAdminRules.minutes(slot.ends)
            times = (LabAdminRules.minutes(slot.starts), end == 0 ? 24 * 60 : end)
        }
        _email = State(initialValue: booking?.email ?? email)
        _chosen = State(initialValue: booking?.whole.map { Set($0.laptops) } ?? chosen)
        _from = State(initialValue: first)
        _to = State(initialValue: was.last.map { LabAdminRules.dayStart($0.starts) } ?? to ?? first)
        _start = State(initialValue: times.0)
        _end = State(initialValue: times.1)
        _about = State(initialValue: booking?.about ?? about)
    }

    private var was: [LabSlot] { booking?.whole?.days ?? [] }

    var body: some View {
        LabDialog(title: booking == nil ? "Schedule for somebody" : "Change time or laptop", width: 640) {
            if let booking { person(booking) } else { LabAdminField(label: "Who", text: $email, focus: true) }
            VStack(alignment: .leading, spacing: 6) {
                Text("Laptops").font(.lab(.small, .semibold))
                LabAdminFlow(spacing: 8) {
                    ForEach(model.laptops) { lap in LabAdminChip(title: lap.name, note: takenWords(lap.laptop), on: binding(lap.laptop)) }
                }
            }
            HStack(alignment: .top, spacing: 10) {
                LabAdminDateField(label: "From", day: $from)
                LabAdminDateField(label: "To", day: $to)
                LabAdminHoursField(start: $start, end: $end)
            }
            .onChange(of: from) { _, new in
                if to < new { to = new }
                timed()
            }
            .onChange(of: to) { timed() }
            .onChange(of: start) { timed() }
            .onChange(of: end) { timed() }
            if !was.isEmpty && LabAdminRules.uneven(was) {
                Text("Now: \(LabAdminRules.dateRange(was.map(\.starts))), \(LabAdminRules.hoursLabel(was)). If you change a date or the hours, every day from From to To gets the same hours.")
                    .font(.lab(.small)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
            }
            LabAdminField(label: "What for", hint: "(if you like)", text: $about)
            if booking == nil { Text("It is booked at once, and they get an email.").font(.lab(.small)).foregroundStyle(LabColor.muted) }
            LabAdminSaid(words: said)
        } buttons: {
            LabAdminButtons(model: model, yes: booking == nil ? "Schedule" : "Change", run: run, said: $said)
        }
        .onAppear { model.clearTaken() }
        .onChange(of: chosen) { clear() }
    }

    private func person(_ b: LabAdminBooking) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Who").font(.lab(.small, .semibold))
            HStack(spacing: 10) {
                LabAdminAvatar(name: b.name, email: b.email, size: 32)
                VStack(alignment: .leading, spacing: 0) {
                    Text(b.who).font(.lab(.small, .semibold))
                    if b.name?.isEmpty == false { Text(b.email).font(.lab(.caption)).foregroundStyle(LabColor.muted) }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// "Taken by Ravi" on a laptop that was in the way.
    private func takenWords(_ laptop: String) -> String {
        guard let t = model.taken.first(where: { $0.laptop == laptop }) else { return "" }
        return t.held.map { "Taken by \($0.who)" } ?? "Taken"
    }

    private func clear() {
        model.clearTaken()
        said = ""
    }

    private func timed() {
        touched = true
        clear()
    }

    private func binding(_ id: String) -> Binding<Bool> {
        Binding(get: { chosen.contains(id) }, set: { if $0 { chosen.insert(id) } else { chosen.remove(id) } })
    }

    private func run() async -> String? {
        let laptops = model.laptops.map(\.laptop).filter { chosen.contains($0) }
        var days = was
        if booking == nil || touched {
            switch LabAdminRules.days(from: from, to: to, startMinute: start, endMinute: end, now: model.now()) {
            case .failure(let problem): return problem.words
            case .success(let list): days = list
            }
        }
        if let booking { return await model.change(booking, laptops: laptops, days: days, about: about) }
        return await model.schedule(email: email, laptops: laptops, days: days, about: about)
    }
}

struct LabAdminGiveSheet: View {
    let model: LabAdminModel
    let booking: LabAdminBooking
    @State private var email = ""
    @State private var said = ""

    /// All that moves: "Lab-01 and Lab-02, Mon 4 to Tue 5 Jan, 10:00 to 13:00. Booked for Ravi now."
    private var what: String {
        guard let whole = booking.whole else { return "Booked for \(booking.who) now." }
        let names = LabAdminRules.list(whole.laptops.map(model.laptopName))
        return "\(names), \(LabAdminRules.dateRange(whole.days.map(\.starts))), \(LabAdminRules.hoursLabel(whole.days)). Booked for \(booking.who) now."
    }

    private var told: String {
        let typed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let to = LabAdminRules.isEmail(typed) ? model.name(of: typed) : ""
        return LabAdminRules.giveTold(from: booking.who, fromMine: model.isMine(booking.email), to: to, toMine: model.isMine(typed))
    }

    var body: some View {
        LabDialog(title: "Give to somebody else", message: what) {
            LabAdminField(label: "Give to", text: $email, focus: true)
            if !told.isEmpty { Text(told).font(.lab(.small)).foregroundStyle(LabColor.muted) }
            LabAdminSaid(words: said)
        } buttons: {
            LabAdminButtons(model: model, yes: "Give", run: { await model.give(booking, to: email) }, said: $said)
        }
    }
}

struct LabAdminAddPersonSheet: View {
    let model: LabAdminModel
    @State private var email = ""
    @State private var role = "host"
    @State private var said = ""

    var body: some View {
        LabDialog(title: "Add person") {
            LabAdminField(label: "Email", text: $email, focus: true)
            // Only the owner chooses admins (CR28).
            if model.lab.isOwner {
                LabSegmented("Role", selection: $role, options: ["admin", "host"]) { Text($0 == "admin" ? "Admin" : "Host") }
            }
            LabAdminSaid(words: said)
        } buttons: {
            LabAdminButtons(model: model, yes: "Add", run: { await model.add(email: email, role: role) }, said: $said)
        }
    }
}

struct LabAdminAccessSheet: View {
    let model: LabAdminModel
    let person: LabPerson
    @State private var all: Bool
    @State private var chosen: Set<String>
    @State private var noEndDate: Bool
    @State private var lastDay: LabMs
    @State private var said = ""

    init(model: LabAdminModel, person: LabPerson) {
        self.model = model
        self.person = person
        _all = State(initialValue: person.laptops.isEmpty)
        _chosen = State(initialValue: Set(person.laptops.isEmpty ? model.laptops.map(\.laptop) : person.laptops))
        _noEndDate = State(initialValue: person.until == 0)
        _lastDay = State(initialValue: LabAdminRules.dayStart(person.until > model.now() ? person.until : LabAdminRules.addDays(model.now(), 14)))
    }

    var body: some View {
        LabDialog(title: "Change access", message: "\(LabAdminRules.person(person.name, person.email)). Bookings that no longer fit are cancelled.") {
            Toggle("All laptops", isOn: $all).toggleStyle(.labCheck)
            if !all {
                LabAdminFlow(spacing: 8) {
                    ForEach(model.laptops) { lap in
                        LabAdminChip(title: lap.name, on: Binding(get: { chosen.contains(lap.laptop) },
                                                                  set: { if $0 { chosen.insert(lap.laptop) } else { chosen.remove(lap.laptop) } }))
                    }
                }
            }
            Toggle("No end date", isOn: $noEndDate).toggleStyle(.labSwitch)
            if !noEndDate { LabAdminDateField(label: "Last day", day: $lastDay) }
            LabAdminSaid(words: said)
        } buttons: {
            LabAdminButtons(model: model, yes: "Save", run: {
                await model.changeAccess(person, laptops: all ? nil : model.laptops.map(\.laptop).filter { chosen.contains($0) },
                                         lastDay: noEndDate ? nil : lastDay)
            }, said: $said)
        }
    }
}

struct LabAdminHandOverSheet: View {
    let model: LabAdminModel
    @State private var chosen = ""
    @State private var said = ""

    var body: some View {
        let admins = model.people.filter { $0.role == .admin && $0.offered != .owner }
        let pick = admins.first { $0.email == chosen } ?? admins.first
        if let pick {
            let name = LabAdminRules.person(pick.name, pick.email)
            LabDialog(title: "Hand over ownership", message: "Choose an admin. \(name) must accept. Until then you stay the owner.") {
                ForEach(admins) { p in
                    Toggle(LabAdminRules.person(p.name, p.email), isOn: Binding(get: { p.email == pick.email }, set: { _ in chosen = p.email }))
                        .toggleStyle(.labCheck)
                }
                LabAdminSaid(words: said)
            } buttons: {
                LabAdminButtons(model: model, yes: "Ask \(name)", run: { await model.offerOwnership(pick) }, said: $said)
            }
        } else {
            LabDialog(title: "Hand over ownership", message: "Only an admin can become the owner. Make somebody an admin first; they have to accept.") {
            } buttons: {
                Spacer()
                Button("Close") { model.sheet = nil }.buttonStyle(.labPill(.main)).keyboardShortcut(.cancelAction)
            }
        }
    }
}

struct LabAdminSettingsSheet: View {
    @ObservedObject var model: LabAdminModel
    @State private var name: String
    @State private var said = ""

    init(model: LabAdminModel) {
        self.model = model
        _name = State(initialValue: model.lab.name)
    }

    var body: some View {
        LabDialog(title: "Lab settings", width: 520) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Name").font(.lab(.small, .semibold))
                if model.lab.isOwner {
                    HStack(spacing: 10) {
                        TextField("", text: $name).textFieldStyle(.lab(height: 44)).accessibilityLabel("Lab name").onSubmit(rename)
                        Button("Rename", action: rename).buttonStyle(.labPill()).disabled(model.busy)
                    }
                } else {
                    Text(model.lab.name)
                }
            }
            LabAdminSaid(words: said)
            row("Leave this lab", model.lab.isOwner ? "The owner hands over ownership first." : "You stop being one of its admins.") {
                Button("Leave") { model.askLeave() }
                    .buttonStyle(.labPill(.white, .small))
                    .disabled(model.lab.isOwner)
            }
            if model.lab.isOwner {
                row("Delete this lab", "Removes its laptops and cancels every booking.") {
                    Button { model.askDeleteLab() } label: { Text("Delete lab").foregroundStyle(LabColor.red) }
                        .buttonStyle(.labPill(.white, .small))
                }
            }
        } buttons: {
            Spacer()
            Button("Done") { model.sheet = nil }.buttonStyle(.labPill(.main)).keyboardShortcut(.cancelAction)
        }
    }

    private func rename() {
        guard name.trimmingCharacters(in: .whitespaces) != model.lab.name else { return }
        Task { said = await model.renameLab(name) ?? "" }
    }

    private func row<B: View>(_ title: String, _ words: String, @ViewBuilder button: () -> B) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.lab(.small, .semibold))
                Text(words).font(.lab(.caption)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            button()
        }
        .padding(.leading, 16).padding(.trailing, 12).padding(.vertical, 12)
        .labCard(corner: LabRadius.field)
    }
}
