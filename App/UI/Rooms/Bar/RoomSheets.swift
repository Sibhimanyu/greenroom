//
//  RoomSheets.swift
//  Greenroom Rooms
//
//  The More menu and the questions: end the room, end the call, delete, stop recording.
//  The menu is drawn above the control pill; the questions are the one rooms dialog over the window.
//

import SwiftUI

/// The sheet over the whole room window (`model.sheet`). Draws nothing when none is up.
struct RoomOverlays: View {
    let model: RoomModel
    let actions: RoomActions

    var body: some View {
        if let sheet = model.sheet {
            GeometryReader { window in
                // The smallest window has less room above a sheet and between menu rows.
                let short = window.size.height < 700
                Group {
                        switch sheet {
                        case .close, .closeInRoom: CloseRoomSheet(model: model, actions: actions, short: short)
                        case .endCall(let title, let text):
                            EndCallSheet(title: title, text: text, actions: actions, short: short)
                        case .stopRecording(let title, let text):
                            StopRecordingSheet(title: title, text: text, actions: actions, short: short)
                        }
                    }
                .background(RoomEscape(action: actions.cancelSheet))
            }
        }
    }
}

/// What is not on the pill: the room's handy switches and panels, always here.
struct RoomMoreMenu: View {
    let model: RoomModel
    let actions: RoomActions
    var maxHeight: CGFloat = CGFloat(RoomMenuRules.mostHeight)
    /// The pill's buttons there is no room for, listed here instead.
    var folded: [RoomPillButton] = []
    var foldsReact = false
    /// The bar over other apps: it has no chip, so More has the call\u{2019}s row.
    var onBar = false
    var opensDown = false
    @State private var frame = CGRect.zero
    @Environment(\.roomsKeys) private var keys
    /// As wide as its longest line.
    private var width: CGFloat {
        let longest = entries.map { entry -> CGFloat in
            let tail = entry.isOn != nil ? 54 : entry.state.isEmpty ? 0 : RoomsMenuMeasure.text(entry.state, .small, weight: 450) + 8
            let below = (entry.why ?? entry.detail).map { RoomsMenuMeasure.text($0, .small, weight: 450) } ?? 0
            return max(RoomsMenuMeasure.text(entry.title) + tail, below)
        }.max() ?? 0
        // The card's padding, the row's, and the icon.
        return CGFloat(RoomMenuRules.width(longest: Double(longest + 76)))
    }
    @State private var height: CGFloat = 0
    /// The row the arrows are on.
    @State private var lit: Int?
    @State private var monitor: Any?
    @State private var place = RoomsWindowBox()
    @AccessibilityFocusState private var spoken: Bool
    @Environment(\.isEnabled) private var isEnabled

    /// One row of the menu, so the arrows and the pointer walk the same list.
    private struct Entry {
        let title: String
        var icon: String? = nil
        var state = ""
        /// A line under the name of a row that can be pressed.
        var detail: String? = nil
        var why: String? = nil
        /// A switch in this place: the press flips it and the menu stays.
        var isOn: Bool? = nil
        /// A line above it: the room itself, after what you turn on.
        var startsGroup = false
        var said: String
        let press: () -> Void
    }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                        // Never the first thing in the menu: with no rows above there is nothing to part.
                        if entry.startsGroup && index > 0 {
                            Rectangle().fill(Brand.line).frame(height: 1).padding(.vertical, 4).padding(.horizontal, 12)
                                .accessibilityHidden(true)
                        }
                        row(entry, index).id(index)
                    }
                }
                .padding(RoomsSpace.x2)
                .frame(width: width, alignment: .leading)
                .background(GeometryReader { space in
                    Color.clear.onChange(of: space.size.height, initial: true) { _, new in height = new }
                })
            }
            .onChange(of: lit) { _, now in if let now { scroll.scrollTo(now) } }
        }
        // As tall as its rows, and never past the top of the smallest window.
        .frame(width: width, height: min(max(height, CGFloat(RoomMenuRules.row)), maxHeight))
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
        .shadow(color: Brand.shadow, radius: 20, y: 12)
        // A press anywhere else only closes the menu.
        .background(Color.clear.frame(width: 4000, height: 3000).contentShape(Rectangle())
            .onTapGesture(perform: actions.closeMenu).accessibilityHidden(true))
        .background(RoomEscape(action: actions.closeMenu))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("More")
        .background(RoomsWindowReader(box: place))
        .background(GeometryReader { space in
            Color.clear.onChange(of: space.frame(in: .global), initial: true) { _, new in frame = new }
        })
        .onAppear {
            spoken = true
            listen(isEnabled)
            // A turn later, when the menu has its window.
            DispatchQueue.main.async { (place.window as? RoomsPressPanel)?.needsKeys("more", true) }
        }
        .onDisappear {
            listen(false)
            (place.window as? RoomsPressPanel)?.needsKeys("more", false)
        }
        // Under a question, the keys are the question's.
        .onChange(of: isEnabled) { _, now in listen(now) }
    }

    private func listen(_ on: Bool) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard on else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { roomsKeyIsFor(event, window: place.window) && key(event) ? nil : event }
        }
    }

    /// The other menus' keys: arrows, Return or Space, Escape or Tab, and a first letter.
    private func key(_ event: NSEvent) -> Bool {
        guard !event.modifierFlags.contains(.command) else { return false }
        let all = entries, count = all.count
        switch event.keyCode {
        case 53, 48: actions.closeMenu()
        case 125: lit = ((lit ?? -1) + 1) % count
        case 126: lit = ((lit ?? count) + count - 1) % count
        case 36, 76, 49: if let lit, all.indices.contains(lit), all[lit].why == nil { all[lit].press() }
        default:
            guard let letter = event.charactersIgnoringModifiers?.lowercased(), !letter.isEmpty else { return false }
            let start = (lit ?? -1) + 1
            if let found = (0..<count).map({ (start + $0) % count })
                .first(where: { all[$0].title.lowercased().hasPrefix(letter) }) { lit = found }
        }
        return true
    }

    private var entries: [Entry] {
        var all: [Entry] = []
        func add(_ title: String, _ icon: String, state: String = "", detail: String? = nil, startsGroup: Bool = false,
                 key: RoomKey? = nil, action: @escaping () -> Void) {
            // A state too long to stand beside its name goes under it, whole.
            let below = detail == nil && !state.isEmpty
                && RoomsMenuMeasure.text(title) + RoomsMenuMeasure.text(state, .small, weight: 450) + 72 > CGFloat(RoomMenuRules.widest)
            // Its key stands where a state would, when there is none to say.
            let beside = below ? "" : state.isEmpty ? key.flatMap { keys[$0] } ?? "" : state
            all.append(Entry(title: title, icon: icon, state: beside, detail: below ? state : detail,
                             startsGroup: startsGroup,
                             said: [title, state, detail ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")) {
                actions.closeMenu(); action()
            })
        }
        for row in model.moreRows(folded: folded, foldsReact: foldsReact, onBar: onBar) {
            switch row {
            case .call:
                if let status = model.callStatus {
                    add(RoomCallStatus.menuTitle, RoomsSymbol.camera, state: status.state == .off ? "Off" : "") {
                        // In this menu\u{2019}s place: its foot on a bar that opens upwards, its head on one that opens down.
                        RoomCallCard.show(status, actions, from: CGRect(x: frame.minX, y: opensDown ? frame.minY - 8 : frame.maxY + 8,
                                                                        width: 0, height: 0),
                                          in: place.window, owner: RoomCallCard.barOwner)
                    }
                }
            case .react:
                add("React", "face.smiling", action: actions.toggleReactCard)
            case .reactions:
                add(RoomPanel.reactions.title, "hands.clap", state: model.isOut(.reactions) ? "Open" : "", key: .reactions,
                    action: { actions.toggleReactions(in: model) })
            case .people:
                add(RoomPanel.people.title, RoomsSymbol.person, state: model.hasSomeoneAtTheDoor ? model.doorWords ?? "" : "",
                    key: .participants) {
                    actions.togglePanel(.people, in: model)
                }
            case .faces:
                add(RoomPanel.faces.title, RoomsSymbol.faces, state: model.facesIsOut ? "Open" : "", key: .faces) {
                    actions.toggleWindow(.faces, in: model)
                }
            case .gallery:
                add(RoomPanel.gallery.title, RoomsSymbol.gallery, state: model.galleryIsOut ? "Open" : "", key: .gallery) {
                    actions.toggleWindow(.gallery, in: model)
                }
            case .questionsPanel:
                add("Show questions", RoomsSymbol.questions) { actions.togglePanel(.questions, in: model) }
            case .feedback:
                add("Feedback", RoomsSymbol.notes,
                    state: model.unseenFeedback == 0 ? "" : "\(model.unseenFeedback) new") { actions.togglePanel(.feedback, in: model) }
            case .questions:
                all.append(Entry(title: "Questions", icon: RoomsSymbol.questions, isOn: model.room.questionsOn,
                                 said: "Questions", press: actions.switchQuestions))
            case .joinCard:
                if let on = model.audience?.joinCard {
                    add(RoomKeyRules.joinCardWords(on), RoomsSymbol.code, key: .joinCard) { actions.audience.setJoinCard(!on) }
                }
            case .recordSeparately:
                add(RoomRecordingViewRules.menuRow, RoomsSymbol.layout, state: model.layoutLine,
                    detail: model.separate?.waitsForScreen == true ? RoomAuto.waitsForScreen : nil,
                    action: { actions.toggleRecordingPanel(in: model) })
            case .displays:
                add(RoomDisplaysRules.title, RoomsSymbol.audienceScreen, state: model.displaysLine,
                    action: { actions.toggleDisplays(in: model) })
            case .background:
                add("Background and look", "person.crop.rectangle", action: actions.chooseBackground)
            case .recordings:
                add("Recordings", "film", action: actions.showPastSessions)
            case .roomSettings:
                add("Room settings", "gearshape", startsGroup: true, action: actions.showRoomSettings)
            case .closeRoom:
                add(RoomEndRules.sentence, RoomsSymbol.close, key: .end, action: actions.askToClose)
            }
        }
        return all
    }

    private func label(_ title: String, _ icon: String?, state: String, detail: String? = nil, why: String? = nil,
                       isOn: Bool? = nil) -> some View {
        HStack(spacing: RoomsSpace.x2) {
            if let icon {
                RoomsIcon(icon).opacity(why == nil ? 1 : 0.5).frame(width: 20)
            } else {
                Color.clear.frame(width: 20, height: 1)
            }
            // The line under it has the row's whole width.
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    Text(title).font(.rooms(.body, .semibold)).foregroundStyle(why == nil ? Brand.ink : Brand.muted)
                        .lineLimit(1).layoutPriority(1)
                    Spacer(minLength: 6)
                    if why == nil && !state.isEmpty {
                        Text(state).font(.rooms(.small)).foregroundStyle(Brand.muted).lineLimit(1).truncationMode(.middle)
                    }
                    if let isOn { RoomsSwitchKnob(isOn: isOn) }
                }
                if let why = why ?? detail {
                    Text(why).font(.rooms(.small)).foregroundStyle(Brand.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, why == nil && detail == nil ? 0 : 4)
        .frame(minHeight: CGFloat(RoomMenuRules.row))
    }

    /// A row that can't be used says why, once, under its name: no popover and no tooltip.
    @ViewBuilder private func row(_ entry: Entry, _ index: Int) -> some View {
        let lit = self.lit == index ? Brand.quiet : Color.clear
        let shape = RoundedRectangle(cornerRadius: RoomsCorner.smallTile, style: .continuous)
        if let why = entry.why {
            label(entry.title, entry.icon, state: entry.state, why: why)
                .background(lit, in: shape)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(entry.title). \(why)")
                .accessibilityFocused($spoken, when: index == 0)
        } else {
            Button(action: entry.press) {
                label(entry.title, entry.icon, state: entry.state, detail: entry.detail, isOn: entry.isOn)
            }
                .buttonStyle(RoomsHoverStyle(corner: RoomsCorner.smallTile))
                .background(lit, in: shape)
                .accessibilityLabel(entry.said)
                .accessibilityValue(entry.isOn.map { $0 ? "on" : "off" } ?? "")
                .accessibilityAddTraits(entry.isOn == nil ? [] : .isToggle)
                .accessibilityFocused($spoken, when: index == 0)
        }
    }
}

private extension View {
    /// Marks the first row as where VoiceOver starts.
    @ViewBuilder func accessibilityFocused(_ binding: AccessibilityFocusState<Bool>.Binding, when first: Bool) -> some View {
        if first { accessibilityFocused(binding) } else { self }
    }
}

struct CloseRoomSheet: View {
    let model: RoomModel
    let actions: RoomActions
    var short = false

    var body: some View {
        RoomsDialog(RoomAskFirst.close(model.closeSheet)) {
            if $0 == 0 { actions.confirmClose() } else { actions.cancelSheet() }
        }
    }
}

/// The question before ending a call.
struct EndCallSheet: View {
    let title: String
    let text: String
    let actions: RoomActions
    var short = false

    var body: some View {
        RoomsDialog(RoomAskFirst.endCall(title: title, text: text)) {
            if $0 == 0 { actions.confirmStop() } else { actions.cancelSheet() }
        }
    }
}

/// Asked before a room or a recording is deleted.
struct DeleteSheet: View {
    let question: RoomDeleteQuestion
    let actions: RoomActions

    var body: some View {
        let prompt = question.prompt
        RoomsDialog(prompt) {
            if $0 == 0 { actions.confirmDelete() }
            else if prompt.presses[$0].kind == .destructive { actions.confirmDeleteAndStop() }
            else { actions.cancelSheet() }
        }
    }
}

/// The question before stopping; its words come from the store.
struct StopRecordingSheet: View {
    let title: String
    let text: String
    let actions: RoomActions
    var short = false

    var body: some View {
        var prompt = RoomAskFirst.stop(text)
        prompt.title = title
        return RoomsDialog(prompt) {
            if $0 == 0 { actions.confirmStop() } else { actions.cancelSheet() }
        }
    }
}
