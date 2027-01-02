//
//  LabAdminParts.swift
//
//  What the Admin screens share: the heading line, people's circles, tags, the battery, the date and hours fields, what
//  shows while a screen is read, and the word at the foot.
//
import SwiftUI

extension LabAdminRules {
    static func color(for email: String) -> Color {
        [LabColor.sage, LabColor.terracotta, LabColor.oat, LabColor.wheat][tone(email.lowercased())]
    }
}

struct LabAdminAvatar: View {
    var name: String?
    let email: String
    var size: CGFloat = 38

    var body: some View {
        Text(LabAdminRules.person(name, email).prefix(1).uppercased())
            .font(.lab(size: size * 0.37, .semibold))
            .frame(width: size, height: size)
            .background(LabAdminRules.color(for: email), in: Circle())
            .accessibilityHidden(true)
    }
}

struct LabAdminCount: View {
    let count: Int

    var body: some View {
        Text("\(count)")
            .font(.lab(.caption, .semibold))
            .foregroundStyle(LabColor.ink)
            .padding(.horizontal, 6)
            .frame(minWidth: 20, minHeight: 20)
            .background(LabColor.honey, in: Capsule())
    }
}

/// A word with its dot, in a white (or sand) box.
struct LabAdminStatusTag: View {
    let tag: LabAdminRules.Tag
    var fill: Color = LabColor.surface

    private var dot: Color {
        switch tag.dot {
        case .live: return LabColor.live
        case .busy: return LabColor.timeDot
        case .off: return LabColor.controlLine
        case .amber: return LabColor.amber
        }
    }

    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(dot).frame(width: 9, height: 9).accessibilityHidden(true)
            Text(tag.word).font(.lab(.caption, .medium)).lineLimit(1)
        }
        .foregroundStyle(tag.amber ? LabColor.amber : LabColor.ink)
        .padding(.horizontal, 10)
        .frame(height: 25)
        .background(fill, in: RoundedRectangle(cornerRadius: LabRadius.tag, style: .continuous))
        .fixedSize()
    }
}

/// A screen's heading line: the name, what it counts, and its buttons on the right.
struct LabAdminHead<Right: View>: View {
    let title: String
    var sub = ""
    @ViewBuilder var right: Right

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title).labHeading(.page).accessibilityAddTraits(.isHeader)
            Text(sub).foregroundStyle(LabColor.muted).padding(.top, 6)
            Spacer(minLength: 8)
            right
        }
        .frame(minHeight: 44)
    }
}

extension LabAdminHead where Right == EmptyView {
    init(title: String, sub: String = "") { self.init(title: title, sub: sub) { EmptyView() } }
}

/// The battery as drawn: a small outline, filled, the figure and a bolt while charging.
struct LabAdminBattery: View {
    let percent: Int
    let charging: Bool

    var body: some View {
        HStack(spacing: 7) {
            HStack(spacing: 1) {
                RoundedRectangle(cornerRadius: 4).strokeBorder(LabColor.controlLine, lineWidth: 1.5)
                    .frame(width: 26, height: 13)
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 1.5).fill(percent < 20 ? LabColor.amber : LabColor.ink)
                            .frame(width: max(2, 20 * CGFloat(min(percent, 100)) / 100), height: 7).padding(.leading, 3)
                    }
                RoundedRectangle(cornerRadius: 1).fill(LabColor.controlLine).frame(width: 2, height: 4)
            }
            Text("\(percent)%").font(.lab(.small)).lineLimit(1).fixedSize()
            if charging { Image(systemName: "bolt").labIcon(12) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery \(percent) percent" + (charging ? ", charging" : ""))
    }
}

/// Nothing there yet, or nothing waiting: a symbol, a heading and a line.
struct LabAdminEmpty: View {
    let symbol: String
    let title: String
    let text: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).labIcon(30, .regular).foregroundStyle(LabColor.muted)
            Text(title).labHeading(.section)
            Text(text).foregroundStyle(LabColor.muted).multilineTextAlignment(.center)
        }
        .padding(40)
        .frame(maxWidth: .infinity)
        .labCard()
    }
}

/// A screen once it has been read; while it is being read, or when it could not be.
struct LabAdminReadView<Content: View>: View {
    @ObservedObject var model: LabAdminModel
    let tab: LabAdminTab
    @ViewBuilder var content: Content

    var body: some View {
        switch model.read(tab) {
        case .ready: content
        case .loading:
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 200).accessibilityLabel("Loading")
        case .failed(let words):
            VStack(spacing: 14) {
                Text(words).foregroundStyle(LabColor.muted).multilineTextAlignment(.center)
                Button("Try again") { Task { await model.retry(tab) } }.buttonStyle(.labPill(.quiet, .medium))
            }
            .frame(maxWidth: .infinity, minHeight: 200)
        }
    }
}

struct LabAdminToastView: View {
    @ObservedObject var model: LabAdminModel

    var body: some View {
        if let toast = model.toast {
            LabToastCapsule {
                HStack(spacing: 8) {
                    if toast.bad { Image(systemName: "exclamationmark.triangle.fill").labIcon(12) }
                    Text(toast.words).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.bottom, 24)
            .id(toast.id)
            .task(id: toast.id) {
                LabAnnounce.post(toast.words)
                try? await Task.sleep(for: .seconds(toast.bad ? 7 : 4))
                if !Task.isCancelled, model.toast?.id == toast.id { model.toast = nil }
            }
        }
    }
}

/// A date, chosen on a month in a Lab card.
struct LabAdminDateField: View {
    let label: String
    @Binding var day: LabMs
    var fill: Color = LabColor.quiet
    /// Days before this one cannot be picked, as on the website.
    var earliest: LabMs = LabAdminRules.ms(Date())
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.lab(.small, .semibold))
            Button { open.toggle() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "calendar").labIcon(13)
                    Text(LabAdminRules.day(day))
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 15)
                .frame(height: 44)
                .background(fill, in: RoundedRectangle(cornerRadius: LabRadius.field))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(label): \(LabAdminRules.longDay(day))")
            .labCardPopover(isPresented: $open, name: label) {
                LabAdminMonth(day: day, earliest: earliest) { day = $0; open = false }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct LabAdminMonth: View {
    let day: LabMs
    let pick: (LabMs) -> Void
    private let earliest: LabMs
    /// The first of the month shown.
    @State private var month: LabMs

    init(day: LabMs, earliest: LabMs = 0, pick: @escaping (LabMs) -> Void) {
        self.earliest = LabAdminRules.dayStart(earliest)
        self.day = day
        self.pick = pick
        _month = State(initialValue: Self.first(day))
    }

    private static func first(_ t: LabMs) -> LabMs {
        LabAdminRules.addDays(LabAdminRules.dayStart(t), 1 - LabAdminRules.dayNumber(t))
    }

    var body: some View {
        let start = LabAdminRules.weekStart(month)
        let next = Self.first(LabAdminRules.addDays(month, 32))
        VStack(spacing: 6) {
            HStack {
                arrow("chevron.left", "Month before") { month = Self.first(LabAdminRules.addDays(month, -1)) }
                    .disabled(month <= earliest)
                Spacer()
                Text(LabAdminRules.monthName(month)).font(.lab(.small, .semibold))
                Spacer()
                arrow("chevron.right", "Month after") { month = next }
            }
            HStack(spacing: 2) {
                ForEach(["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"], id: \.self) {
                    Text($0).font(.lab(.caption)).foregroundStyle(LabColor.muted).frame(width: 34)
                }
            }
            ForEach(0..<6, id: \.self) { week in
                let from = LabAdminRules.addDays(start, week * 7)
                if from < next {
                    HStack(spacing: 2) {
                        ForEach(LabAdminRules.weekDays(from), id: \.self) { t in cell(t, next: next) }
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 270)
    }

    @ViewBuilder private func cell(_ t: LabMs, next: LabMs) -> some View {
        if t < month || t >= next {
            Color.clear.frame(width: 34, height: 32)
        } else {
            let chosen = LabAdminRules.dayStart(day) == t
            Button { pick(t) } label: {
                Text("\(LabAdminRules.dayNumber(t))").font(.lab(.small, chosen ? .semibold : .regular))
                    .foregroundStyle(chosen ? LabColor.onAct : LabColor.ink)
                    .frame(width: 34, height: 32)
                    .background(chosen ? LabColor.act : .clear, in: Capsule())
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(t < earliest)
            .opacity(t < earliest ? 0.35 : 1)
            .accessibilityLabel(LabAdminRules.longDay(t))
        }
    }

    private func arrow(_ symbol: String, _ name: String, press: @escaping () -> Void) -> some View {
        Button(action: press) { Image(systemName: symbol).labIcon(12, .semibold) }
            .buttonStyle(.labPill(.quiet, .mini, round: true))
            .accessibilityLabel(name)
    }
}

/// "Hours each day": from and until, in half hours.
struct LabAdminHoursField: View {
    @Binding var start: Int
    @Binding var end: Int
    var fill: Color = LabColor.quiet

    private static func options(_ range: ClosedRange<Int>, including: Int) -> [(value: Int, title: String)] {
        var list = Array(stride(from: range.lowerBound, through: range.upperBound, by: 30))
        if !list.contains(including) { list.append(including); list.sort() }
        return list.map { (value: $0, title: LabAdminRules.clock($0)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Hours each day").font(.lab(.small, .semibold))
            HStack(spacing: 6) {
                Image(systemName: "clock").labIcon(13)
                LabPickButton(title: "From", selection: $start, options: Self.options(0...1410, including: start))
                Text("to").font(.lab(.small))
                LabPickButton(title: "Until", selection: $end, options: Self.options(30...1440, including: end))
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(fill, in: RoundedRectangle(cornerRadius: LabRadius.field))
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// A tick with its words in a pill that rings when ticked.
struct LabAdminChip: View {
    let title: String
    /// A line under the title, as "Taken by Ravi".
    var note = ""
    @Binding var on: Bool

    var body: some View {
        Button { on.toggle() } label: {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 7).fill(on ? LabColor.act : .clear)
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(on ? LabColor.act : LabColor.controlLine, lineWidth: 1.5))
                    .overlay { if on { Image(systemName: "checkmark").labIcon(11, .bold).foregroundStyle(LabColor.onAct) } }
                    .frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.lab(.small, .semibold))
                    if !note.isEmpty { Text(note).font(.lab(.caption)).foregroundStyle(LabColor.amber) }
                }
                .lineLimit(1)
            }
            .padding(.leading, 9).padding(.trailing, 14)
            .frame(height: note.isEmpty ? 40 : 48)
            // The ring is one capsule inside another: a stroked capsule leaves ticks at its ends.
            .background {
                Capsule().fill(on ? LabColor.act : LabColor.quiet)
                if on { Capsule().fill(LabColor.surface).padding(2) }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(note.isEmpty ? title : title + ", " + note, isOn: $on) }
    }
}

/// Chips in rows that wrap.
struct LabAdminFlow: Layout {
    var spacing: CGFloat = 8

    private func place(_ width: CGFloat, _ subviews: Subviews) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let s = view.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > width { x = 0; y += line + spacing; line = 0 }
            points.append(CGPoint(x: x, y: y))
            widest = max(widest, x + s.width)
            x += s.width + spacing
            line = max(line, s.height)
        }
        return (points, CGSize(width: widest, height: y + line))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        place(proposal.width ?? .infinity, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let points = place(bounds.width, subviews).points
        for (view, point) in zip(subviews, points) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }
}
