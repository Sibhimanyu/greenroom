//
//  RoomEditWordsView.swift
//  Greenroom Rooms
//
//  The recording as a page: who spoke, what they said, the questions that were shown and the long quiet parts.
//  Removed words stay, crossed out. Drag over words to pick them, click a sentence to pick it, click a
//  crossed-out word to bring it back.
//

import SwiftUI

/// The page cut into paragraphs.
struct RoomEditParagraph: Equatable, Identifiable {
    enum Kind: Equatable { case speech(String?), question(String) }
    /// The first word's index, and below zero for a question: the same paragraph keeps it when the pick moves.
    var id: Int
    var kind: Kind
    /// Indexes into the words.
    var words: [Int] = []
    /// A long quiet after the last word.
    var quiet: Double? = nil
    var text = ""
    /// Its speaker is said above it: not again when a paragraph was only cut in two.
    var named = false

    /// A paragraph this long ends at its next full stop, and one twice as long ends anyway: the page is built a
    /// paragraph at a time.
    static let long = 60

    /// Cut at another speaker, a long breath, a question shown, and at the end of the pick (the pill sits there).
    static func page(_ words: [RoomEditWord], questions: [RoomEditQuestion], pickEnd: Int?) -> [RoomEditParagraph] {
        var out: [RoomEditParagraph] = []
        var asked = questions.sorted { $0.at < $1.at }
        var current: [Int] = []
        var speaker: String?
        var lastKind: Kind?
        func close(quiet: Double? = nil) {
            guard let first = current.first else { return }
            out.append(RoomEditParagraph(id: first, kind: .speech(speaker), words: current, quiet: quiet,
                                         named: lastKind != .speech(speaker)))
            lastKind = .speech(speaker)
            current = []
        }
        var number = 0
        func question(_ name: String, _ text: String) {
            number += 1
            out.append(RoomEditParagraph(id: -number, kind: .question(name), text: text))
            lastKind = .question(name)
        }
        for (i, word) in words.enumerated() {
            while let next = asked.first, next.at <= word.start {
                close()
                question(next.name, next.text)
                asked.removeFirst()
            }
            if !current.isEmpty && word.speaker != speaker { close() }
            speaker = word.speaker
            current.append(i)
            let gap = i + 1 < words.count ? words[i + 1].start - word.end : 0
            if gap > RoomEditRules.quietOver { close(quiet: gap) }
            else if gap > 1.5, word.text.last.map({ ".?!".contains($0) }) ?? false { close() }
            else if i == pickEnd { close() }
            else if current.count >= 2 * long || (current.count >= long && word.text.last.map({ ".?!".contains($0) }) ?? false) {
                close()
            }
        }
        close()
        for next in asked { question(next.name, next.text) }
        return out
    }
}

private struct RoomEditWordFrames: PreferenceKey {
    static var defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

/// Words one after another, wrapping.
struct RoomEditFlow: Layout {
    var line: CGFloat = 8

    private func rows(_ subviews: Subviews, width: CGFloat) -> (points: [CGPoint], size: CGSize) {
        var x: CGFloat = 0, y: CGFloat = 0, tall: CGFloat = 0, widest: CGFloat = 0
        var points: [CGPoint] = []
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                y += tall + line
                x = 0
                tall = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += size.width
            widest = max(widest, x)
            tall = max(tall, size.height)
        }
        return (points, CGSize(width: widest, height: y + tall))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let size = rows(subviews, width: width).size
        return CGSize(width: width == .infinity ? size.width : width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, rows(subviews, width: bounds.width).points) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), anchor: .topLeading, proposal: .unspecified)
        }
    }
}

/// Where the words now on the page are, for dragging over them. Kept outside the view's state: it changes with
/// every scroll, and nothing is drawn from it.
private final class RoomEditWordPlaces {
    var frames: [Int: CGRect] = [:]
}

/// Draws `input` and nothing else, and is only drawn again when that changes: the playhead moves ten times a second.
struct RoomEditWordsView: View, Equatable {
    let input: RoomEditWordsInput
    let actions: RoomEditActions

    @State private var places = RoomEditWordPlaces()
    @State private var from: Int?

    static func == (a: Self, b: Self) -> Bool { a.input == b.input }
    private var frames: [Int: CGRect] { places.frames }

    var body: some View {
        if input.words.isEmpty {
            empty
        } else {
            ScrollView {
                page
                    .padding(.horizontal, 28)
                    .padding(.vertical, 26)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .coordinateSpace(name: "words")
                    .onPreferenceChange(RoomEditWordFrames.self) { places.frames = $0 }
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("words"))
                        .onChanged(drag)
                        .onEnded(release))
            }
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x3) {
            Text(title).roomsHeading(.sheet).accessibilityAddTraits(.isHeader)
            Text(line).font(.rooms(.body)).foregroundStyle(Brand.muted).fixedSize(horizontal: false, vertical: true)
            if input.wordsState == .ask {
                MainButton("Write the words", action: actions.writeWords).padding(.top, RoomsSpace.x2)
            }
            if RoomEditEngine.offersSpeechSettings(input.wordsState) {
                MainButton(RoomEditEngine.speechButton, action: actions.openSpeechSettings).padding(.top, RoomsSpace.x2)
            }
            if case .failed = input.wordsState {
                MainButton("Try again", action: actions.writeWords).padding(.top, RoomsSpace.x2)
            }
        }
        .padding(28)
    }

    private var title: String {
        switch input.wordsState {
        case .writing: return "Writing down the words"
        case .ask: return "No words yet"
        case .none, .failed, .ready: return "No words"
        }
    }

    private var line: String {
        switch input.wordsState {
        case .writing: return "They appear here when they are ready. The strip under the picture works now."
        case .ask: return "This Mac can write down what was said. It stays on this Mac. The strip under the picture works without them."
        case .none(let why), .failed(let why): return "\(why) The strip under the picture does everything."
        case .ready: return "Nothing was said. The strip under the picture does everything."
        }
    }

    private var page: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(RoomEditParagraph.page(input.words, questions: input.questions, pickEnd: input.picked?.upperBound)) { paragraph in
                VStack(alignment: .leading, spacing: 0) {
                    view(paragraph)
                    if let pick = input.picked, paragraph.words.contains(pick.upperBound),
                       input.canChange || input.canPicture || input.canSendPart { pill }
                }
            }
        }
    }

    @ViewBuilder private func view(_ paragraph: RoomEditParagraph) -> some View {
        switch paragraph.kind {
        case .question(let name):
            header(name.isEmpty ? "Someone asked" : "\(name) asked")
            Text(paragraph.text).font(.rooms(.heading, .semibold)).fixedSize(horizontal: false, vertical: true)
        case .speech(let speaker):
            if let speaker, paragraph.named { header(speaker) }
            RoomEditFlow(line: 6) {
                ForEach(paragraph.words, id: \.self) { i in word(i) }
                if let quiet = paragraph.quiet { chip(quiet, after: paragraph.words.last ?? 0) }
            }
            .padding(.bottom, 4)
        }
    }

    private func header(_ words: String) -> some View {
        Text(words).font(.rooms(.small, .semibold)).foregroundStyle(Brand.muted)
            .padding(.top, 14)
            .padding(.bottom, 4)
    }

    private func word(_ i: Int) -> some View {
        let word = input.words[i]
        let gone = RoomRanges.covers(word.start, word.end, in: input.removed)
        let picked = input.picked?.contains(i) ?? false
        return Text(word.text + " ")
            .font(.rooms(.heading))
            // Removed words stay readable (4.5 to 1), on the pick's green too; the line says they are gone.
            .foregroundStyle(gone ? (picked ? Brand.ink2 : Brand.muted) : Brand.ink)
            .padding(.vertical, 2)
            .overlay { if gone { Rectangle().fill(picked ? Brand.ink2 : Brand.muted).frame(height: 1).offset(y: 1) } }
            .background(picked ? Brand.sage : Color.clear)
            .background(GeometryReader { space in
                Color.clear.preference(key: RoomEditWordFrames.self, value: [i: space.frame(in: .named("words"))])
            })
            .accessibilityLabel(gone ? "\(word.text), removed" : word.text)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { actions.clickWord(i) }
    }

    private func chip(_ quiet: Double, after i: Int) -> some View {
        let start = input.words[i].end + 0.5
        let gone = RoomRanges.contains(start + 0.2, in: input.removed)
        return Button {
            if gone { actions.bringBack(start + 0.2) }
            else { actions.pick(start...max(start + 0.1, start + quiet - 1)) }
        } label: {
            Text("\(Int(quiet.rounded())) s quiet")
                .font(.rooms(.small, .semibold)).foregroundStyle(Brand.muted)
                .overlay { if gone { Rectangle().fill(Brand.muted).frame(height: 1) } }
                .padding(.horizontal, 10)
                .padding(.vertical, 2)
                .background(Brand.paper, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    /// One row; two where the card is narrow.
    private var pill: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 2) { removeAndFaster; pictureAndSend }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 2) { removeAndFaster }
                HStack(spacing: 2) { pictureAndSend }
            }
        }
        .padding(5)
        .background(Brand.act, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    @ViewBuilder private var removeAndFaster: some View {
        if input.canChange {
            pillButton("Remove", action: actions.remove)
            pillButton("Faster", action: actions.faster)
        }
    }

    @ViewBuilder private var pictureAndSend: some View {
        if input.canPicture { pillButton("Picture", action: actions.openPicture) }
        if input.canSendPart { pillButton("Send this part", action: actions.openSendPart) }
    }

    private func pillButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.rooms(.small, .semibold)).foregroundStyle(Brand.onAct)
                .padding(.horizontal, 11).frame(height: 38).contentShape(Rectangle()).fixedSize()
        }
        .buttonStyle(RoomsHoverStyle(corner: 19, fill: Brand.toastButton))
    }

    /// The word under a point, or the last one before it on its line.
    private func index(at point: CGPoint) -> Int? {
        if let hit = frames.first(where: { $0.value.contains(point) }) { return hit.key }
        let above = frames.filter { $0.value.minY <= point.y && ($0.value.maxY < point.y || $0.value.minX <= point.x) }
        return above.max { ($0.value.minY, $0.value.minX) < ($1.value.minY, $1.value.minX) }?.key
    }

    private func drag(_ value: DragGesture.Value) {
        if from == nil { from = frames.first { $0.value.contains(value.startLocation) }?.key }
        guard let from, abs(value.translation.width) + abs(value.translation.height) > 4,
              let to = index(at: value.location) else { return }
        actions.pickWords(min(from, to), max(from, to))
    }

    private func release(_ value: DragGesture.Value) {
        defer { from = nil }
        guard abs(value.translation.width) + abs(value.translation.height) <= 4 else { return }
        if let i = frames.first(where: { $0.value.contains(value.location) })?.key { actions.clickWord(i) }
        else { actions.pick(nil) }
    }
}
