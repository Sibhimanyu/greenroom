//
//  LabAdminPeopleView.swift
//
//  Who runs the lab (the owner and admins), then the hosts: everybody with a booking that has not ended (LA9). A host is
//  not added or removed here; what may be pressed on their row is their booking's.
//
import SwiftUI

struct LabAdminPeopleView: View {
    @ObservedObject var model: LabAdminModel

    private var members: [LabPerson] { model.people.filter { $0.role != .host } }
    private var hosts: [LabPerson] { model.people.filter { $0.role == .host } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LabAdminHead(title: "People", sub: "\(hosts.count) host\(hosts.count == 1 ? "" : "s")") {
                if model.lab.isOwner {
                    Button { model.sheet = .addAdmin } label: { LabIconLabel(title: "Add admin", symbol: "person.badge.plus", iconSize: 13) }
                        .buttonStyle(.labPill(.main, .medium))
                }
            }
            GeometryReader { space in
                let wide = space.size.width >= 820
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        section("Owner and admins")
                        ForEach(members) { member($0, wide: wide) }
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            section("Hosts")
                            Text("Everybody with a booking that has not ended").font(.lab(.caption)).foregroundStyle(LabColor.muted)
                        }
                        .padding(.top, 10)
                        if hosts.isEmpty { noHosts }
                        ForEach(hosts) { host($0, wide: wide) }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }

    private func section(_ title: String) -> some View {
        Text(title).font(.lab(.small, .semibold)).foregroundStyle(LabColor.muted).accessibilityAddTraits(.isHeader)
    }

    private var noHosts: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("No hosts").font(.lab(.body, .semibold))
            Text(model.laptops.isEmpty ? "A booking makes somebody a host. Add a laptop first, then schedule a time."
                 : "A booking makes somebody a host. Schedule a time for them, or they ask for one.")
                .font(.lab(.small)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
            if model.laptops.isEmpty {
                Button("Add a laptop") { model.tab = .laptops; model.sheet = .addLaptop }.buttonStyle(.labPill(.white, .medium))
            } else {
                Button { model.sheet = .schedule } label: { LabIconLabel(title: "Schedule for somebody", symbol: "calendar", iconSize: 13) }
                    .buttonStyle(.labPill(.white, .medium))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .labCard()
    }

    private func member(_ p: LabPerson, wide: Bool) -> some View {
        let offered = p.offered == .owner ? "Asked to be owner" : p.offered == .admin ? "Asked to be admin" : ""
        let actions = LabAdminRules.personActions(p, iAmOwner: model.lab.isOwner, me: model.lab.myEmail)
        return row(p, wide: wide, empty: actions.isEmpty) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    LabTagChip(text: LabAdminRules.roleName(p.role))
                    if !offered.isEmpty { Text(offered).font(.lab(.caption, .semibold)).foregroundStyle(LabColor.amber).fixedSize() }
                }
                Text(p.offered == .admin ? "Manages the lab once they accept." : "Manages the lab and can use any free laptop.")
                    .font(.lab(.small)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
            }
        } buttons: {
            ForEach(Array(actions.enumerated()), id: \.offset) { button($0.element, p) }
        }
    }

    private func host(_ p: LabPerson, wide: Bool) -> some View {
        let now = model.now()
        let booking = LabAdminRules.booking(of: p)
        let actions = LabAdminRules.bookingActions(p.next, now: now)
        // Somebody with a booking who is also asked to be an admin is listed here.
        let membership = LabAdminRules.personActions(p, iAmOwner: model.lab.isOwner, me: model.lab.myEmail)
        return row(p, wide: wide, empty: actions.isEmpty && membership.isEmpty) {
            VStack(alignment: .leading, spacing: 0) {
                Text(LabAdminRules.hostLaptops(p, names: model.laptopNames)).font(.lab(.small, .semibold)).lineLimit(1)
                if let next = p.next {
                    Text(LabAdminRules.hostWhen(next, now: now)).font(.lab(.small)).foregroundStyle(LabColor.muted).lineLimit(1)
                }
                if p.offered == .admin { Text("Asked to be admin").font(.lab(.caption, .semibold)).foregroundStyle(LabColor.amber) }
            }
        } buttons: {
            ForEach(Array(membership.enumerated()), id: \.offset) { button($0.element, p) }
            if let booking { ForEach(Array(actions.enumerated()), id: \.offset) { bookingButton($0.element, booking, p) } }
        }
    }

    private func row<Middle: View, Buttons: View>(_ p: LabPerson, wide: Bool, empty: Bool, @ViewBuilder middle: () -> Middle,
                                                  @ViewBuilder buttons: () -> Buttons) -> some View {
        VStack(alignment: .trailing, spacing: 8) {
            HStack(spacing: 14) {
                LabAdminAvatar(name: p.name, email: p.email)
                VStack(alignment: .leading, spacing: 0) {
                    Text(LabAdminRules.person(p.name, p.email)).font(.lab(.body, .semibold)).lineLimit(1)
                    if !p.name.isEmpty { Text(p.email).font(.lab(.small)).foregroundStyle(LabColor.muted).lineLimit(1).truncationMode(.middle).help(p.email) }
                }
                .frame(width: wide ? 220 : 180, alignment: .leading)
                middle().frame(maxWidth: .infinity, alignment: .leading)
                if wide { HStack(spacing: 8) { buttons() } }
            }
            // A narrow window puts the buttons on a line of their own.
            if !wide && !empty { HStack(spacing: 8) { buttons() } }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(minHeight: 68)
        .labCard()
        .disabled(model.busy)
    }

    private func button(_ action: LabAdminRules.PersonAction, _ p: LabPerson) -> some View {
        let title: String
        switch action {
        case .handOver: title = "Hand over ownership"
        case .takeBackOffer: title = "Take back the offer"
        case .removeAdmin: title = "Remove as admin"
        case .remove: title = "Remove"
        }
        return pill(title, p, destructive: action == .remove) {
            switch action {
            case .handOver: model.sheet = .handOver
            case .takeBackOffer: Task { await model.takeBackOffer(p) }
            case .removeAdmin: model.askRemoveAdmin(p)
            case .remove: model.askRemove(p)
            }
        }
    }

    private func bookingButton(_ action: LabAdminRules.BookingAction, _ b: LabAdminBooking, _ p: LabPerson) -> some View {
        let title: String
        switch action {
        case .freeUp: title = "Free up"
        case .change: title = "Change"
        case .give: title = "Give"
        case .cancel: title = "Cancel booking"
        }
        return pill(title, p, destructive: action == .cancel) {
            switch action {
            case .freeUp: model.askFree(b.laptop, name: model.laptopName(b.laptop), who: b.who)
            case .change: model.sheet = .change(b)
            case .give: model.sheet = .give(b)
            case .cancel: model.askCancel(b)
            }
        }
    }

    private func pill(_ title: String, _ p: LabPerson, destructive: Bool, press: @escaping () -> Void) -> some View {
        Button(action: press) { Text(title).foregroundStyle(destructive ? LabColor.red : LabColor.ink) }
            .buttonStyle(.labPill(.white, .small))
            .fixedSize()
            .accessibilityLabel("\(title): \(LabAdminRules.person(p.name, p.email))")
    }
}
