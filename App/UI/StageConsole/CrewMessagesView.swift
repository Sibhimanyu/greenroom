//
//  CrewMessagesView.swift
//  Greenroom
//
//  The Stage console's crew views, drawn from plain values (docs/specs/stage-cohost.md C8, C9): the notes thread (each note
//  with who wrote it, the time, the take time and the reactions; the host can react) and the Messages panel (a list of
//  conversations with unread counts, a thread, a composer). Nothing here talks to the service: the actions come in.
//
import SwiftUI

// MARK: - The notes thread

struct CrewNotesThread: View {
    let lines: [NoteLine]
    var react: (String, String, Bool) async -> String? = { _, _, _ in nil }
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { index, line in row(line).id(index) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: lines.count) { _, count in if count > 0 { proxy.scrollTo(count - 1, anchor: .bottom) } }
                .onAppear { if !lines.isEmpty { proxy.scrollTo(lines.count - 1, anchor: .bottom) } }
            }
            if let problem { Text(problem).font(.system(size: 11)).foregroundStyle(Brand.netText) }
        }
    }

    private func row(_ line: NoteLine) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(line.caption).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).lineLimit(1)
                if let take = line.take {
                    Text(take).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
            }
            Text(line.words).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            reactions(line)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func reactions(_ line: NoteLine) -> some View {
        if !line.reactions.isEmpty || line.crewId != nil {
            HStack(spacing: 4) {
                ForEach(line.reactions) { chip in
                    if line.crewId == nil { Text(chip.label).font(.system(size: 11)).foregroundStyle(.secondary) } else { chipView(chip, line) }
                }
                if let id = line.crewId { addMenu(id, line) }
            }
        }
    }

    private func chipView(_ chip: NoteReactions.Chip, _ line: NoteLine) -> some View {
        Button { toggle(line, chip.key, on: !chip.mine) } label: {
            Text(chip.label).font(.system(size: 11, weight: .medium)).monospacedDigit()
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Capsule().fill(chip.mine ? Brand.green.opacity(0.22) : Color.primary.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .help(chip.names)
    }

    private func addMenu(_ id: String, _ line: NoteLine) -> some View {
        Menu {
            ForEach(NoteReactions.set, id: \.key) { item in
                let mine = line.reactions.first { $0.key == item.key }?.mine ?? false
                Button { toggle(line, item.key, on: !mine) } label: { Text((mine ? "\u{2713} " : "") + item.emoji + " " + item.word) }
            }
        } label: {
            Image(systemName: "face.smiling").font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("React to this feedback")
    }

    private func toggle(_ line: NoteLine, _ key: String, on: Bool) {
        guard let id = line.crewId else { return }
        Task { problem = await react(id, key, on) }
    }
}

// MARK: - Messages

struct CrewMessagesPanel: View {
    let state: CrewMessagesState
    var send: (String, String) async -> String? = { _, _ in nil }
    var markRead: (String) -> Void = { _ in }
    /// The conversation open (a crew id), or nil for the list. A render can start inside one.
    @State var open: String?
    @State private var draft = ""
    @State private var problem: String?
    @State private var sending = false

    var body: some View {
        Group {
            if let id = open, let row = state.rows.first(where: { $0.id == id }) { threadView(row) } else { list }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // The list

    private var list: some View {
        Group {
            if state.rows.isEmpty {
                Text(CrewMessagesRules.noCrew).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView {
                    VStack(spacing: 2) { ForEach(state.rows) { rowView($0) } }
                }
            }
        }
    }

    private func rowView(_ row: CrewMessagesRules.Row) -> some View {
        Button { problem = nil; open = row.id } label: {
            HStack(alignment: .center, spacing: 8) {
                CrewAvatar(name: row.name)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(row.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        if let role = row.role { CrewRoleBadge(role: role) }
                        if row.left { Text("Left").font(.system(size: 10)).foregroundStyle(.secondary) }
                    }
                    Text(row.last).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                if let badge = CrewMessagesRules.badge(row.unread) { CrewCountBadge(text: badge) }
            }
            .padding(.vertical, 5).padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(row.name), \(row.unread) unread. \(row.last)")
    }

    // A thread

    private func threadView(_ row: CrewMessagesRules.Row) -> some View {
        let messages = CrewMessagesRules.thread(state.messages, with: row.id)
        let block = CrewMessagesRules.sendBlock(text: draft, left: row.left, connected: state.connected)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button { open = nil } label: { Label("Back", systemImage: "chevron.left").font(.system(size: 12, weight: .semibold)) }
                    .buttonStyle(.plain).foregroundStyle(Brand.link)
                Text(row.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                if let role = row.role { CrewRoleBadge(role: role) }
                Spacer(minLength: 0)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        if messages.isEmpty {
                            Text(CrewMessagesRules.emptyThread).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        ForEach(messages, id: \.id) { bubble($0).id($0.id) }
                    }
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: messages.last?.id) { _, id in if let id { proxy.scrollTo(id, anchor: .bottom) }; markRead(row.id) }
                .onAppear { if let id = messages.last?.id { proxy.scrollTo(id, anchor: .bottom) }; markRead(row.id) }
            }
            if row.left {
                Text(CrewMessagesRules.sendBlock(text: "x", left: true, connected: true) ?? "").font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
                HStack(alignment: .bottom, spacing: 6) {
                    TextField("Message \(row.name)", text: $draft, axis: .vertical)
                        .textFieldStyle(.plain).font(.system(size: 13)).lineLimit(1...4)
                        .padding(.horizontal, 8).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.07)))
                        .onSubmit { go(row) }
                    Button("Send") { go(row) }
                        .controlSize(.small)
                        .unavailable(because: block ?? (sending ? "Sending\u{2026}" : nil))
                        .help(block ?? "Sends a private message to \(row.name).")
                }
                if let problem { Text(problem).font(.system(size: 11)).foregroundStyle(Brand.netText) }
            }
        }
    }

    private func bubble(_ m: CrewRules.Message) -> some View {
        let mine = m.from.id == CrewRules.hostId
        return VStack(alignment: mine ? .trailing : .leading, spacing: 1) {
            Text(m.text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(mine ? Brand.green.opacity(0.2) : Color.primary.opacity(0.08)))
            Text(CrewMessagesRules.clock(m.at)).font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }

    private func go(_ row: CrewMessagesRules.Row) {
        let words = CrewMessagesRules.cleaned(draft)
        guard CrewMessagesRules.sendBlock(text: draft, left: row.left, connected: state.connected) == nil, !sending else { return }
        sending = true
        Task {
            let error = await send(row.id, words)
            sending = false
            problem = error
            if error == nil { draft = "" }
        }
    }
}

/// Where the Messages / Notes switch sits: two words, the second with the unread badge.
struct CrewTabs: View {
    @Binding var showsMessages: Bool
    let unread: Int
    var body: some View {
        HStack(spacing: 10) {
            tab("Feedback", on: !showsMessages) { showsMessages = false }
            tab("Messages", on: showsMessages, badge: CrewMessagesRules.badge(unread)) { showsMessages = true }
        }
    }

    private func tab(_ title: String, on: Bool, badge: String? = nil, _ pick: @escaping () -> Void) -> some View {
        Button(action: pick) {
            HStack(spacing: 4) {
                Text(title.uppercased()).font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(0.8)
                    .foregroundStyle(on ? Color.primary : Color.secondary)
                if let badge { CrewCountBadge(text: badge) }
            }
            .padding(.bottom, 2)
            .overlay(alignment: .bottom) { Rectangle().fill(on ? Color.primary.opacity(0.5) : .clear).frame(height: 1) }
        }
        .buttonStyle(.plain)
    }
}

private struct CrewAvatar: View {
    let name: String
    var body: some View {
        Text(String(name.first.map { String($0) } ?? "?").uppercased())
            .font(.system(size: 11, weight: .semibold)).frame(width: 24, height: 24)
            .background(Circle().fill(Color.primary.opacity(0.1)))
            .accessibilityHidden(true)
    }
}

private struct CrewRoleBadge: View {
    let role: String
    var body: some View {
        Text(NoteByline.roleTitle(role)).font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary)
            .padding(.horizontal, 4).padding(.vertical, 1)
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.2), lineWidth: 1))
    }
}

private struct CrewCountBadge: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 10, weight: .bold)).monospacedDigit().foregroundStyle(.white)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Capsule().fill(Brand.buttonFill))
    }
}
