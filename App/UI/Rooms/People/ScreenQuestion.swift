//
//  ScreenQuestion.swift
//  Greenroom Rooms
//
//  The one display being asked about: "What is this display?" for one this room has not met, "Show My screen again?"
//  for one it has, as a card over whatever the room\u{2019}s window shows. It takes no keyboard focus, and only its own
//  buttons close it. Also the big number put on displays that look alike.
//

import SwiftUI

extension View {
    /// Where the question goes. In a room it is a card over the picture at the top, so it never covers Let in or
    /// another button beside it. On every other page it has a strip of its own under the page, which gives up the
    /// height: no field or button is ever under it. The layouts are a card in the middle there.
    func screenQuestion(_ model: RoomModel?, actions: RoomActions, inRoom: Bool, escapes: Bool = false) -> some View {
        modifier(ScreenQuestionLayer(model: model, actions: actions, inRoom: inRoom, escapes: escapes))
    }
}

private struct ScreenQuestionLayer: ViewModifier {
    let model: RoomModel?
    let actions: RoomActions
    let inRoom: Bool
    let escapes: Bool

    /// Outside the room a press on "Choose" or "Something else" puts the layouts in the middle.
    private var middle: Bool {
        !inRoom && model?.audience?.ask.map { $0.id == model?.audience?.picking } == true
    }

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            if !inRoom, !middle, let model, ScreenQuestion.asks(model) {
                ScreenQuestion(model: model, actions: actions, strip: true, escapes: escapes)
            }
        }
        .overlay {
            if let model, inRoom || middle {
                GeometryReader { space in
                    // The one line above the picture has its own button.
                    // A short window gives the card what room there is under the header.
                    let under: CGFloat = space.size.height < 700 ? 68 : 84
                    let top: CGFloat = middle ? RoomsSpace.x6 : RoomNotice.current(model) != nil ? 148 : under
                    let bottom: CGFloat = middle ? RoomsSpace.x6 : 108
                    ScreenQuestion(model: model, actions: actions, escapes: escapes,
                                   maxHeight: max(240, space.size.height - top - bottom))
                        .padding(.top, top)
                        .padding(.horizontal, RoomsSpace.x6)
                        .frame(width: space.size.width, alignment: middle ? .center : .leading)
                }
            }
        }
    }
}

struct ScreenQuestion: View {
    static let pickWidth: CGFloat = 540

    let model: RoomModel
    let actions: RoomActions
    var strip = false
    /// Escape closes it only when nothing else wants the key.
    var escapes = false
    var maxHeight: CGFloat = 640
    /// The display just changed: a second press meant for the one before does nothing.
    @State private var turning = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        question.task(id: model.audience?.ask?.id) {
            guard let ask = model.audience?.ask, (ask.at ?? 1) > 1 else { turning = false; return }
            turning = true
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { turning = false }
        }
    }

    @ViewBuilder private var question: some View {
        if let audience = model.audience {
            if let ask = audience.ask {
                if strip { short(ask) }
                else if let last = ask.last, audience.picking != ask.id { again(ask, last) }
                else { pick(ask, audience) }
            } else if audience.saysMirrored {
                if strip { row("The displays are mirrored", RoomAudienceRules.mirrored, dismiss: later) { EmptyView() } }
                else { mirrored }
            }
        }
    }

    static func asks(_ model: RoomModel) -> Bool {
        model.audience.map { $0.ask != nil || $0.saysMirrored } ?? false
    }

    private var setup: RoomSetup { model.room.setup ?? RoomSetup() }

    private func answer(_ send: () -> Void) {
        actions.audience.pickDisplay(nil)
        send()
    }

    private func later() {
        answer { model.audience?.ask == nil ? actions.audience.dismissQuestion() : actions.audience.displayLater() }
    }

    /// The panel header\u{2019}s shape: which display at the left, close at the far right.
    private func header(_ ask: DisplayAsk, _ heading: String) -> some View {
        HStack(alignment: .top, spacing: RoomsSpace.x1) {
            VStack(alignment: .leading, spacing: RoomsSpace.x1) {
                Text(ask.name)
                    .font(.rooms(.small)).foregroundStyle(Brand.muted).lineLimit(1).truncationMode(.middle)
                    .accessibilityLabel([ask.name, RoomDisplaysRules.count(ask)].compactMap { $0 }.joined(separator: ", "))
                Text(heading).font(.rooms(.heading, weight: 640))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            .padding(.leading, RoomsSpace.x2)
            .padding(.top, RoomsSpace.x2)
            .frame(maxWidth: .infinity, alignment: .leading)
            RoomPanelButton(icon: RoomsSymbol.close, name: RoomDisplaysRules.askLater, hover: Brand.quiet, action: later)
        }
    }

    /// The first that fits: three across, or that scrolling in a short window.
    private func pick(_ ask: DisplayAsk, _ audience: RoomAudience) -> some View {
        ViewThatFits(in: .vertical) {
            pickCard(ask)
            pickCard(ask, scrolls: true)
        }
        .frame(maxHeight: maxHeight, alignment: .top)
    }

    private func pickCard(_ ask: DisplayAsk, scrolls: Bool = false) -> some View {
        let tiles = RoomDisplayTiles(setup: setup, current: ask.last.map { _ in role(ask) },
                                     recorded: RoomLayoutTiles.recordingDrawing(model.separate?.mode, own: setup.ownLayouts)) { role in
            answer { actions.audience.give(ask.id, role) }
        }
        return SecondCard(padding: RoomsSpace.x3, width: Self.pickWidth) {
            turns(ask)
            header(ask, RoomDisplaysRules.question(ask))
            Group {
                if scrolls {
                    ScrollView { tiles }.scrollBounceBehavior(.basedOnSize)
                } else {
                    tiles
                }
            }
            .modifier(Turning(on: turning, reduceMotion: reduceMotion))
        }
        .modifier(AskingCard(escapes: escapes, dismiss: later))
    }

    @ViewBuilder private func turns(_ ask: DisplayAsk) -> some View {
        if !ask.round.isEmpty {
            RoomDisplayTurns(ask: ask, setup: setup,
                             recorded: RoomLayoutTiles.recordingDrawing(model.separate?.mode, own: setup.ownLayouts))
        }
    }

    /// Which screen it was last time.
    private func role(_ ask: DisplayAsk) -> RoomScreenRole {
        if case .mine? = ask.last { return .mine(ask.role ?? "") }
        return .audience
    }

    /// A short window has the drawing small and the presses in one row, so nothing under the card is covered.
    private func again(_ ask: DisplayAsk, _ last: DisplayShow) -> some View {
        ViewThatFits(in: .vertical) {
            againCard(ask, last, small: false)
            againCard(ask, last, small: true)
        }
        .frame(maxHeight: maxHeight, alignment: .top)
    }

    private func againCard(_ ask: DisplayAsk, _ last: DisplayShow, small: Bool) -> some View {
        let title = RoomDisplaysRules.again(role(ask), in: setup.myScreens)
        let drawing = RoomShowDrawing(show: last, own: setup.ownLayouts,
                                      recorded: RoomLayoutTiles.recordingDrawing(model.separate?.mode, own: setup.ownLayouts))
        let presses = RoomPromptButtons(prompt: RoomAskFirst.displayAgain(ask.name, title), fillsWidth: !small) {
            againPressed($0, ask)
        }
        return SecondCard(padding: RoomsSpace.x3, width: small ? 440 : 400) {
            turns(ask)
            header(ask, title)
            drawing
                .frame(height: small ? 104 : nil)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, RoomsSpace.x2)
            if let who = RoomDisplaysRules.who(last) {
                Text(who).font(.rooms(.small)).foregroundStyle(Brand.muted)
                    .frame(maxWidth: .infinity, alignment: small ? .center : .leading)
                    .padding(.leading, small ? 0 : RoomsSpace.x2)
            }
            Group {
                if small {
                    HStack(spacing: RoomsSpace.x2) { presses }.fixedSize().frame(maxWidth: .infinity)
                } else {
                    VStack(spacing: RoomsSpace.x2) { presses }
                }
            }
            .modifier(Turning(on: turning, reduceMotion: reduceMotion))
        }
        .modifier(AskingCard(escapes: escapes) { answer { actions.audience.displayNotNow(ask.id) } })
    }

    private func againPressed(_ index: Int, _ ask: DisplayAsk) {
        switch index {
        case 0: answer { actions.audience.give(ask.id, role(ask)) }
        case 1: actions.audience.pickDisplay(ask.id)
        default: answer { actions.audience.displayNotNow(ask.id) }
        }
    }

    @ViewBuilder private func short(_ ask: DisplayAsk) -> some View {
        if ask.last != nil {
            let title = RoomDisplaysRules.again(role(ask), in: setup.myScreens)
            row(ask.name, title, dismiss: later) {
                RoomPromptButtons(prompt: RoomAskFirst.displayAgain(ask.name, title), size: .small) {
                    againPressed($0, ask)
                }
            }
        } else {
            row("\(ask.name) \(RoomDisplaysRules.pluggedIn)", RoomDisplaysRules.question(ask), dismiss: later) {
                MainButton(RoomDisplaysRules.choose, size: .small) { actions.audience.pickDisplay(ask.id) }
            }
        }
    }

    private var mirrored: some View {
        SecondCard(padding: RoomsSpace.x3) {
            HStack(alignment: .top, spacing: RoomsSpace.x1) {
                title("The displays are mirrored", RoomAudienceRules.mirrored)
                    .padding(.leading, 14)
                    .padding(.vertical, RoomsSpace.x2)
                RoomPanelButton(icon: RoomsSymbol.close, name: RoomDisplaysRules.askLater, hover: Brand.quiet,
                                action: later)
            }
        }
        .modifier(AskingCard(escapes: escapes, dismiss: later))
    }

    private func title(_ heading: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(heading).font(.rooms(.body, weight: 600))
            Text(text).font(.rooms(strip ? .small : .body)).foregroundStyle(Brand.muted)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row<Content: View>(_ heading: String, _ text: String, dismiss: @escaping () -> Void,
                                    @ViewBuilder _ buttons: () -> Content) -> some View {
        HStack(spacing: RoomsSpace.x3) {
            title(heading, text)
            HStack(spacing: RoomsSpace.x2) { buttons() }.fixedSize()
            RoomPanelButton(icon: RoomsSymbol.close, name: RoomDisplaysRules.askLater, hover: Brand.quiet,
                            action: later)
        }
        .padding(.horizontal, RoomsSpace.x6).padding(.vertical, RoomsSpace.x3)
        .background(Brand.surface.shadow(color: Brand.shadow, radius: 16))
        .modifier(AskingCard(escapes: escapes, dismiss: dismiss))
    }
}

/// The choices fade back in for the next display, and take no press until they have.
private struct Turning: ViewModifier {
    let on: Bool
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        content.opacity(on ? 0.25 : 1).allowsHitTesting(!on)
            .animation(on || reduceMotion ? nil : .easeOut(duration: 0.25), value: on)
    }
}

/// Every display of this asking, side by side: what the first was given, and which one is asked about now.
struct RoomDisplayTurns: View {
    let ask: DisplayAsk
    let setup: RoomSetup
    var recorded: [RoomRecordingViewRules.Tile]? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: RoomsSpace.x4) {
            ForEach(ask.round) { turn in
                let asked = turn.id == ask.id
                let words = RoomDisplaysRules.turn(turn, asked: ask.id, in: setup.myScreens)
                VStack(spacing: RoomsSpace.x1) {
                    face(turn, asked: asked)
                    Text(words).font(.rooms(.small, asked ? .semibold : .regular))
                        .foregroundStyle(asked ? Brand.ink : Brand.muted).lineLimit(1).truncationMode(.tail)
                }
                .frame(maxWidth: 120)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Display \(turn.number), \(turn.name), \(words)")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, RoomsSpace.x3).padding(.horizontal, RoomsSpace.x2)
        .background(Brand.quiet, in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
        .animation(RoomsMotion.animation(reduceMotion: reduceMotion), value: ask.id)
    }

    private func face(_ turn: DisplayTurn, asked: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: RoomsCorner.tag, style: .continuous)
        return ZStack {
            shape.fill(asked ? Brand.honey : Brand.surface)
            if let show = turn.show { RoomShowDrawing(show: show, own: setup.ownLayouts, recorded: recorded) }
            else { Text("\(turn.number)").font(.rooms(.heading, weight: 640)).foregroundStyle(asked ? Brand.ink : Brand.muted) }
        }
        .aspectRatio(16.0 / 9, contentMode: .fit)
        .frame(width: 96)
        .overlay(alignment: .topLeading) {
            if turn.show != nil {
                Text("\(turn.number)").font(.rooms(.small, .semibold)).foregroundStyle(Brand.ink)
                    .frame(width: 20, height: 20).background(Brand.surface, in: Circle()).offset(x: -6, y: -6)
            }
        }
    }
}

private struct AskingCard: ViewModifier {
    let escapes: Bool
    let dismiss: () -> Void

    func body(content: Content) -> some View {
        content
            .roomsAsks()
            .accessibilityElement(children: .contain)
            .accessibilityLabel("A display")
            .background {
                if escapes {
                    Button("", action: dismiss).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
                }
            }
    }
}

struct SecondCard<Content: View>: View {
    var padding = RoomsSpace.x5
    var width: CGFloat = 400
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x3) { content }
            .padding(padding)
            .frame(width: width)
            // The shadow is the card's alone: on the whole stack every button would cast one.
            .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Brand.surface)
                .shadow(color: Brand.shadow, radius: 24, y: 8))
    }
}

/// "What do you want on it?": one of My display\u{2019}s ready-made layouts, or nothing yet.
struct SecondDisplayStep: View {
    let ticked: [SecondPiece]
    let questions: Bool
    let back: () -> Void
    let show: ([SecondPiece]) -> Void

    var body: some View {
        SecondCard {
            Button(action: back) {
                HStack(spacing: 4) {
                    RoomsIcon("chevron.left", small: true)
                    Text("Back").font(.rooms(.small))
                }
                .foregroundStyle(Brand.muted).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Text("What do you want on it?").roomsHeading(.heading).fixedSize(horizontal: false, vertical: true)
            RoomMinePresets(pieces: ticked, questions: questions, pick: show)
            QuietButton("Leave it empty", fillsWidth: true) { show([]) }
        }
        .roomsAsks()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("What is on your display")
    }
}

struct ScreenNumber: View {
    static let side: CGFloat = 320
    let number: Int
    /// The one the card asks about now.
    var asked = false

    var body: some View {
        Text("\(number)")
            .font(.system(size: 200, weight: .bold)).foregroundStyle(asked ? Brand.ink : .white)
            .frame(width: Self.side, height: Self.side)
            .background(asked ? Brand.honey : Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 48))
    }
}
