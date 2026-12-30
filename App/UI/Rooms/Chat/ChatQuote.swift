//
//  ChatQuote.swift
//  Greenroom Rooms
//
//  What an answer answers: over its words in the list, and over the box while one is being written. The name and the
//  line, with a small picture for a picture or video.
//

import SwiftUI

/// What a reply answers, as one block on top of it: a bar in that person\u{2019}s colour, their name, two lines of
/// what was said, and the picture if it was one.
struct RoomChatQuoteBlock: View {
    let quoted: RoomChatQuoted
    var picture: CGImage? = nil
    /// Inside your own green bubble.
    var onDark = false
    /// Goes to that line. nil when it isn\u{2019}t here.
    var press: (() -> Void)? = nil

    var body: some View {
        if let press {
            Button(action: press) { block.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityLabel(quoted.spoken)
                .accessibilityHint("Goes to it")
        } else {
            block.accessibilityElement(children: .ignore).accessibilityLabel(quoted.spoken)
        }
    }

    private var bar: Color {
        guard let name = quoted.name else { return onDark ? Brand.onAct.opacity(0.6) : Brand.muted }
        if name == "You" { return onDark ? Brand.onAct : Brand.act }
        let tint = RoomPersonColours.shared.tint(for: name)
        // Pale on the green bubble, deep on the sand.
        return onDark ? tint.color : Color(cgColor: RoomPanelArt.dark(tint))
    }

    private var block: some View {
        HStack(spacing: RoomsSpace.x2) {
            VStack(alignment: .leading, spacing: 1) {
                if let name = quoted.name {
                    Text(name).font(.rooms(.small, weight: 700)).lineLimit(1)
                }
                Text(quoted.words).font(.rooms(.small)).lineLimit(2).multilineTextAlignment(.leading)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let picture {
                RoomsFilledPicture(Image(decorative: picture, scale: 2)).frame(width: 40, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(onDark ? Brand.onAct : Brand.ink)
        .padding(.leading, RoomBubble.quoteLeading).padding(.trailing, RoomBubble.quoteTrailing)
        .padding(.vertical, RoomBubble.quoteDown)
        .background(onDark ? Brand.onAct.opacity(0.14) : Brand.quiet)
        .overlay(alignment: .leading) { bar.frame(width: RoomBubble.quoteBar) }
        .clipShape(RoundedRectangle(cornerRadius: RoomBubble.quoteCorner, style: .continuous))
    }
}

/// One bubble: as wide as its widest part, never narrower than a quote can be read in, never past the line.
struct RoomChatBubbleLayout: Layout {
    static let narrowest = RoomBubble.narrowest

    private func width(_ proposal: ProposedViewSize, _ subviews: Subviews) -> CGFloat {
        let ideal = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        return min(proposal.width ?? .infinity, max(Self.narrowest, ideal.rounded(.up)))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = width(proposal, subviews)
        let fitted = ProposedViewSize(width: width, height: nil)
        return CGSize(width: width, height: subviews.reduce(0) { $0 + $1.sizeThatFits(fitted).height })
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let fitted = ProposedViewSize(width: bounds.width, height: nil)
        var y = bounds.minY
        for view in subviews {
            view.place(at: CGPoint(x: bounds.minX, y: y), proposal: fitted)
            y += view.sizeThatFits(fitted).height
        }
    }
}

/// Reply, and the rest a line offers, by a right click too.
struct RoomChatLineMenu: ViewModifier {
    let line: RoomChatLine
    let actions: RoomActions?
    var screen: RoomChatOnScreen? = nil
    let press: (RoomChatLineButton, RoomActions) -> Void

    func body(content: Content) -> some View {
        if let actions, case let wanted = RoomChatRules.lineButtons(line, screen: screen), !wanted.isEmpty {
            content.roomsContextMenu(name: "More for this message") {
                wanted.map { button in RoomsMenuRow(title: button.words(line)) { press(button, actions) } }
            }
        } else {
            content
        }
    }
}
