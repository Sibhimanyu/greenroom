//
//  AudienceScreenView.swift
//  Greenroom Rooms
//
//  What the audience screen shows, drawn in the display's own shape: white, sand, honey and deep green. Live video is put
//  into the places `AudienceScreenLayout` names; nothing here is under 28 points.
//

import SwiftUI

/// The room's picture as it is drawn on the page; its file never changes, so its id says which.
struct RoomScreenPicture: Equatable {
    var id: String
    var image: CGImage
    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
}

struct AudienceScreenContent: Equatable {
    /// What is on the screen.
    var parts: Set<RoomAudiencePart> = []
    /// The question the host shows has the whole page.
    var questionTakesPage = false
    var roomName = ""
    /// The pictures there are (`RoomFaceShelf.revision`): the page is drawn again when one comes.
    var faces = 0
    /// The share\u{2019}s, or the recording\u{2019}s, width over its height.
    var screenAspect: CGFloat = 1.6
    /// The page's own size: the display's shape.
    var page = CGSize(width: 1920, height: 1080)
    /// The code to ask a question with, its link and the words under it.
    var link: String?
    var code: String?
    var address: String?
    /// Those with a place: everybody, or the few beside a share, in their order.
    var people: [RoomPeopleScreenPerson] = []
    var question: RoomQuestionLine?
    /// The one on screen first, then most votes first.
    var questions: [RoomQuestionLine] = []
    var chat: [RoomChatLine] = []
    /// A person\u{2019}s colour by name, for their line in the chat.
    var tints: [String: RoomTint] = [:]
    /// The room's picture, while it is the main part.
    var picture: RoomScreenPicture?
    /// The empty hall, behind the room's name while nothing is on the screen.
    var hall: RoomScreenPicture?
    /// A ready-made layout that was chosen: these keep their places with nothing to show, as placeholders.
    var empty: Set<RoomAudiencePart> = []

    /// The chat\u{2019}s messages are drawn apart, over the page, where they can move (`RoomChatFlow`).
    var chatApart = false

    /// Nothing chosen, or nothing there.
    var isResting: Bool { !questionTakesPage && places == AudienceScreenLayout.Arrangement() }
}

struct AudienceScreenView: View {
    /// The page under the live pictures, or the words over them.
    enum Layer { case under, over }
    let content: AudienceScreenContent
    let layer: Layer

    static func font(_ size: CGFloat, _ weight: CGFloat = 500) -> Font {
        Font(RoomsFont.named(size, weight: weight) as CTFont)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if layer == .under { under } else { over }
        }
        .frame(width: content.page.width, height: content.page.height, alignment: .topLeading)
        .foregroundStyle(Brand.ink)
        .environment(\.colorScheme, .light)
    }

    private func placed(_ rect: CGRect, @ViewBuilder _ inside: () -> some View) -> some View {
        inside().frame(width: rect.width, height: rect.height).offset(x: rect.minX, y: rect.minY)
    }

    private var round: RoundedRectangle { RoundedRectangle(cornerRadius: audienceCorner, style: .continuous) }

    @ViewBuilder private var under: some View {
        let places = content.places
        Brand.paper
        if content.questionTakesPage {
            thisQuestion
        } else if let alone = places.page {
            if content.empty.contains(alone) {
                Image(decorative: art(alone == .chat ? .chat : alone == .questions ? .question : .blank, content.page), scale: 1)
            } else { switch alone {
            case .chat: page("Chat") { chatRows(AudienceText.rooms.full(content.page), onItsOwn: true) }
            case .questions: page("Questions") { questionRows(AudienceText.rooms.full(content.page)) }
            default: codePage
            } }
        } else if content.isResting {
            resting
        } else {
            // Drawn with the page, once: whole, in a place of its own shape.
            if let picture = content.picture, let rect = places.screen {
                placed(rect) { Image(decorative: picture.image, scale: 1).resizable().scaledToFit().clipShape(round) }
            }
            ForEach(Array(zip(content.people, places.people)), id: \.0.id) { person, rect in
                placed(rect) {
                    Text(person.hasCamera ? "" : person.initials).font(Self.font(min(120, rect.height * 0.4), 560))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(person.hasCamera ? Brand.quiet : person.tint.color, in: round)
                }
            }
            if let rect = places.screen, content.empty.contains(.sharedScreen) || content.empty.contains(.picture) {
                held(content.empty.contains(.sharedScreen) ? .screen : .blank, rect)
            }
            // Everybody\u{2019}s places as one.
            if content.people.isEmpty, content.empty.contains(.people), let first = places.people.first {
                held(.people, places.people.reduce(first) { $0.union($1) })
            }
            if let rect = places.questions {
                if content.empty.contains(.questions) { held(.question, rect) }
                else { column("Questions", rect) { questionRows(AudienceText.rooms.panel(rect), grows: false) } }
            }
            if let rect = places.chat {
                if content.empty.contains(.chat) { held(.chat, rect) }
                else { column("Chat", rect) { chatRows(AudienceText.rooms.panel(rect), onItsOwn: false) } }
            }
            if let code = places.code {
                if content.empty.contains(.code) { held(.blank, code) }
                else { placed(code) { codeBlock(code.size) } }
            }
        }
    }

    private func art(_ kind: RoomPlaceholder, _ size: CGSize) -> CGImage {
        RoomPlaceholderArt.image(kind, room: content.roomName, size: size) ?? RoomPlaceholderArt.image(.blank, room: "", size: CGSize(width: 2, height: 2))!
    }

    private func held(_ kind: RoomPlaceholder, _ rect: CGRect) -> some View {
        placed(rect) { Image(decorative: art(kind, rect.size), scale: 1).resizable().clipShape(round) }
    }

    /// Nothing chosen, or nothing there: the mark and the room's name, never an empty frame. With the hall, the two
    /// stand on a plate of the page's own white in its lower corner, so the name reads whatever is behind it.
    @ViewBuilder private var resting: some View {
        if let hall = content.hall { restingInTheHall(hall.image) } else { restingPlain }
    }

    private func restingInTheHall(_ image: CGImage) -> some View {
        RoomsFilledPicture(Image(decorative: image, scale: 1))
            .clipShape(round)
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 36) {
                    RoomsMark(height: 110)
                    Text(content.roomName).font(Self.font(72, 560)).lineLimit(2)
                }
                .padding(.horizontal, 48).padding(.vertical, 36)
                .background(Brand.paper, in: round)
                .padding(48)
            }
            .padding(32)
            .frame(width: content.page.width, height: content.page.height)
    }

    private var restingPlain: some View {
        VStack(spacing: 48) {
            RoomsMark(height: 190)
            Text(content.roomName).font(Self.font(72, 560)).lineLimit(2).multilineTextAlignment(.center)
                .padding(.horizontal, 80)
        }
        .frame(width: content.page.width, height: content.page.height)
    }

    /// The names, on the people's pictures.
    @ViewBuilder private var over: some View {
        ForEach(Array(zip(content.people, content.places.people)), id: \.0.id) { person, rect in
            placed(rect) {
                ScreenNameTag(name: person.name, font: Self.font(34, 600), scale: 2)
                    .padding(min(24, rect.height * 0.08))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
        }
    }

    private func column(_ title: String, _ rect: CGRect, @ViewBuilder rows: () -> some View) -> some View {
        let chrome = AudienceText.chrome(rect)
        return placed(rect) {
            VStack(alignment: .leading, spacing: chrome.gap) {
                Text(title).font(Self.font(chrome.title, 600))
                rows().frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top).clipped()
            }
            .padding(chrome.padding)
            .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
            .background(Brand.quiet, in: round)
            .clipShape(round)
        }
    }

    /// The code in its place: the words beside it where it is wide, under it where it is tall.
    @ViewBuilder private func codeBlock(_ size: CGSize) -> some View {
        if let link = content.link {
            let wide = size.width > size.height
            let layout = wide ? AnyLayout(HStackLayout(spacing: 28)) : AnyLayout(VStackLayout(spacing: 16))
            layout {
                qr(link, side: wide ? min(150, size.height - 40) : min(220, size.width - 40, size.height - 100))
                if let code = content.code {
                    Text(code).font(Self.font(wide ? 64 : 48, 700)).lineLimit(1).minimumScaleFactor(0.5)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Brand.quiet, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
    }

    @ViewBuilder private func qr(_ link: String, side: CGFloat) -> some View {
        if let image = QRCodeImage.make(link, minimumPixels: Int(side)) {
            Image(nsImage: image).interpolation(.none).resizable().frame(width: side, height: side)
        }
    }

    private var thisQuestion: some View {
        Group {
            if let question = content.question {
                VStack(alignment: .leading, spacing: 36) {
                    if !question.asker.isEmpty {
                        Text("\(question.asker) asks").font(Self.font(40)).foregroundStyle(Brand.sage).lineLimit(1)
                    }
                    Text(question.text).font(Self.font(question.text.count > 180 ? 60 : 92, 560))
                        .lineLimit(9).minimumScaleFactor(0.6)
                }
                .foregroundStyle(Brand.paper)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("No question on screen yet").font(Self.font(56)).foregroundStyle(Brand.paper)
            }
        }
        .padding(130)
        .frame(width: content.page.width, height: content.page.height)
        .background(Brand.deep)
    }

    private func page(_ title: String, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 32) {
            Text(title).font(Self.font(84, 560))
            rows()
        }
        .padding(.horizontal, 110).padding(.vertical, 80)
        .frame(width: content.page.width, height: content.page.height, alignment: .topLeading)
        .background(Brand.quiet)
        .clipped()
    }

    /// As many as fit, most votes first; a long one ends at a word. When there are few the words are larger
    /// and the rows share the height.
    @ViewBuilder private func questionRows(_ box: AudienceText.Box, grows: Bool = true) -> some View {
        let most = AudienceText.rooms.most(AudienceText.questionLines, in: box)
        let shown = Array(content.questions.prefix(AudienceText.rooms.fitting(content.questions.map(\.text), in: box, lines: most)))
        let big = grows ? AudienceText.rooms.grown(shown.map(\.text), in: box, lines: most) : box
        VStack(spacing: AudienceText.spacing) {
            if shown.isEmpty {
                Text("No questions yet").font(Self.font(big.size)).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            ForEach(shown) { question in
                row(AudienceText.rooms.cut(question.text, in: big, lines: most),
                    question.askerAndVotes, big,
                    dark: question.isOnScreen, shares: grows)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// Newest at the bottom, whole messages; the bubbles leave out the oldest that do not fit.
    @ViewBuilder private func chatRows(_ plain: AudienceText.Box, onItsOwn: Bool) -> some View {
        let box = AudienceText.rooms.chat(plain, full: onItsOwn)
        if content.chat.isEmpty {
            Text(RoomAudienceRules.noChatLines).font(Self.font(box.size))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: onItsOwn ? .center : .topLeading)
        } else if content.chatApart {
            Color.clear
        } else {
            GeometryReader { space in
                if let made = bubbles(box, in: space.size, onItsOwn: onItsOwn) { still(made) }
            }
        }
    }

    /// The messages as the app\u{2019}s chat has them, drawn by `RoomPanelArt` as an own layout\u{2019}s are.
    private func bubbles(_ box: AudienceText.Box, in area: CGSize, onItsOwn: Bool) -> RoomPanelArt.ChatPieces? {
        func tint(_ name: String) -> RoomTint { content.tints[name] ?? .wheat }
        let lines = content.chat.suffix(AudienceText.chatMost).map { line in
            RoomPanelLine(id: line.id, name: line.name, text: line.text, tint: tint(line.name),
                          circle: line.name.isEmpty ? nil : RoomPanelCircle(initials: FaceTile.initials(line.name),
                                                                            picture: RoomFaceShelf.shared.image(line.face)),
                          mine: line.mine, at: line.at, quote: line.quote,
                          quoteTint: line.quote.flatMap { RoomChatQuoted($0).name }.map(tint) ?? .oat,
                          picture: line.picture)
        }
        return RoomPanelArt.bubbles(lines, area: area, text: box.size, name: box.name, quote: box.name,
                                    grow: onItsOwn ? min(AudienceText.growth, AudienceText.chatBiggest / box.size) : 1)
    }

    /// The pieces where they rest, for a page drawn whole.
    private func still(_ made: RoomPanelArt.ChatPieces) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(made.items.enumerated()), id: \.element.id) { index, item in
                ZStack(alignment: .bottomLeading) {
                    if let image = made.images[item.id] { Image(decorative: image, scale: 1) }
                    if let face = item.face, let image = made.images[face] { Image(decorative: image, scale: 1) }
                }
                .padding(.top, index == 0 ? 0 : item.gap)
            }
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
    }

    /// The chat as pieces: each message drawn once, and where they rest (the page\u{2019}s points, from its top left).
    @MainActor func chatPieces() -> (items: [RoomChatFlow.Item], images: [String: CIImage], area: CGRect, card: CGRect)? {
        let places = content.places
        let alone = places.page == .chat
        let area: CGRect, card: CGRect, plain: AudienceText.Box
        if alone {
            card = CGRect(origin: .zero, size: content.page)
            let top = 80 + AudienceText.rooms.lineHeight(84, 560) + 32
            area = CGRect(x: 110, y: top, width: content.page.width - 220, height: content.page.height - 80 - top)
            plain = AudienceText.rooms.full(content.page)
        } else if let rect = places.chat {
            let chrome = AudienceText.chrome(rect)
            card = rect
            let top = rect.minY + chrome.padding + AudienceText.rooms.lineHeight(chrome.title, 600) + chrome.gap
            area = CGRect(x: rect.minX + chrome.padding, y: top, width: rect.width - 2 * chrome.padding,
                          height: rect.maxY - chrome.padding - top)
            plain = AudienceText.rooms.panel(rect)
        } else {
            return nil
        }
        let box = AudienceText.rooms.chat(plain, full: alone)
        guard let made = bubbles(box, in: area.size, onItsOwn: alone) else { return nil }
        return (made.items, made.images.mapValues { CIImage(cgImage: $0) }, area, card)
    }

    /// On a page of their own the rows share the height; in a panel they are as tall as their words, from the top.
    private func row(_ text: String, _ by: String, _ box: AudienceText.Box, dark: Bool, shares: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text).font(Self.font(box.size, 540)).fixedSize(horizontal: false, vertical: true)
            if !by.isEmpty { Text(by).font(Self.font(box.name)).lineLimit(1).opacity(0.75) }
        }
        .padding(.horizontal, 32).padding(.vertical, AudienceText.rowPadding)
        .frame(maxWidth: .infinity, maxHeight: shares ? .infinity : nil, alignment: .leading)
        .foregroundStyle(dark ? Brand.paper : Brand.ink)
        .background(dark ? Brand.deep : Brand.paper, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
    }

    private var codePage: some View {
        HStack(spacing: 140) {
            VStack(alignment: .leading, spacing: 28) {
                Text("Ask a question").font(Self.font(116, 560))
                Text("Scan this, or open the address and type").font(Self.font(40))
                if let address = content.address { Text(address).font(Self.font(40, 600)) }
                if let code = content.code { Text(code).font(Self.font(128, 600)) }
            }
            .frame(width: 900, alignment: .leading)
            if let link = content.link {
                qr(link, side: 560).padding(32)
                    .background(Brand.paper, in: RoundedRectangle(cornerRadius: 40, style: .continuous))
            }
        }
        .fixedSize()
        .scaleEffect(min(1, content.page.width / 1840))
        .frame(width: content.page.width, height: content.page.height)
        .background(Brand.honey)
    }
}

extension AudienceScreenContent {
    /// Where each thing is.
    var places: AudienceScreenLayout.Arrangement {
        guard !questionTakesPage else { return AudienceScreenLayout.Arrangement() }
        // With nobody yet, the places people would have: the column beside a big picture, else one.
        var count = people.count
        if count == 0, empty.contains(.people) {
            count = RoomAudienceRules.peopleAreAColumn(parts) ? AudienceScreenLayout.faces(parts) : 1
        }
        return AudienceScreenLayout.arrange(page: page, parts: parts, people: count, aspect: screenAspect)
    }

    /// The colour at the page's edge, to carry on past it on a screen of another shape.
    var edge: Color {
        if questionTakesPage { return Brand.deep }
        switch places.page {
        case .chat, .questions: return Brand.quiet
        case .code: return Brand.honey
        default: return Brand.paper
        }
    }
}

extension AudienceText {
    /// Measured in the face the page is drawn in.
    @MainActor static let rooms = AudienceText { RoomsFont.named($0, weight: $1) as CTFont as NSFont }
}

/// The corner of everything on the page, the same as the video's in the composited picture.
private let audienceCorner: CGFloat = 36
