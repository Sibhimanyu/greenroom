//
//  RoomEditPage.swift
//  Greenroom Rooms
//
//  Editing: read the recording and cross things out. The picture with one strip for the whole recording under it,
//  and beside them a card: the words, Tidy up, Picture, the changes. Draws `RoomEditState`, calls `RoomEditActions`.
//

import AppKit
import SwiftUI

struct RoomEditPage: View {
    let state: RoomEditState
    let actions: RoomEditActions
    let picture: AnyView

    @State private var keys = RoomEditKeys()

    static let cardWidth: CGFloat = 404
    static let columnGap: CGFloat = 28

    var body: some View {
        VStack(spacing: 0) {
            titleBar
            GeometryReader { space in
                let card = min(Self.cardWidth, max(300, space.size.width * 0.35))
                let width = max(200, space.size.width - card - Self.columnGap - 2 * RoomsLayout.pageEdge)
                // The lines that can come under the buttons take their room from the picture, so nothing is cut off.
                let lines: CGFloat = (wordsFailed != nil ? 50 : 0) + (state.covered != nil ? 36 : 0) + (state.earlierShown ? 26 : 0) + (state.canStartAgain ? 44 : 0)
                let height = min(width * 9 / 16, max(120, space.size.height - 242 - lines))
                HStack(alignment: .top, spacing: Self.columnGap) {
                    left(width: width, height: height)
                    RoomEditCardView(state: state, actions: actions)
                        .frame(width: card)
                        .frame(maxHeight: .infinity)
                        .padding(.bottom, 28)
                }
                .padding(.horizontal, RoomsLayout.pageEdge)
                .padding(.top, 10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .roomsGround()
        .overlay {
            if let part = state.sendPart { RoomEditSendCard(part: part, actions: actions) }
        }
        .overlay {
            if state.asksStopAdding {
                RoomsDialog(RoomAskFirst.stopAdding) { actions.stopAdding($0 == 0) }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .roomEditCopySaved)) { note in
            ToastController.show("Copy saved", detail: note.object as? String ?? "")
        }
        .background(RoomPageWindow { [keys] in keys.window = $0 })
        .onAppear { keys.start(handle) }
        .onDisappear { keys.stop() }
    }

    /// Some words are on the page and the rest could not be written: said under the picture, as the card shows words.
    private var wordsFailed: String? {
        guard !state.words.isEmpty, case .failed(let why) = state.wordsState else { return nil }
        return why
    }

    private var titleBar: some View {
        RoomsTitleBar {
            TitleButton(title: state.name, icon: RoomsSymbol.back, spoken: "Done editing \(state.name)", action: actions.done)
        } center: {
            EmptyView()
        } trailing: {
            HStack(spacing: RoomsSpace.x2) {
                // Each is there once it can do something; the places are kept.
                QuietButton("Undo", icon: "arrow.uturn.backward", action: actions.undo).shown(state.canUndo)
                QuietButton("Redo", icon: "arrow.uturn.forward", action: actions.redo).shown(state.canRedo)
                if let on = state.reactions {
                    Toggle(RoomSetupRules.reactions, isOn: Binding(get: { on }, set: { _ in actions.toggleReactions() }))
                        .toggleStyle(.switch).tint(Brand.green).font(.rooms(.body, .semibold)).disabled(!state.canChange)
                    if on && state.canChange && !state.reactionChoices.isEmpty { chooseReactions }
                }
                if !state.changes.isEmpty { QuietButton(state.changeCount, action: actions.showChanges) }
                MainButton("Done", action: actions.done)
            }
        }
    }

    private var chooseReactions: some View {
        RoomsMenuButton(name: "Choose which", rows: reactionRows) {
            Text("Choose which").font(.rooms(.small, .semibold))
                .padding(.horizontal, 15)
                .frame(height: 36)
                .background(Brand.quiet, in: Capsule())
                .contentShape(Capsule())
        }
        .accessibilityLabel("Choose which reactions show")
    }

    private func reactionRows() -> [RoomsMenuRow] {
        state.reactionChoices.map { one in
            RoomsMenuRow(id: one.emoji, title: "\(one.emoji)  \(RoomsWords.count(one.count, "time", "times"))", isChosen: one.on,
                         stays: true, action: { actions.toggleReaction(one.emoji) })
        }
    }

    private func left(width: CGFloat, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Brand.night
                picture
                RoomEditOverlay(marks: state.marks, people: state.people, chosen: state.chosenBox, actions: actions)
            }
            // Always 16:9, or the boxes drawn over the picture would not sit where they land in it.
            .frame(width: height * 16 / 9, height: height)
            .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous))
            .frame(width: width)
            RoomEditStrip(state: state, actions: actions)
                .frame(width: width, height: 92)
                .padding(.top, 14)
            row.frame(width: width).padding(.top, 18)
            VStack(alignment: .leading, spacing: RoomsSpace.x2) {
                if state.covered != nil {
                    // In the hint's place: nothing is more pressing than a picture that is all covered.
                    Text(RoomEditState.coveredLine).font(.rooms(.small, .semibold)).foregroundStyle(Brand.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: RoomsSpace.x2) {
                        QuietButton("Go to it", size: .small, action: actions.goToCovered)
                        QuietButton("Take the hiding off", size: .small, action: actions.uncover)
                    }
                } else {
                    Text(state.hint).font(.rooms(.small)).foregroundStyle(Brand.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let why = wordsFailed {
                    HStack(spacing: RoomsSpace.x3) {
                        Text(why).font(.rooms(.small)).foregroundStyle(Brand.ink).lineLimit(2)
                        Spacer(minLength: 0)
                        QuietButton("Try again", size: .small, action: actions.writeWords).fixedSize()
                    }
                }
                if state.canStartAgain {
                    QuietButton(RoomEditState.startAgainTitle, size: .small, action: actions.startAgain)
                }
                if state.earlierShown {
                    Text(RoomEditState.earlierLine).font(.rooms(.small)).foregroundStyle(Brand.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(width: width - 4, alignment: .leading)
            .padding(.top, 14)
            .padding(.leading, 4)
            Spacer(minLength: 0)
        }
    }

    private var row: some View {
        HStack(spacing: 10) {
            Button(action: actions.play) {
                RoomsIcon(state.playing ? RoomsSymbol.pause : RoomsSymbol.play)
                    .foregroundStyle(Brand.onAct)
                    .frame(width: 44, height: 44)
                    .background(Brand.act, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(state.playing ? "Pause" : "Play")
            (Text(RoomEditRules.clock(state.shown)) + Text(" of \(RoomEditRules.clock(state.kept))").foregroundColor(Brand.muted))
                .font(.rooms(.body, .semibold)).lineLimit(1)
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                tools(icons: true)
                tools(icons: false)
            }
        }
    }

    private func tools(icons: Bool) -> some View {
        HStack(spacing: icons ? 10 : 6) {
            if state.canTidy {
                QuietButton("Tidy up", icon: icons ? "wand.and.stars" : nil, size: icons ? .regular : .small,
                            action: actions.openTidy)
            }
            if state.canPicture {
                QuietButton("Picture", icon: icons ? "rectangle.split.2x1" : nil, size: icons ? .regular : .small,
                            action: actions.openPicture)
            }
            if state.canChange {
                RoomsMenuButton(name: "Add", rows: addRows) {
                    HStack(spacing: 8) {
                        if icons { RoomsIcon(RoomsSymbol.plus, small: true) }
                        Text("Add").font(.rooms(icons ? .body : .small, .semibold))
                    }
                    .padding(.horizontal, icons ? 21 : 15)
                    .frame(height: icons ? 44 : 36)
                    .background(Brand.quiet, in: Capsule())
                    .contentShape(Capsule())
                }
                .accessibilityLabel("Add")
            }
        }
        .fixedSize()
    }

    private func addRows() -> [RoomsMenuRow] {
        [RoomsMenuRow(title: "Hide something", icon: "drop", action: actions.hideSomething),
         RoomsMenuRow(title: "Text", icon: "textformat", action: actions.openText),
         RoomsMenuRow(title: "Music", icon: "music.note", action: actions.addMusic),
         RoomsMenuRow(title: "Another recording", icon: "film", action: actions.addRecording)]
    }

    private func handle(_ event: NSEvent) -> Bool {
        // Only this window's keys, and none while a card, a question or a sheet is over the page.
        guard let window = keys.window, event.window === window,
              RoomEditRules.takesKeys(asking: RoomAskingNow.up, menuOpen: RoomsMenus.shared.open != nil,
                                      modal: NSApp.modalWindow != nil) else { return false }
        let held = event.modifierFlags
        guard let key = RoomEditRules.key(
            code: event.keyCode, letter: event.charactersIgnoringModifiers ?? "", command: held.contains(.command),
            shift: held.contains(.shift), other: !held.intersection([.control, .option]).isEmpty,
            typing: window.firstResponder is NSText, focused: RoomPageFocus.onControl(window)) else { return false }
        if state.sendPart != nil {
            guard key == .escape else { return false }
            actions.cancelSend()
            return true
        }
        switch key {
        case .undo: actions.undo()
        case .redo: actions.redo()
        case .escape:
            if state.chosenBox != nil { actions.chooseBox(nil) }
            else if state.picked != nil { actions.pick(nil) }
            else if state.card != .words { actions.closeCard() }
            else { actions.done() }
        case .play: actions.play()
        case .delete: if state.picked != nil { actions.remove() } else { actions.bringBackHere() }
        case .back: actions.bringBackHere()
        case .left: arrow(.left, held, else: -5)
        case .right: arrow(.right, held, else: 5)
        case .up: if state.chosenBox != nil { actions.nudge(.up, held.contains(.shift)) } else { return false }
        case .down: if state.chosenBox != nil { actions.nudge(.down, held.contains(.shift)) } else { return false }
        case .start: actions.mark(true, held.contains(.shift))
        case .end: actions.mark(false, held.contains(.shift))
        case .box:
            let all = state.boxes
            guard !all.isEmpty else { return false }
            let next = state.chosenBox.flatMap { all.firstIndex(of: $0) }.map { ($0 + 1) % all.count } ?? 0
            actions.chooseBox(all[next])
        }
        return true
    }

    private func arrow(_ way: RoomEditNudge, _ held: NSEvent.ModifierFlags, else seconds: Double) {
        if state.chosenBox != nil { actions.nudge(way, held.contains(.shift)) }
        else { actions.seek(state.playhead + seconds) }
    }
}

/// The page's keys, for as long as it is up.
final class RoomEditKeys {
    private var monitor: Any?
    weak var window: NSWindow?

    func start(_ handle: @escaping (NSEvent) -> Bool) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { handle($0) ? nil : $0 }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

// MARK: - On the picture

/// Blurs, words and people, dragged where they sit. The corner dot makes one larger or smaller.
struct RoomEditOverlay: View {
    let marks: [RoomEditMark]
    let people: [RoomEditBox]
    var chosen: RoomEditBoxID? = nil
    let actions: RoomEditActions

    var body: some View {
        GeometryReader { space in
            ZStack(alignment: .topLeading) {
                ForEach(Array(people.enumerated()), id: \.offset) { index, box in
                    RoomEditHandle(rect: RoomEditRect(x: box.x, y: box.y, width: box.width, height: box.height),
                                   size: space.size, label: "A person in the picture", isChosen: chosen == .person(index),
                                   choose: { actions.chooseBox(.person(index)) }) { rect in
                        var moved = box
                        (moved.x, moved.y, moved.width, moved.height) = (rect.x, rect.y, rect.width, rect.height)
                        actions.movePerson(index, moved)
                    }
                }
                ForEach(marks) { mark in
                    RoomEditHandle(rect: mark.rect, size: space.size,
                                   label: mark.isText ? "Text \(mark.text)" : "Hidden part", isChosen: chosen == .mark(mark.id),
                                   choose: { actions.chooseBox(.mark(mark.id)) }) { actions.moveMark(mark.id, $0) }
                }
            }
        }
    }
}

private struct RoomEditHandle: View {
    let rect: RoomEditRect
    let size: CGSize
    let label: String
    var isChosen = false
    var choose: () -> Void = {}
    let moved: (RoomEditRect) -> Void

    @State private var drag = CGSize.zero
    @State private var grow = CGSize.zero

    private var frame: CGRect {
        CGRect(x: rect.x * size.width + drag.width, y: rect.y * size.height + drag.height,
               width: max(28, rect.width * size.width + grow.width), height: max(20, rect.height * size.height + grow.height))
    }

    var body: some View {
        RoundedRectangle(cornerRadius: RoomsCorner.smallTile, style: .continuous)
            .strokeBorder(Brand.paper, style: StrokeStyle(lineWidth: isChosen ? 4 : 2, dash: isChosen ? [] : [6, 4]))
            .contentShape(Rectangle())
            .overlay(alignment: .bottomTrailing) {
                // 14 points drawn, 24 to take hold of.
                Circle().fill(Brand.paper).frame(width: 14, height: 14)
                    .frame(width: 24, height: 24).contentShape(Rectangle()).offset(x: 9, y: 9)
                    .gesture(DragGesture(coordinateSpace: .global).onChanged { grow = $0.translation }.onEnded { _ in commit() })
            }
            .frame(width: frame.width, height: frame.height)
            .offset(x: frame.minX, y: frame.minY)
            .gesture(DragGesture(coordinateSpace: .global).onChanged { drag = $0.translation }.onEnded { _ in commit() })
            .onTapGesture(perform: choose)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(.default, choose)
            .accessibilityAction(named: "Move left") { nudge(.left, false) }
            .accessibilityAction(named: "Move right") { nudge(.right, false) }
            .accessibilityAction(named: "Move up") { nudge(.up, false) }
            .accessibilityAction(named: "Move down") { nudge(.down, false) }
            .accessibilityAction(named: "Wider") { nudge(.right, true) }
            .accessibilityAction(named: "Narrower") { nudge(.left, true) }
            .accessibilityAction(named: "Taller") { nudge(.down, true) }
            .accessibilityAction(named: "Shorter") { nudge(.up, true) }
    }

    private func nudge(_ way: RoomEditNudge, _ resize: Bool) {
        moved(RoomEditRules.nudge(rect, way, resize: resize))
    }

    private func commit() {
        guard size.width > 0, size.height > 0 else { return }
        let w = min(1, frame.width / size.width), h = min(1, frame.height / size.height)
        let out = RoomEditRect(x: min(max(0, frame.minX / size.width), 1 - w), y: min(max(0, frame.minY / size.height), 1 - h),
                               width: w, height: h)
        drag = .zero
        grow = .zero
        moved(out)
    }
}

// MARK: - The strip

/// One line for the whole recording: its loudness, what was removed hatched, the pick, the two ends, the
/// questions and the playhead.
struct RoomEditStrip: View {
    let state: RoomEditState
    let actions: RoomEditActions

    private enum Held { case start, end, low, high, new(Double) }
    @State private var held: Held?

    private func x(_ t: Double, _ width: CGFloat) -> CGFloat {
        state.duration > 0 ? CGFloat(t / state.duration) * width : 0
    }

    private func time(_ x: CGFloat, _ width: CGFloat) -> Double {
        width > 0 ? Double(min(max(x, 0), width) / width) * state.duration : 0
    }

    var body: some View {
        GeometryReader { space in
            let w = space.size.width
            Canvas { context, size in draw(context, size) }
                .background(Brand.quiet)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { drag($0, width: w) }
                    .onEnded { end($0, width: w) })
        }
        .accessibilityElement()
        .accessibilityLabel("The whole recording")
        .accessibilityValue("At \(RoomEditRules.clock(state.shown)) of \(RoomEditRules.clock(state.kept))")
        .accessibilityAdjustableAction { actions.seek(state.playhead + ($0 == .increment ? 5 : -5)) }
        .accessibilityAction(named: "Start the pick here") { actions.mark(true, false) }
        .accessibilityAction(named: "End the pick here") { actions.mark(false, false) }
        .accessibilityAction(named: "Start the recording here") { actions.mark(true, true) }
        .accessibilityAction(named: "End the recording here") { actions.mark(false, true) }
        .accessibilityAction(named: "Remove the pick") { if state.picked != nil { actions.remove() } }
        .accessibilityAction(named: "Bring back this removed part", actions.bringBackHere)
    }

    private func drag(_ value: DragGesture.Value, width: CGFloat) {
        let start = value.startLocation.x
        if held == nil {
            if let p = state.picked, abs(start - x(p.lowerBound, width)) < 7 { held = .low }
            else if let p = state.picked, abs(start - x(p.upperBound, width)) < 7 { held = .high }
            else if state.startMoves && abs(start - x(state.startsAt, width) - 6) < 9 { held = .start }
            else if state.endMoves && abs(start - x(state.endsAt, width) + 6) < 9 { held = .end }
            else { held = .new(time(start, width)) }
        }
        guard abs(value.translation.width) > 3 else { return }
        let t = time(value.location.x, width)
        switch held {
        case .low: if let p = state.picked { actions.pick(min(t, p.upperBound - 0.2)...p.upperBound) }
        case .high: if let p = state.picked { actions.pick(p.lowerBound...max(t, p.lowerBound + 0.2)) }
        case .new(let from): actions.pick(min(from, t)...max(from, t))
        default: break
        }
    }

    private func end(_ value: DragGesture.Value, width: CGFloat) {
        let t = time(value.location.x, width)
        let still = abs(value.translation.width) <= 3
        switch held {
        case .start where !still: actions.trim(t, nil)
        case .end where !still: actions.trim(nil, t)
        case .low, .high: break
        default:
            if still {
                if RoomRanges.contains(t, in: state.removed) { actions.bringBack(t) }
                else { actions.pick(nil); actions.seek(t) }
            }
        }
        held = nil
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize) {
        let w = size.width, h = size.height
        if !state.bars.isEmpty {
            var bars = Path()
            let step = (w - 28) / CGFloat(state.bars.count)
            for (i, level) in state.bars.enumerated() {
                let tall = max(3, CGFloat(level) * (h - 36))
                let at = 14 + CGFloat(i) * step
                bars.move(to: CGPoint(x: at, y: (h - tall) / 2))
                bars.addLine(to: CGPoint(x: at, y: (h + tall) / 2))
            }
            context.stroke(bars, with: .color(Brand.muted.opacity(0.7)), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
        }
        for range in state.removed {
            let rect = CGRect(x: x(range.lowerBound, w), y: 0, width: max(3, x(range.upperBound, w) - x(range.lowerBound, w)), height: h)
            var layer = context
            layer.clip(to: Path(rect))
            layer.fill(Path(rect), with: .color(Brand.quietDeep))
            var stripes = Path()
            var at = rect.minX - h
            while at < rect.maxX {
                stripes.move(to: CGPoint(x: at, y: h))
                stripes.addLine(to: CGPoint(x: at + h, y: 0))
                at += 12
            }
            layer.stroke(stripes, with: .color(Brand.sketch), lineWidth: 4)
        }
        if let pick = state.picked {
            let rect = CGRect(x: x(pick.lowerBound, w), y: 0, width: max(3, x(pick.upperBound, w) - x(pick.lowerBound, w)), height: h)
            context.fill(Path(rect), with: .color(Brand.live.opacity(0.28)))
            context.stroke(Path(rect.insetBy(dx: 1, dy: 1)), with: .color(Brand.liveText), lineWidth: 2)
        }
        for (at, left, shown) in [(x(state.startsAt, w), true, state.startMoves), (x(state.endsAt, w) - 12, false, state.endMoves)]
        where shown {
            let rect = CGRect(x: max(0, min(at, w - 12)), y: 0, width: 12, height: h)
            context.fill(Path(roundedRect: rect, cornerRadius: left ? 4 : 4), with: .color(Brand.act))
        }
        for question in state.questions {
            let rect = CGRect(x: x(question.at, w) - 5.5, y: 8, width: 11, height: 11)
            context.fill(Path(ellipseIn: rect.insetBy(dx: -2, dy: -2)), with: .color(Brand.paper))
            context.fill(Path(ellipseIn: rect), with: .color(Brand.honey))
        }
        context.fill(Path(roundedRect: CGRect(x: x(state.playhead, w) - 1.5, y: 0, width: 3, height: h), cornerRadius: 1.5),
                     with: .color(Brand.ink))
    }
}
