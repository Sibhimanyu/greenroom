//
//  MeetingToolbar.swift
//  Greenroom
//
//  The meeting window's toolbar, drawn from plain values: what to show
//  (`MeetingToolbarState`), what each menu holds (`MeetingToolbarMenus`) and
//  what a press does (`MeetingToolbarActions`). The coordinator-bound wrapper in
//  MeetingControls.swift fills those in; the off-screen render fills them with
//  sample values.
//
//  Drawn in Zoom's style (MeetingTheme records why): no fill of its own (the
//  window's frost shows through) with a hairline on top, the controls in
//  groups (you, the class, teaching, recording) centred on the window, the
//  clock and a red End on the right, and a
//  lighter rounded wash behind whatever the pointer is over. One style for
//  every control: a glyph over a short caption, the same size. Menus are popped NSMenus behind a transparent overlay (see
//  MeetingMenuAppKit.swift), because SwiftUI's Menu turns a custom label into a
//  small inline button.
//
//  How much fits is MeetingToolbarLayout's call: whatever does not goes into
//  More, so a narrow window loses a control at a time instead of squeezing.
//
import SwiftUI

struct MeetingToolbarState {
    var inMeeting = true
    var muted = false
    /// Muted in Zoom while a take is rolling: the recording still hears the microphone.
    var recordingHearsYou = false
    /// False when this Mac is not on the meeting's audio at all.
    var hasAudio = true
    var cameraOn = true
    var cameraState = CameraState.everyoneAndMe
    /// Stop video (R49): Zoom's own video is off; nothing goes to the meeting.
    var videoStopped = false
    /// Host or co-host: Security appears.
    var isHost = false
    var participants = 0
    var waiting = 0
    /// Raised hands, yours not counted.
    var hands = 0
    var peopleOpen = false
    var chatOpen = false
    var unread = 0
    var handRaised = false
    var sharing = false
    /// R115.3: where the recording is (the coordinator's one value); its words are `RecordingPhase`'s.
    var recordingPhase = RecordingPhase.idle
    /// The take's clock, for the Record cell's caption while one rolls.
    var recordClock = "0:00"
    var recording: Bool { recordingPhase.isRecording }
    /// R99: the stop question is armed: the Record cell reads Confirm until answered.
    var recStopArmed = false
    var notesOn = false
    /// Why Notes cannot be opened now (`NotesRules.openBlock`); nil: it may.
    var notesBlock: String?
    /// The drawing tools are open over the shared screen.
    var drawing = false
    /// The recording panel is open.
    var shotsOpen = false
    /// R30.6: chat or reactions are on the recording (the words).
    var overlayLine: String?
    /// There is a screen to draw on.
    var canDraw = true
    /// R92: Draw is on the toolbar (and in More) only when it can apply, or while the tools are open.
    var showsDraw: Bool { ShareStopRules.showsDraw(canDraw: canDraw, drawing: drawing) }
    var clock = "0:00"
    /// What End is called: "End Meeting for All" for the host, "Leave Meeting"
    /// for everyone else (LiveExitChoice's titles, as the bar and island use).
    var endName = LiveExitChoice.endMeetingForAll.title
    /// Whether End closes the meeting for everyone, not only for this Mac.
    var endsForAll = true
    /// End was pressed once (the coordinator's EndConfirm): Keep going and the confirm button
    /// show, with the draining fill, on this surface and every other.
    var endArmed = false
    var endKeepLabel = "Keep going"
    var endConfirmLabel = "End for everyone"
    var endAskDetail = ""
    var endAskStartedAt: Date?
    var endAskTimeout: TimeInterval = EndConfirm.timeout
}

struct MeetingToolbarMenus {
    var audio: () -> [MenuEntry] = { [] }
    var video: () -> [MenuEntry] = { [] }
    var security: () -> [MenuEntry] = { [] }
    var react: () -> [MenuEntry] = { [] }
    var share: () -> [MenuEntry] = { [] }
    /// Zoom-only sharing items (no "What everyone sees", Look or Layout): the
    /// Meeting menu's "Sharing" submenu.
    var sharing: () -> [MenuEntry] = { [] }
    /// Given the controls that overflowed (as entries), the whole More menu.
    var more: ([MenuEntry]) -> [MenuEntry] = { $0 }
}

struct MeetingToolbarActions {
    var toggleMute: () -> Void = {}
    var joinAudio: () -> Void = {}
    var toggleVideo: () -> Void = {}
    var togglePeople: () -> Void = {}
    var toggleChat: () -> Void = {}
    var toggleRecording: () -> Void = {}
    var togglePause: () -> Void = {}
    var toggleNotes: () -> Void = {}
    var toggleDraw: () -> Void = {}
    /// Opens or closes the recording panel (R14.1).
    var toggleShots: () -> Void = {}
    var stopSharing: () -> Void = {}
    /// End: the first press arms, the second ends (CoordinatorController.requestEnd).
    var end: () -> Void = {}
    /// Keep going: puts End back everywhere.
    var keepGoing: () -> Void = {}
}

struct MeetingToolbarBar: View {
    let state: MeetingToolbarState
    let menus: MeetingToolbarMenus
    let actions: MeetingToolbarActions
    /// End asks again in place (`state.endArmed`, the coordinator's one EndConfirm). A modal alert
    /// would activate the app, which brings the main window forward over whatever is being taught from.
    private var endWidth: CGFloat { state.endArmed ? MeetingToolbarLayout.endArmed : MeetingToolbarLayout.end }

    static let height: CGFloat = 64
    fileprivate static let cellHeight: CGFloat = 52

    /// A glyph's colour token on the dark toolbar: Stop video is Zoom's red, camera state Off the quiet
    /// white, everything else white (R49, R17.3).
    static func tint(_ tint: VisibilitySymbol.Tint) -> Color {
        switch tint {
        case .stopped: return MeetingTheme.red
        case .neutral: return MeetingTheme.secondaryText
        case .net: return Color(nsColor: MeetingTheme.netNS)
        case .primary: return .white
        }
    }

    var body: some View {
        GeometryReader { geo in
            let fit = MeetingToolbarLayout.fit(
                specs: MeetingToolbarLayout.specs(showsSecurity: state.isHost, recording: state.recording,
                                                  showsDraw: state.showsDraw),
                // Armed End is wider than End; the fit makes room while it shows.
                width: geo.size.width, endWidth: endWidth)
            // Zoom centres the tools on the window: one pad, as wide as what
            // sits to the right of them, goes on the left.
            let rightWidth = (fit.showsClock ? MeetingToolbarLayout.clock + MeetingToolbarLayout.gap : 0)
                + endWidth
            HStack(spacing: MeetingToolbarLayout.gap) {
                // The pad yields first (layoutPriority) and never counts in
                // MeetingToolbarLayout.required, so a tight row loses its
                // centring before it clips a control.
                Color.clear.frame(maxWidth: rightWidth, maxHeight: 1).layoutPriority(-1)
                Spacer(minLength: MeetingToolbarLayout.spacer)
                ForEach(Array(pieces(fit.visible).enumerated()), id: \.offset) { _, piece in
                    switch piece {
                    case .divider: groupDivider
                    case .control(let id): control(id)
                    }
                }
                if !fit.visible.isEmpty { groupDivider }
                moreCell(overflow: fit.overflow)
                Spacer(minLength: MeetingToolbarLayout.spacer)
                if fit.showsClock {
                    Text(state.clock)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(MeetingTheme.secondaryText)
                        .frame(width: MeetingToolbarLayout.clock)
                        .help("How long the meeting has run")
                }
                endControl
            }
            .padding(.horizontal, MeetingToolbarLayout.side)
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(height: Self.height)
        // No background of its own: the window's frost shows through.
        .overlay(alignment: .top) { Rectangle().fill(MeetingTheme.hairline).frame(height: 1) }
        .environment(\.colorScheme, .dark)
    }

    /// The break between groups: a hairline in a gap wider than any inside one.
    private var groupDivider: some View {
        Rectangle().fill(MeetingTheme.hairline).frame(width: 1, height: 28)
            .frame(width: MeetingToolbarLayout.divider)
    }

    // MARK: Order

    private enum Piece { case control(ToolbarItemID), divider }

    /// The visible controls with a divider wherever the group changes.
    private func pieces(_ visible: [ToolbarItemID]) -> [Piece] {
        let specs = Dictionary(uniqueKeysWithValues:
            MeetingToolbarLayout.specs(showsSecurity: true).map { ($0.id, $0.group) })
        var out: [Piece] = []
        var last: Int?
        for id in visible {
            let group = specs[id] ?? 0
            if let last, last != group { out.append(.divider) }
            out.append(.control(id))
            last = group
        }
        return out
    }

    // MARK: Controls

    @ViewBuilder private func control(_ id: ToolbarItemID) -> some View {
        switch id {
        case .mute:
            withCaret(menus.audio, label: "Choose microphone and speaker") {
                if MuteHintRules.joinsAudioInsteadOfMuting(inMeeting: state.inMeeting, hasAudio: state.hasAudio) {
                    cell(symbol: "headphones", caption: "Join audio", tint: MeetingTheme.red, action: actions.joinAudio)
                } else {
                    cell(symbol: state.muted ? "mic.slash" : "mic",
                         caption: state.muted ? "Unmute" : "Mute",
                         tint: state.muted ? MeetingTheme.red : .white,
                         recordDot: state.recordingHearsYou,
                         help: state.recordingHearsYou ? MuteHintRules.hint : nil,
                         value: MuteHintRules.spokenValue(hearsYou: state.recordingHearsYou),
                         action: actions.toggleMute)
                        .disabled(!state.inMeeting)
                }
            }
        case .video:
            // One camera control: the icon is the state, a click turns it off or back on, the arrow
            // opens the four states (and the camera choice), then Stop video. While video is stopped
            // the icon is Zoom's red video.slash, the caption "Start video", and a click starts it (R49).
            let cam = StopVideoRules.cell(state: state.cameraState, videoStopped: state.videoStopped)
            withCaret(menus.video, label: "Camera menu") {
                cell(symbol: cam.symbol, caption: StopVideoRules.caption(videoStopped: state.videoStopped),
                     tint: Self.tint(cam.tint), on: cam.on,
                     symbolBadge: cam.symbolBadge, help: cam.help, width: MeetingToolbarLayout.cameraCell,
                     action: actions.toggleVideo)
                    .accessibilityLabel(cam.spoken)
                    .disabled(!state.inMeeting)
            }
        case .security:
            menuCell(symbol: "checkmark.shield", caption: "Security", enabled: state.inMeeting,
                     entries: menus.security)
        case .people:
            cell(symbol: "person.2", caption: state.waiting > 0 ? "\(state.waiting) waiting" : "Participants",
                 on: state.peopleOpen, badge: state.participants > 0 ? "\(state.participants)" : nil,
                 captionPill: state.waiting > 0, help: peopleHelp, value: HandNoticeWords.spoken(state.hands),
                 action: actions.togglePeople)
                .overlay(alignment: .topLeading) { HandCountBadge(count: state.hands).offset(x: 3, y: 2).allowsHitTesting(false) }
        case .chat:
            cell(symbol: "bubble.left", caption: "Chat", on: state.chatOpen,
                 badge: state.unread > 0 ? (state.unread > 9 ? "9+" : "\(state.unread)") : nil,
                 badgeFilled: true, action: actions.toggleChat)
        case .react:
            menuCell(symbol: "face.smiling", caption: "React", on: state.handRaised,
                     enabled: state.inMeeting, entries: menus.react)
        case .share:
            // Not sharing, Share IS the menu, so no caret: a second control
            // opening the same menu read as two buttons (owner, 2026-11-15).
            // Sharing, the button stops it and the caret keeps the options.
            if state.sharing {
                withCaret(menus.share, label: "Sharing options") {
                    cell(symbol: VisibilitySymbol.stopShare.name, caption: "Stop Share", tint: MeetingTheme.red,
                         action: actions.stopSharing)
                }
            } else {
                // Always on: the Present part works with no Zoom share (Zoom's own items grey themselves).
                menuCell(symbol: "arrow.up.square.fill", caption: "Share", tint: MeetingTheme.zoomGreen,
                         enabled: true, entries: menus.share)
            }
        case .record:
            HStack(spacing: MeetingToolbarLayout.gap) {
                cell(symbol: state.recStopArmed ? "exclamationmark.circle.fill" : state.recording ? "stop.circle.fill" : "record.circle",
                     caption: state.recStopArmed ? "Confirm" : state.recordingPhase.toolbarCaption(clock: state.recordClock),
                     tint: state.recording ? MeetingTheme.red : .white,
                     help: state.recStopArmed ? "Stop and save the recording. Esc keeps recording."
                         : state.recordingPhase.toolbarHelp,
                     action: actions.toggleRecording)
                    .disabled(state.recordingPhase == .saving)
                if state.recordingPhase.offersPause {
                    // Pauses the file only; the meeting carries on.
                    let paused = state.recordingPhase == .paused
                    cell(symbol: paused ? "play.circle" : "pause.circle",
                         caption: paused ? "Resume" : "Pause",
                         help: paused ? "Resume recording" : "Pause recording (the meeting carries on)",
                         action: actions.togglePause)
                }
            }
        case .draw:
            cell(symbol: "pencil.and.scribble", caption: "Draw", on: state.drawing,
                 help: state.drawing ? "Close the drawing tools"
                                     : "Draw on the screen you share (marks show to the meeting and in the recording)",
                 action: actions.toggleDraw)
        case .notes:
            cell(symbol: "note.text", caption: "Feedback", on: state.notesOn, help: state.notesBlock, action: actions.toggleNotes)
                .unavailable(because: state.notesBlock)
        case .shots:
            let base = state.shotsOpen ? "Close Recording" : "Choose the scenes for the recording"
            cell(symbol: "film.stack", caption: "Recording", on: state.shotsOpen,
                 symbolBadge: state.overlayLine == nil ? nil : "bubble.left.fill", badgeFilled: true,
                 recordDot: state.recordingPhase == .recording,   // R35.8: the tally
                 help: state.overlayLine.map { "\(base). \($0)" } ?? base,
                 value: state.overlayLine, action: actions.toggleShots)
        }
    }

    private var peopleHelp: String {
        var parts = ["Participants"]
        if state.waiting > 0 { parts.append("\(state.waiting) waiting to be admitted") }
        if let hands = HandNoticeWords.spoken(state.hands) { parts.append(hands) }
        return parts.joined(separator: ", ")
    }

    /// A control with the little chevron that opens its menu. Share only offers a
    /// caret while it is not itself the menu.
    @ViewBuilder private func withCaret<Content: View>(_ entries: @escaping () -> [MenuEntry],
                                                       label: String,
                                                       @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 0) {
            content()
            ToolbarCaret(label: label, entries: entries)
        }
    }

    private func moreCell(overflow: [ToolbarItemID]) -> some View {
        let entries = overflow.compactMap(overflowEntry)
        return menuCell(symbol: "ellipsis", caption: "More", badge: entries.isEmpty ? nil : "\(entries.count)") {
            menus.more(entries)
        }
    }

    /// A control that did not fit, as a line in More. The ones with their own
    /// menus come as submenus.
    private func overflowEntry(_ id: ToolbarItemID) -> MenuEntry? {
        switch id {
        case .mute: return nil
        case .video:
            return .submenu("Camera: \(state.cameraState.name)", enabled: state.inMeeting, menus.video())
        case .security: return .submenu("Security", enabled: state.inMeeting, menus.security())
        case .people:
            let notes = [state.waiting > 0 ? "\(state.waiting) waiting" : nil, HandNoticeWords.spoken(state.hands)].compactMap { $0 }
            return .item(notes.isEmpty ? "Participants" : "Participants (\(notes.joined(separator: ", ")))",
                         checked: state.peopleOpen, actions.togglePeople)
        case .chat:
            return .item(state.unread > 0 ? "Chat (\(state.unread) unread)" : "Chat",
                         checked: state.chatOpen, actions.toggleChat)
        case .react: return .submenu("React", enabled: state.inMeeting, menus.react())
        case .share:
            return state.sharing ? .item("Stop Share", actions.stopSharing)
                                 : .submenu("Share", menus.share())
        case .record:
            let row = state.recordingPhase.primaryRow
            return .item(row.title, enabled: row.isEnabled, actions.toggleRecording)
        case .draw:
            return .item(state.drawing ? "Close Drawing Tools" : "Draw on the Screen",
                         checked: state.drawing, actions.toggleDraw)
        case .notes: return .item("Feedback", checked: state.notesOn, actions.toggleNotes)
        case .shots: return .item("Recording", checked: state.shotsOpen, actions.toggleShots)
        }
    }

    // MARK: Cells

    /// The one control shape. Every cell on the bar is this: the glyph above its
    /// caption, with Zoom's hover wash behind it.
    private func glyph(symbol: String, caption: String, tint: Color = .white, on: Bool = false,
                       badge: String? = nil, badgeFilled: Bool = false, captionPill: Bool = false,
                       symbolBadge: String? = nil, recordDot: Bool = false,
                       width: CGFloat = MeetingToolbarLayout.cell) -> some View {
        ToolbarGlyph(symbol: symbol, symbolBadge: symbolBadge, recordDot: recordDot, caption: caption, tint: tint, on: on, badge: badge,
                     badgeFilled: badgeFilled, captionPill: captionPill, width: width, height: Self.cellHeight)
    }

    private func cell(symbol: String, caption: String, tint: Color = .white, on: Bool = false,
                      badge: String? = nil, symbolBadge: String? = nil, badgeFilled: Bool = false, captionPill: Bool = false,
                      recordDot: Bool = false, help: String? = nil, value: String? = nil,
                      width: CGFloat = MeetingToolbarLayout.cell,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            glyph(symbol: symbol, caption: caption, tint: tint, on: on, badge: badge,
                  badgeFilled: badgeFilled, captionPill: captionPill, symbolBadge: symbolBadge,
                  recordDot: recordDot, width: width)
        }
        .buttonStyle(.plain)
        .help(help ?? caption)
        .accessibilityLabel(caption)
        .accessibilityValue(value ?? "")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func menuCell(symbol: String, caption: String, tint: Color = .white, on: Bool = false,
                          badge: String? = nil, symbolBadge: String? = nil, enabled: Bool = true,
                          entries: @escaping () -> [MenuEntry]) -> some View {
        glyph(symbol: symbol, caption: caption, tint: tint, on: on, badge: badge, symbolBadge: symbolBadge)
            .opacity(enabled ? 1 : 0.4)
            // An AppKit overlay ignores SwiftUI's .disabled, so it is switched off here.
            .overlay { if enabled { MenuPopUpOverlay(label: caption, entries: entries) } }
            .help(caption)
    }

    // MARK: End

    @ViewBuilder private var endControl: some View {
        if state.endArmed {
            EndConfirmButtons(keep: state.endKeepLabel, confirm: state.endConfirmLabel, detail: state.endAskDetail,
                              startedAt: state.endAskStartedAt, timeout: state.endAskTimeout, height: 32,
                              onKeep: actions.keepGoing, onConfirm: actions.end)
                .frame(width: MeetingToolbarLayout.endArmed, alignment: .trailing)
        } else {
            Button(action: actions.end) {
                Text("End")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 32)
                    .background(MeetingTheme.end, in: RoundedRectangle(cornerRadius: MeetingTheme.controlRadius + 2))
            }
            .buttonStyle(.plain)
            .help(state.endName)
            .accessibilityLabel(state.endName)
        }
    }
}


/// The chevron beside a cell: its own hit area, with the same hover wash as the
/// glyph cell next to it.
private struct ToolbarCaret: View {
    let label: String
    let entries: () -> [MenuEntry]
    @State private var hovering = false

    var body: some View {
        Image(systemName: "chevron.up")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(MeetingTheme.secondaryText)
            .frame(width: MeetingToolbarLayout.caret, height: MeetingToolbarBar.cellHeight)
            .background(hovering ? MeetingTheme.hover : Color.clear,
                        in: RoundedRectangle(cornerRadius: MeetingTheme.controlRadius))
            .contentShape(Rectangle())
            .overlay { MenuPopUpOverlay(label: label, entries: entries) }
            .onHover { hovering = $0 }
            .help(label)
    }
}

/// One cell's drawing: glyph 22pt over an 11pt caption, a lighter rounded wash
/// while the pointer is over it or its panel is open.
private struct ToolbarGlyph: View {
    let symbol: String
    var symbolBadge: String?
    var recordDot = false
    let caption: String
    let tint: Color
    let on: Bool
    let badge: String?
    let badgeFilled: Bool
    let captionPill: Bool
    var width: CGFloat = MeetingToolbarLayout.cell
    let height: CGFloat
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(tint)
                .symbolBadge(symbolBadge, size: 10)
                .recordDot(recordDot, size: 8)
                .frame(height: 24)
                .overlay(alignment: .topTrailing) { badgeView.offset(x: 14, y: -5) }
            Text(caption)
                .font(.system(size: MeetingToolbarLayout.captionSize, weight: captionPill ? .semibold : .regular))
                .foregroundStyle(captionPill ? Color.black : MeetingTheme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.9)
                .padding(.horizontal, captionPill ? 4 : 0)
                .background(captionPill ? Brand.fill : Color.clear, in: Capsule())
        }
        .frame(width: width, height: height)
        .background(on || hovering ? MeetingTheme.hover : Color.clear,
                    in: RoundedRectangle(cornerRadius: MeetingTheme.controlRadius))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    /// Chat's unread is Zoom's red badge; a participant count is information, so
    /// it stays a neutral grey pill.
    @ViewBuilder private var badgeView: some View {
        if let badge {
            Text(badge)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 4)
                .frame(minWidth: 14, minHeight: 14)
                .background(badgeFilled ? MeetingTheme.red : Color.white.opacity(0.22), in: Capsule())
                .accessibilityLabel(badge)
        }
    }
}
