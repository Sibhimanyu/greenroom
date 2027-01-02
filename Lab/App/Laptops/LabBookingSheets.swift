//
//  LabBookingSheets.swift
//
//  Book a laptop (or ask for access: the same form) and My bookings with Cancel (drawings 09 and 10). Days and hours are
//  picked from Lab's own menus, never the system's calendar.
//
import SwiftUI

struct LabBookingLaptop: Identifiable, Equatable {
    var id: String
    var name: String
    var kind: String
}

struct LabBookingSheet: View {
    let lab: String
    let laptops: [LabBookingLaptop]
    /// The owner and admins book; everybody else asks (LA9).
    let asking: Bool
    var now = Date()
    var calendar = Calendar.current
    /// The words to show instead of closing: the server's refusal, with the times in the way.
    let send: (LabLabsClient.Ask) async -> String?
    let done: () -> Void

    @State private var chosen: Set<String>
    @State private var from: Date
    @State private var to: Date
    @State private var start: Int
    @State private var end: Int
    @State private var about = ""
    @State private var problem: String?
    @State private var sending = false

    static let aboutLimit = 1000

    init(lab: String, laptops: [LabBookingLaptop], asking: Bool, preselect: String? = nil, now: Date = Date(), calendar: Calendar = .current,
         about: String = "", send: @escaping (LabLabsClient.Ask) async -> String?, done: @escaping () -> Void) {
        self.lab = lab; self.laptops = laptops; self.asking = asking; self.now = now; self.calendar = calendar; self.send = send; self.done = done
        let first = preselect ?? (laptops.count == 1 ? laptops.first?.id : nil)
        _chosen = State(initialValue: first.map { [$0] } ?? [])
        // From the next half hour, two hours; late in the day, tomorrow morning.
        let minutes = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        var begin = (minutes / 30 + 1) * 30
        var day = calendar.startOfDay(for: now)
        if begin > 21 * 60 { begin = 10 * 60; day = calendar.date(byAdding: .day, value: 1, to: day) ?? day }
        _from = State(initialValue: day); _to = State(initialValue: day)
        _start = State(initialValue: begin); _end = State(initialValue: begin + 120)
        _about = State(initialValue: about)
    }

    private var days: [(value: Date, title: String)] {
        let today = calendar.startOfDay(for: now)
        return (0..<90).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
            .map { ($0, LabLaptopsRules.day(LabLaptopsRules.milliseconds($0), calendar)) }
    }
    private var times: [(value: Int, title: String)] { stride(from: 0, through: 24 * 60, by: 30).map { ($0, $0 == 24 * 60 ? "Midnight" : LabLaptopsRules.clockWords(minutes: $0)) } }

    private var why: String? {
        if chosen.isEmpty { return "Choose a laptop." }
        if chosen.count > 20 { return "Choose 20 laptops at most." }
        if case .problem(let words) = slots { return words }
        return sending ? "Sending\u{2026}" : nil
    }
    private var slots: LabLaptopsRules.Slots {
        LabLaptopsRules.slots(from: from, to: to, startMinutes: start, endMinutes: end, now: LabLaptopsRules.milliseconds(now), calendar: calendar)
    }

    var body: some View {
        LabDialog(title: asking ? "Ask for a laptop" : "Book a laptop", width: 760) {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    label("Laptops in \(lab)")
                    ScrollView {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                            ForEach(laptops) { pick($0) }
                        }
                    }
                    .frame(height: min(3, CGFloat((laptops.count + 2) / 3)) * 64 - 8)
                }
                HStack(alignment: .top, spacing: 10) {
                    field("From") { LabPickButton(title: "From", selection: $from, options: days, size: .medium) }
                    field("To") { LabPickButton(title: "To", selection: $to, options: days.filter { $0.value >= from }, size: .medium) }
                    field("Hours each day") {
                        HStack(spacing: 6) {
                            LabPickButton(title: "Start", selection: $start, options: times.filter { $0.value < 24 * 60 }, size: .medium)
                            Text("to").font(.lab(.small)).foregroundStyle(LabColor.muted)
                            LabPickButton(title: "End", selection: $end, options: times.filter { $0.value > start }, size: .medium)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    label("What are you testing?")
                    TextField("A few words for the admins", text: $about)
                        .textFieldStyle(.lab)
                        .onChange(of: about) { _, new in if new.count > Self.aboutLimit { about = String(new.prefix(Self.aboutLimit)) } }
                }
                if let problem { Text(problem).font(.lab(.small)).foregroundStyle(LabColor.red).fixedSize(horizontal: false, vertical: true) }
            }
        } buttons: {
            Spacer()
            Button("Cancel", action: done).buttonStyle(.labPill()).keyboardShortcut(.cancelAction)
            Button(asking ? "Ask" : "Book", action: submit).buttonStyle(.labPill(.main)).keyboardShortcut(.defaultAction)
                .unavailable(because: why).help(why ?? "")
        }
        .onChange(of: from) { _, new in if to < new { to = new } }
        .onChange(of: start) { _, new in if end <= new { end = min(24 * 60, new + 60) } }
    }

    private func submit() {
        guard why == nil, case .ok(let days) = slots else { return }
        let ask = LabLabsClient.Ask(laptops: laptops.map(\.id).filter(chosen.contains), days: days,
                                    about: about.trimmingCharacters(in: .whitespacesAndNewlines), tz: calendar.timeZone.identifier)
        sending = true; problem = nil
        Task {
            let refused = await send(ask)
            sending = false
            if let refused { problem = refused } else { done() }
        }
    }

    private func label(_ text: String) -> some View { Text(text).font(.lab(.small, .semibold)) }

    private func field<C: View>(_ title: String, @ViewBuilder _ control: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) { label(title); control() }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func pick(_ laptop: LabBookingLaptop) -> some View {
        let on = chosen.contains(laptop.id)
        return Button { if on { chosen.remove(laptop.id) } else { chosen.insert(laptop.id) } } label: {
            HStack(spacing: 12) {
                Image(systemName: "laptopcomputer").labIcon(16)
                    .frame(width: 40, height: 40).background(LabColor.surface, in: RoundedRectangle(cornerRadius: LabRadius.thumb, style: .continuous))
                VStack(alignment: .leading, spacing: 0) {
                    Text(laptop.name).font(.lab(.small, .semibold)).lineLimit(1)
                    Text(laptop.kind).font(.lab(.caption)).foregroundStyle(LabColor.muted).lineLimit(1)
                }
                Spacer(minLength: 4)
                LabCheck(on: on)
            }
            .padding(.leading, 8).padding(.trailing, 12).frame(height: 56)
            .background(on ? LabColor.surface : LabColor.quiet, in: RoundedRectangle(cornerRadius: LabRadius.field, style: .continuous))
            .overlay { if on { RoundedRectangle(cornerRadius: LabRadius.field, style: .continuous).strokeBorder(LabColor.act, lineWidth: 2) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(laptop.name), \(laptop.kind)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A square tick box.
struct LabCheck: View {
    let on: Bool
    var body: some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous).fill(on ? LabColor.act : Color.clear)
            .overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(on ? LabColor.act : LabColor.controlLine, lineWidth: 1.5) }
            .overlay { if on { Image(systemName: "checkmark").labIcon(11, .bold).foregroundStyle(LabColor.onAct) } }
            .frame(width: 22, height: 22)
            .accessibilityHidden(true)
    }
}

struct LabMyBookingsSheet: View {
    let spans: [LabSpan]
    var now = Date()
    var calendar = Calendar.current
    let book: () -> Void
    /// Booking takes the time at once (owner, admins); otherwise it is asked for.
    var atOnce = true
    /// nil, or why it could not be cancelled.
    let cancel: (LabSpan) async -> String?
    let done: () -> Void

    @State private var asking: LabSpan?
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("My bookings").labHeading(.sheet).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: book) { LabIconLabel(title: atOnce ? "Book a laptop" : "Ask for a laptop", symbol: "plus") }.buttonStyle(.labPill(.quiet, .medium))
            }
            if spans.isEmpty {
                Text("You have no bookings.").foregroundStyle(LabColor.muted)
            } else {
                ScrollView { VStack(spacing: 8) { ForEach(spans) { row($0) } } }
                    .frame(height: min(6, CGFloat(spans.count)) * 80 - 8)
            }
            if let problem { Text(problem).font(.lab(.small)).foregroundStyle(LabColor.red) }
            HStack { Spacer(); Button("Done", action: done).buttonStyle(.labPill(.main)).keyboardShortcut(.cancelAction) }
        }
        .padding(28)
        .frame(width: 720, alignment: .leading)
        .labPopover()
        .sheet(item: $asking) { span in
            LabAskDialog(title: "Cancel this booking?",
                         message: "\(LabLaptopsRules.names(span.names)), \(LabLaptopsRules.day(span.starts, calendar)), \(LabLaptopsRules.hours(span, calendar)).",
                         confirm: "Cancel booking", destructive: true, cancel: { asking = nil }) {
                asking = nil
                Task { problem = await cancel(span) }
            }
        }
    }

    private func row(_ span: LabSpan) -> some View {
        let at = LabLaptopsRules.milliseconds(now)
        let today = LabLaptopsRules.isToday(span.starts, now: at, calendar)
        let current = span.isNow(at)
        let state: (LabLaptopCard.Dot, String) = current ? (.free, "Now")
            : span.state == .held ? (.free, "Booked") : span.state == .asked ? (.warning, "Waiting for an admin") : (.away, "Declined")
        return HStack(spacing: 14) {
            VStack(spacing: 0) {
                Text(LabLaptopsRules.dayNumber(span.starts, calendar)).font(.lab(.section, .semibold))
                Text(today ? "Today" : LabLaptopsRules.weekday(span.starts, calendar)).font(.lab(.caption)).foregroundStyle(LabColor.muted)
            }
            .frame(width: 56, height: 52).background(LabColor.surface, in: RoundedRectangle(cornerRadius: LabRadius.thumb, style: .continuous))
            VStack(alignment: .leading, spacing: 0) {
                Text(LabLaptopsRules.names(span.names)).font(.lab(.small, .semibold)).lineLimit(1)
                Text(LabLaptopsRules.hours(span, calendar) + (span.about.isEmpty ? "" : " \u{00B7} " + span.about))
                    .font(.lab(.caption)).foregroundStyle(LabColor.muted).lineLimit(1)
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) { LabLaptopDot(dot: state.0); Text(state.1).font(.lab(.caption, .semibold)) }
                .padding(.horizontal, 9).padding(.vertical, 3)
                .background(LabColor.surface, in: RoundedRectangle(cornerRadius: LabRadius.tag, style: .continuous))
            Group {
                if current { Color.clear }
                else if span.state == .declined { Button(atOnce ? "Book again" : "Ask again", action: book).buttonStyle(.labPill(.plain, .small, fullWidth: true)) }
                else { Button("Cancel") { asking = span }.buttonStyle(.labPill(.white, .small, fullWidth: true)) }
            }
            .frame(width: 124, height: 34)
        }
        .padding(.leading, 8).padding(.trailing, 10).frame(height: 72)
        .labCard(corner: LabRadius.field)
    }
}
