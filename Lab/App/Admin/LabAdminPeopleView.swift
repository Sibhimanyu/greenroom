//
//  LabAdminPeopleView.swift
//
//  Who is in the lab, their role, what they may use and until when, and what the owner or an admin may change.
//
import SwiftUI

struct LabAdminPeopleView: View {
    @ObservedObject var model: LabAdminModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LabAdminHead(title: "People", sub: "\(model.people.count) in this lab") {
                Button { model.sheet = .addPerson } label: { LabIconLabel(title: "Add person", symbol: "person.badge.plus", iconSize: 13) }
                    .buttonStyle(.labPill(.main, .medium))
            }
            GeometryReader { space in
                let wide = space.size.width >= 940
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 14) {
                        Color.clear.frame(width: 38, height: 1)
                        Text("Name").frame(width: wide ? 220 : 180, alignment: .leading)
                        Text("Role").frame(width: 100, alignment: .leading)
                        Text("Access")
                        Spacer(minLength: 0)
                    }
                    .font(.lab(.caption, .medium))
                    .foregroundStyle(LabColor.muted)
                    .padding(.horizontal, 16)
                    .accessibilityHidden(true)
                    ScrollView {
                        VStack(spacing: 10) {
                            ForEach(model.people) { row($0, wide: wide) }
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
        }
    }

    private func row(_ p: LabPerson, wide: Bool) -> some View {
        let offered = p.offered == .owner ? "Asked to be owner" : p.offered == .admin ? "Asked to be admin" : ""
        let actions = LabAdminRules.personActions(p, iAmOwner: model.lab.isOwner, me: model.lab.myEmail)
        let buttons = ForEach(Array(actions.enumerated()), id: \.offset) { button($0.element, p) }
        return VStack(alignment: .trailing, spacing: 8) {
            HStack(spacing: 14) {
                LabAdminAvatar(name: p.name, email: p.email)
                VStack(alignment: .leading, spacing: 0) {
                    Text(LabAdminRules.person(p.name, p.email)).font(.lab(.body, .semibold)).lineLimit(1)
                    if !p.name.isEmpty { Text(p.email).font(.lab(.small)).foregroundStyle(LabColor.muted).lineLimit(1).truncationMode(.middle).help(p.email) }
                }
                .frame(width: wide ? 220 : 180, alignment: .leading)
                VStack(alignment: .leading, spacing: 4) {
                    LabTagChip(text: LabAdminRules.roleName(p.role))
                    if !offered.isEmpty { Text(offered).font(.lab(.caption, .semibold)).foregroundStyle(LabColor.amber).fixedSize() }
                }
                .frame(width: 100, alignment: .leading)
                Text(LabAdminRules.access(p, names: model.laptopNames, now: model.now()))
                    .font(.lab(.small)).foregroundStyle(LabColor.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if wide { HStack(spacing: 10) { buttons } }
            }
            // A narrow window puts the buttons on a line of their own.
            if !wide && !actions.isEmpty { HStack(spacing: 10) { buttons } }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(minHeight: 72)
        .labCard()
        .disabled(model.busy)
    }

    private func button(_ action: LabAdminRules.PersonAction, _ p: LabPerson) -> some View {
        let title: String
        switch action {
        case .handOver: title = "Hand over ownership"
        case .takeBackOffer: title = "Take back the offer"
        case .makeAdmin: title = "Make admin"
        case .makeHost: title = "Make host"
        case .changeAccess: title = "Change access"
        case .remove: title = "Remove"
        }
        return Button {
            switch action {
            case .handOver: model.sheet = .handOver
            case .takeBackOffer: Task { await model.takeBackOffer(p) }
            case .makeAdmin: Task { await model.makeAdmin(p) }
            case .makeHost: model.askMakeHost(p)
            case .changeAccess: model.sheet = .changeAccess(p)
            case .remove: model.askRemove(p)
            }
        } label: {
            Text(title).foregroundStyle(action == .remove ? LabColor.red : LabColor.ink)
        }
        .buttonStyle(.labPill(.white, .small))
        .fixedSize()
        .accessibilityLabel("\(title): \(LabAdminRules.person(p.name, p.email))")
    }
}
