//
//  LabCrewPanel.swift
//
//  The side panel's Crew segment in a lab's session (CR47, CR49): who is in it, their roles, invite, who asks to join,
//  who asks for control, then Notes or Chat. Everything goes to the server (`LabLaptopSessions.say`), so the website
//  shows the same. Rules are `LabLiveModels.swift`.
//
import SwiftUI

struct LabCrewPanel: View {
    @ObservedObject var sessions: LabLaptopSessions
    let snapshot: LabLiveSnapshot
    /// The laptop the window shows, as the server knows it.
    let laptop: String
    var tagNames: [(tag: LabTag, name: String)] = []

    private enum Tab: String, CaseIterable { case notes, chat }
    @State private var tab = Tab.notes
    @State private var note = ""
    @State private var chat = ""
    /// nil: everyone.
    @State private var to: LabLivePerson?
    @State private var inviting = false
    @State private var email = ""
    @State private var role = LabLiveRole.moderator
    @State private var removing: String?
    @State private var seen = 0

    private var you: LabLiveSnapshot.You { snapshot.you }
    private var shown: LabLiveLaptop? { snapshot.laptops.first { $0.laptop == laptop } }

    var body: some View {
        VStack(spacing: 8) {
            waiting
            // A long crew scrolls; the notes keep their room.
            if snapshot.crew.count > 4 {
                ScrollView { people }.frame(height: 190)
            } else {
                people
            }
            if let refused = sessions.refused {
                Text(refused).font(.lab(.caption)).foregroundStyle(LabColor.red).frame(maxWidth: .infinity, alignment: .leading)
            }
            LabSegmented("Notes or chat", selection: $tab, options: Tab.allCases, size: .small) { t in
                Text(t == .notes ? "Notes" : unread > 0 ? "Chat (\(unread))" : "Chat")
            }
            .fullWidth()
            list
            if tab == .notes { noteField } else { chatField }
        }
        .onChange(of: tab) { _, _ in see() }
        .onChange(of: sessions.messages.last?.n) { _, _ in see() }
        .onAppear { see() }
    }

    private var unread: Int { tab == .chat ? 0 : LabLiveRules.unread(sessions.messages, after: seen, me: you.email) }

    private func see() { if tab == .chat { seen = sessions.messages.last?.n ?? seen } }

    private func write(_ what: String, _ body: [String: LabJSON] = [:]) { Task { await sessions.say(what, body) } }

    // MARK: Who asks

    @ViewBuilder private var waiting: some View {
        if you.mayTakeOver == true {
            Button("Take over as host") { write("host", ["do": .text("takeover")]) }.buttonStyle(.labPill(.main, .small))
        }
        if you.mayTakeBack == true {
            Button("Take back hosting") { write("host", ["do": .text("takeback")]) }.buttonStyle(.labPill(.main, .small))
        }
        if let l = shown, let asking = l.ask, l.control?.email == you.email {
            ask("\(asking.name) asks for control", yes: "Give control", no: "Keep control",
                answer: { write("control", ["laptop": .text(l.laptop), "do": .text($0 ? "yes" : "no")]) })
        }
        if you.role.isHost {
            ForEach(snapshot.knocks ?? []) { knock in
                ask("\(knock.name) asks to join", yes: "Let in", no: "Decline", answer: { yes in
                    write("answer", ["email": .text(knock.email), "yes": .flag(yes), "role": .text(LabLiveRole.moderator.rawValue)])
                })
            }
        }
    }

    private func ask(_ words: String, yes: String, no: String, answer: @escaping (Bool) -> Void) -> some View {
        LabPanelSection {
            Text(words).font(.lab(.small, .semibold)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Button(yes) { answer(true) }.buttonStyle(.labPill(.main, .mini))
                Button(no) { answer(false) }.buttonStyle(.labPill(.quiet, .mini))
            }
        }
    }

    // MARK: People

    private var people: some View {
        LabPanelSection {
            HStack {
                Text("Crew").font(.lab(.caption, .semibold)).foregroundStyle(LabColor.muted).accessibilityAddTraits(.isHeader)
                Spacer()
                if you.role.isHost {
                    Button(inviting ? "Cancel" : "Invite") { inviting.toggle() }.buttonStyle(.labPill(.quiet, .mini))
                }
            }
            if inviting { invite }
            ForEach(snapshot.crew) { person($0) }
        }
    }

    private var invite: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Their email", text: $email).textFieldStyle(.lab(height: 34)).onSubmit(send)
                .accessibilityLabel("Email to invite")
            HStack {
                LabMenuButton(name: "Role", rows: {
                    [LabLiveRole.operating, .moderator].map { r in .choice(r.title, id: r.rawValue, chosen: role == r) { role = r } }
                }) { chip(role.title) }
                .buttonStyle(.plain)
                Spacer()
                Button("Send invite", action: send).buttonStyle(.labPill(.main, .mini))
                    .unavailable(because: email.contains("@") ? nil : "Type an email.")
            }
        }
    }

    private func send() {
        let typed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard typed.contains("@") else { return }
        Task {
            if await sessions.say("crew", ["email": .text(typed), "role": .text(role.rawValue), "tz": .text(TimeZone.current.identifier)]) {
                email = ""
                inviting = false
            }
        }
    }

    private func chip(_ words: String) -> some View {
        HStack(spacing: 4) {
            Text(words)
            Image(systemName: "chevron.down").labIcon(9, .semibold)
        }
        .font(.lab(.caption, .semibold)).foregroundStyle(LabColor.muted).contentShape(Rectangle())
    }

    private func person(_ p: LabLiveCrew) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Circle().fill(p.here == true ? LabColor.live : LabColor.quietDeep).frame(width: 8, height: 8)
                    .accessibilityLabel(p.here == true ? "Here" : "Away")
                Text(p.email == you.email ? "\(p.name) (you)" : p.name).font(.lab(.small, .semibold)).lineLimit(1)
                Spacer(minLength: 4)
                if LabLiveRules.mayChange(p, you: you) {
                    LabMenuButton(name: "Role of \(p.name)", rows: {
                        [LabLiveRole.operating, .moderator].map { r in
                            .choice(r.title, id: r.rawValue, chosen: p.role == r) { write("crew/change", ["email": .text(p.email), "role": .text(r.rawValue)]) }
                        } + [LabMenuRow("Remove\u{2026}") { removing = p.email }]
                    }) { chip(p.role.title) }
                    .buttonStyle(.plain)
                } else {
                    Text(p.role.title).font(.lab(.caption)).foregroundStyle(LabColor.muted)
                }
            }
            if removing == p.email {
                HStack(spacing: 6) {
                    Text("Remove \(p.name)?").font(.lab(.caption))
                    Button("Remove") { removing = nil; write("crew/remove", ["email": .text(p.email)]) }.buttonStyle(.labPill(.quiet, .mini))
                    Button("Keep") { removing = nil }.buttonStyle(.labPill(.quiet, .mini))
                }
            }
        }
    }

    // MARK: Notes and chat

    private var list: some View {
        let messages = sessions.messages.filter { $0.kind == (tab == .notes ? "note" : "chat") }
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if messages.isEmpty {
                        Text(tab == .notes ? "No notes yet." : "No messages yet.").font(.lab(.small)).foregroundStyle(LabColor.muted).padding(.horizontal, 4)
                    }
                    ForEach(messages) { line($0).id($0.n) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: messages.last?.n) { _, n in if let n { proxy.scrollTo(n, anchor: .bottom) } }
        }
        .frame(maxHeight: .infinity)
    }

    private func line(_ m: LabLiveMessage) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if let t = m.t, t >= 0 { Text(LabConsoleRules.clock(ms: Int(t * 1000))).monospacedDigit() }
                Text(m.name)
                if let words = LabLiveRules.privately(m, me: you.email) { Text(words).foregroundStyle(LabColor.liveText) }
            }
            .font(.lab(.caption, .semibold)).foregroundStyle(LabColor.muted)
            Text(m.text).font(.lab(.small)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LabColor.surface, in: RoundedRectangle(cornerRadius: LabRadius.note, style: .continuous))
    }

    private var noteField: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                ForEach(tagNames, id: \.tag) { item in
                    Button { addNote(tag: item.name) } label: {
                        HStack(spacing: 4) { Text(item.name).lineLimit(1); Text(item.tag.keyLabel).foregroundStyle(LabColor.muted) }
                            .font(.lab(.caption, .semibold))
                            .padding(.horizontal, 8).frame(height: 28).background(LabColor.surface, in: Capsule())
                    }
                    .buttonStyle(.plain).help("Mark this moment: \(item.name)")
                }
            }
            if shown?.rec?.state != "on" { Text("Not saved with a recording.").font(.lab(.caption)).foregroundStyle(LabColor.muted) }
            field("Add a note", text: $note) { addNote(tag: nil) }
        }
    }

    private func addNote(tag: String?) {
        let text = LabLiveRules.note(note.trimmingCharacters(in: .whitespacesAndNewlines), tag: tag)
        guard !text.isEmpty else { return }
        Task { if await sessions.say("say", ["laptop": .text(laptop), "kind": .text("note"), "text": .text(text)]) { note = "" } }
    }

    private var chatField: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("To").font(.lab(.caption)).foregroundStyle(LabColor.muted)
                LabMenuButton(name: "To", above: true, rows: {
                    [LabMenuRow.choice("Everyone", id: "everyone", chosen: to == nil) { to = nil }]
                        + snapshot.crew.filter { $0.email != you.email }.map { p in
                            .choice(p.name, id: p.email, chosen: to?.email == p.email) { to = LabLivePerson(email: p.email, name: p.name) }
                        }
                }) { chip(to?.name ?? "Everyone") }
                .buttonStyle(.plain)
            }
            field("Message", text: $chat, send: sendChat)
            Text(LabLiveRules.chatLine(private: to != nil)).font(.lab(.caption)).foregroundStyle(LabColor.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func sendChat() {
        let text = chat.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        var body: [String: LabJSON] = ["laptop": .text(laptop), "kind": .text("chat"), "text": .text(text)]
        if let to { body["to"] = .text(to.email) }
        Task { if await sessions.say("say", body) { chat = "" } }
    }

    private func field(_ prompt: String, text: Binding<String>, send: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            TextField(prompt, text: text).textFieldStyle(.plain).onSubmit(send).accessibilityLabel(prompt)
            Button(action: send) { Image(systemName: "arrow.right").labIcon(13, .semibold) }
                .buttonStyle(.plain).foregroundStyle(LabColor.muted).accessibilityLabel("Send")
        }
        .padding(.horizontal, 16).frame(height: 40)
        .background(LabColor.surface, in: RoundedRectangle(cornerRadius: LabRadius.field, style: .continuous))
    }
}
