//
//  LabAdminLaptopPageView.swift
//
//  One laptop (LA7): its health and recent history, its agent, what it can be asked to do. What shows in which state is
//  `LabAdminRules.laptopPage`; here it is only drawn.
//
import SwiftUI

struct LabAdminLaptopPageView: View {
    @ObservedObject var model: LabAdminModel

    var body: some View {
        if let data = model.laptopPage, data.laptop.laptop == model.openLaptop {
            page(data, LabAdminRules.laptopPage(data, now: model.now()))
        } else {
            VStack(alignment: .leading, spacing: 14) {
                back
                LabAdminReadView(model: model, tab: .laptops) { EmptyView() }
            }
        }
    }

    private var back: some View {
        Button { Task { await model.open(laptop: nil) } } label: { Image(systemName: "chevron.left").labIcon(13, .semibold) }
            .buttonStyle(.labPill(.quiet, .medium, round: true))
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Back to laptops")
    }

    private func page(_ data: LabAdminLaptopPageData, _ m: LabAdminRules.LaptopPage) -> some View {
        let p = data.laptop
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                back
                Text(p.name).labHeading(.page).lineLimit(1).accessibilityAddTraits(.isHeader)
                LabAdminStatusTag(tag: m.tag, fill: LabColor.quiet)
                Text(m.sub).foregroundStyle(LabColor.muted).lineLimit(2).padding(.top, 4)
                if let by = p.now.map({ LabAdminRules.scheduledWords(by: $0.scheduledBy, name: $0.scheduledByName, me: model.lab.myEmail) })
                    ?? data.next.map({ LabAdminRules.scheduledWords(by: $0.scheduledBy, name: $0.scheduledByName, me: model.lab.myEmail) }), !by.isEmpty {
                    Text("· " + by).foregroundStyle(LabColor.muted).lineLimit(1).padding(.top, 4)
                }
                Spacer(minLength: 8)
                Button("Rename") { model.sheet = .renameLaptop(id: p.laptop, name: p.name) }.buttonStyle(.labPill(.quiet, .medium))
            }
            GeometryReader { space in
                ScrollView {
                    HStack(alignment: .top, spacing: 16) {
                        VStack(spacing: 16) {
                            health(m)
                            if let on = m.stayOnline { stays(p, on) }
                            if !m.windows.isEmpty { muted(m.windows).frame(maxWidth: .infinity, alignment: .leading) }
                            recent(data)
                        }
                        VStack(spacing: 16) {
                            now(p, m)
                            wake(p, m)
                            booking(p, m)
                            agent(p, m)
                            ForEach(m.queued) { queued($0, laptop: p.laptop) }
                            actions(p, m)
                        }
                    }
                    .frame(minHeight: space.size.height, alignment: .top)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }

    private func card<C: View>(_ title: String, grow: Bool = false, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).labHeading(.section).accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(.horizontal, 20).padding(.vertical, 18)
        .frame(maxWidth: .infinity, maxHeight: grow ? .infinity : nil, alignment: .topLeading)
        .labCard()
    }

    private func muted(_ words: String) -> some View {
        Text(words).font(.lab(.small)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func note(_ n: LabAdminRules.Note) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(n.title).font(.lab(.small, .semibold))
            Text(n.text).font(.lab(.small)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(n.bad ? LabColor.redSoft : LabColor.surface, in: RoundedRectangle(cornerRadius: LabRadius.note))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func now(_ p: LabAdminLaptopInfo, _ m: LabAdminRules.LaptopPage) -> some View {
        if !m.states.isEmpty {
            card("Now") {
                ForEach(m.states, id: \.self) { Text($0).font(.lab(.small, .semibold)).fixedSize(horizontal: false, vertical: true) }
                if m.wakeScreen {
                    Button("Wake screen") { care("screen_on", p) }.buttonStyle(.labPill(.white, .small)).disabled(model.busy)
                }
            }
        }
    }

    @ViewBuilder private func wake(_ p: LabAdminLaptopInfo, _ m: LabAdminRules.LaptopPage) -> some View {
        if p.asleep == true || m.tryWake || !m.waking.isEmpty {
            card(p.asleep == true ? "Asleep" : "Offline") {
                if p.asleep == true { muted(LabWords.asleep(p.name) + ".") }
                if !m.waking.isEmpty { muted(m.waking) }
                if m.tryWake {
                    Button("Try to wake it") { care("wake", p) }.buttonStyle(.labPill(.white, .small)).disabled(model.busy)
                }
            }
        }
    }

    private func stays(_ p: LabAdminLaptopInfo, _ on: Bool) -> some View {
        card("Stays online") {
            Toggle("Stay online when plugged in", isOn: Binding(get: { on }, set: { new in Task { await model.setStayOnline(new, laptop: p.laptop) } }))
                .toggleStyle(.labSwitch).font(.lab(.small, .semibold)).disabled(model.busy)
            muted(on ? "Its screen still turns off and locks as its own settings say." : "It may go to sleep when nothing is running.")
        }
    }

    private func health(_ m: LabAdminRules.LaptopPage) -> some View {
        card("Health") {
            if !m.healthOld.isEmpty { Text(m.healthOld).font(.lab(.small, .semibold)).foregroundStyle(LabColor.amber) }
            if !m.health.isEmpty {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                    ForEach(m.health, id: \.label) { item in
                        HStack(spacing: 6) {
                            Text(item.label).lineLimit(1)
                            Spacer(minLength: 4)
                            if item.good && m.healthOld.isEmpty { Image(systemName: "checkmark").labIcon(11, .semibold).foregroundStyle(LabColor.liveText) }
                            Text(item.value).lineLimit(1).minimumScaleFactor(0.8)
                                .font(.lab(.small, item.good || item.warn ? .semibold : .regular))
                                .foregroundStyle(item.warn ? LabColor.amber : item.good && m.healthOld.isEmpty ? LabColor.liveText : LabColor.ink)
                        }
                        .font(.lab(.small))
                        .padding(.horizontal, 14).frame(height: 40)
                        .background(LabColor.surface, in: RoundedRectangle(cornerRadius: LabRadius.note))
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            if !m.healthSummary.isEmpty { muted(m.healthSummary) }
            if !m.lowDisk.isEmpty { Text(m.lowDisk).font(.lab(.small, .semibold)).foregroundStyle(LabColor.amber) }
            if m.health.isEmpty && m.healthSummary.isEmpty {
                muted(m.install ? "This agent does not report its health." : m.unknown ? "Nothing known yet." : "The laptop reports nothing here.")
            }
        }
    }

    private func recent(_ data: LabAdminLaptopPageData) -> some View {
        let rows = (data.requests ?? []).sorted { $0.asked > $1.asked }.prefix(5)
        return card("Recent history", grow: true) {
            if rows.isEmpty { muted("Nothing has been asked of this laptop yet.") }
            ForEach(Array(rows)) { r in
                let who = LabAdminRules.person(r.name, r.by ?? "")
                HStack(spacing: 12) {
                    Text(LabAdminRules.cap(LabAdminRules.when(r.done ?? r.asked, now: model.now())))
                        .font(.lab(.caption)).foregroundStyle(LabColor.muted).frame(width: 96, alignment: .leading)
                    LabAdminAvatar(name: r.name, email: r.by ?? "", size: 28)
                    (Text(who).font(.lab(.small, .semibold)) + Text(" " + LabAdminRules.careSaid(r)).font(.lab(.small)))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(LabColor.surface, in: RoundedRectangle(cornerRadius: LabRadius.note))
                .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder private func booking(_ p: LabAdminLaptopInfo, _ m: LabAdminRules.LaptopPage) -> some View {
        if let using = m.using {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(using.title).font(.lab(.body, .semibold))
                    muted(using.line)
                }
                Spacer(minLength: 8)
                Button("Free up") { model.askFree(p.laptop, name: p.name, who: using.name) }.buttonStyle(.labPill(.white, .medium))
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .labCard()
        }
    }

    private func agent(_ p: LabAdminLaptopInfo, _ m: LabAdminRules.LaptopPage) -> some View {
        card("Agent") {
            if let progress = m.progress {
                Text(progress.title).font(.lab(.body, .semibold))
                muted(progress.line)
                if !progress.steps.isEmpty {
                    muted("What the laptop does now:")
                    ForEach(Array(progress.steps.enumerated()), id: \.offset) { i, step in
                        Text("\(i + 1). \(step)").font(.lab(.small))
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 10) {
                        Text(p.version.map { "Version " + $0 } ?? "Version not known").font(.lab(.small, .semibold))
                        if !m.behind.isEmpty { Text(m.behind).font(.lab(.small, .semibold)).foregroundStyle(LabColor.amber) }
                    }
                    if !m.words.isEmpty { muted(m.words) }
                }
                if m.unknown { muted("Nothing known yet. It shows once the laptop checks in.") }
                if m.install {
                    muted("This agent is too old to take requests. Run the install command on the laptop once. After that it can be updated from here.")
                    ForEach(LabAdminInstall.commands(for: p.os)) { LabAdminCommandRow(command: $0) }
                }
                ForEach(Array(m.notes.filter(\.update).enumerated()), id: \.offset) { note($0.element) }
                if m.update != nil || m.restartAgent {
                    HStack(spacing: 10) {
                        if let update = m.update {
                            Button(update) { care("update", p) }.buttonStyle(.labPill(.main, .medium))
                                .accessibilityLabel("\(update) \(p.name)")
                        }
                        if m.restartAgent { Button("Restart agent") { care("restart_agent", p) }.buttonStyle(.labPill(.white, .medium)) }
                    }
                    .disabled(model.busy)
                }
            }
        }
    }

    private func queued(_ q: LabAdminRules.Queued, laptop: String) -> some View {
        card(q.title) {
            muted(q.text)
            Button(q.button) { Task { await model.cancelCare(q.id, laptop: laptop) } }
                .buttonStyle(.labPill(.white, .small)).disabled(model.busy)
        }
    }

    private func actions(_ p: LabAdminLaptopInfo, _ m: LabAdminRules.LaptopPage) -> some View {
        card(m.actions.isEmpty ? m.blockedTitle : "Actions", grow: true) {
            ForEach(Array(m.notes.filter { !$0.update }.enumerated()), id: \.offset) { note($0.element) }
            if m.actions.isEmpty { muted(m.blocked) }
            ForEach(m.actions, id: \.self) { verb in
                let words = LabAdminRules.action(verb)
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(words.name).font(.lab(.small, .semibold))
                        Text(words.what).font(.lab(.caption)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button { care(verb, p) } label: { Text(words.button).frame(minWidth: 56) }
                        .buttonStyle(.labPill(.quiet, .small))
                        .accessibilityLabel(words.name)
                        .disabled(model.busy)
                }
                .padding(.leading, 14).padding(.trailing, 12).padding(.vertical, 10)
                .background(LabColor.surface, in: RoundedRectangle(cornerRadius: LabRadius.note))
            }
            Spacer(minLength: 8)
            HStack(spacing: 12) {
                muted("Takes this laptop out of \(model.lab.name).")
                Spacer(minLength: 8)
                Button { model.askRemoveLaptop(p.laptop, name: p.name) } label: { Text("Remove from lab").foregroundStyle(LabColor.red) }
                    .buttonStyle(.labPill(.plain, .small))
            }
        }
    }

    private func care(_ verb: String, _ p: LabAdminLaptopInfo) {
        Task { await model.care(verb, laptop: p.laptop, name: p.name) }
    }
}
