//
//  ChatMessageView.swift
//  Greenroom Rooms
//
//  One message: its bubble or card with what it answers inside, and the buttons beside it.
//

import SwiftUI

/// Drawn again only when its own line changes: the room is drawn often and the list is long.
struct RoomChatMessageView: View, Equatable {
    let line: RoomChatLine
    let actions: RoomActions?
    let screen: RoomChatOnScreen?
    /// The line it answers when that is in this list, and its small picture.
    let answered: String?
    let picture: CGImage?
    let isMarked: Bool
    let goTo: (String) -> Void
    @State private var hovered = false
    @Environment(\.roomsOnGlass) private var onGlass
    @Environment(\.roomChatPointed) private var pointed
    /// Where the keyboard is on this line: the buttons\u{2019} place, or one of them.
    @FocusState private var key: Key?

    private enum Key: Hashable { case place, button(RoomChatLineButton) }

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.line == b.line && a.screen == b.screen && (a.actions == nil) == (b.actions == nil)
            && a.answered == b.answered && a.picture === b.picture && a.isMarked == b.isMarked
    }

    private var yours: Bool { line.mine && !line.quiet }

    var body: some View {
        VStack(alignment: yours ? .trailing : .leading, spacing: 4) {
            HStack(spacing: RoomsSpace.x1) {
                if yours { Spacer(minLength: 24); beside }
                bubble
                // A right click, and VoiceOver\u{2019}s actions of the line, offer what the buttons do.
                .modifier(RoomChatLineMenu(line: line, actions: actions, screen: screen, press: press))
                if !yours { beside; Spacer(minLength: 0) }
            }
            if RoomRunsOn.isLine(line) {
                Text(RoomRunsOn.sentAutomatically).font(.rooms(.small)).roomsQuietWords().padding(.horizontal, 10)
            }
            if line.sentInZoom {
                Text(RoomChatWords.sentInZoom).font(.rooms(.small)).roomsQuietWords().padding(.horizontal, 10)
            }
            if screen == .takenOff {
                Text(RoomChatScreen.takenOffWords).font(.rooms(.small)).roomsQuietWords().padding(.horizontal, 10)
            }
            if let actions, !line.quiet { asking(actions) }
        }
        .background(Brand.honey.opacity(isMarked ? 0.6 : 0), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onHover { hovered = $0 }
        .accessibilityElement(children: .contain)
    }

    /// The line itself, with what it answers inside it on top.
    @ViewBuilder private var bubble: some View {
        if let quote = line.quote, !line.quiet {
            // Words and emoji sit in your green bubble; a card with a picture or a file is white.
            let dark = yours && line.file == nil && line.toNames.isEmpty
            let shape = RoundedRectangle(cornerRadius: RoomBubble.corner, style: .continuous)
            RoomChatBubbleLayout {
                RoomChatQuoteBlock(quoted: RoomChatQuoted(quote), picture: picture, onDark: dark,
                                   press: actions == nil ? nil : answered.map { id in { goTo(id) } })
                    .padding([.top, .horizontal], RoomBubble.quoteOut)
                if line.file == nil && line.toNames.isEmpty {
                    words(inBubble: true)
                } else {
                    content.padding(8)
                }
            }
            .background(dark ? Brand.act : Brand.surface, in: shape)
            .overlay {
                if line.privateWith != nil && line.file == nil { shape.strokeBorder(Brand.amber, lineWidth: 1.5) }
            }
        } else {
            content
        }
    }

    @ViewBuilder private var content: some View {
        if let file = line.file {
            if let media = file.media, media.kind != .file {
                RoomChatMediaView(line: line, file: file, media: media, actions: actions)
            } else {
                fileCard(file)
            }
        } else if !line.toNames.isEmpty {
            RoomRunsOnTally(line: line)
        } else {
            words(inBubble: false)
        }
    }

    @ViewBuilder private func words(inBubble: Bool) -> some View {
        let big = RoomChatRules.isEmojiOnly(line.text)
        // In a bubble with a quote the ground and the edge are that bubble\u{2019}s.
        let plain = big || line.quiet || inBubble
        let shape = RoundedRectangle(cornerRadius: RoomBubble.corner, style: .continuous)
        Text(RoomChatRules.linked(line.text))
            .font(big ? .system(size: RoomBubble.emoji) : .rooms(line.quiet ? .small : .body))
            .foregroundStyle(line.quiet ? (onGlass ? Brand.ink : Brand.muted) : (yours && !big ? Brand.onAct : Brand.ink))
            .tint(yours ? Brand.onAct : Brand.liveText)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, inBubble || !plain ? RoomBubble.across : 0)
            .padding(.vertical, inBubble ? RoomBubble.quoteOut : plain ? 0 : RoomBubble.down)
            .background(plain ? Color.clear : (yours ? Brand.act : Brand.surface), in: shape)
            .overlay {
                if line.privateWith != nil && !plain { shape.strokeBorder(Brand.amber, lineWidth: 1.5) }
            }
    }

    /// One above the other: beside a picture there is room for one across.
    private var beside: some View {
        VStack(spacing: 0) {
            if let actions { RoomChatMediaSave(line: line, actions: actions) }
            buttons
        }
    }

    /// Made only for the line under the pointer or the keyboard: two on every line, unseen, were a fifth of
    /// opening Chat. Their place is always there, so nothing moves; the keyboard stops on it, which makes them; and
    /// VoiceOver has them as actions of the line.
    @ViewBuilder private var buttons: some View {
        if let actions, case let wanted = RoomChatRules.lineButtons(line, screen: screen), !wanted.isEmpty {
            let inRow = wanted.filter { !$0.isInMore }
            let inMore = wanted.filter(\.isInMore)
            Color.clear
                .frame(width: 28 * CGFloat(inRow.count + (inMore.isEmpty ? 0 : 1)), height: 28)
                .focusable(interactions: .activate)
                .focused($key, equals: .place)
                .accessibilityHidden(true)
                .overlay {
                    if hovered || key != nil || pointed == line.id {
                        HStack(spacing: 0) {
                            ForEach(inRow, id: \.self) { button in action(button, actions) }
                            if let first = inMore.first { more(inMore, actions).focused($key, equals: .button(first)) }
                        }
                    }
                }
        }
    }

    private func press(_ button: RoomChatLineButton, _ actions: RoomActions) {
        switch button {
        case .reply: actions.chatReply(line.id)
        case .ask: actions.askFromChat(line.id)
        case .takeOff: actions.audience.takeOffChat(line.id)
        case .putBack: actions.audience.showChat(line.id)
        }
    }

    private func more(_ buttons: [RoomChatLineButton], _ actions: RoomActions) -> some View {
        RoomsMenuButton(name: "More for this message", rows: {
            buttons.map { button in RoomsMenuRow(title: button.words(line), icon: button.icon) { press(button, actions) } }
        }) {
            RoomsIcon("ellipsis", small: true).foregroundStyle(Brand.muted).frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
    }

    /// A line that looks like a question offers it in words, all the time; once it is one, the line says so here.
    @ViewBuilder private func asking(_ actions: RoomActions) -> some View {
        if line.inQuestions {
            Text("In questions").font(.rooms(.small, weight: 700)).roomsQuietWords()
        } else if line.canAsk && RoomChatRules.looksLikeQuestion(line.text) {
            RoomsLinkButton("Make it a question") { actions.askFromChat(line.id) }
        }
    }

    private func action(_ button: RoomChatLineButton, _ actions: RoomActions) -> some View {
        Button { press(button, actions) } label: {
            RoomsIcon(button.icon, small: true).frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Brand.muted)
        .focused($key, equals: .button(button))
        .accessibilityLabel(button.words(line))
    }

    private func fileCard(_ file: RoomChatFile) -> some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x2) {
            HStack(spacing: RoomsSpace.x2) {
                RoomsIcon("doc", small: true).accessibilityHidden(true)
                Text(file.name).font(.rooms(.body, .semibold)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Text(file.size).font(.rooms(.small)).foregroundStyle(Brand.muted)
            }
            switch file.state {
            case .offered:
                HStack(spacing: RoomsSpace.x2) {
                    QuietButton("Save", size: .small, spoken: "Save \(file.name)") { actions?.chatSaveFile(line.id) }
                    QuietButton("Not now", size: .small, spoken: "Not now, \(file.name)") { actions?.chatSkipFile(line.id) }
                }
            case .busy(let percent):
                HStack(spacing: RoomsSpace.x2) {
                    Text("\(yours ? "Sending" : "Saving"), \(percent)%").font(.rooms(.small)).foregroundStyle(Brand.muted)
                    if line.id.hasPrefix("file:") {
                        QuietButton("Cancel", size: .small, spoken: "Cancel \(file.name)") { actions?.chatCancelFile(line.id) }
                    }
                }
            case .saved:
                QuietButton("Show in Finder", size: .small) { actions?.chatShowFile(line.id) }
            case .sent:
                if !yours && line.id.hasPrefix("file:") {
                    QuietButton("Save", size: .small, spoken: "Save \(file.name)") { actions?.chatSaveFile(line.id) }
                } else {
                    Text("Sent").font(.rooms(.small)).foregroundStyle(Brand.muted)
                }
            case .failed(let why):
                HStack(spacing: RoomsSpace.x2) {
                    Text(why).font(.rooms(.small)).foregroundStyle(Brand.red)
                    if yours && line.id.hasPrefix("file:") && why != RoomChatMediaRules.goneWords {
                        QuietButton("Try again", size: .small) { actions?.chatRetryFile(line.id) }
                    }
                }
            }
        }
        .padding(RoomsSpace.x3)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .environment(\.roomsOnCard, false)
    }
}
