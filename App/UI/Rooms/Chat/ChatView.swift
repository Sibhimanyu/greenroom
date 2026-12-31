//
//  ChatView.swift
//  Greenroom Rooms
//
//  The one chat, drawn in the card beside the picture, in its own window and (the messages only) on the people
//  screen. Plain values in, presses out; the words being typed live in `model.chatPanel.draft`.
//

import SwiftUI
import UniformTypeIdentifiers

/// The messages, newest at the bottom and kept in view unless you have scrolled up.
struct RoomChatList: View {
    let lines: [RoomChatLine]
    /// nil where nothing can be pressed (the people screen).
    var actions: RoomActions? = nil
    /// The audience screen\u{2019}s chat, while it is up: what can be taken off it or put back.
    var screen: RoomChatScreen? = nil

    @State private var atBottom = true
    @State private var missed = false
    /// The line a quote went to, marked for a moment.
    @State private var marked: String?

    var body: some View {
        let pictures = Dictionary(lines.compactMap { line in line.file?.poster.map { (line.id, $0) } },
                                  uniquingKeysWith: { first, _ in first })
        let here = Set(lines.map(\.id))
        return GeometryReader { space in
            ScrollViewReader { scroll in
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: RoomsSpace.x4) {
                        if let first = lines.first?.at {
                            Text(RoomChatRules.dayWords(first)).font(.rooms(.small)).roomsQuietWords()
                                .frame(maxWidth: .infinity)
                        }
                        ForEach(RoomChatRules.groups(lines)) { group in
                            RoomChatGroupView(group: group, actions: actions, screen: screen,
                                              pictures: pictures, here: here, marked: marked) { id in
                                scroll.scrollTo(id, anchor: .center)
                                marked = id
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { if marked == id { marked = nil } }
                            }
                        }
                        Color.clear.frame(height: 1).id("end")
                            .background(GeometryReader { end in
                                Color.clear.onChange(of: end.frame(in: .named("chat")).maxY, initial: true) { _, y in
                                    atBottom = y <= space.size.height + 24
                                    if atBottom { missed = false; if !lines.isEmpty { actions?.chatSeen() } }
                                }
                            })
                            // Far up, the list no longer draws its end at all.
                            .onDisappear { atBottom = false }
                    }
                    .frame(maxWidth: .infinity, minHeight: space.size.height,
                           alignment: lines.isEmpty ? .topLeading : .bottomLeading)
                }
                .coordinateSpace(name: "chat")
                .scrollBounceBehavior(.basedOnSize)
                .defaultScrollAnchor(.bottom)
                .onChange(of: lines.last?.id) { _, _ in
                    guard let last = lines.last else { return }
                    if atBottom || last.mine {
                        scroll.scrollTo("end", anchor: .bottom)
                        actions?.chatSeen()
                    } else {
                        missed = true
                    }
                }
                .overlay(alignment: .bottom) {
                    if missed {
                        QuietButton("New messages", icon: "arrow.down", size: .small) {
                            missed = false
                            scroll.scrollTo("end", anchor: .bottom)
                            actions?.chatSeen()
                        }
                        .environment(\.roomsOnCard, true)
                        .shadow(color: Brand.shadow, radius: 8, y: 4)
                    }
                }
            }
        }
    }
}

private struct RoomChatGroupView: View {
    let group: RoomChatGroup
    let actions: RoomActions?
    let screen: RoomChatScreen?
    /// The small pictures of this list\u{2019}s lines, its ids, and the one marked.
    let pictures: [String: CGImage]
    let here: Set<String>
    let marked: String?
    let goTo: (String) -> Void

    private var yours: Bool { group.mine && !group.quiet }
    private static let face = RoomBubble.face

    var body: some View {
        VStack(alignment: yours ? .trailing : .leading, spacing: RoomsSpace.x1) {
            header.padding(.leading, yours || group.quiet ? 0 : Self.face + RoomsSpace.x2)
            HStack(alignment: .bottom, spacing: RoomsSpace.x2) {
                if !yours && !group.quiet {
                    RoomsFace(face: group.lines[0].face, name: group.name,
                              fill: RoomPersonColours.shared.tint(for: group.name).color,
                              size: Self.face, font: .system(size: 12, weight: .semibold))
                }
                VStack(alignment: yours ? .trailing : .leading, spacing: RoomsSpace.x1) {
                    ForEach(group.lines) {
                        RoomChatMessageView(line: $0, actions: actions, screen: screen?.state($0.id),
                                            answered: $0.answersID.flatMap { here.contains($0) ? $0 : nil },
                                            picture: $0.answersID.flatMap { pictures[$0] }, isMarked: marked == $0.id,
                                            goTo: goTo)
                            .equatable().id($0.id)
                    }
                }
                .frame(maxWidth: .infinity, alignment: yours ? .trailing : .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: yours ? .trailing : .leading)
    }

    private var header: some View {
        HStack(spacing: 5) {
            if group.quiet {
                Text(group.heading).font(.rooms(.small, .semibold))
            } else if !group.mine {
                Text(group.lines[0].team ? group.name : RoomChatRules.firstName(group.name))
                    .font(.rooms(.small, weight: 700)).foregroundStyle(Brand.ink)
            }
            if let at = group.at { Text(at, style: .time).font(.rooms(.small)) }
            if let other = group.privateWith, !group.quiet {
                Text(group.mine ? "Only \(RoomChatRules.firstName(other))" : "Only you")
                    .font(.rooms(.small, weight: 700)).foregroundStyle(Brand.amber)
            } else if group.lines[0].partner != nil && !group.quiet && !group.lines[0].team {
                Text("Not to everyone").font(.rooms(.small, weight: 700)).foregroundStyle(Brand.amber)
            }
        }
        .roomsQuietWords()
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(group.heading + (group.at.map { ", " + $0.formatted(date: .omitted, time: .shortened) } ?? ""))
    }
}

/// The writing box\u{2019}s round Send, here and in "Add a question".
struct RoomSendButton: View {
    let send: () -> Void

    var body: some View {
        Button(action: send) {
            RoomsIcon("arrow.up", small: true).foregroundStyle(Brand.onAct)
                .frame(width: 38, height: 38)
                .background(Brand.act, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Send")
    }
}

/// What it answers, and the box, which says who it goes to.
struct RoomChatComposer: View {
    let panel: RoomChatPanel
    let actions: RoomActions
    @ObservedObject var draft: RoomChatDraft
    /// The small picture of what is being answered.
    var picture: CGImage? = nil

    private var takesFiles: Bool { RoomChatRules.takesFiles(panel) }
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x2) {
            if let problem = panel.problem {
                Text(problem).font(.rooms(.small, .semibold)).foregroundStyle(Brand.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !draft.files.isEmpty && !RoomChatRules.hasLeft(panel) {
                RoomChatPendingStrip(files: draft.files, drop: actions.chatDropPending)
            }
            field
        }
        .modifier(RoomChatPaste(active: typing && takesFiles, paste: actions.chatPaste))
        // Reply was pressed: the box takes the keyboard.
        .onChange(of: panel.replyingTo?.id) { _, id in if id != nil { typing = true } }
    }

    private var field: some View {
        let left = RoomChatRules.hasLeft(panel)
        let words = left ? RoomChatRules.leftBoxWords(RoomChatRules.firstName(panel.to?.name ?? ""))
            : RoomChatRules.boxWords(panel.to)
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return VStack(spacing: 0) {
            if let reply = panel.replyingTo { answering(reply) }
            HStack(spacing: RoomsSpace.x2) {
                // First, so it never stands beside the empty place Send keeps.
                if takesFiles {
                    RoomsMenuButton(name: "Send a picture or video", rows: {
                        var rows = [RoomsMenuRow(title: "Choose from this Mac\u{2026}") { actions.chatPickFile() }]
                        if NSPasteboard.general.availableType(from: [.png, .tiff, .fileURL]) != nil {
                            rows.append(RoomsMenuRow(title: "Paste") { _ = actions.chatPaste() })
                        }
                        return rows
                    }) {
                        RoomsIcon("paperclip", small: true).foregroundStyle(Brand.muted)
                            .frame(width: 32, height: 32).contentShape(Rectangle())
                    }
                }
                // The placeholder is drawn here so a render shows it, as in RoomsField.
                ZStack(alignment: .leading) {
                    // Theirs who left keeps what was typed, out of sight.
                    if draft.text.isEmpty || left { Text(words).foregroundStyle(Brand.muted).lineLimit(1).accessibilityHidden(true) }
                    TextField("", text: $draft.text)
                        .textFieldStyle(.plain)
                        .focused($typing)
                        .onSubmit { actions.sendChat(draft.text) }
                        // Escape lets go of the answer; with none it is the window\u{2019}s.
                        .onExitCommand(perform: panel.replyingTo == nil ? nil : { actions.chatReply(nil) })
                        .accessibilityLabel(words)
                        .opacity(left ? 0 : 1)
                        .disabled(left)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // There once there is something to send; its place is kept.
                RoomSendButton { actions.sendChat(draft.text) }
                .shown(!left && (!draft.files.isEmpty || !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            }
            .padding(.leading, takesFiles ? 9 : 18)
            .padding(.trailing, 5)
            .frame(height: 48)
        }
        .background(Brand.surface, in: shape)
        .clipShape(shape)
        .overlay { if panel.to != nil { shape.strokeBorder(Brand.amber, lineWidth: 1.5) } }
        // The box is white, so what hovers on it is not.
        .environment(\.roomsOnCard, false)
    }

    /// What is being answered, on top of the words, with a way to stop.
    private func answering(_ reply: RoomChatReply) -> some View {
        HStack(alignment: .top, spacing: 2) {
            RoomChatQuoteBlock(quoted: RoomChatQuoted(name: reply.name, words: reply.snippet), picture: picture)
            Button { actions.chatReply(nil) } label: {
                RoomsIcon(RoomsSymbol.close, small: true).frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Brand.muted)
            .accessibilityLabel("Stop replying")
        }
        .padding(.top, 8).padding(.leading, 8).padding(.trailing, 6)
    }
}

/// Under your line to a Moderator or Operator that went by the call.
enum RoomChatWords {
    static let sentInZoom = "Sent in Zoom"
}

private struct RoomChatScreenNote: View {
    var body: some View {
        HStack(spacing: 6) {
            RoomsIcon(VisibilitySymbol.everyoneSees(true).symbol!, small: true).accessibilityHidden(true)
            Text(RoomChatScreen.words).font(.rooms(.small, .semibold)).lineLimit(1).minimumScaleFactor(0.85)
        }
        .foregroundStyle(Brand.ink)
        .padding(.horizontal, 12).padding(.vertical, 5)
        .background(Brand.honey, in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

extension EnvironmentValues {
    /// A line drawn as if the pointer were on it, for off-screen pictures.
    @Entry var roomChatPointed: String? = nil
}

/// Messages over the box, taking dropped files when they can be sent.
struct RoomChatView: View {
    let model: RoomModel
    let actions: RoomActions
    /// In a short place the older lines fade out at the top rather than being cut. The chips stay whole.
    var fadesTop = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let panel = model.chatPanel
        let lines = RoomChatRules.lines(model.chat, with: panel.to?.id)
        return VStack(spacing: RoomsSpace.x3) {
            if !panel.people.isEmpty || !panel.conversations.isEmpty { RoomChatChips(panel: panel, actions: actions) }
            if panel.to?.shared == true {
                Text(RoomChatRules.teamWords).font(.rooms(.small)).roomsQuietWords().multilineTextAlignment(.center)
            }
            // Said once for the whole conversation, over the list so it never scrolls away.
            if panel.to == nil, model.audience?.chatScreen != nil { RoomChatScreenNote() }
            RoomChatList(lines: lines, actions: actions, screen: model.audience?.chatScreen)
                // Another conversation is another list: at its newest, and read from there.
                .id(panel.to?.id ?? "")
                .mask(VStack(spacing: 0) {
                    LinearGradient(colors: [fadesTop && !lines.isEmpty ? .clear : .black, .black],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: 28)
                    Color.black
                })
                .overlay(alignment: .top) {
                    if let to = panel.to, !to.shared, lines.isEmpty {
                        Text(RoomChatRules.onlyYouWords(to.name)).font(.rooms(.small)).roomsQuietWords()
                            .multilineTextAlignment(.center)
                    }
                }
            RoomChatComposer(panel: model.chatPanel, actions: actions, draft: model.chatPanel.draft,
                             picture: panel.replyingTo.flatMap { reply in lines.first { $0.id == reply.id }?.file?.poster })
        }
        .padding(.horizontal, RoomsSpace.x3)
        .padding(.bottom, RoomsSpace.x2)
        // The box grows and shrinks for a reply; the list is anchored at its foot.
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: panel.replyingTo?.id)
        .modifier(RoomChatDrop(takes: RoomChatRules.takesFiles(model.chatPanel), send: actions.chatSendFile))
    }
}

private struct RoomChatDrop: ViewModifier {
    let takes: Bool
    let send: (URL) -> Void

    func body(content: Content) -> some View {
        if takes {
            content.dropDestination(for: URL.self) { urls, _ in
                let files = urls.filter(\.isFileURL)
                files.forEach(send)
                return !files.isEmpty
            }
        } else {
            content
        }
    }
}
