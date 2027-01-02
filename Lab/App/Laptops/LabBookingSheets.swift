//
//  LabBookingSheets.swift
//
//  Book a laptop (or ask for access: the same form) and My bookings with Cancel (drawings 09 and 10). Days and hours are
//  picked from Lab's own month and menus, never the system's calendar.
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

    private func day(_ date: Binding<Date>) -> Binding<LabMs> {
        Binding(get: { LabAdminRules.ms(date.wrappedValue) }, set: { date.wrappedValue = calendar.startOfDay(for: LabAdminRules.date($0)) })
    }
    private var why: String? {
        if chosen.isEmpty { return "Choose at least one laptop." }
        if chosen.count > 20 { return "Ask for 20 laptops at most." }
        if case .problem(let words) = slots { return words }
        return sending ? "Sending\u{2026}" : nil
    }
    private var slots: LabLaptopsRules.Slots {
        LabLaptopsRules.slots(from: from, to: to, startMinutes: start, endMinutes: end, now: LabLaptopsRules.milliseconds(now), calendar: calendar)
    }

    var body: some View {
        LabDialog(title: "Book a laptop", width: 760) {
            VStack(alignment: .leading, spacing: 16) {
                if asking { Text("An admin reads this and answers by email.").font(.lab(.small)).foregroundStyle(LabColor.muted) }
                VStack(alignment: .leading, spacing: 6) {
                    label("Laptops in \(lab)")
                    // Two columns as on the website; a long list scrolls.
                    if laptops.count > 6 {
                        ScrollView { choices }.frame(height: 220)
                    } else {
                        choices
                    }
                }
                HStack(alignment: .top, spacing: 10) {
                    LabAdminDateField(label: "From", day: day($from), earliest: LabAdminRules.ms(now)).frame(maxWidth: .infinity)
                    LabAdminDateField(label: "To", day: day($to), earliest: LabAdminRules.ms(now)).frame(maxWidth: .infinity)
                    LabAdminHoursField(start: $start, end: $end)
                }
                VStack(alignment: .leading, spacing: 6) {
                    label("What are you testing?")
                    TextField(text: $about, prompt: Text("A few words for the admins").foregroundStyle(LabColor.muted), axis: .vertical) { Text("What are you testing?") }
                        .labelsHidden()
                        .lineLimit(3, reservesSpace: true)
                        .textFieldStyle(.lab)
                        .onChange(of: about) { _, new in if new.count > Self.aboutLimit { about = String(new.prefix(Self.aboutLimit)) } }
                }
                if let problem { Text(problem).font(.lab(.small)).foregroundStyle(LabColor.red).fixedSize(horizontal: false, vertical: true) }
            }
        } buttons: {
            Spacer()
            Button("Cancel", action: done).buttonStyle(.labPill()).keyboardShortcut(.cancelAction)
            Button(asking ? "Ask" : "Book", action: submit).buttonStyle(.labPill(.main)).keyboardShortcut(.defaultAction)
                .disabled(sending)
        }
        .onChange(of: from) { _, new in if to < new { to = new } }
        .onChange(of: why) { _, _ in if !sending { problem = nil } }
        .onChange(of: start) { _, new in if end <= new { end = min(24 * 60, new + 60) } }
    }

    private func submit() {
        if let why { problem = why; return }
        guard case .ok(let days) = slots else { return }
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

    private var choices: some View {
        // Rows of two, both as tall as the taller one.
        VStack(spacing: 8) {
            ForEach(Array(stride(from: 0, to: laptops.count, by: 2)), id: \.self) { i in
                HStack(spacing: 8) {
                    pick(laptops[i])
                    if i + 1 < laptops.count { pick(laptops[i + 1]) } else { Color.clear.frame(maxWidth: .infinity, maxHeight: 0) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func pick(_ laptop: LabBookingLaptop) -> some View {
        let on = chosen.contains(laptop.id)
        return Button { if on { chosen.remove(laptop.id) } else { chosen.insert(laptop.id) } } label: {
            HStack(spacing: 12) {
                Image(systemName: "laptopcomputer").labIcon(16)
                    .frame(width: 40, height: 40).background(LabColor.surface, in: RoundedRectangle(cornerRadius: LabRadius.thumb, style: .continuous))
                VStack(alignment: .leading, spacing: 0) {
                    Text(laptop.name).font(.lab(.small, .semibold)).lineLimit(1)
                    Text(laptop.kind).font(.lab(.caption)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                LabCheck(on: on)
            }
            .padding(.leading, 8).padding(.trailing, 12).padding(.vertical, 8).frame(maxWidth: .infinity, minHeight: 56, maxHeight: .infinity)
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
