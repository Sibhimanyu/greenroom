//
//  LabAdminRequestsView.swift
//
//  Waiting requests: the list, and the chosen one with that week on its laptop.
//
import SwiftUI

struct LabAdminRequestsView: View {
    @ObservedObject var model: LabAdminModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LabAdminHead(title: "Requests", sub: model.requests.isEmpty ? "" : "\(model.requests.count) waiting")
            if !model.notice.isEmpty {
                Text(model.notice)
                    .font(.lab(.small, .semibold))
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LabColor.liveSoft, in: RoundedRectangle(cornerRadius: LabRadius.note))
            }
            if let chosen = model.request {
                GeometryReader { space in
                    HStack(alignment: .top, spacing: 16) {
                        ScrollView {
                            VStack(spacing: 10) {
                                ForEach(model.requests) { q in card(q, chosen: q.request == chosen.request) }
                            }
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .frame(width: space.size.width < 800 ? 230 : 340)
                        ScrollView {
                            LabAdminRequestDetail(model: model, request: chosen, narrow: space.size.width < 800)
                                .id(chosen.request)
                                .frame(minHeight: space.size.height)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .labCard(corner: LabRadius.panel)
                    }
                }
            } else {
                LabAdminEmpty(symbol: "checkmark.circle", title: "Nothing is waiting", text: "New requests show here, and you get an email.")
            }
        }
    }

    private func card(_ q: LabAdminRequest, chosen: Bool) -> some View {
        Button { Task { await model.choose(q.request) } } label: {
            HStack(alignment: .top, spacing: 12) {
                LabAdminAvatar(name: q.name, email: q.email)
                VStack(alignment: .leading, spacing: 1) {
                    Text(q.who).font(.lab(.body, .semibold)).lineLimit(1)
                    Text(LabAdminRules.laptopNames(q.rows).joined(separator: ", ") + " · " + shortRange(q)).font(.lab(.small)).lineLimit(2)
                    Text("Asked " + LabAdminRules.when(q.asked, now: model.now())).font(.lab(.caption)).foregroundStyle(LabColor.muted)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
        }
        .labCardButton(chosen: chosen, fill: chosen ? LabColor.surface : LabColor.quiet)
    }

    /// "4 to 8 Jan" in the narrow list.
    private func shortRange(_ q: LabAdminRequest) -> String {
        let days = LabAdminRules.unique(q.rows.map { LabAdminRules.dayStart($0.starts) }).sorted()
        guard let first = days.first, let last = days.last else { return "" }
        if first == last { return LabAdminRules.shortDate(first) }
        if LabAdminRules.monthShort(first) == LabAdminRules.monthShort(last) {
            return "\(LabAdminRules.dayNumber(first)) to \(LabAdminRules.shortDate(last))"
        }
        return LabAdminRules.shortDate(first) + " to " + LabAdminRules.shortDate(last)
    }
}

struct LabAdminRequestDetail: View {
    @ObservedObject var model: LabAdminModel
    let request: LabAdminRequest
    /// A small window: the tag goes under the name.
    var narrow = false
    @State private var laptop = ""

    private var laptopIDs: [String] { LabAdminRules.unique(request.rows.map(\.laptop)) }
    private var shown: String { laptopIDs.contains(laptop) ? laptop : laptopIDs.first ?? "" }
    private func name(_ id: String) -> String { request.rows.first { $0.laptop == id }?.laptopName ?? "Laptop" }

    var body: some View {
        let taken = LabAdminRules.unique(request.rows.filter { $0.taken == true }.compactMap(\.laptopName))
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                LabAdminAvatar(name: request.name, email: request.email)
                VStack(alignment: .leading, spacing: 0) {
                    Text(request.who).labHeading(.section)
                    if request.name?.isEmpty == false { Text(request.email).font(.lab(.small)).foregroundStyle(LabColor.muted).lineLimit(1).truncationMode(.middle).textSelection(.enabled) }
                }
                Spacer(minLength: 8)
                if !narrow { free(taken) }
            }
            if narrow { free(taken) }
            HStack(alignment: .top, spacing: 44) {
                fact("Laptops", LabAdminRules.laptopNames(request.rows).joined(separator: ", "))
                fact("Dates", LabAdminRules.dateRange(request.rows.map(\.starts)))
                fact("Hours each day", LabAdminRules.hoursLabel(request.rows))
            }
            if let about = request.about, !about.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Testing").font(.lab(.caption)).foregroundStyle(LabColor.muted)
                    Text(about).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
            week
            HStack(spacing: 10) {
                Button("Approve") { Task { if let said = await model.approve(request) { model.say(said, bad: true) } } }
                    .buttonStyle(.labPill(.main))
                    .accessibilityLabel("Approve the request from \(request.who)")
                Button(laptopIDs.count > 1 ? "Change dates or laptops" : "Change dates") { model.sheet = .changeDates(request) }
                    .buttonStyle(.labPill(.white))
                    .accessibilityLabel("Change dates for \(request.who)")
                Spacer(minLength: 0)
                Button { model.askDecline(request) } label: { Text("Decline").foregroundStyle(LabColor.red) }
                    .buttonStyle(.labPill(.white))
                    .accessibilityLabel("Decline the request from \(request.who)")
            }
            .disabled(model.busy)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 22)
    }

    private func free(_ taken: [String]) -> some View {
        LabAdminStatusTag(tag: taken.isEmpty ? .init(word: "All these times are free", dot: .live)
                          : .init(word: "Already booked: " + LabAdminRules.list(taken), dot: .amber, amber: true))
    }

    private func fact(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.lab(.caption)).foregroundStyle(LabColor.muted)
            Text(value).font(.lab(.body, .semibold)).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var week: some View {
        let rows = request.rows.filter { $0.laptop == shown }.sorted { $0.starts < $1.starts }
        let first = LabAdminRules.weekStart(request.rows.map(\.starts).min() ?? model.now())
        let mine = Set(request.rows.map(\.booking))
        let others = model.requestWeek.filter { $0.laptop == shown && $0.state == "held" && !mine.contains($0.booking) }
        // Monday to Friday, and the weekend only when something is on it.
        let all = LabAdminRules.weekDays(first)
        let days = all.enumerated().filter { i, day in
            i < 5 || rows.contains { LabAdminRules.dayStart($0.starts) == day } || others.contains { LabAdminRules.dayStart($0.starts) == day }
        }.map(\.element)
        let times = rows.map { ($0.starts, $0.ends) } + others.map { ($0.starts, $0.ends) }
        let low = min(9 * 60, times.map { LabAdminRules.minutes($0.0) }.min() ?? 9 * 60)
        let high = max(17 * 60, times.map { LabAdminRules.minutes($0.0) + Int(($0.1 - $0.0) / 60000) }.max() ?? 17 * 60)
        let ticks = LabAdminRules.unique([rows.first.map { LabAdminRules.minutes($0.starts) }, rows.first.map { LabAdminRules.minutes($0.ends) }, 15 * 60, high].compactMap { $0 })

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(name(shown)) that week").font(.lab(.small, .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                if laptopIDs.count > 1 {
                    LabSegmented("Laptop", selection: Binding(get: { shown }, set: { laptop = $0 }), options: laptopIDs, size: .mini) { Text(name($0)) }
                }
            }
            HStack(alignment: .top, spacing: 8) {
                VStack(spacing: 6) {
                    Text(" ").font(.lab(.small))
                    GeometryReader { g in
                        ForEach(ticks, id: \.self) { m in
                            Text(LabAdminRules.clock(m)).font(.lab(.caption)).foregroundStyle(LabColor.muted)
                                .position(x: 24, y: max(8, min(g.size.height - 8, g.size.height * CGFloat(m - low) / CGFloat(high - low))))
                        }
                    }
                }
                .frame(width: 48)
                .accessibilityHidden(true)
                ForEach(days, id: \.self) { day in
                    VStack(spacing: 6) {
                        Text("\(LabAdminRules.weekdayShort(day)) \(LabAdminRules.dayNumber(day))").font(.lab(.small, .semibold))
                        GeometryReader { g in
                            ZStack(alignment: .topLeading) {
                                RoundedRectangle(cornerRadius: LabRadius.thumb).fill(LabColor.quiet)
                                ForEach(others.filter { LabAdminRules.dayStart($0.starts) == day }) { b in
                                    block(b.who, starts: b.starts, ends: b.ends, asked: false, low: low, high: high, size: g.size)
                                }
                                ForEach(rows.filter { LabAdminRules.dayStart($0.starts) == day }) { r in
                                    block(request.who, starts: r.starts, ends: r.ends, asked: true, low: low, high: high, size: g.size)
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(minHeight: 230, maxHeight: .infinity)
        .background(LabColor.surface, in: RoundedRectangle(cornerRadius: LabRadius.card))
    }

    private func block(_ who: String, starts: LabMs, ends: LabMs, asked: Bool, low: Int, high: Int, size: CGSize) -> some View {
        let from = CGFloat(LabAdminRules.minutes(starts) - low) / CGFloat(high - low)
        let span = CGFloat((ends - starts) / 60000) / CGFloat(high - low)
        let shape = RoundedRectangle(cornerRadius: LabRadius.tag)
        // A thin column has room for the first letter only.
        let thin = size.width < 72
        return Text(thin ? String(who.prefix(1)) : who).font(.lab(.caption, .semibold)).lineLimit(1)
            .padding(.horizontal, thin ? 7 : 9).padding(.vertical, 6)
            .frame(width: max(0, size.width - 10), height: max(20, size.height * span), alignment: .topLeading)
            .background(asked ? LabColor.surface : LabColor.oat, in: shape)
            .overlay { if asked { shape.strokeBorder(LabColor.act, style: StrokeStyle(lineWidth: 2, dash: [5, 3])) } }
            .offset(x: 5, y: size.height * from)
            .accessibilityLabel("\(who), \(LabAdminRules.longDay(starts)), \(LabAdminRules.time(starts)) to \(LabAdminRules.time(ends)), \(asked ? "asked" : "booked")")
    }
}
