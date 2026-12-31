//
//  RoomLivePage.swift
//  Greenroom Rooms
//
//  "Describe it", live: the whole window. Back at the left, Open room at the right, the room in the middle and the box
//  you talk or type into below it. The room starts empty and shows only what was spoken of. Nothing is made until
//  Open room (or Save changes, for a room you have), and nothing here records, shares or calls.
//

import SwiftUI

struct RoomLivePage: View {
    @StateObject private var model: RoomLiveModel
    let existing: RoomSetupPage?
    let actions: RoomActions
    let anotherRoomOpen: Bool
    let close: () -> Void
    /// False where a film or a test drives the clock itself.
    let ticks: Bool
    /// Stepped aside for a question or the layout editor: nothing shows that it is listening, so it does not.
    let aside: Bool

    @State private var pressed: RoomLiveScreen?
    @State private var reading = false
    @State private var leaving = false
    @State private var asking: RoomDeleteQuestion?
    /// What the question was worked out from, and so what a yes saves: an answer that comes meanwhile is not in it.
    @State private var agreed: [RoomChange] = []
    /// What stands over the box (a line and the chips), at its tallest so far: the screens make room once, and
    /// do not go back and forth as it comes and goes.
    @State private var over = CGSize.zero
    @FocusState private var typing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: @autoclosure @escaping () -> RoomLiveModel, existing: RoomSetupPage? = nil, actions: RoomActions,
         anotherRoomOpen: Bool = false, ticks: Bool = true, aside: Bool = false, close: @escaping () -> Void) {
        _model = StateObject(wrappedValue: model())
        self.existing = existing
        self.actions = actions
        self.anotherRoomOpen = anotherRoomOpen
        self.ticks = ticks
        self.aside = aside
        self.close = close
    }

    static let foot: CGFloat = 36, pillRow: CGFloat = 64, clear: CGFloat = 8

    var body: some View {
        VStack(spacing: 0) {
            title
            GeometryReader { space in content(space.size) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Brand.quiet)
        .background(RoomLiveTicker(running: ticks && model.moving) { model.step($0) })
        .background(keys)
        .overlay { overlays }
        .task { await model.look() }
        .onAppear {
            model.arrive()
            model.reduceMotion(reduceMotion)
            typing = true
        }
        .onChange(of: reduceMotion) { _, on in model.reduceMotion(on) }
        .onChange(of: model.somethingSaid, initial: true) { _, on in actions.unsaved(existing == nil ? .draft : .builder, on) }
        .onDisappear { model.leave() }
        .onChange(of: aside) { _, on in if on { model.stopListening() } }
        .onReceive(RoomLiveModel.away()) { model.stopListening() }
        // Closed, the window keeps its views: the page says for itself that nothing of it is left running.
        .onReceive(RoomLiveModel.window(NSWindow.willCloseNotification)) {
            model.shut()
            if !actions.setup.keepsDraft() { close() }
        }
        .onReceive(RoomLiveModel.window(NSWindow.didBecomeKeyNotification)) { model.arrive() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(existing.map { "Describe changes to \($0.room.name)" } ?? "Describe a new room")
    }

    private var title: some View {
        RoomsTitleBar {
            RoomsBackButton(title: name, action: back).accessibilityLabel("Back")
                .id(name).transition(.opacity)
                .animation(.easeInOut(duration: 0.25), value: name)
            RoomsBetaTag().roomsTip("Still being tested. Check the room before you use it.")
        } center: {
            EmptyView()
        } trailing: {
            MainButton(existing == nil ? "Open room" : "Save changes",
                       unavailable: anotherRoomOpen && existing == nil ? "Close the open room first"
                           : model.canOpen ? nil : "Say what your room is like first", action: open)
        }
    }

    /// What the room is to be called, as soon as they have said.
    private var name: String {
        model.state.now.said.contains(.name) ? model.state.now.room.name : existing?.room.name ?? "New room"
    }

    private func content(_ size: CGSize) -> some View {
        let box = min(760, size.width - 2 * RoomLiveLayout.side)
        let empty = model.bare
        let reserved = max(Self.pillRow, empty || over.height == 0 ? 0 : over.height + 2 * RoomsSpace.x3 + Self.clear)
        let stage = CGSize(width: size.width, height: max(120, size.height - RoomLiveBox.height - Self.foot - reserved))
        let drawn = RoomLiveStage(motion: model.motion, state: model.state, titles: model.state.titles, press: { screen in
            model.point(model.state.screens[screen]?.compactMap(\.known).first.map { RoomLiveSpot(screen: screen, role: $0) })
            pressed = screen
        }, point: model.point)
        return ZStack(alignment: .top) {
            if empty {
                VStack(spacing: RoomsSpace.x4) {
                    Text("What is your room like?").roomsHeading(.display).accessibilityAddTraits(.isHeader)
                    Text("Say it or type it. It takes shape here as you go.").font(.rooms(.input, .medium)).foregroundStyle(Brand.muted)
                }
                .multilineTextAlignment(.center)
                .frame(width: size.width, height: stage.height * 0.9)
                // Gone at once: fading, it would show through the first screen.
                .transition(.asymmetric(insertion: .opacity, removal: .identity))
            }
            VStack(spacing: 0) {
                drawn.frame(width: stage.width, height: stage.height)
                Spacer(minLength: 0)
            }
            VStack(spacing: RoomsSpace.x3) {
                Spacer(minLength: 0)
                VStack(spacing: RoomsSpace.x3) {
                    said
                    pills(box)
                }
                .frame(width: size.width)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { new in
                    over = CGSize(width: new.width, height: new.width == over.width ? max(over.height, new.height) : new.height)
                }
                RoomLiveBox(model: model, width: box, allWords: { reading = true }, focus: $typing)
                    // Under the box, in the foot: who is understanding.
                    .overlay(alignment: .bottomTrailing) {
                        RoomAssistantLine(models: model.assistantStatus.models, second: model.assistantStatus.second, choice: model.assistantStatus.choice,
                                          thinking: model.assistantStatus.thinking, choose: model.choose)
                            .padding(.trailing, RoomsSpace.x3)
                            .offset(y: 27)
                    }
                    .padding(.top, RoomsSpace.x3)
            }
            .padding(.bottom, Self.foot)
            .frame(width: size.width, height: size.height)
        }
        .onChange(of: stage, initial: true) { _, new in model.resize(new) }
        .animation(.easeOut(duration: 0.15), value: empty)
    }

    /// One quiet line over the box: what was not understood, a question, or why the microphone is off.
    @ViewBuilder private var said: some View {
        if let question = model.state.question {
            HStack(spacing: RoomsSpace.x2) {
                Text(question.words).font(.rooms(.body, .semibold))
                ForEach(question.options, id: \.title) { option in
                    QuietButton(option.title, size: .small) { model.press(option.commands) }.roomsOnCard()
                }
            }
        } else if let line = model.trouble ?? model.notice {
            HStack(spacing: RoomsSpace.x2) {
                Text(line).font(.rooms(.small, .medium)).foregroundStyle(Brand.muted).lineLimit(2)
                    .accessibilityAddTraits(.updatesFrequently)
                if model.trouble != nil && model.micRefused {
                    QuietButton("Open Settings", size: .small, action: model.openMicSettings).roomsOnCard()
                }
            }
            .padding(.horizontal, RoomsSpace.x8)
        }
    }

    @ViewBuilder private func pills(_ width: CGFloat) -> some View {
        let pills = RoomLivePill.pills(model.state, facts: model.draft.facts, editing: existing != nil)
        if !pills.isEmpty {
            RoomsFlow(spacing: 10) {
                ForEach(pills) { pill in
                    if pill.choices.isEmpty { chip(pill.title) }
                    else {
                        RoomsMenuButton(name: pill.title, rows: {
                            pill.choices.map { choice in
                                RoomsMenuRow(title: choice.title, isChosen: choice.chosen) { model.press(changes: [choice.change]) }
                            }
                        }) { chip(pill.title) }
                    }
                }
            }
            .frame(width: width + 80)
        }
    }

    private func chip(_ title: String) -> some View {
        Text(title).font(.rooms(.small, .semibold)).lineLimit(1)
            .padding(.horizontal, 17).frame(height: 40)
            .background(Brand.surface, in: Capsule())
            .contentShape(Capsule())
    }

    @ViewBuilder private var overlays: some View {
        if let screen = pressed, model.state.screens[screen] != nil {
            RoomLiveChoices(screen: screen, model: model) { pressed = nil }
        } else if reading {
            RoomLiveAllWords(model.draft.text, keep: model.rewrite) { reading = false }
        } else if leaving {
            RoomsDialog(RoomAskFirst.leaveBuilder(editing: existing != nil).prompt) { pick in
                leaving = false
                if pick == 0 { close() }
            }
        } else if let question = asking {
            RoomsDialog(question.prompt) { pick in
                asking = nil
                if pick == 0 { save() }
            }
        }
    }

    // MARK: Doing

    private func back() {
        if model.somethingSaid { leaving = true } else { close() }
    }

    private func open() {
        model.finishWords()
        guard model.canOpen else { return }
        if let existing {
            var facts = model.draft.facts
            facts.questionsLost = actions.setup.questionsLost()
            agreed = model.changes
            if let question = RoomChangeRules.apply(agreed, to: existing.room, facts).needsYes { asking = question } else { save() }
        } else if !anotherRoomOpen {
            actions.setup.make(model.state.now.room.name, model.changes)
            close()
        }
    }

    private func save() {
        guard let id = existing?.room.id else { return }
        _ = actions.setup.saveChanges(id, agreed)
        close()
    }

    /// Escape closes what is up, stops listening, then leaves; \u{2318}Z takes back a change when nothing is being typed.
    @ViewBuilder private var keys: some View {
        if !leaving && asking == nil {
            ZStack {
                Button("Back") {
                    if pressed != nil || reading { pressed = nil; reading = false }
                    else if model.listening { model.stopListening() }
                    else { back() }
                }
                .keyboardShortcut(.cancelAction)
                if model.typed.isEmpty && !reading {
                    Button("Undo") { model.undo() }.keyboardShortcut("z", modifiers: .command)
                }
            }
            .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
        }
    }
}

/// Pills in centred rows, as many to a row as fit.
struct RoomsFlow: Layout {
    var spacing: CGFloat = 8

    private func rows(_ width: CGFloat, _ subviews: Subviews) -> [[(Int, CGSize)]] {
        var rows: [[(Int, CGSize)]] = [[]], x: CGFloat = 0
        for (i, view) in subviews.enumerated() {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > width, !rows[rows.count - 1].isEmpty { rows.append([]); x = 0 }
            rows[rows.count - 1].append((i, size))
            x += size.width + spacing
        }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        let heights = rows(width, subviews).map { $0.map(\.1.height).max() ?? 0 }
        return CGSize(width: width, height: heights.reduce(0, +) + spacing * CGFloat(max(heights.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(bounds.width, subviews) {
            var x = bounds.midX - (row.reduce(0) { $0 + $1.1.width } + spacing * CGFloat(row.count - 1)) / 2
            for (i, size) in row {
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += (row.map(\.1.height).max() ?? 0) + spacing
        }
    }
}
