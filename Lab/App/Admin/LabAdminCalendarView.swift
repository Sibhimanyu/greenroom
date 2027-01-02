//
//  LabAdminCalendarView.swift
//
//  One week, a row for each laptop. A booking opens a card with what can be done with it; Schedule books for somebody.
//
import SwiftUI

struct LabAdminCalendarView: View {
    @ObservedObject var model: LabAdminModel

    var body: some View {
        let now = model.now()
        let today = LabAdminRules.dayStart(now)
        let days = LabAdminRules.weekDays(model.week)
        VStack(alignment: .leading, spacing: 14) {
            LabAdminHead(title: "Calendar", sub: LabAdminRules.weekLabel(model.week)) {
                Button { go(LabAdminRules.addDays(model.week, -7)) } label: { Image(systemName: "chevron.left").labIcon(13, .semibold) }
                    .buttonStyle(.labPill(.quiet, .medium, round: true)).accessibilityLabel("Week before")
                Button("Today") { go(LabAdminRules.weekStart(model.now())) }.buttonStyle(.labPill(.quiet, .medium))
                Button { go(LabAdminRules.addDays(model.week, 7)) } label: { Image(systemName: "chevron.right").labIcon(13, .semibold) }
                    .buttonStyle(.labPill(.quiet, .medium, round: true)).accessibilityLabel("Week after")
                if !model.laptops.isEmpty {
                    Button { model.sheet = .schedule } label: { LabIconLabel(title: "Schedule", symbol: "plus", iconSize: 12) }
                        .buttonStyle(.labPill(.main, .medium))
                }
            }
            if model.laptops.isEmpty {
                LabAdminEmpty(symbol: "laptopcomputer", title: "No laptops yet", text: "This lab has no laptops yet.")
            } else if busy(days).isEmpty {
                Text("No bookings this week.").foregroundStyle(LabColor.muted)
                Spacer(minLength: 0)
            } else {
                GeometryReader { space in
                    let shown = busy(days)
                    let row = max(78, min(160, (space.size.height - 38 - 8 * CGFloat(shown.count)) / CGFloat(shown.count)))
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            Color.clear.frame(width: 104, height: 38)
                            ForEach(days, id: \.self) { day in header(day, today: day == today) }
                        }
                        ScrollView {
                            VStack(spacing: 8) {
                                ForEach(shown) { lap in
                                    HStack(alignment: .top, spacing: 8) {
                                        VStack(alignment: .leading, spacing: 0) {
                                            Text(lap.name).font(.lab(.body, .semibold)).lineLimit(1)
                                            Text(lap.kind ?? "").font(.lab(.caption)).foregroundStyle(LabColor.muted).lineLimit(1)
                                        }
                                        .padding(.top, 10)
                                        .frame(width: 104, alignment: .leading)
                                        ForEach(days, id: \.self) { day in cell(lap, day: day, today: day == today, height: row) }
                                    }
                                    .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .scrollBounceBehavior(.basedOnSize)
                    }
                }
                let idle = model.laptops.filter { lap in !busy(days).contains { $0.laptop == lap.laptop } }.map(\.name)
                if !idle.isEmpty {
                    Text("\(LabAdminRules.list(idle)) \(idle.count == 1 ? "has" : "have") no bookings this week.")
                        .font(.lab(.small)).foregroundStyle(LabColor.muted)
                }
            }
        }
    }

    /// Only a laptop with a booking in the week has a row.
    private func busy(_ days: [LabMs]) -> [LabAdminLaptopInfo] {
        guard let first = days.first, let last = days.last else { return [] }
        let end = LabAdminRules.addDays(last, 1)
        return model.laptops.filter { lap in model.bookings.contains { $0.laptop == lap.laptop && $0.starts < end && $0.ends > first } }
    }

    private func go(_ week: LabMs) { Task { await model.show(week: week) } }

    private func header(_ day: LabMs, today: Bool) -> some View {
        HStack(spacing: 5) {
            Text(LabAdminRules.weekdayShort(day)).foregroundStyle(today ? LabColor.onAct : LabColor.muted)
            Text("\(LabAdminRules.dayNumber(day))").font(.lab(.body, .semibold)).foregroundStyle(today ? LabColor.onAct : LabColor.ink)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, minHeight: 38)
        .background(today ? LabColor.act : .clear, in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(LabAdminRules.longDay(day) + (today ? ", today" : ""))
        .accessibilityAddTraits(.isHeader)
    }

    private func cell(_ lap: LabAdminLaptopInfo, day: LabMs, today: Bool, height: CGFloat) -> some View {
        let next = LabAdminRules.addDays(day, 1)
        let here = model.bookings.filter { $0.laptop == lap.laptop && $0.starts < next && $0.ends > day }.sorted { $0.starts < $1.starts }
        return VStack(spacing: 5) {
            ForEach(here) { LabAdminBookingBlock(model: model, booking: $0, laptop: lap.name) }
            Spacer(minLength: 0)
        }
        .padding(6)
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: .infinity)
        .background(LabColor.quiet, in: RoundedRectangle(cornerRadius: 16))
        .overlay { if today { RoundedRectangle(cornerRadius: 16).strokeBorder(LabColor.act, lineWidth: 2) } }
    }
}

private struct LabAdminBookingBlock: View {
    @ObservedObject var model: LabAdminModel
    let booking: LabAdminBooking
    let laptop: String
    @State private var open = false

    var body: some View {
        let asked = booking.state == "asked"
        let shape = RoundedRectangle(cornerRadius: LabRadius.tag)
        let hours = "\(LabAdminRules.time(booking.starts)) – \(LabAdminRules.end(booking.ends))"
        Button { open.toggle() } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(booking.who).font(.lab(.caption, .semibold)).lineLimit(1)
                Text(hours).font(.lab(.caption)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 9).padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(asked ? LabColor.surface : LabAdminRules.color(for: booking.email), in: shape)
            .overlay { if asked { shape.strokeBorder(LabColor.act, style: StrokeStyle(lineWidth: 2, dash: [5, 3])) } }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(booking.who), \(LabAdminRules.time(booking.starts)) to \(LabAdminRules.end(booking.ends)), \(laptop), \(LabAdminRules.longDay(booking.starts))" + (asked ? ", asked, not yet approved" : ""))
        .labCardPopover(isPresented: $open, name: booking.who) {
            LabAdminBookingCard(model: model, booking: booking, laptop: laptop) { open = false }
        }
    }
}

/// What a booking says and what can be done with it.
struct LabAdminBookingCard: View {
    @ObservedObject var model: LabAdminModel
    let booking: LabAdminBooking
    let laptop: String
    let close: () -> Void

    var body: some View {
        let now = model.now()
        let scheduled = LabAdminRules.scheduledWords(by: booking.scheduledBy, name: booking.scheduledByName, me: model.lab.myEmail)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                LabAdminAvatar(name: booking.name, email: booking.email, size: 28)
                VStack(alignment: .leading, spacing: 0) {
                    Text(booking.who).font(.lab(.small, .semibold))
                    Text("\(laptop) · \(LabAdminRules.day(booking.starts)), \(LabAdminRules.time(booking.starts)) to \(LabAdminRules.end(booking.ends))")
                        .font(.lab(.caption)).foregroundStyle(LabColor.muted)
                }
            }
            if booking.name?.isEmpty == false { note(booking.email) }
            if let about = booking.about, !about.isEmpty { note("Testing: " + about) }
            if !scheduled.isEmpty { note(scheduled) }
            if booking.state == "asked" {
                note("Asked, not yet approved.")
                action("Open requests") {
                    model.chosenRequest = booking.request
                    model.tab = .requests
                }
            } else if LabAdminRules.isRunning(booking, now: now) {
                action("Free up") { model.askFree(booking.laptop, name: laptop, who: booking.who) }
            } else if LabAdminRules.canCancel(booking, now: now) {
                if LabAdminRules.canMove(booking, people: model.people, now: now) {
                    action("Change time or laptop") { model.sheet = .change(booking) }
                    action("Give to somebody else") { model.sheet = .give(booking) }
                }
                action("Cancel booking", destructive: true) { model.askCancel(booking) }
            }
        }
        .padding(14)
        .frame(width: 280, alignment: .leading)
    }

    private func note(_ words: String) -> some View {
        Text(words).font(.lab(.caption)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func action(_ title: String, destructive: Bool = false, press: @escaping () -> Void) -> some View {
        Button {
            close()
            // After the card has given the keyboard back.
            DispatchQueue.main.async(execute: press)
        } label: {
            Text(title).foregroundStyle(destructive ? LabColor.red : LabColor.ink)
        }
        .buttonStyle(.labPill(.quiet, .medium, fullWidth: true))
    }
}
