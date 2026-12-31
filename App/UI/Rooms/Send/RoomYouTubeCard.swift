//
//  RoomYouTubeCard.swift
//  Greenroom Rooms
//
//  Upload to YouTube: one card for one recording. Draws `RoomYouTubeCard`, calls `RoomActions.youtube`.
//

import SwiftUI

/// Over the whole window, as Send is. Escape closes.
struct RoomYouTubeCardView: View {
    let card: RoomYouTubeCard
    /// A question is up over this card: Escape is its own.
    var questionUp = false
    let actions: RoomActions

    @State private var title: String
    @State private var description: String
    @State private var unlisted: Bool
    @State private var madeForKids: Bool?
    @State private var channelID: String
    /// Said once Upload was pressed with something missing.
    @State private var tried: Bool

    /// `tried`: a render\u{2019}s press of Upload.
    init(card: RoomYouTubeCard, questionUp: Bool = false, actions: RoomActions, tried: Bool = false) {
        self.card = card
        self.questionUp = questionUp
        self.actions = actions
        _title = State(initialValue: card.title)
        _description = State(initialValue: card.description)
        _unlisted = State(initialValue: card.unlisted)
        _madeForKids = State(initialValue: card.madeForKids)
        _channelID = State(initialValue: card.channelID)
        _tried = State(initialValue: tried)
    }

    private static let width: CGFloat = 470

    /// The channel picked here, or the card\u{2019}s once the channels are known.
    private var channel: RoomYouTubeCard.Channel? {
        card.channels.first { $0.id == channelID } ?? card.channels.first { $0.id == card.channelID } ?? card.channels.first
    }

    private var form: RoomYouTubeForm {
        RoomYouTubeForm(title: title, description: description, unlisted: unlisted, madeForKids: madeForKids,
                        channelID: channel?.id ?? "")
    }

    var body: some View {
        ZStack {
            Brand.sheetScrim.contentShape(Rectangle()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                ViewThatFits(in: .vertical) {
                    lines
                    ScrollView { lines.padding(.bottom, RoomsSpace.x4) }
                }
                // Outside the scroll: it is read where Upload is pressed, in the smallest window too.
                if card.stage == .ready {
                    Text(Self.certify).font(.rooms(.small)).foregroundStyle(Brand.muted).tint(Brand.liveText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, RoomsSpace.x8)
                        .padding(.top, RoomsSpace.x3)
                }
                if card.stage == .ready, tried, let missing = form.missing {
                    line(missing, color: Brand.red)
                        .padding(.horizontal, RoomsSpace.x8)
                        .padding(.top, RoomsSpace.x3)
                }
                buttons
                    .padding(.horizontal, RoomsSpace.x8)
                    .padding(.top, RoomsSpace.x4)
                    .padding(.bottom, RoomsSpace.x6)
            }
            .frame(width: Self.width, alignment: .leading)
            .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous))
            .padding(.vertical, RoomsSpace.x2)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .roomsAsks()
        .background {
            if !questionUp {
                Button("", action: actions.youtube.close).keyboardShortcut(.cancelAction).opacity(0)
                    .accessibilityHidden(true)
            }
        }
    }

    private var lines: some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x3) {
            Text("Upload to YouTube").roomsHeading(.page).accessibilityAddTraits(.isHeader)
            middle
        }
        .padding(.horizontal, RoomsSpace.x8)
        .padding(.top, RoomsSpace.x6)
        .frame(width: Self.width, alignment: .leading)
    }

    private func line(_ words: String, color: Color = Brand.ink2) -> some View {
        Text(words).font(.rooms(.body)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
    }

    private func small(_ words: String) -> some View {
        Text(words).font(.rooms(.small)).foregroundStyle(Brand.muted).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var middle: some View {
        if card.deleted { line(RoomGoneRules.youtubeWords, color: Brand.amber) }
        switch card.stage {
        case .signedOut: line("Sign in to Greenroom to connect your YouTube channel.")
        case .checking: line("Looking for your YouTube channel.")
        case .connect(let waiting):
            line(waiting ? "Finish connecting in your browser. This card follows."
                 : "Connect your YouTube channel once. Recordings then upload from here.")
        case .reconnect(let waiting):
            line(waiting ? "Finish connecting in your browser. This card follows." : "The YouTube connection has ended.")
        case .blocked(let why): line(why)
        case .ready: fields
        }
    }

    @ViewBuilder private var fields: some View {
        if let problem = card.problem { line(problem, color: Brand.red) }
        if card.edited { line(RoomYouTubeRules.editedLine) }
        if card.channels.count > 1, let channel {
            HStack(spacing: RoomsSpace.x2) {
                small("Channel")
                QuietMenuButton(channel.name) {
                    card.channels.map { one in
                        RoomsMenuRow(title: one.name, isChosen: one.id == channel.id) { channelID = one.id }
                    }
                }
            }
        } else if let channel {
            small("To \(channel.name)")
        }
        RoomsField(placeholder: "Title", text: $title)
        ZStack(alignment: .topLeading) {
            if description.isEmpty {
                Text("Description").foregroundStyle(Brand.placeholder).accessibilityHidden(true)
            }
            TextField("", text: $description, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(2...2)
                .accessibilityLabel("Description")
        }
        .font(.rooms(.body))
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Brand.quiet, in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
        question("Who can see it", [
            .init(title: "Private", isChosen: !unlisted) { unlisted = false },
            .init(title: "Unlisted", isChosen: unlisted) { unlisted = true },
        ])
        small(unlisted ? "Anyone with the link can watch." : "Only your channel\u{2019}s account can watch.")
        question("Made for kids", [
            .init(title: "No", isChosen: madeForKids == false) { madeForKids = false },
            .init(title: "Yes", isChosen: madeForKids == true) { madeForKids = true },
        ])
    }

    private func question(_ words: String, _ items: [RoomsSegments.Item]) -> some View {
        HStack(spacing: RoomsSpace.x3) {
            Text(words).font(.rooms(.body, .semibold))
            Spacer(minLength: 0)
            RoomsSegments(items: items)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words)
    }

    /// YouTube\u{2019}s own line, word for word, where Upload is pressed, with its pages as links.
    private static var certify: AttributedString {
        var text = AttributedString(YouTubeUploadRules.certifyLine)
        for (words, url) in [(YouTubeUploadRules.termsURL.absoluteString, YouTubeUploadRules.termsURL),
                             ("YouTube Terms of Service", YouTubeUploadRules.termsURL),
                             ("YouTube Community Guidelines", YouTubeUploadRules.guidelinesURL)] {
            if let range = text.range(of: words) {
                text[range].link = url
                text[range].underlineStyle = .single
            }
        }
        return text
    }

    private var buttons: some View {
        HStack(spacing: RoomsSpace.x2) {
            switch card.stage {
            case .signedOut: MainButton("Sign in", action: actions.youtube.signIn)
            case .connect(let waiting):
                if !waiting { MainButton("Connect YouTube", action: actions.youtube.connect) }
            case .reconnect(let waiting):
                if !waiting { MainButton("Reconnect YouTube", action: actions.youtube.connect) }
            case .ready:
                MainButton("Upload") {
                    tried = true
                    if form.missing == nil { actions.youtube.upload(form) }
                }
            case .checking, .blocked: EmptyView()
            }
            QuietButton(card.stage == .ready ? "Cancel" : "Close", action: actions.youtube.close)
        }
    }
}
