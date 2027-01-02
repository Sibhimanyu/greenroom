//
//  LabAdminLaptopsView.swift
//
//  The lab's laptops in a table: online or not, battery, when last seen, who has it, the agent. A row opens the laptop.
//
import SwiftUI

private struct LabAdminColumns {
    /// A narrow window leaves out Last seen, Agent and the laptop's picture.
    let wide: Bool
    var name: CGFloat { wide ? 150 : 96 }
    var status: CGFloat { wide ? 110 : 96 }
    var battery: CGFloat { wide ? 100 : 92 }
    var free: CGFloat { wide ? 90 : 84 }
    let seen: CGFloat = 110, agent: CGFloat = 120
}

struct LabAdminLaptopsView: View {
    @ObservedObject var model: LabAdminModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LabAdminHead(title: "Laptops", sub: "\(model.laptops.count) in this lab") {
                if model.updateCount > 0 {
                    Button("Update all (\(model.updateCount))") { model.askUpdateAll() }.buttonStyle(.labPill(.quiet, .medium))
                }
                Button { model.sheet = .addLaptop } label: { LabIconLabel(title: "Add laptop", symbol: "plus", iconSize: 12) }
                    .buttonStyle(.labPill(.main, .medium))
            }
            if model.laptops.isEmpty && model.joining.isEmpty {
                LabAdminEmpty(symbol: "laptopcomputer", title: "No laptops yet", text: "Add the first one with the laptop next to you.")
            } else {
                GeometryReader { space in
                    let columns = LabAdminColumns(wide: space.size.width >= 940)
                    VStack(alignment: .leading, spacing: 8) {
                        header(columns)
                        ScrollView {
                            VStack(spacing: 10) {
                                ForEach(model.laptops) { row($0, columns) }
                                ForEach(model.joining) { pending($0, columns) }
                            }
                        }
                        .scrollBounceBehavior(.basedOnSize)
                    }
                }
            }
        }
    }

    private func header(_ c: LabAdminColumns) -> some View {
        HStack(spacing: 14) {
            if c.wide { Color.clear.frame(width: 44, height: 1) }
            Text("Name").frame(width: c.name, alignment: .leading)
            Text("Status").frame(width: c.status, alignment: .leading)
            Text("Battery").frame(width: c.battery, alignment: .leading)
            if c.wide { Text("Last seen").frame(width: c.seen, alignment: .leading) }
            Text("Now").frame(maxWidth: .infinity, alignment: .leading)
            if c.wide { Text("Agent").frame(width: c.agent, alignment: .leading) }
            Color.clear.frame(width: c.free + 34, height: 1)
        }
        .font(.lab(.caption, .medium))
        .foregroundStyle(LabColor.muted)
        .padding(.horizontal, 16)
        .accessibilityHidden(true)
    }

    private var box: some View {
        Image(systemName: "laptopcomputer").labIcon(17)
            .frame(width: 44, height: 44)
            .background(LabColor.surface, in: RoundedRectangle(cornerRadius: LabRadius.note))
            .accessibilityHidden(true)
    }

    private func named(_ name: String, _ kind: String?, width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).font(.lab(.body, .semibold)).lineLimit(1)
            Text(kind ?? "").font(.lab(.small)).foregroundStyle(LabColor.muted).lineLimit(1)
        }
        .frame(width: width, alignment: .leading)
    }

    private func row(_ p: LabAdminLaptopInfo, _ c: LabAdminColumns) -> some View {
        let said = LabAdminRules.laptopRow(p, week: model.thisWeek, now: model.now())
        let free = p.state == "in_use" || (p.missing != nil && (p.now != nil || p.session == true))
        return Button { Task { await model.open(laptop: p.laptop) } } label: {
            HStack(spacing: 14) {
                if c.wide { box }
                named(p.name, p.kind, width: c.name)
                LabAdminStatusTag(tag: said.tag).frame(width: c.status, alignment: .leading)
                Group {
                    if let battery = said.battery { LabAdminBattery(percent: battery, charging: said.charging) }
                    else { Text("Not known").font(.lab(.small)).foregroundStyle(LabColor.muted) }
                }
                .frame(width: c.battery, alignment: .leading)
                if c.wide { Text(said.seen).font(.lab(.small)).foregroundStyle(LabColor.muted).frame(width: c.seen, alignment: .leading) }
                VStack(alignment: .leading, spacing: 1) {
                    if !said.now.isEmpty { Text(said.now).foregroundStyle(LabColor.muted) }
                    if !said.warn.isEmpty { Text(said.warn).font(.lab(.small, .semibold)).foregroundStyle(LabColor.amber) }
                    if !c.wide && p.behind == true { Text("Update available").foregroundStyle(LabColor.amber) }
                }
                .font(.lab(.small))
                .frame(maxWidth: .infinity, alignment: .leading)
                if c.wide {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(p.version ?? "").foregroundStyle(LabColor.muted)
                        if p.behind == true { Text("Update available").font(.lab(.small, .semibold)).foregroundStyle(LabColor.amber) }
                    }
                    .font(.lab(.small))
                    .frame(width: c.agent, alignment: .leading)
                }
                // The place of the row's own button, which lies above the row's.
                Color.clear.frame(width: c.free, height: 1)
                Image(systemName: "chevron.right").labIcon(12, .semibold).foregroundStyle(LabColor.muted).frame(width: 20)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 16)
            .frame(minHeight: 80)
        }
        .labCardButton()
        .accessibilityLabel("Open \(p.name). \(said.tag.word). \(said.battery.map { "Battery \($0) percent. " } ?? "")\(said.now) \(said.warn)")
        .overlay(alignment: .trailing) {
            if free {
                Button("Free up") { model.askFree(p.laptop, name: p.name, who: p.now?.who ?? "") }
                    .buttonStyle(.labPill(.white, .small))
                    .accessibilityLabel("Free up \(p.name)")
                    .frame(width: c.free)
                    .padding(.trailing, 16 + 20 + 14)
            }
        }
    }

    private func pending(_ j: LabAdminJoining, _ c: LabAdminColumns) -> some View {
        let refused = j.state == "refused"
        return HStack(spacing: 14) {
            if c.wide { box }
            named(j.name, j.kind, width: c.name)
            LabAdminStatusTag(tag: .init(word: refused ? "Said no" : "Joining", dot: refused ? .busy : .amber, amber: !refused))
                .frame(width: c.status, alignment: .leading)
            Text(refused ? "The laptop refused to join. Run the join command again for a new code." : "Waiting for the yes on the laptop.")
                .font(.lab(.small)).foregroundStyle(LabColor.muted)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 80)
        .labCard()
        .accessibilityElement(children: .combine)
    }
}
