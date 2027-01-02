//
//  RoomsIslandView.swift
//
//  The island in rooms: a black shape growing out of the notch, or a black capsule under the menu bar without one,
//  in the rooms\u{2019} type and buttons. It draws `RoomsIslandWords`; the queue and its timers are the controller\u{2019}s.
//

import SwiftUI
import AppKit

/// The island\u{2019}s widths. Its heights are what the words need.
enum RoomsIslandSize {
    static let go: CGFloat = 220
    static let countdown: CGFloat = 340
    static let countdownPicture: CGFloat = 420
    static let message: CGFloat = 360
    static let buttons: CGFloat = 440
    static let flare: CGFloat = 11
    static let corner: CGFloat = 22
    static let row: CGFloat = 44
    /// The x and the gap before it.
    static let close: CGFloat = 40

    static func width(_ words: RoomsIslandWords, look: Bool) -> CGFloat {
        switch words.style {
        case .go: return go
        case .countdown: return look ? countdownPicture : countdown
        case .message: return (words.choices.isEmpty ? message : buttons) + (words.close == nil ? 0 : close)
        }
    }
}

struct RoomsIslandView: View {
    @ObservedObject var model: NotchStatusModel

    private var notchHeight: CGFloat { model.notch?.height ?? 0 }
    private var hasNotch: Bool { model.notch != nil }

    var body: some View {
        VStack(spacing: 0) {
            if let words = RoomsIslandWords.from(model.content) { island(words) }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .coordinateSpace(name: "island")
        .environment(\.colorScheme, .dark)
    }

    private func island(_ words: RoomsIslandWords) -> some View {
        let width = RoomsIslandSize.width(words, look: model.countdownLook != nil)
        // Folded: exactly the notch.
        let folded = hasNotch && !model.shown && !model.reduceMotion
        let flare: CGFloat = hasNotch && !folded ? RoomsIslandSize.flare : 0
        let content = VStack(spacing: 0) {
            if hasNotch { Color.clear.frame(height: notchHeight) }
            row(words)
                .id(rowKind(words))
                .transition(.opacity)
                .padding(.horizontal, RoomsSpace.x4)
                .padding(.vertical, hasNotch ? RoomsSpace.x1 : RoomsSpace.x2)
                .padding(.bottom, hasNotch ? RoomsSpace.x2 : 0)
                .frame(minHeight: RoomsIslandSize.row)
        }
        .frame(width: folded ? model.notch!.width : width)
        .frame(height: folded ? notchHeight : nil, alignment: .top)
        .fixedSize(horizontal: false, vertical: true)
        .opacity(model.shown ? 1 : 0)
        .animation(model.reduceMotion ? .easeInOut(duration: 0.2)
                   : .easeOut(duration: 0.18).delay(model.shown ? 0.16 : 0), value: model.shown)
        let notched = IslandShape(flareRadius: flare, bottomRadius: RoomsIslandSize.corner)
        let pill = RoundedRectangle(cornerRadius: RoomsIslandSize.corner, style: .continuous)
        return Group {
            if hasNotch {
                content
                    // The words stay inside the black while it grows.
                    .mask { notched.padding(.horizontal, -flare) }
                    .background {
                        notched.fill(Brand.island).padding(.horizontal, -flare)
                            .shadow(color: Brand.island.opacity(model.shown ? 0.4 : 0), radius: 16, y: 5)
                    }
            } else {
                content
                    .clipShape(pill)
                    .background {
                        pill.fill(Brand.island).shadow(color: Brand.island.opacity(0.3), radius: 10, y: 4)
                    }
                    .opacity(model.shown ? 1 : 0)
                    .offset(y: !model.shown && !model.reduceMotion ? -14 : 0)
            }
        }
        .id(model.settle)
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("island")) }) { model.shape = $0 }
        .accessibilityElement(children: .contain)
    }

    private func rowKind(_ words: RoomsIslandWords) -> String {
        switch words.style {
        case .countdown: return "countdown"
        case .go: return "go"
        case .message: return words.title
        }
    }

    @ViewBuilder private func row(_ words: RoomsIslandWords) -> some View {
        switch words.style {
        case .countdown(let seconds):
            if let look = model.countdownLook { pictured(seconds, look, words) } else { counting(seconds, words) }
        case .go:
            HStack(spacing: RoomsSpace.x3) {
                Circle().fill(Brand.recordDot).frame(width: 10, height: 10).accessibilityHidden(true)
                Text(words.title).font(.rooms(.body, weight: 600)).foregroundStyle(Brand.onAct)
            }
        case .message:
            message(words)
        }
    }

    // MARK: A message

    @ViewBuilder private func message(_ words: RoomsIslandWords) -> some View {
        if words.stacked { stacked(words) } else if words.grid { grid(words) } else { line(words) }
    }

    /// The picture and all the words, then every answer under them.
    private func stacked(_ words: RoomsIslandWords) -> some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x3) {
            HStack(alignment: .top, spacing: RoomsSpace.x3) {
                if let still = words.still, let view = model.still?(still) {
                    // One box, whatever the screen\u{2019}s shape: the still fits inside it.
                    view.frame(width: 128, height: 80)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Brand.islandButton))
                        .accessibilityHidden(true)
                } else {
                    mark(words)
                }
                text(words, lines: nil).frame(maxWidth: .infinity, alignment: .leading)
                if words.waiting { ProgressView().controlSize(.small).accessibilityHidden(true) }
                cross(words)
            }
            // At the right where they fit in one row; else they wrap.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: RoomsSpace.x2) {
                    Spacer(minLength: 0)
                    answers(words)
                }
                IslandFlow(spacing: RoomsSpace.x2) { answers(words) }
            }
        }
        .padding(.vertical, RoomsSpace.x1)
    }

    private func answers(_ words: RoomsIslandWords) -> some View {
        ForEach(Array(words.choices.enumerated()), id: \.offset) { _, choice in
            button(choice, main: choice.chosen)
        }
    }

    /// The words, then every choice under them, wrapping.
    private func grid(_ words: RoomsIslandWords) -> some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x3) {
            HStack(spacing: RoomsSpace.x3) {
                mark(words)
                text(words, lines: 2).frame(maxWidth: .infinity, alignment: .leading)
                cross(words)
            }
            IslandFlow(spacing: RoomsSpace.x2) {
                ForEach(Array(words.choices.enumerated()), id: \.offset) { _, choice in
                    button(choice, main: choice.chosen)
                }
            }
        }
        .padding(.vertical, RoomsSpace.x1)
    }

    private func line(_ words: RoomsIslandWords) -> some View {
        ViewThatFits(in: .horizontal) {
            // One line with the buttons beside it, where all of it fits.
            HStack(spacing: 0) {
                mark(words)
                text(words, lines: 1).fixedSize().padding(.leading, RoomsSpace.x3)
                Spacer(minLength: RoomsSpace.x3)
                buttons(words)
                cross(words).padding(.leading, RoomsSpace.x2)
            }
            VStack(alignment: .leading, spacing: RoomsSpace.x3) {
                HStack(spacing: RoomsSpace.x3) {
                    mark(words)
                    text(words, lines: model.failureOpen ? nil : 2).frame(maxWidth: .infinity, alignment: .leading)
                    if isLong(words) {
                        Image(systemName: model.failureOpen ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10, weight: .bold)).foregroundStyle(Brand.islandMuted)
                            .accessibilityHidden(true)
                    }
                    cross(words)
                }
                .contentShape(Rectangle())
                .onTapGesture { if isLong(words) { model.failureOpen.toggle() } }
                .accessibilityAction(named: "Show all of it") { model.failureOpen.toggle() }
                if !words.choices.isEmpty {
                    HStack(spacing: RoomsSpace.x2) {
                        Spacer(minLength: 0)
                        buttons(words)
                    }
                }
            }
        }
    }

    private func isLong(_ words: RoomsIslandWords) -> Bool {
        IslandText.isLong(words.title) || IslandText.isLong(words.detail ?? "")
    }

    @ViewBuilder private func mark(_ words: RoomsIslandWords) -> some View {
        if words.still == .recorded, let view = model.still?(.recorded) {
            view.frame(width: 52, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .accessibilityHidden(true)
        } else if let number = words.number {
            // The same mark as on the display.
            RoomsDisplayMark(number: number, side: 28)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(words.markSpoken ?? "")
        } else {
            Image(systemName: words.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint(words.tone))
                .frame(width: 28, height: 28)
                .background(Brand.islandButton, in: Circle())
                .accessibilityHidden(true)
        }
    }

    private func tint(_ tone: IslandTone) -> Color {
        switch tone {
        case .plain: return Brand.onAct
        case .attention, .problem: return Brand.honey
        case .record: return Brand.recordDot
        }
    }

    private func text(_ words: RoomsIslandWords, lines: Int?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(words.title).font(.rooms(.small, weight: 600))
                .foregroundStyle(words.tone == .problem ? Brand.honey : Brand.onAct)
                .lineLimit(lines)
            if let detail = words.detail, !detail.isEmpty {
                // A long window\u{2019}s name: two lines, cut in the middle.
                Text(detail).font(.rooms(.small)).foregroundStyle(Brand.islandMuted)
                    .lineLimit(words.stacked ? 2 : lines).truncationMode(words.stacked ? .middle : .tail)
            }
            if let note = words.note {
                Text(note).font(.rooms(.small)).foregroundStyle(Brand.islandMuted).lineLimit(lines)
            }
            if let owed = words.owed {
                Text(owed).font(.rooms(.small, weight: 600)).foregroundStyle(Brand.onAct).lineLimit(lines)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private func buttons(_ words: RoomsIslandWords) -> some View {
        HStack(spacing: RoomsSpace.x2) {
            ForEach(Array(words.choices.enumerated()), id: \.offset) { index, choice in
                button(choice, main: index == 0)
            }
        }
        .fixedSize()
    }

    @ViewBuilder private func cross(_ words: RoomsIslandWords) -> some View {
        if let close = words.close { IslandCloseButton(reduceMotion: model.reduceMotion) { press(close) } }
    }

    @ViewBuilder private func button(_ choice: RoomsIslandWords.Choice, main: Bool) -> some View {
        if choice.busy {
            // Not a button: there is nothing to press until it is done.
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                pillWords(choice.label)
            }
            .foregroundStyle(Brand.islandMuted)
            .padding(.horizontal, RoomsSpace.x3)
            .frame(height: 28)
            .background(Brand.islandButton, in: Capsule())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(choice.spoken ?? choice.label)
        } else {
            Button { press(choice.press) } label: {
                pillWords(choice.label)
                    .foregroundStyle(choice.destructive || !main ? Brand.onAct : Brand.ink)
                    .padding(.horizontal, RoomsSpace.x3)
                    .frame(height: 28)
                    .background(choice.destructive ? Brand.red : (main ? Brand.onAct : Brand.islandButton), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(IslandPressStyle(reduceMotion: model.reduceMotion))
        }
    }

    private func pillWords(_ words: String) -> some View {
        Text(words).font(.rooms(.small, weight: 600)).lineLimit(1)
    }

    // MARK: The count down

    private func number(_ seconds: Int, size: RoomsTextSize) -> some View {
        Text("\(seconds)")
            .font(.rooms(size, weight: 640)).monospacedDigit()
            .foregroundStyle(Brand.onAct)
            .id(seconds)
            .transition(model.reduceMotion ? .opacity : .scale(scale: 0.3).combined(with: .opacity))
            .animation(model.reduceMotion ? .easeInOut(duration: 0.2)
                       : .spring(response: 0.35, dampingFraction: 0.6), value: seconds)
            .accessibilityLabel("Recording starts in \(seconds)")
    }

    private func counting(_ seconds: Int, _ words: RoomsIslandWords) -> some View {
        HStack(spacing: RoomsSpace.x3) {
            Circle().fill(Brand.recordDot).frame(width: 10, height: 10).accessibilityHidden(true)
            Text(words.title).font(.rooms(.body, weight: 600)).foregroundStyle(Brand.onAct)
            number(seconds, size: .title).frame(minWidth: 32)
            Spacer(minLength: 0)
            buttons(words)
        }
    }

    /// Bigger, with what will be recorded: it is not what the room shows.
    private func pictured(_ seconds: Int, _ look: IslandCountdownLook, _ words: RoomsIslandWords) -> some View {
        VStack(spacing: RoomsSpace.x3) {
            Group {
                if let picture = model.recordedPicture { picture() } else { Brand.stageDark }
            }
            .aspectRatio(16.0 / 9, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .background(Brand.stageDark)
            .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.smallTile, style: .continuous))
            .accessibilityLabel("\(IslandCountdownLook.words): \(look.layout)")
            HStack(spacing: RoomsSpace.x3) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(IslandCountdownLook.words).font(.rooms(.small, weight: 600)).foregroundStyle(Brand.onAct)
                    Text(look.layout).font(.rooms(.small)).foregroundStyle(Brand.islandMuted).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Circle().fill(Brand.recordDot).frame(width: 10, height: 10).accessibilityHidden(true)
                number(seconds, size: .title).frame(minWidth: 32)
                buttons(words)
            }
        }
        .padding(.top, RoomsSpace.x1)
    }

    private func press(_ press: RoomsIslandWords.Press) {
        switch press {
        case .cancelStart: model.onCancelStart?()
        case .retry: model.onAction?()
        case .close: model.onDismiss?()
        case .cancelCountdown: model.onCancelCountdown?()
        case .upload(let id): model.onUpload?(id)
        case .notNow(let id): model.onNotNow?(id)
        case .promptCancel(let id): model.onPromptCancel?(id)
        case .promptAlso(let id): model.onPromptAlso?(id)
        case .open(let id): model.onToastTap?(id)
        case .room(let press):
            if case .room(let card) = model.content { model.onRoomPress?(card.key, press) }
        }
    }
}

/// Down under the pointer, so a press is seen to have landed (`RoomsPillStyle`\u{2019}s look, deeper on black).
struct IslandPressStyle: ButtonStyle {
    var reduceMotion = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// The round x on a card: a small circle, easier to hit than it looks.
private struct IslandCloseButton: View {
    var reduceMotion: Bool
    var press: () -> Void
    @State private var under = false

    var body: some View {
        Button(action: press) {
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(under ? Brand.onAct : Brand.islandMuted)
                .frame(width: 22, height: 22)
                .background(Brand.islandButton, in: Circle())
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(IslandPressStyle(reduceMotion: reduceMotion))
        .onHover { under = $0 }
        .accessibilityLabel("Close")
    }
}

/// Left to right, onto the next row when the next one does not fit.
private struct IslandFlow: Layout {
    var spacing: CGFloat

    private func places(_ width: CGFloat, _ subviews: Subviews) -> (points: [CGPoint], height: CGFloat) {
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        let points = subviews.map { view -> CGPoint in
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { (x, y, row) = (0, y + row + spacing, 0) }
            defer { x += size.width + spacing; row = max(row, size.height) }
            return CGPoint(x: x, y: y)
        }
        return (points, y + row)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? RoomsIslandSize.buttons
        return CGSize(width: width, height: places(width, subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, places(bounds.width, subviews).points) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }
}
