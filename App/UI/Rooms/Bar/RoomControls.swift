//
//  RoomControls.swift
//  Greenroom Rooms
//
//  The one white pill on the picture: mic, camera, Record and share, then People, Chat, Questions and More, with
//  the More menu above it. In a narrow window it closes up, then folds buttons into More (`RoomPillRules`).
//  The mic's, camera's, share's and Record's menus are BarMenus.swift.
//

import SwiftUI

struct RoomControls: View {
    let model: RoomModel
    let actions: RoomActions
    @State private var openMenu: RoomBarControl?
    /// The page the next menu opens on.
    @State private var menuPage: String?
    @Environment(\.roomsKeys) private var keys
    @State private var hovering = false
    @State private var held: [RoomPillButton]?
    @State private var heldMark: Bool?
    /// Where the keyboard and VoiceOver return when More closes.
    @FocusState private var onMore: Bool
    @AccessibilityFocusState private var spokenMore: Bool
    /// Step 13: what the bar over other apps adds at its two ends; it draws More's menu itself.
    private let ends: AnyView?

    /// Shrinks the bar over other apps to the small G; the last button.
    private let collapse: (() -> Void)?

    /// A drag of the bar over other apps began.
    private let dragged: () -> Void
    /// Over other apps the bar is slim (day 22).
    private var slim: Bool { ends != nil }
    private var buttonSide: CGFloat { slim ? RoomSlimBar.button : 48 }

    /// Names under the pointer go below the pill when the bar opens downward.
    private let tipsBelow: Bool

    init(model: RoomModel, actions: RoomActions, startMenu: RoomBarControl? = nil,
         ends: AnyView? = nil, collapse: (() -> Void)? = nil,
         tipsBelow: Bool = false, dragged: @escaping () -> Void = {}) {
        self.dragged = dragged
        self.tipsBelow = tipsBelow
        self.ends = ends
        self.collapse = collapse
        self.model = model
        self.actions = actions
        _openMenu = State(initialValue: startMenu)
    }

    var body: some View {
        // Over other apps the pill turns into the drawing tools: one bar, never two.
        if let drawing = model.drawing, ends != nil {
            drawingTools(drawing).roomConfirm(model, actions, frosted: true, tall: confirmTall)
        } else if let drawing = model.drawing, model.boardUp {
            VStack(spacing: RoomsSpace.x2) {
                // Every other control goes while the toolbar asks.
                boardTools(drawing)
                    .opacity(model.confirmUp(back: false) == nil ? 1 : 0)
                    .disabled(model.confirmUp(back: false) != nil)
                    .accessibilityHidden(model.confirmUp(back: false) != nil)
                pill.roomConfirm(model, actions, tall: confirmTall)
            }
        } else {
            pill.roomConfirm(model, actions, frosted: ends != nil, tall: confirmTall)
        }
    }

    /// The red press: nearly the pill\u{2019}s height.
    private var confirmTall: CGFloat { slim ? RoomSlimBar.main : 48 }

    /// The whiteboard\u{2019}s tools, above the room\u{2019}s toolbar while the board is up.
    private func boardTools(_ drawing: RoomDrawing) -> some View {
        HStack(spacing: RoomsSpace.x1) {
            markTools(drawing)
            MainButton(model.stopShareWords, size: .small, action: actions.stopShare)
                .padding(.horizontal, RoomsSpace.x1)
        }
        .padding(RoomsSpace.x1)
        .background(RoomsPillBacking(frosted: false))
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Drawing tools")
    }

    /// Record or Stop and the mic stay in reach while you draw. Done, then Stop sharing is on the bar in words.
    private func drawingTools(_ drawing: RoomDrawing) -> some View {
        HStack(spacing: RoomSlimBar.spacing) {
            round(model.micOn ? RoomsSymbol.mic : RoomsSymbol.micOff, name: "Microphone", off: !model.micOn,
                  spoken: model.micOn ? "Microphone, on, \(model.micName)" : "Microphone, off") {
                actions.setMic(!model.micOn)
            }
            record(compact: false)
            divider
            markTools(drawing)
            MainButton("Done", size: .small, action: actions.toggleDrawing)
                .padding(.horizontal, RoomsSpace.x1)
            endButton()
            collapseButton
        }
        .padding(RoomSlimBar.padding)
        .background(RoomsPillBacking(frosted: true))
        .background(RoomBarDragArea(began: dragged))
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Drawing tools")
    }

    /// Pen to eraser, the colours, Undo and Clear: the same on the bar and over the board.
    @ViewBuilder private func markTools(_ drawing: RoomDrawing) -> some View {
            ForEach(RoomDrawTool.allCases, id: \.self) { tool in
                let chosen = drawing.tool == tool
                small(tool.symbol, chosen: chosen, spoken: tool.title + (chosen ? ", chosen" : "")) {
                    actions.pickDrawTool(tool)
                }
            }
            divider
            ForEach(Array(drawing.colors.enumerated()), id: \.offset) { index, color in
                swatch(color, chosen: index == drawing.color) { actions.pickDrawColor(index) }
            }
            // With nothing drawn there is nothing to undo or clear, and no empty place for it.
            if drawing.hasMarks {
                divider
                small(RoomsSymbol.undo, spoken: "Undo", action: actions.undoDrawing)
                small(RoomsSymbol.trash, spoken: "Clear all marks", action: actions.clearDrawing)
            }
    }

    /// Last on the toolbar, on the bar and among the drawing tools: never folded into More.
    private func endButton(asIcon: Bool = false) -> some View {
        RoomEndButton(asIcon: asIcon, height: buttonSide, tipsBelow: tipsBelow, action: actions.askToClose)
            .roomConfirmSpot(.endRoom)
            .padding(.leading, CGFloat(RoomPillRules.endGap))
    }

    @ViewBuilder private var collapseButton: some View {
        if let collapse {
            RoomBarEndButton(icon: "minus", spoken: "Make the toolbar small", tipsBelow: tipsBelow, action: collapse)
        }
    }

    private var divider: some View {
        Rectangle().fill(Brand.line).frame(width: 1, height: slim ? 24 : 28).padding(.horizontal, 2)
    }

    private func small(_ icon: String, chosen: Bool = false, spoken: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            RoomsIcon(icon)
                .foregroundStyle(chosen ? Brand.onAct : Brand.ink)
                .frame(width: 36, height: 36)
                .background(chosen ? Brand.act : Color.clear, in: Circle())
        }
        .buttonStyle(RoomsHoverStyle(corner: 18))
        .accessibilityLabel(spoken)
    }

    private func swatch(_ color: RoomDrawColor, chosen: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle().fill(Color(.sRGB, red: color.red, green: color.green, blue: color.blue))
                .overlay(Circle().strokeBorder(Brand.line, lineWidth: 1))
                .frame(width: 18, height: 18)
                .padding(3)
                .overlay(Circle().strokeBorder(chosen ? Brand.ink : Color.clear, lineWidth: 2))
                .frame(width: slim ? 32 : 24, height: slim ? RoomSlimBar.button : 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(RoomsAsDrawnStyle())
        .accessibilityLabel(color.name + (chosen ? ", chosen" : ""))
    }

    private var pill: some View {
        Group {
            if ends != nil {
                // Over other apps it folds only when its widest would not fit the bar\u{2019}s window.
                ViewThatFits(in: .horizontal) {
                    ForEach(RoomPillRules.barLevels.indices, id: \.self) { row(RoomPillRules.barLevels[$0]) }
                }
                .frame(maxWidth: SharingBarWindow.size.width - 2 * RoomSlimBar.margin)
            } else {
                ViewThatFits(in: .horizontal) {
                    row(RoomPillRules.levels[0])
                    row(RoomPillRules.levels[1])
                    row(RoomPillRules.levels[2])
                    row(RoomPillRules.levels[3])
                    row(RoomPillRules.levels[4])
                    row(RoomPillRules.levels[5])
                    row(RoomPillRules.levels[6])
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        // "Choose what to share", asked for by the share key.
        .onChange(of: model.keyAsks.shareChoices, initial: true) { _, asked in
            guard asked, ends == nil else { return }
            openMenu = .share
            DispatchQueue.main.async { actions.keyAskDone() }
        }
        // A button comes or goes with a short glide, and never under the pointer or an open menu of the toolbar.
        // The same page the Share menu has, asked for by the label on the picture of what participants see.
        .onChange(of: model.keyAsks.peopleSee, initial: true) { _, asked in
            guard asked, ends == nil else { return }
            menuPage = RoomBarMenus.peopleSeePage
            // Already open: the card turns to the page.
            if openMenu == .share { RoomsMenus.shared.page = menuPage; menuPage = nil }
            openMenu = .share
            DispatchQueue.main.async { actions.keyAskDone() }
        }
        .animation(.easeOut(duration: 0.18), value: model.toolbarButtons(held: held))
        .animation(.easeOut(duration: 0.18), value: model.offersWarningMark(held: heldMark))
        .onHover { hovering = $0 }
        .onChange(of: hovering || openMenu != nil || model.menuOpen) { _, busy in
            held = busy ? model.toolbarButtons : nil
            heldMark = busy ? model.closedWarning != nil : nil
        }
        .onChange(of: model.menuOpen) { _, open in if !open { onMore = true; spokenMore = true } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Room controls")
    }

    private func panelButtons(_ level: RoomPillRules.Level) -> [RoomPillButton] {
        model.toolbarButtons(held: held).filter { !level.folded.contains($0) }
    }

    private func row(_ plain: RoomPillRules.Level) -> some View {
        let marked = model.offersWarningMark(held: heldMark)
        let level = RoomPillRules.level(plain, mark: marked, displays: model.offersDisplaysButton)
        // Chat folded away: its count stands on More.
        let unread = level.folded.contains(.chat) ? model.chatPanel.unread : 0
        let compact = level.compact
        return HStack(spacing: slim ? RoomSlimBar.spacing : RoomPillRules.spacing(compact: compact)) {
            if let ends { ends }
            menued(.mic) {
                // The same button whatever happens, so nothing on the toolbar moves. A ring says the call has not let go yet.
                round(model.micOn ? RoomsSymbol.mic : RoomsSymbol.micOff, name: "Microphone", off: !model.micOn,
                      waits: model.micTurningOff, key: .mute,
                      spoken: model.micTurningOff ? "Microphone, turning off"
                          : (model.micOn ? "Microphone, on, \(model.micName)" : "Microphone, off")) {
                    actions.setMic(model.micTurningOff ? false : !model.micOn)
                }
            }
            menued(.camera) {
                // The same button whatever happens, so nothing on the toolbar moves. A ring says the call has not let go yet.
                round(model.cameraOn ? RoomsSymbol.camera : RoomsSymbol.cameraOff, name: "Camera", off: !model.cameraOn,
                      waits: model.cameraTurningOff, key: .camera,
                      spoken: model.cameraTurningOff ? "Camera, turning off"
                          : (model.cameraOn ? "Camera, on, \(model.cameraName)" : "Camera, off")) {
                    actions.setCamera(model.cameraTurningOff ? false : !model.cameraOn)
                }
            }
            menued(.record) { record(compact: compact) }.padding(.leading, compact ? 0 : 6)
                .padding(.leading, slim ? 2 : 0)
            menued(.share) {
                if ends != nil && model.iAmSharing {
                    TitleButton(title: model.stopShareWords, icon: shareIcon, spoken: model.stopShareSpoken(shareState),
                                action: actions.stopShare)
                        .roomsTip(model.screenUnseen ? model.stopShareTip : onePicture ? "Stop sharing, one picture" : "Stop sharing", above: !tipsBelow, key: .share,
                                  onlyWithKey: !onePicture)
                } else {
                    // Green only while somebody can see it.
                    round(shareIcon, name: model.screenUnseen ? model.stopShareTip : onePicture ? "Share, one picture" : "Share",
                          on: model.iAmSharing && !model.screenUnseen, key: .share,
                          spoken: model.iAmSharing ? model.stopShareSpoken(shareState) : "Share your screen, off") {
                        if model.iAmSharing { actions.stopShare() } else { actions.share() }
                    }
                }
            }
            if model.canDraw && model.iAmSharing && !model.boardUp {
                round(RoomsSymbol.draw, name: "Draw", key: .draw, spoken: "Draw on what you share", action: actions.toggleDrawing)
            }
            if ends != nil && model.offersFaces && !level.foldsFaces {
                round(RoomsSymbol.faces, name: RoomPanel.faces.title, open: model.facesIsOut, key: .faces,
                      spoken: model.facesIsOut ? "Faces, open" : "Faces") {
                    actions.toggleWindow(.faces, in: model)
                }
            }
            if model.offersDisplaysButton && !level.foldsDisplays {
                let open = model.isOut(.audience) || (ends == nil && model.card == .audience)
                round(RoomsSymbol.audienceScreen, name: RoomDisplaysRules.title, open: open,
                      spoken: open ? "Displays, open" : "Displays") {
                    actions.toggleDisplays(in: model)
                }
            }
            let buttons = panelButtons(level)
            // Nothing after it but More: no line.
            if ends == nil && !level.endsAsIcon && (!buttons.isEmpty || model.offersReact && !level.foldsReact) { divider }
            let early: [RoomPillButton] = [.people, .chat]
            ForEach(buttons.filter(early.contains), id: \.self) { panelButton($0).transition(.scale(scale: 0.6).combined(with: .opacity)) }
            if model.offersReact && !level.foldsReact { reactButton }
            ForEach(buttons.filter { !early.contains($0) }, id: \.self) { panelButton($0).transition(.scale(scale: 0.6).combined(with: .opacity)) }
            // Never folds: a warning that was closed and is still so.
            if let warning = model.closedWarning, marked {
                round("exclamationmark.triangle.fill", name: warning.spoken, ink: Brand.amber, spoken: warning.spoken,
                      action: actions.showClosedWarning)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
            round(RoomsSymbol.more, name: "More", spoken: (model.menuOpen ? "More, open" : "More") + (unread > 0 ? ", chat, \(unread) unread" : ""),
                  action: actions.toggleMenu)
                .focused($onMore)
                .accessibilityFocused($spokenMore)
                .overlay(alignment: .topTrailing) {
                    if unread > 0 { RoomsCount(count: unread).allowsHitTesting(false) }
                }
                .overlay(alignment: .bottom) { if level.foldsReact { reactCard } }
                .zIndex(level.foldsReact && model.reactCardOpen ? 1 : 0)
            endButton(asIcon: level.endsAsIcon)
            collapseButton
        }
        // The narrowest window: smaller buttons, so that End still stands.
        // The bar\u{2019}s More is drawn outside the pill: it is told what this one folded.
        .preference(key: RoomBarFolded.self, value: slim ? level : nil)
        .environment(\.roomPillSide, level.endsAsIcon ? CGFloat(RoomPillRules.tightButton) : nil)
        .padding(slim ? RoomSlimBar.padding : RoomPillRules.padding(compact: compact))
        // Over other apps you are sharing, so the pill is frosted, and a drag anywhere on it moves it.
        .background(RoomsPillBacking(frosted: ends != nil))
        .background { if slim { RoomBarDragArea(began: dragged) } }
        .overlay(alignment: .bottomTrailing) {
            if model.menuOpen && ends == nil {
                RoomMoreMenu(model: model, actions: actions, folded: level.folded, foldsReact: level.foldsReact)
                    .fixedSize(horizontal: true, vertical: false)
                    .offset(y: -74)
            }
        }
        .fixedSize()
    }

    /// People, Chat or Questions: the side panel, or in the bar over other apps the window of its own.
    private func panelButton(_ button: RoomPillButton) -> some View {
        let tab = button.tab
        let out = model.isOut(tab.panel)
        // Filled while it is open, beside the picture or in its own window.
        let open = out || (ends == nil && model.panelShows(tab))
        let icon: String
        switch button {
        case .people: icon = RoomsSymbol.person
        case .chat: icon = RoomsSymbol.chat
        case .questions: icon = RoomsSymbol.questions
        case .feedback: icon = RoomsSymbol.notes
        }
        let name = tab.title
        let key: RoomKey? = button == .people ? .participants : button == .chat ? .chat : nil
        return round(icon, name: name, open: open, key: key, spoken: model.pillSpoken(button, open: open)) {
            // A window of its own opens and closes from here too; Questions is never switched on from here.
            if out || ends != nil { actions.toggleWindow(tab.panel, in: model) }
            else if open { actions.closeCard() }
            else { actions.chooseTab(tab) }
        }
        .overlay(alignment: .topTrailing) {
            if model.pillCount(button) > 0 { RoomsCount(count: model.pillCount(button)).allowsHitTesting(false) }
        }
        .overlay(alignment: .topLeading) {
            if button == .people && model.hasSomeoneAtTheDoor { dot }
        }
        .overlay(alignment: .bottomTrailing) {
            if button == .people && model.handsUp > 0 { RoomsHandCount(count: model.handsUp).allowsHitTesting(false) }
        }
        .modifier(RoomPillMenu(name: name, rows: button == .questions && !out && ends == nil ? nil : {
            [out ? RoomsMenuRow(title: "Put back") { actions.putBack(tab.panel) }
                 : RoomsMenuRow(title: "Open in its own window") { actions.popOut(tab.panel) }]
        }))
    }

    /// The smile, after Chat.
    private var reactButton: some View {
        round("face.smiling", name: "React", open: model.reactCardOpen,
              spoken: model.reactCardOpen ? "React, open" : "React", action: actions.toggleReactCard)
            .overlay(alignment: .bottom) { reactCard }
            .background(GeometryReader { place in
                Color.clear.preference(key: RoomSmileSpot.self, value: place.frame(in: .named(RoomSmileSpot.space)).midX)
            })
            // Its card lies over the buttons beside it.
            .zIndex(model.reactCardOpen ? 1 : 0)
    }

    /// Above its button; over other apps the bar draws it itself.
    @ViewBuilder private var reactCard: some View {
        if model.reactCardOpen && ends == nil {
            RoomReactCard(actions: actions)
                .fixedSize()
                .offset(y: -(buttonSide + 22))
        }
    }

    /// Someone is waiting.
    private var dot: some View {
        Circle().fill(Brand.amber)
            .frame(width: 12, height: 12)
            .overlay(Circle().strokeBorder(Brand.surface, lineWidth: 2))
            .padding(slim ? 1 : 6)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// `name` shows under the pointer after a moment.
    /// The Share button says One picture is on, in its own icon and words.
    private var onePicture: Bool { model.iAmSharing && model.peopleSee?.onePicture == true }
    private var shareIcon: String { onePicture ? RoomsSymbol.onePicture : RoomsSymbol.share }
    private var shareState: String { onePicture ? "sharing now as one picture" : "sharing now" }

    private func round(_ icon: String, name: String, on: Bool = false, off: Bool = false, open: Bool = false,
                       waits: Bool = false, key: RoomKey? = nil, ink: Color? = nil, spoken: String,
                       action: @escaping () -> Void) -> some View {
        Button(action: action) {
            RoomPillFace(icon: icon, ink: ink ?? (off ? Brand.red : Brand.ink), side: buttonSide,
                         fill: on ? Brand.liveSoft : (open ? Brand.quiet : Color.clear), waits: waits)
        }
        .buttonStyle(RoomsHoverStyle(corner: buttonSide / 2))
        .accessibilityLabel(spoken)
        .roomsTip(waits ? "\(name), turning off" : name, above: !tipsBelow, key: key)
    }

    /// Record, the countdown to it, or Stop. The time is on the picture.
    @ViewBuilder private func record(compact: Bool) -> some View {
        if let seconds = model.countdown {
            main(fill: Brand.act, spoken: "Recording starts in \(seconds) seconds. Cancel", busy: nil, compact: compact,
                 action: actions.cancelCountdown) {
                // The bar's window has no room for the long words.
                Text(ends == nil ? "Starting in \(seconds). Cancel" : "\(seconds). Cancel")
            }
        } else if let take = model.recording {
            main(fill: Brand.recordRed,
                 spoken: "Stop recording, \(take.paused ? "paused" : "recording") at \(RoomsClock.mmss(take.seconds))",
                 busy: model.isBusy, compact: compact, action: actions.stop) {
                if take.paused && ends != nil {
                    RoomsIcon(RoomsSymbol.pause, small: true)
                } else {
                    RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Brand.paper).frame(width: 12, height: 12)
                }
                // In the bar over other apps the time is on the button: there is no picture to carry it.
                Text(ends == nil ? AttributedString("Stop") : RoomsDigits.steady(
                    RoomRecordingRules.barTime(seconds: take.seconds, paused: take.paused), .body, weight: 600))
            }
        } else {
            main(fill: Brand.act, spoken: "Record, not recording", busy: model.isBusy, compact: compact,
                 action: actions.record) {
                if !compact { Circle().fill(Brand.recordDot).frame(width: 12, height: 12) }
                Text("Record")
            }
        }
    }

    /// Why the main button must wait, in a word or two that fits on it.
    static func busyWords(_ why: String) -> String {
        ["Saving", "Closing", "Opening"].first(where: why.hasPrefix) ?? "Please wait"
    }

    /// While it must wait it keeps its colour, a little quieter, and says why; a press does nothing.
    private func main<V: View>(fill: Color, spoken: String, busy: String?, compact: Bool, action: @escaping () -> Void,
                               @ViewBuilder label: () -> V) -> some View {
        Button { if busy == nil { action() } } label: {
            HStack(spacing: slim ? RoomsSpace.x2 : 10) {
                if let busy, busy != RoomPeopleRules.notOpen { Text(Self.busyWords(busy)) } else { label() }
            }
                .font(.rooms(.body, .semibold))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(Brand.onAct)
                .padding(.horizontal, RoomPillRules.recordPadding(compact: compact))
                .frame(height: slim ? RoomSlimBar.main : 48)
                .background(fill.opacity(busy == nil ? 1 : 0.82), in: Capsule())
                .contentShape(Capsule())
        }
        // Not `.plain`: that fades it when the page is behind a sheet.
        .buttonStyle(RoomsAsDrawnStyle())
        .roomConfirmSpot(.stopRecording)
        .accessibilityLabel(busy.map { "\(spoken). \($0)" } ?? spoken)
        // It says Record or Stop itself: a label only where there is a key to tell.
        .roomsTip(model.recording == nil ? "Record" : "Stop", above: !tipsBelow, key: .record, onlyWithKey: true)
    }

    private func menued<V: View>(_ control: RoomBarControl, @ViewBuilder content: () -> V) -> some View {
        let menu: RoomBarMenu = control == .mic ? .mic : control == .camera ? .camera : control == .share ? .share : .record
        let entries = RoomBarMenus.entries(menu, model: model, actions: actions, keys: keys)
        // One microphone has a menu for its level.
        let shows = RoomShownRules.showsArrow(camera: control == .camera, rows: entries.count, noCamera: !model.hasCameraConnected)
            || entries.contains { $0.levelOf != nil }
        return RoomBarMenuSlot(control: control, entries: entries, open: $openMenu, page: $menuPage, content: content(),
                        showsArrow: shows, level: actions.micLevel, metering: actions.meterMics,
                        tipsBelow: tipsBelow, slim: slim)
            .zIndex(openMenu == control ? 1 : 0)
    }
}
