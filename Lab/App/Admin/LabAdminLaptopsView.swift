//
//  LabAdminLaptopsView.swift
//
//  The lab's laptops (LA13, LA14): free, booked or not ready, with Start session on a free and ready one. A row opens
//  the laptop.
//
import SwiftUI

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
                    let wide = space.size.width >= 860
                    ScrollView {
                        VStack(spacing: 10) {
                            ForEach(model.laptops) { row($0, wide: wide) }
                            ForEach(model.joining) { pending($0, wide: wide) }
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
        }
    }

    private var box: some View {
        Image(systemName: "laptopcomputer").labIcon(17)
            .frame(width: 44, height: 44)
            .background(LabColor.surface, in: RoundedRectangle(cornerRadius: LabRadius.note))
            .accessibilityHidden(true)
    }

    private func named(_ name: String, _ kind: String?, wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).font(.lab(.body, .semibold)).lineLimit(1).truncationMode(.middle).help(name)
            Text(kind ?? "").font(.lab(.small)).foregroundStyle(LabColor.muted).lineLimit(1)
        }
        .frame(width: wide ? 170 : 110, alignment: .leading)
    }

    private func row(_ p: LabAdminLaptopInfo, wide: Bool) -> some View {
        let said = LabAdminRules.laptopRow(p, week: model.thisWeek, me: model.lab.myEmail, now: model.now())
        let why = said.canStart ? model.events.startWhy(p.laptop) : nil
        let startWidth: CGFloat = 112
        return Button { Task { await model.open(laptop: p.laptop) } } label: {
            HStack(spacing: 14) {
                if wide { box }
                named(p.name, p.kind, wide: wide)
                LabAdminStatusTag(tag: said.tag).frame(width: 110, alignment: .leading)
                VStack(alignment: .leading, spacing: 1) {
                    if !said.line.isEmpty { Text(said.line).foregroundStyle(LabColor.muted) }
                    if !said.warn.isEmpty { Text(said.warn).font(.lab(.small, .semibold)).foregroundStyle(LabColor.amber) }
                    // The words; "Try again" lies above the row's button.
                    if let why { Text(why).foregroundStyle(LabColor.amber).padding(.bottom, 30) }
                    if !wide && p.behind == true { Text("Update available").foregroundStyle(LabColor.amber) }
                }
                .font(.lab(.small))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                if wide {
                    VStack(alignment: .leading, spacing: 1) {
                        if let version = p.version, !version.isEmpty { Text("Agent \(version)").foregroundStyle(LabColor.muted) }
                        if p.behind == true { Text("Update available").font(.lab(.small, .semibold)).foregroundStyle(LabColor.amber) }
                    }
                    .font(.lab(.small))
                    .frame(width: 110, alignment: .leading)
                }
                // The place of the row's own button, which lies above the row's.
                if said.canStart { Color.clear.frame(width: startWidth, height: 1) }
                Image(systemName: "chevron.right").labIcon(12, .semibold).foregroundStyle(LabColor.muted).frame(width: 20)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 16)
            .frame(minHeight: 80)
        }
        .labCardButton()
        .accessibilityLabel("Open \(p.name). \(said.tag.word). \(said.line) \(said.warn)")
        .overlay(alignment: .bottomLeading) {
            if why != nil {
                Button("Try again") { model.events.lookAgain() }.buttonStyle(.labPill(.white, .mini))
                    .padding(.leading, 16 + (wide ? 44 + 14 + 170 : 110) + 14 + 110 + 14).padding(.bottom, 10)
                    .accessibilityLabel("Look for \(p.name) again")
            }
        }
        .overlay(alignment: .trailing) {
            if said.canStart {
                Button("Start session") { model.events.start(p.laptop) }
                    .buttonStyle(.labPill(.white, .small)).fixedSize()
                    .unavailable(because: why).help(why ?? "Start a session on \(p.name)")
                    .accessibilityLabel("Start session on \(p.name)")
                    .frame(width: startWidth)
                    .padding(.trailing, 16 + 20 + 14)
            }
        }
    }

    private func pending(_ j: LabAdminJoining, wide: Bool) -> some View {
        let refused = j.state == "refused"
        return HStack(spacing: 14) {
            if wide { box }
            named(j.name, j.kind, wide: wide)
            LabAdminStatusTag(tag: .init(word: refused ? "Said no" : "Joining", dot: refused ? .busy : .amber, amber: !refused))
                .frame(width: 110, alignment: .leading)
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
