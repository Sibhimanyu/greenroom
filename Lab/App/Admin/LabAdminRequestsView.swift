//
//  LabAdminRequestsView.swift
//
//  Waiting requests: the list, and the chosen one with what the website's card says.
//
import SwiftUI

struct LabAdminRequestsView: View {
    @ObservedObject var model: LabAdminModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LabAdminHead(title: "Requests", sub: model.requests.isEmpty ? ""
                         : "\(model.requests.count) waiting. Approving gives the laptops in those hours only.")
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
                            LabAdminRequestDetail(model: model, request: chosen)
                                .id(chosen.request)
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

    private var laptopIDs: [String] { LabAdminRules.unique(request.rows.map(\.laptop)) }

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
            }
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
            if !taken.isEmpty {
                Text("Some of this time is already booked on \(LabAdminRules.list(taken)).")
                    .font(.lab(.small, .semibold)).foregroundStyle(LabColor.amber)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(LabColor.amberSoft, in: RoundedRectangle(cornerRadius: LabRadius.note))
            }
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

    private func fact(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.lab(.caption)).foregroundStyle(LabColor.muted)
            Text(value).font(.lab(.body, .semibold)).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
