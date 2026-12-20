//
//  StageConsoleView.swift
//  Greenroom
//
//  The Stage console (docs/specs/stage-mode.md S10) as a PAGE of the main window, in Greenroom's own look. It is three
//  pieces drawn from plain values (`StageConsoleModel`) and handing every press to `StageConsoleActions`, so the live page
//  (`StageConsoleLive`) and the off-screen render (scripts/render/stage-console.sh) draw the same views:
//
//   - `StageConsoleSidebar`   the window's system sidebar column: Presenter, Cameras, Sound, On the screen
//   - `StageConsoleContent`   the page: the program at the recording's exact 16:9 with the layout cards under it, and a
//                             right column with the Questions and the Notes
//   - `StageConsoleBar`       the labelled bar along the page's bottom: Record (or the time, Pause, Stop), Projector,
//                             and End session alone at the right end, with the two-step question in their place while
//                             one is asked
//
//  It owns no decisions: which surface shows, the sizes and what a row says are in `StageConsoleRules`; the picture is the
//  real program (`ProgramPreviewView`), the layout cards are Home's (`RecordLayoutRules.cards`), questions are the
//  panel's rows (`QuestionRow`), the meters are the meeting's (`LevelMeterView`). Content sits on the window's own
//  backdrop in plain cards; nothing here is glass (the sidebar is the system's).
//
import AppKit
import SwiftUI

// MARK: - What the view is given

struct StageConsoleActions {
    var togglePause: () -> Void = {}
    /// The End session button and, once armed, its Confirm (the coordinator's two-step).
    var end: () -> Void = {}
    /// The Record button (S14.4): the countdown, then a take, inside the session.
    var record: () -> Void = {}
    /// Stop recording and, once armed, its Confirm (the coordinator's two-step); the session stays up.
    var stopRecording: () -> Void = {}
    var keepRecording: () -> Void = {}
    var pickLayout: (String) -> Void = { _ in }
    /// S17: a box moved or resized on the picture (the piece's id, its rect), Reset, and the Screen switch.
    var moveBox: (String, UnitRect) -> Void = { _, _ in }
    var resetLayout: () -> Void = {}
    var setScreenOn: (Bool) -> Void = { _ in }
    var toggleCamera: (String) -> Void = { _ in }
    var addCamera: () -> Void = {}
    var usePresentation: () -> Void = {}
    var stopPresenting: () -> Void = {}
    var removePresenter: () -> Void = {}
    /// Hot switch: remove one presenter of several (its card's menu).
    var removePresenterSlot: (Int) -> Void = { _ in }
    var goToSlide: (Int) -> Void = { _ in }
    var setJoinCard: (Bool) -> Void = { _ in }
    var clearQuestion: () -> Void = {}
    var perform: (QuestionAction, String) -> Void = { _, _ in }
    var addQuestion: (String) -> Void = { _ in }
    var replyToQuestion: (String, String) -> Void = { _, _ in }
    var editQuestion: (String, String) -> Void = { _, _ in }
    var setEveryoneSees: (Bool) -> Void = { _ in }
    var startFresh: () -> Void = {}
    var setProjectorPlace: (HopRules.Place) -> Void = { _ in }
    var removeHop: () -> Void = {}
    var allowKnock: (String) -> Void = { _ in }
    var declineKnock: (String) -> Void = { _ in }
    var copyQuestionsLink: () -> Void = {}
    var pickMic: (String) -> Void = { _ in }
    var setMacSound: (Bool) -> Void = { _ in }
    /// Saves the note being typed, at the moment its first key was pressed.
    var commitNote: () -> Void = {}
    /// Crew messages (C9): send one (crew id, words; nil back means sent, else the sentence to show), mark a conversation read.
    var sendMessage: (String, String) async -> String? = { _, _ in nil }
    var markMessagesRead: (String) -> Void = { _ in }
    /// The host's reaction to a note: the note's service id, the reaction key, on or off. Nil back means done.
    var reactToNote: (String, String, Bool) async -> String? = { _, _, _ in nil }
    /// Clip the last N minutes (1, 2 or 5; `ClipRules`): marks the recording, or cuts from the clip buffer. Says how it went.
    var clip: (Int) async -> ClipOutcome = { _ in .noSession }
    /// The Projector button (S10.8): opens or closes the Projector on the extended display.
    var toggleProjector: () -> Void = {}
    /// S15: the Add slide button (opens the file picker) and files dropped on the layouts row.
    var addSlide: () -> Void = {}
    var dropSlides: ([URL]) -> Void = { _ in }
    var pickSlide: (String) -> Void = { _ in }
    var removeSlide: (String) -> Void = { _ in }
    /// The Crew section (docs/specs/stage-cohost.md C2). Mac-only: a co-host cannot reach these. The knock actions serve old admitted tokens only (crew-signin-only).
    var cohostAllow: (String) -> Void = { _ in }
    var cohostDecline: (String) -> Void = { _ in }
    var cohostRemove: (String) -> Void = { _ in }
    /// Allow as an operator (C10); `cohostAllow` makes a moderator. And promote or demote someone who is in: id, then the new role.
    var cohostAllowAsOperator: (String) -> Void = { _ in }
    var cohostSetRole: (String, String) -> Void = { _, _ in }
    /// "Allow owner remote control" (L11).
    var cohostSetOwnerControl: (Bool) -> Void = { _ in }
    /// "New code" on the team QR window (S9.14): a new TEAM code in the same session.
    var newTeamCode: () -> Void = {}
    /// Sections (SC7): New section with a name (empty: "Section N") and the presenter's slot when picked; the auto-start switch.
    var newSection: (String, Int?) -> Void = { _, _ in }
    var setAutoSection: (Bool) -> Void = { _ in }
}

struct StageConsoleModel {
    struct EndAsk {
        /// Which question: stop the take (the session stays) or end the session.
        enum Kind { case stopRecording, endSession }
        var kind: Kind = .endSession
        var title: String, keep: String, confirm: String, detail: String
        var startedAt: Date?
        var timeout: TimeInterval
    }

    // The toolbar
    var sessionName = ""
    /// A take rolls (S14.4); false is the session up with nothing recording.
    var recording = true
    /// The countdown before a take is running, or the file of the last take is closing.
    var countingDown = false
    var saving = false
    var recordHelp = StageSessionRules.recordHelp(shortcut: nil)
    var paused = false
    /// Seconds into the take at a moment (the pill's own timer); nil before it has one.
    var elapsed: (Date) -> TimeInterval? = { _ in nil }
    var takeBusy = false
    var endAsk: EndAsk?
    var pauseHelp = "Pause recording"
    var endHelp = StageSessionRules.endSessionHelp
    /// The session has started: the audience can ask (S14.7); before that the Questions card waits.
    var sessionStarted = true
    var phase: PresentationRules.Phase = .waiting
    /// The AUDIENCE code (questions only) and the PRESENTER code (the old TEAM code; presenters only, S9.14).
    var code: String?
    var teamCode: String?
    /// The presenter waiting longest at the door (S12.4); the rest wait behind it.
    var knock: Knock?
    /// The Projector's place and the hop device's state, its knock waiting at the door, and the code its link carries (docs/specs/stage-hop.md).
    var hopKnock: Knock?
    var hopPlace: HopRules.Place = .presenterLaptop
    /// The second display for the room screen, and whether the Projector window is open (the Room screen card's note).
    var roomDisplay: RoomScreenChoice.DisplayState = .none
    var projectorWindowOpen = false
    var hopLink: HopRules.Link = .off
    var hopCode: String?

    // Program
    var layoutCards: [StageLayoutRules.Card] = []
    /// S17: the boxes of the layout on the picture, for dragging; the layout has hand-made changes; the Screen switch.
    var arrangeItems: [ArrangeItem] = []
    var layoutEdited = false
    var screenOn = true
    var cameraShape: RecordingCameraShape = .rounded
    /// S15: the host's own slides, after the layout cards, and their small pictures.
    var slideCards: [OwnSlideRules.Card] = []
    var slideThumbnails: [String: CGImage] = [:]
    /// Hot switch (stage-webrtc S28): each presenter's small live picture, by slot (only while two or more are in).
    var presenterImages: [Int: CGImage] = [:]
    /// The knock card's Allow words ("Allow as presenter 2" while others are in), and why it cannot run (nil when a slot is free).
    var knockAllowTitle = StageKnockRules.allow
    var knockAllowBlock: String?
    /// The presenter's screen right now (small, about every 3 s); nil while there is no picture.
    var presenterThumbnail: CGImage?

    // On the screen
    var showJoinCard = false
    var shownQuestion: AudienceQuestion?
    /// Two people at once: who showed the question and the join card, and the note when someone got there first.
    var shownByLine: String?
    var joinCardByLine: String?
    var slotNote: String?

    // Questions
    var questions: [AudienceQuestion] = []
    /// When answered questions were answered and since when the one on screen is up (`QuestionMoments`).
    var moments = QuestionMoments()
    /// Where the Questions card begins (the render's way to show a pile, an open box or an Undo; the app leaves it alone).
    var questionsStart = QuestionsCardView.Start()
    /// "Everyone sees all questions" (S9.11), the service's one value.
    var everyoneSees = false
    var questionsProblem: String?
    var hasQuestionsLink = false
    /// S9.9: a line under the Questions controls when the cards may not reach the room (`CardOwnerRules.Note`).
    var questionsNote: String?
    /// "Room screen: on the presenter's laptop" while the presenter plays the picture on the audience screen.
    var presenterRoomLine: String?
    /// Two presenters on laptops: the room screen goes dark while cables are swapped (`HotSwitchRules.laptopHint`); nil otherwise.
    var switchHint: String?

    // Notes
    /// Where a note typed now lands ("12:48").
    var noteStamp = "0:00"
    var notesSaved = 0
    /// Why no note can be taken now (`NotesRules.block`, the one rule); nil while a take is open.
    var notesBlock: String? = nil
    /// The notes thread, oldest first, each with its author (the host's own as "You"), clock, take time and reactions.
    var noteLines: [NoteLine] = []
    /// Private messages with the crew (C9).
    var messages = CrewMessagesState()
    /// Where the Messages panel begins (the render's way to show it open, or inside a thread; the app leaves it alone).
    var messagesStart: (showing: Bool, thread: String?) = (false, nil)
    /// Whether Clip works now, and why not (`ClipRules.availability`).
    var clip = ClipRules.Availability.ready

    // Sources
    var presentation = StageConsoleRules.presentationTile(.waiting, isSource: true)
    var cameras: [StageConsoleRules.CameraTile] = []
    var cameraNote: String?
    /// The Mac's address changed after a phone had been connected (stage-mode S18.6): the line, with a "Show code" button.
    var addressNote: String?
    /// A presenter is connected, in any phase (`StageConsoleRules.presenterConnected`).
    var presenterConnected = false
    /// "1920\u{00D7}1080 \u{00B7} 30 fps" while video flows (co-host snapshot only; the card observes the monitor itself).
    var presenterStats: String?

    // Sound
    var sounds: [StageConsoleRules.SoundRow] = StageConsoleRules.soundRows(recordsMacSound: false)
    /// 0...1 per sound row id, already smoothed.
    var levels: [String: Double] = [:]
    var microphones: [(id: String, name: String)] = []
    var micSelection = ""
    var micName = "System default"

    /// The Projector button's words and state (`StageConsoleRules.projectorButton`).
    var projector = RoomScreenChoice.bar(place: .presenterLaptop, windowOpen: false, display: .none, link: .off)

    /// The Crew section: the invite, who is in.
    var cohost = CoHostRules.Panel()

    /// The New section card (sections.md SC5 to SC8).
    var sections = SectionConsoleState()

    var actions = StageConsoleActions()
}

// MARK: - Shared chrome

/// The console's ONE surface (owner, 2026-12-15): see-through, so the window's backdrop shows through everywhere, as it does
/// behind the sidebar. A faint tint of the primary colour (it follows light and dark, text keeps its contrast) and a hairline;
/// no material, no solid fill. Every card, the notes box and the layouts' tiles use it through `.consoleSurface`.
enum ConsoleSurfaceStyle {
    static let tint = 0.06
    static let hairline = 0.10
}

extension View {
    func consoleSurface(radius: CGFloat, fill: Double = ConsoleSurfaceStyle.tint) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.primary.opacity(fill)))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Color.primary.opacity(ConsoleSurfaceStyle.hairline), lineWidth: 1))
    }
}

/// One choice in the Room screen list: a hollow ring (a clear stroke) or, selected, a Brand.green ring with a solid dot, the label,
/// and its own one-line explanation beneath. The whole row is the button; hover tints it; keyboard focus draws a ring.
private struct RoomPlaceRow: View {
    let place: HopRules.Place
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false
    @FocusState private var focused: Bool
    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 8) {
                ZStack {
                    Circle().strokeBorder(selected ? AnyShapeStyle(Brand.green) : AnyShapeStyle(Color.primary.opacity(0.55)), lineWidth: 1.5)
                    if selected { Circle().fill(Brand.green).padding(4) }
                }
                .frame(width: 16, height: 16).padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(place.title).font(.system(size: 13, weight: .semibold))
                    Text(place.help).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 6).padding(.horizontal, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(hovering ? 0.08 : (selected ? 0.05 : 0))))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Brand.green, lineWidth: 2).opacity(focused ? 1 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focused)
        .onHover { hovering = $0 }
        .help(place.help)
        .accessibilityLabel(place.title)
        .accessibilityHint(place.help)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

/// One card on the window's backdrop: the console surface, 14pt panel radius unless given.
private struct ConsoleCard<Content: View>: View {
    var radius: CGFloat = 14
    var padding: CGFloat = 12
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .consoleSurface(radius: radius)
    }
}

/// The mono eyebrow over a section ("PRESENTER"), with an optional trailing control.
struct ConsoleEyebrow<Trailing: View>: View {
    let title: String
    /// A header whose trailing control comes and goes keeps one height, so nothing below it jumps.
    var minHeight: CGFloat = 0
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: 6) {
            Text(title.uppercased()).font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(0.8)
                .foregroundStyle(.secondary)
            Spacer(minLength: 6)
            trailing
        }
        .frame(minHeight: minHeight)
    }
}

/// Green words that act (DESIGN.md: green text is `Brand.link`, never the lime).
private struct ConsoleLinkButton: View {
    let title: String
    var help: String?
    var reason: String?
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(reason == nil ? Brand.link : Color.secondary)
        }
        .buttonStyle(.plain)
        .unavailable(because: reason)
        .help(help ?? title)
    }
}

/// A source's glyph in its small rounded square.
/// A quiet word that acts (secondary, not green): Remove and its like.
private struct ConsoleQuietButton: View {
    let title: String
    var help: String?
    let action: () -> Void
    var body: some View {
        Button(action: action) { Text(title).font(.system(size: 12)).foregroundStyle(.secondary) }
            .buttonStyle(.plain)
            .help(help ?? title)
    }
}

private struct ConsoleGlyph: View {
    let symbol: String
    var body: some View {
        Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(.secondary)
            .frame(width: 30, height: 30)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
    }
}

struct ConsoleSwitch: View {
    let title: String
    let isOn: Bool
    let set: (Bool) -> Void
    var body: some View {
        Toggle(title, isOn: Binding(get: { isOn }, set: set))
            .labelsHidden().toggleStyle(.switch).controlSize(.small).tint(Brand.green)
    }
}

// MARK: - The bottom bar

/// The session's controls, labelled, in a bar along the bottom of the page (S10.9): the Record group, Projector, then
/// End session alone at the right end. A docked bar is content, not floating, so it has no glass; it has no fill either
/// (the page's see-through look, owner 2026-12-15): just a hairline on top. While a Stop or End question is asked it takes the bar's place, in the same row.
struct StageConsoleBar: View {
    let model: StageConsoleModel

    var body: some View {
        Group {
            if let ask = model.endAsk {
                askRow(ask)
            } else {
                // The full words first; the same row with the display's name dropped when it would not fit.
                ViewThatFits(in: .horizontal) {
                    row(compact: false)
                    row(compact: true)
                }
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .padding(.horizontal, 16)
        .frame(height: StageConsoleRules.bottomBarHeight)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .top) { Rectangle().fill(Color.primary.opacity(ConsoleSurfaceStyle.hairline)).frame(height: 1) }
        .animation(.easeOut(duration: 0.15), value: model.endAsk != nil)
    }

    private func row(compact: Bool) -> some View {
        let bar = StageSessionRules.topBar(recording: model.recording, countingDown: model.countingDown,
                                           takeBusy: model.takeBusy, saving: model.saving)
        return HStack(spacing: 10) {
            recordGroup(bar)
            projectorButton(compact: compact)
            Spacer(minLength: 12)
            Button { model.actions.end() } label: {
                Label(StageSessionRules.endSessionTitle, systemImage: "xmark.circle")
            }
            .foregroundStyle(.red)
            .unavailable(because: StageSessionRules.busyReason(takeBusy: model.takeBusy))
            .help(model.endHelp)
        }
        .labelStyle(.titleAndIcon)
        .lineLimit(1)
    }

    @ViewBuilder private func recordGroup(_ bar: StageSessionRules.TopBar) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let g = StageConsoleRules.recordGroup(recording: bar.showsTake, paused: model.paused,
                                                  elapsed: model.elapsed(context.date))
            HStack(spacing: 10) {
                if g.showsClock {
                    HStack(spacing: 6) {
                        Circle().fill(model.paused ? Color.secondary : Color.red).frame(width: 9, height: 9)
                        Text(g.clock).font(.system(size: 14, weight: .semibold, design: .monospaced))
                            .foregroundStyle(model.paused ? Color.secondary : Color.primary)
                            .fixedSize()
                    }
                    .padding(.trailing, 2)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(model.paused ? "Recording paused at \(g.clock.replacingOccurrences(of: "Paused ", with: ""))"
                                                     : "Recording \(g.clock)")
                    Button { model.actions.togglePause() } label: { Label(g.pauseTitle, systemImage: g.pauseSymbol) }
                        .help(model.pauseHelp)
                    Button { model.actions.stopRecording() } label: { Label(g.stopTitle, systemImage: "stop.fill") }
                        .unavailable(because: StageSessionRules.busyReason(takeBusy: model.takeBusy))
                        .help(StageSessionRules.stopRecordingHelp)
                } else {
                    Button { model.actions.record() } label: {
                        HStack(spacing: 6) {
                            Circle().fill(Color.white).frame(width: 9, height: 9)
                            Text(g.recordTitle)
                        }
                    }
                    .buttonStyle(.borderedProminent).tint(.red)
                    .unavailable(because: bar.recordReason)
                    .help(model.recordHelp)
                }
            }
        }
        .fixedSize()
    }

    /// Lit (the brand green, from the token) while the Projector is open; disabled with the reason as its help otherwise.
    private func projectorButton(compact: Bool) -> AnyView {
        let p = model.projector
        let title = compact ? p.compactTitle : p.title
        if p.isLabel {
            // Nothing to press (the laptop or a hop device owns the room screen): a quiet status, with the hop state's dot.
            return AnyView(Label(title, systemImage: "rectangle.on.rectangle")
                .font(.system(size: 12)).foregroundStyle(p.lit ? AnyShapeStyle(Brand.green) : AnyShapeStyle(.secondary))
                .help(p.help).accessibilityElement(children: .ignore).accessibilityLabel(p.title))
        }
        return AnyView(Button { model.actions.toggleProjector() } label: {
            Label(title, systemImage: "rectangle.on.rectangle")
        }
        .tint(p.lit ? Brand.green : nil)
        .unavailable(because: p.reason)
        .help(p.help)
        .accessibilityLabel(p.title)
        .accessibilityValue(p.lit ? "On" : "Off"))
    }

    private func askRow(_ ask: StageConsoleModel.EndAsk) -> some View {
        EndConfirmStrip(title: ask.title, keep: ask.keep, confirm: ask.confirm, detail: ask.detail,
                        startedAt: ask.startedAt, timeout: ask.timeout, height: 32, leadingPad: 0, trailingPad: 0,
                        onKeep: { model.actions.keepRecording() },
                        onConfirm: { ask.kind == .stopRecording ? model.actions.stopRecording() : model.actions.end() })
    }
}

// MARK: - The sidebar

struct StageConsoleSidebar: View {
    let model: StageConsoleModel
    @State private var confirmingRemove = false
    @State private var teamQR: QuestionsRules.TeamLinkRole?
    @State private var hopQR = false
    @State private var fullScreen = false

    var body: some View {
        GeometryReader { geo in
            sidebarScroll(safeTop: geo.safeAreaInsets.top)
        }
        .onAppear { fullScreen = (NSApp.mainWindow ?? NSApp.keyWindow)?.styleMask.contains(.fullScreen) ?? false }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in fullScreen = true }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in fullScreen = false }
    }

    private func sidebarScroll(safeTop: CGFloat) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                codeBanner
                presenterSection
                projectorSection
                SectionStartCard(state: model.sections, start: model.actions.newSection, setAuto: model.actions.setAutoSection)
                cohostSection
                camerasSection
                soundSection
                onTheScreenSection
            }
            .padding(.horizontal, 14)
            // The window's own title-bar inset is already above this; only the rest (StageConsoleRules.sidebarTopInset).
            .padding(.top, StageConsoleRules.sidebarTopInset(safeTop: safeTop, fullScreen: fullScreen))
            .padding(.bottom, 16)
        }
        .scrollContentBackground(.hidden)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(StageConsoleRules.consoleTitle)
    }

    // MARK: The code (the one place it is written)

    /// The session code, large, grouped "202 222" and in tabular figures so it reads aloud, with the address under it.
    /// The audience's code and the team's; one row alone when the service gave one code for both jobs.
    @ViewBuilder private var codeBanner: some View {
        if let code = model.code {
            ConsoleCard(radius: 10, padding: 10) {
                VStack(spacing: 8) {
                    // The audience's code lives in the Questions panel; here only the team's (or the one code for everyone).
                    if model.teamCode == nil {
                        codeRow(QuestionsRules.oneCodeLabel, code, kind: .audience,
                                help: "Everyone types this code at \(QuestionsRules.shortAddress): the audience and presenters.")
                    }
                    if let team = model.teamCode {
                        codeRow(QuestionsRules.teamLabel, team, kind: .team, help: QuestionsRules.teamHelp) {
                            HStack(spacing: 6) {
                                ForEach(QuestionsRules.TeamLinkRole.allCases) { role in
                                    Button(role.qrButton) { teamQR = role }.controlSize(.small).help(role.qrHelp)
                                }
                            }
                        }
                    }
                    CopyHoverButton(label: QuestionsRules.shortAddress, labelFont: .system(size: 12, weight: .medium),
                                    labelColor: Brand.link, showsIcon: false,
                                    choices: [QuestionsRules.copyAddressChoice],
                                    accessibility: QuestionsRules.copyAddressHelp, help: QuestionsRules.copyAddressHelp) { Color.clear.frame(width: 0, height: 0) }
                }
                .frame(maxWidth: .infinity)
            }
            .sheet(item: $teamQR) { role in
                if let team = model.teamCode {
                    TeamCodeJoinSheet(code: team, role: role, knock: sheetKnock(role), newCode: model.actions.newTeamCode) { teamQR = nil }
                }
            }
        }
    }

    /// The oldest knock for the role whose QR is open, so the sheet shows it the moment the scan lands. Allow lets them in
    /// and closes the sheet (its job is done); Decline keeps it open for the next scan.
    private func sheetKnock(_ role: QuestionsRules.TeamLinkRole) -> ScanToJoinKnock? {
        switch role {
        case .presenter:
            guard let k = model.knock else { return nil }
            return ScanToJoinKnock(text: StageKnockRules.wantsToPresent(k.label),
                                   detail: StageKnockRules.browserLine(label: k.label, browser: k.browser),
                                   allow: { model.actions.allowKnock(k.id); teamQR = nil }, decline: { model.actions.declineKnock(k.id) })
        case .hop:
            guard let k = model.hopKnock else { return nil }
            return ScanToJoinKnock(text: HopRules.wantsToProject, detail: HopRules.knockDetail(label: k.label, browser: k.browser),
                                   allow: { model.actions.allowKnock(k.id); hopQR = false }, decline: { model.actions.declineKnock(k.id) })
        }
    }

    /// "Audience 202 222": the label, the code large in tabular figures (so it reads aloud), and an optional button.
    private func codeRow<Extra: View>(_ label: String, _ code: String, kind: QuestionsRules.CodeKind, help: String, @ViewBuilder extra: () -> Extra = { EmptyView() }) -> some View {
        VStack(spacing: 2) {
            CopyHoverButton(label: label, labelFont: .system(size: 11, weight: .semibold), labelColor: nil, showsIcon: true,
                            choices: QuestionsRules.copyChoices(kind, code: code),
                            accessibility: QuestionsRules.copyAccessibilityLabel(kind),
                            help: help + " " + QuestionsRules.copyHelp(kind) + ".") {
                Text(StageSignalRules.displayCode(code))
                    .font(.system(size: 28, weight: .bold, design: .monospaced)).monospacedDigit().tracking(2)
                    .minimumScaleFactor(0.7).lineLimit(1)
            }
            extra()
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Presenter

    /// One card for every state (S10.27): the title row (dot, state, a quiet Remove), then only what the state has: its detail, the
    /// three facts while a picture streams, one amber warning, where it shows, a knock. Presenting is a screen share only, so there
    /// are no slide buttons.
    private var presenterSection: some View {
        let p = StageConsoleRules.presenter(model.phase)
        let tile = model.presentation
        let streaming = PresenterCardRules.showsFacts(model.phase)
        return VStack(alignment: .leading, spacing: 8) {
            ConsoleEyebrow(title: StageConsoleRules.presenterTitle) {}
            ConsoleCard(radius: 10, padding: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    presenterTitleRow(p)
                    if !streaming, !tile.detail.isEmpty, tile.detail != p.text {
                        Text(tile.detail).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if streaming { PresenterFactsView(fallback: tile.detail) }
                    if let line = model.presenterRoomLine {
                        Text(line).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if !tile.isSource {
                        Button("Put the slides in the recording") { model.actions.usePresentation() }
                            .controlSize(.small)
                    }
                    PresenterStatusLines()
                    if let knock = model.knock { knockRow(knock) }
                    // S17: the screen slot is one of the sources of the layout; off leaves it out of every layout.
                    HStack(spacing: 10) {
                        Text(StageLayoutRules.screenSwitchTitle).font(.system(size: 12))
                        Spacer(minLength: 4)
                        ConsoleSwitch(title: StageLayoutRules.screenSwitchTitle, isOn: model.screenOn) { model.actions.setScreenOn($0) }
                    }
                    .help(StageLayoutRules.screenSwitchHelp)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// Status dot, the state in words, and at the right a quiet Remove. Remove asks first.
    private func presenterTitleRow(_ p: StageConsoleRules.Presenter) -> some View {
        HStack(spacing: 8) {
            Circle().fill(p.tone == .live ? AnyShapeStyle(Brand.green) : AnyShapeStyle(.secondary)).frame(width: 7, height: 7)
            if confirmingRemove {
                Text(StageConsoleRules.removePresenterAsk).font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 4)
                Button(StageConsoleRules.removePresenterTitle, role: .destructive) { confirmingRemove = false; model.actions.removePresenter() }
                Button("Cancel") { confirmingRemove = false }
            } else {
                Text(p.text).font(.system(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if model.presenterConnected {
                    ConsoleQuietButton(title: StageConsoleRules.removePresenterTitle, help: StageConsoleRules.removePresenterHelp) { confirmingRemove = true }
                }
            }
        }
        .controlSize(.small)
    }

    /// One knock at a time, oldest first: who, then Allow (the prominent one) and Decline.
    private func knockRow(_ knock: Knock) -> some View {
        KnockRow(text: StageKnockRules.wantsToPresent(knock.label),
                 detail: StageKnockRules.browserLine(label: knock.label, browser: knock.browser),
                 allowTitle: model.knockAllowTitle, allowBlock: model.knockAllowBlock,
                 allow: { model.actions.allowKnock(knock.id) }, decline: { model.actions.declineKnock(knock.id) })
    }

    // MARK: Room screen (docs/specs/stage-hop.md)

    /// "Room screen": who drives the screen in the room. Presenter's laptop (the old guided flow; the Mac only records), This Mac
    /// (the Projector window on a screen plugged into it) or Hop device (a laptop at the room screen). One short line explains the
    /// choice. This Mac without a usable display says what to plug in, with a small "Use a hop device instead". With the hop device:
    /// its state, the link and QR, a knock to Allow, a quiet Remove.
    private var projectorSection: some View {
        let link = model.hopLink
        let note = RoomScreenChoice.cardNote(place: model.hopPlace, display: model.roomDisplay, windowOpen: model.projectorWindowOpen)
        return VStack(alignment: .leading, spacing: 8) {
            ConsoleEyebrow(title: HopRules.sectionTitle) {}
            ConsoleCard(radius: 10, padding: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    // Three titles never fit one segmented row in a rail 280pt wide: a list does, drawn by hand so the ring reads on the dark card.
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(HopRules.Place.allCases) { place in
                            RoomPlaceRow(place: place, selected: model.hopPlace == place) { model.actions.setProjectorPlace(place) }
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(HopRules.pickerLabel)
                    if let note {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(note.text).font(.system(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                            if note.offersHop {
                                Button(RoomScreenChoice.useHopTitle) { model.actions.setProjectorPlace(.hopDevice) }
                                    .controlSize(.small).help(RoomScreenChoice.useHopHelp)
                            }
                        }
                    }
                    if model.hopPlace == .hopDevice {
                        HStack(spacing: 8) {
                            Circle().fill(link == .live ? AnyShapeStyle(Brand.green) : AnyShapeStyle(.secondary)).frame(width: 7, height: 7)
                            Text(HopRules.statusLine(link)).font(.system(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            if link.isPaired {
                                ConsoleQuietButton(title: HopRules.removeTitle, help: HopRules.removeHelp) { model.actions.removeHop() }
                            }
                        }
                        if let detail = HopRules.detailLine(link) {
                            Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        if let k = model.hopKnock {
                            KnockRow(text: HopRules.wantsToProject, detail: HopRules.knockDetail(label: k.label, browser: k.browser),
                                     allow: { model.actions.allowKnock(k.id) }, decline: { model.actions.declineKnock(k.id) })
                        }
                        if model.hopCode != nil {
                            Button(HopRules.showQRTitle) { hopQR = true }.controlSize(.small).help(HopRules.showQRHelp)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .sheet(isPresented: $hopQR) {
            if let code = model.hopCode {
                TeamCodeJoinSheet(code: code, role: .hop, knock: sheetKnock(.hop), newCode: model.actions.newTeamCode) { hopQR = false }
            }
        }
    }

    // MARK: Crew (docs/specs/stage-cohost.md C2)

    private var cohostSection: some View {
        let c = model.cohost
        return VStack(alignment: .leading, spacing: 8) {
            ConsoleEyebrow(title: CoHostRules.sectionTitle) {}
            ConsoleCard(radius: 10, padding: 10) {
                CoHostCard(panel: c, actions: model.actions)
            }
        }
        .animation(.easeOut(duration: 0.15), value: c)
    }

    // MARK: Cameras

    private var camerasSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            ConsoleEyebrow(title: StageConsoleRules.camerasTitle) {
                ConsoleLinkButton(title: StageConsoleRules.addCameraTitle,
                                  help: "Pair a phone as another camera.") { model.actions.addCamera() }
            }
            ConsoleCard(radius: 10, padding: 10) {
                VStack(alignment: .leading, spacing: 10) {
                    if model.cameras.isEmpty {
                        Text("No camera found.").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    ForEach(model.cameras) { camera in
                        HStack(spacing: 10) {
                            ConsoleGlyph(symbol: camera.symbol)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(camera.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                Text(camera.detail).font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            ConsoleSwitch(title: camera.name, isOn: camera.on) { _ in model.actions.toggleCamera(camera.id) }
                                .unavailable(because: camera.unavailableReason)
                        }
                        .help(camera.on ? "Take \(camera.name) out of the recording" : "Put \(camera.name) in the recording")
                    }
                    if let note = model.cameraNote {
                        Text(note).font(.system(size: 11)).foregroundStyle(Brand.netText).fixedSize(horizontal: false, vertical: true)
                    }
                    if let note = model.addressNote {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(note).font(.system(size: 11)).foregroundStyle(Brand.netText).fixedSize(horizontal: false, vertical: true)
                            ConsoleLinkButton(title: NetworkChangeRules.showCodeTitle, help: "Shows the code to scan on each phone.") { model.actions.addCamera() }
                        }
                    }
                }
            }
        }
    }

    // MARK: Sound

    private var soundSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            ConsoleEyebrow(title: StageConsoleRules.soundTitle) { micMenu }
            ConsoleCard(radius: 10, padding: 10) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(model.sounds) { row in
                        HStack(spacing: 10) {
                            ConsoleGlyph(symbol: row.kind == .microphone ? "mic.fill" : row.kind == .phoneMic ? "iphone" : "speaker.wave.2.fill")
                            VStack(alignment: .leading, spacing: 5) {
                                Text(row.kind == .microphone ? model.micName : row.title)
                                    .font(.system(size: 13, weight: .medium)).lineLimit(1)
                                ConsoleMeter(level: model.levels[row.id] ?? 0)
                                    .frame(height: 8)
                                    .accessibilityLabel("\(row.title) level")
                                    .accessibilityValue("\(Int(((model.levels[row.id] ?? 0) * 100).rounded())) percent")
                                if let note = row.note {
                                    Text(note).font(.system(size: 11)).foregroundStyle(.secondary)
                                }
                            }
                            if row.kind == .macSound {
                                ConsoleSwitch(title: row.title, isOn: true) { model.actions.setMacSound($0) }
                                    .help("Stops recording the Mac\u{2019}s sound from the next recording.")
                            }
                        }
                    }
                }
            }
        }
    }

    private var micMenu: some View {
        Menu {
            Button { model.actions.pickMic("") } label: {
                Label("System default", systemImage: model.micSelection.isEmpty ? "checkmark" : "")
            }
            ForEach(model.microphones, id: \.id) { mic in
                Button { model.actions.pickMic(mic.id) } label: {
                    Label(mic.name, systemImage: model.micSelection == mic.id ? "checkmark" : "")
                }
            }
        } label: {
            Text(StageConsoleRules.changeMicTitle).font(.system(size: 12, weight: .semibold)).foregroundStyle(Brand.link)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Choose the microphone")
        .accessibilityLabel("Microphone: \(model.micName)")
    }

    // MARK: On the screen

    private var onTheScreenSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            ConsoleEyebrow(title: StageConsoleRules.onTheScreenTitle) { EmptyView() }
            ConsoleCard(radius: 10, padding: 10) {
                VStack(alignment: .leading, spacing: 10) {
                    if let q = model.shownQuestion {
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Question showing").font(.system(size: 13))
                                Text(q.text).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 4)
                            Button("Clear") { model.actions.clearQuestion() }.controlSize(.small).help(StageConsoleRules.clearHelp)
                        }
                    } else {
                        Text(StageConsoleRules.nothingShownText).font(.system(size: 11)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

// MARK: - A knock that gets noticed

/// Someone asks to present. The whole sentence on as many lines as it needs, then Allow and Decline. It slides and
/// fades in (250ms ease-out), and its amber edge breathes about every 2 s until a button is pressed (the row is gone then).
/// Reduce Motion: no slide, no breathing, a steady edge. Amber is the token `Brand.net`.
struct KnockRow: View {
    let text: String
    /// A quiet line under the sentence (the presenter's browser); nil for none.
    var detail: String? = nil
    /// "Allow", or "Allow as presenter 2" when it matters which slot; says why not when four presenters are already in.
    var allowTitle = StageKnockRules.allow
    var allowBlock: String?
    let allow: () -> Void
    let decline: () -> Void
    /// A second way to let them in ("Make operator", C10); nil for none.
    var secondaryAllow: (title: String, action: () -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var arrived = false
    @State private var glow = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(text).font(.system(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                if let detail { Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                if let secondaryAllow { Button(secondaryAllow.title, action: secondaryAllow.action) }
                Button(allowTitle, action: allow).buttonStyle(.borderedProminent).tint(Brand.buttonFill).unavailable(because: allowBlock)
                Button(StageKnockRules.decline, action: decline)
            }
        }
        .controlSize(.small)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Brand.net.opacity(0.14)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(Brand.net.opacity(reduceMotion ? 0.8 : (glow ? 0.95 : 0.25)), lineWidth: 1.5))
        .opacity(arrived || reduceMotion ? 1 : 0)
        .offset(y: arrived || reduceMotion ? 0 : -8)
        .onAppear {
            if reduceMotion { arrived = true; return }
            withAnimation(.easeOut(duration: 0.25)) { arrived = true }
            withAnimation(.easeInOut(duration: 1).repeatForever(autoreverses: true)) { glow = true }
        }
        .accessibilityElement(children: .contain)
    }
}

// MARK: - The Crew card

/// The crew: who is in (Remove) and the Invite row. Crew sign in and join only by invite (crew-signin-only), so nobody knocks here.
private struct CoHostCard: View {
    let panel: CoHostRules.Panel
    let actions: StageConsoleActions

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !panel.ready && panel.problem == nil {
                Text(CoHostRules.startingText).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            if panel.ready && panel.people.isEmpty {
                Text(CoHostRules.nobodyText).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            ForEach(panel.people) { person in personRow(person) }
            if panel.ready { ownerControlRow }
            if panel.ready { CrewInviteSection() }   // crew invites: the Invite button, the sheet, who is invited
            if let problem = panel.problem {
                Text(problem).font(.system(size: 11)).foregroundStyle(Brand.netText).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)   // as wide as the other cards, whatever it says
    }

    /// L11: the owner may run this session's console from the web with no code. On by default.
    private var ownerControlRow: some View {
        HStack(spacing: 10) {
            Text(CoHostRules.ownerControlTitle).font(.system(size: 12)).lineLimit(1)
            Spacer(minLength: 4)
            ConsoleSwitch(title: CoHostRules.ownerControlTitle, isOn: panel.ownerControl, set: { actions.cohostSetOwnerControl($0) })
        }
        .help(CoHostRules.ownerControlHelp)
        .accessibilityElement(children: .combine)
    }

    private func personRow(_ person: CoHostRules.Person) -> some View {
        HStack(spacing: 10) {
            ConsoleGlyph(symbol: person.isOwner ? "globe" : person.kind == "phone" ? "iphone" : "laptopcomputer")
            VStack(alignment: .leading, spacing: 1) {
                Text(CoHostRules.personLabel(person)).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text(CoHostRules.personRole(person) + " \u{00B7} " + CoHostRules.personDetail(person)).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                if let change = CoHostRules.roleChange(of: person, among: panel.people) {
                    ConsoleLinkButton(title: change.title, help: "Changes what \(person.name) can do in the session.") { actions.cohostSetRole(person.id, change.role) }
                }
                ConsoleLinkButton(title: CoHostRules.removeTitle, help: person.isOwner ? CoHostRules.ownerRemoveHelp(person.name) : CoHostRules.removeHelp(person.name)) { actions.cohostRemove(person.id) }
            }
        }
    }
}

// MARK: - The page

struct StageConsoleContent: View {
    let model: StageConsoleModel
    let program: ProgramPreviewFeed
    @Binding var draft: String
    /// The notes card shows Messages instead of Notes (C9).
    @State private var showsMessages: Bool

    init(model: StageConsoleModel, program: ProgramPreviewFeed, draft: Binding<String>) {
        self.model = model; self.program = program; _draft = draft
        _showsMessages = State(initialValue: model.messagesStart.showing)
    }

    private static let gap: CGFloat = 16
    private static let cardsHeight: CGFloat = 214   // two rows: layouts, then the screen (S15.8)

    var body: some View {
        GeometryReader { geo in
            let right = StageConsoleRules.rightColumnWidth(for: geo.size.width)
            HStack(alignment: .top, spacing: Self.gap) {
                centre
                VStack(spacing: Self.gap) {
                    questionsCard.frame(maxHeight: .infinity)
                    // Notes fold to their title while nothing records: then the card is only as tall as that (no gap under
                    // Questions, which takes the room), and it opens to its height when a take starts.
                    notesCard.frame(height: model.notesBlock == nil || showsMessages ? max(220, geo.size.height * 0.44) : nil)
                }
                .animation(Collapse.animation, value: model.notesBlock == nil || showsMessages)
                .frame(width: right)
            }
            .padding(Self.gap)
        }
    }

    // MARK: Program and layouts

    private var centre: some View {
        GeometryReader { geo in
            let room = CGSize(width: geo.size.width, height: max(0, geo.size.height - Self.cardsHeight - 12))
            let frame = StageConsoleRules.programFrame(in: room)
            VStack(spacing: 12) {
                ProgramPreviewView(feed: program) {
                    // S17: move a box by dragging it, resize by a handle: the same arranger as Home's preview.
                    PreviewArranger(items: model.arrangeItems,
                                    onChange: { id, rect in model.actions.moveBox(id, rect) },
                                    onCommit: { id, rect in model.actions.moveBox(id, rect) })
                }
                    .frame(width: frame.width, height: frame.height)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
                    .accessibilityLabel("The recording picture")
                layoutsRow(width: frame.width)
            }
            .frame(maxWidth: .infinity, alignment: .top)
        }
    }

    /// Two rows, two separate choices (S15.8): the layout the recording is in, and what the screen shows.
    private func layoutsRow(width: CGFloat) -> some View {
        let screenCount = model.screenOn ? CGFloat(model.slideCards.count + 1) : 0
        let count = max(CGFloat(model.layoutCards.count), screenCount)
        let each = min(160, max(88, (width - (count - 1) * 10) / count))
        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(OwnSlideRules.layoutsRowTitle).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    if model.layoutEdited {
                        ConsoleLinkButton(title: StageLayoutRules.resetTitle, help: StageLayoutRules.resetHelp) { model.actions.resetLayout() }
                    }
                }
                if model.layoutCards.isEmpty {
                    Text(StageLayoutRules.emptyNote)
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(model.layoutCards) { card in layoutCard(card, width: each) }
                    }
                    .padding(.vertical, 2)
                }
            }
            // The Screen row folds away with "Screen on stage" off: nothing to choose for a slot that is not in the picture.
            if model.screenOn {
                VStack(alignment: .leading, spacing: 4) {
                    Text(OwnSlideRules.rowTitle).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    if let hint = model.switchHint {
                        Text(hint).font(.system(size: 11)).foregroundStyle(Brand.netText).fixedSize(horizontal: false, vertical: true)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(model.slideCards) { card in slideCard(card, width: each) }
                            addSlideTile(width: each)
                        }
                        .padding(.vertical, 2)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.screenOn)
        .frame(width: width, alignment: .leading)
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard model.screenOn else { return false }
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url { DispatchQueue.main.async { model.actions.dropSlides([url]) } }
                }
            }
            return true
        }
    }

    private func layoutCard(_ card: StageLayoutRules.Card, width: CGFloat) -> some View {
        Button { model.actions.pickLayout(card.id) } label: {
            VStack(spacing: 4) {
                SceneSchematic(design: card.design)
                    .environment(\.recordingCameraShape, model.cameraShape)
                HStack(spacing: 4) {
                    Text(card.title)
                        .font(.system(size: 11, weight: card.selected ? .semibold : .regular))
                        .foregroundStyle(card.selected ? .primary : .secondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    if card.edited {
                        Text(StageLayoutRules.editedMark).font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(6)
            .frame(width: width)
        }
        .greenroomTile(role: .choice(selected: card.selected), radius: 10)
        .help(card.edited ? card.title + " (" + StageLayoutRules.editedMark + ")" : card.title)
        .accessibilityLabel(card.title)
        .accessibilityAddTraits(card.selected ? .isSelected : [])
    }

    /// S15.8: one card of the screen row: the presenter's screen, or one of the host's own slides. Pressing it makes it
    /// what the screen shows (every layout's screen box, the recording and the room screen); the layout is not touched.
    private func slideCard(_ card: OwnSlideRules.Card, width: CGFloat) -> some View {
        Button { model.actions.pickSlide(card.id) } label: {
            VStack(spacing: 4) {
                ZStack {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color(.sRGB, red: PictureLook.backdrop.red, green: PictureLook.backdrop.green, blue: PictureLook.backdrop.blue))
                    if let slot = card.slot, let live = model.presenterImages[slot] {
                        Image(decorative: live, scale: 1).resizable().scaledToFit()
                    } else if card.isPresenter, card.slot == nil, let live = model.presenterThumbnail {
                        Image(decorative: live, scale: 1).resizable().scaledToFit()
                    } else if card.isPresenter {
                        Image(systemName: "display").font(.system(size: 16, weight: .medium)).foregroundStyle(.secondary)
                    } else if let thumb = model.slideThumbnails[card.id] {
                        Image(decorative: thumb, scale: 1).resizable().scaledToFit()
                    }
                }
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                Text(card.title)
                    .font(.system(size: 11, weight: card.onAir ? .semibold : .regular))
                    .foregroundStyle(card.onAir ? .primary : .secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                if let slot = card.slot {
                    // Hot switch: who feeds the room now and who stands by; the number is the key that picks it.
                    Text("\(slot) \u{00B7} \(card.standby ? HotSwitchRules.standingByWord : HotSwitchRules.onAirWord)")
                        .font(.system(size: 10)).foregroundStyle(card.standby ? AnyShapeStyle(.secondary) : AnyShapeStyle(Brand.link))
                        .lineLimit(2).minimumScaleFactor(0.85).multilineTextAlignment(.center)
                }
            }
            .padding(6)
            .frame(width: width)
        }
        .greenroomTile(role: .choice(selected: card.onAir), radius: 10)
        .help(card.slot.map { HotSwitchRules.tileHelp(title: card.title, onAir: !card.standby, slot: $0) } ?? (card.isPresenter ? OwnSlideRules.presenterHelp : OwnSlideRules.cardHelp(card.title)))
        .accessibilityLabel(card.slot.map { "\(card.title), presenter \($0), \(card.standby ? HotSwitchRules.standingByWord : HotSwitchRules.onAirWord)" } ?? card.title)
        .accessibilityAddTraits(card.onAir ? .isSelected : [])
        .background {
            // The number keys 1 to 4 pick a presenter by slot (no modifier; a text field in front keeps its own keys).
            if let slot = card.slot {
                Button("") { model.actions.pickSlide(card.id) }
                    .keyboardShortcut(KeyEquivalent(Character("\(slot)")), modifiers: [])
                    .opacity(0).accessibilityHidden(true)
            }
        }
        .contextMenu {
            if let slot = card.slot {
                Button(StageConsoleRules.removePresenterTitle, role: .destructive) { model.actions.removePresenterSlot(slot) }
            } else if !card.isPresenter {
                Button(OwnSlideRules.removeTitle, role: .destructive) { model.actions.removeSlide(card.id) }
            }
        }
    }

    private func addSlideTile(width: CGFloat) -> some View {
        Button { model.actions.addSlide() } label: {
            VStack(spacing: 4) {
                Image(systemName: "plus").font(.system(size: 16, weight: .medium)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                Text(OwnSlideRules.addTitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(6)
            .frame(width: width)
        }
        .greenroomTile(role: .choice(selected: false), radius: 10)
        .help(OwnSlideRules.addHelp)
        .accessibilityLabel(OwnSlideRules.addTitle)
    }

    // MARK: Questions

    private var questionsCard: some View {
        ConsoleCard { QuestionsCardView(model: model) }
    }

    // MARK: Notes

    /// Clip: "Clip last 1 \u{00B7} 2 \u{00B7} 5 min", one click each. Clipping never changes the room and takes nothing away,
    /// so there is no confirmation; it fades with the reason when it cannot work (`ClipRules.availability`).
    private var clipControl: some View {
        HStack(spacing: 8) {
            Text("Clip last").font(.system(size: 12)).foregroundStyle(.secondary)
            ForEach(ClipRules.lengths, id: \.self) { minutes in
                ConsoleLinkButton(title: "\(minutes) min",
                                  help: "\(ClipRules.menuTitle(minutes: minutes)). \(ClipRules.help)",
                                  reason: model.clip.reason) {
                    Task { _ = await model.actions.clip(minutes) }
                }
            }
        }
    }

    private var notesCard: some View {
        let block = model.notesBlock
        return ConsoleCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    CrewTabs(showsMessages: $showsMessages, unread: model.messages.unread)
                    Spacer(minLength: 6)
                }
                .frame(minHeight: 22)
                if !showsMessages { clipControl }
                if showsMessages {
                    CrewMessagesPanel(state: model.messages, send: model.actions.sendMessage, markRead: model.actions.markMessagesRead, open: model.messagesStart.thread)
                } else {
                    if !model.noteLines.isEmpty {
                        CrewNotesThread(lines: model.noteLines, react: model.actions.reactToNote)
                            .frame(maxWidth: .infinity, maxHeight: block == nil ? 150 : 110)
                    }
                    if let block {
                        // Not recording: the card folds to its title and this one quiet line (NotesRules).
                        Text(block).font(.system(size: 12)).foregroundStyle(.secondary)
                    } else {
                        ConsoleTextArea(placeholder: NotesRules.prompt(clock: model.noteStamp), text: $draft)
                            .frame(maxWidth: .infinity, minHeight: 56, maxHeight: .infinity)
                        HStack {
                            Text(model.notesSaved == 0 ? "Nothing saved yet" : "\(model.notesSaved) saved")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                            Button("Save feedback") { model.actions.commitNote() }
                                .controlSize(.small)
                                .keyboardShortcut(.return, modifiers: .command)
                                .unavailable(because: StageConsoleRules.noteReason(draft: draft), shortcut: KeyboardShortcut(.return, modifiers: .command))
                                .help("Saves the feedback at the moment you began typing (\u{2318}Return).")
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: block == nil || showsMessages ? .infinity : nil, alignment: .topLeading)
            .animation(Collapse.animation, value: block == nil)
        }
    }
}

/// The meeting's segmented level bar (`LevelMeterView`), for SwiftUI.
struct ConsoleMeter: NSViewRepresentable {
    var level: Double

    func makeNSView(context: Context) -> LevelMeterView {
        let view = LevelMeterView()
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateNSView(_ view: LevelMeterView, context: Context) { view.level = level }
}

/// The Projector's state and "No new picture from the presenter for 10 s" (S27), amber small text (`Brand.netText`, DESIGN.md). A
/// once-a-second clock re-reads them, because "quiet for 10 s" begins with the passing of time, not with a change.
private struct PresenterStatusLines: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let feed = PresentationFeed.shared
            let lines = StageConsoleRules.presenterStatusLines(projector: feed.projectorLine, quiet: feed.quietNote)
            if !lines.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(lines, id: \.self) { line in
                        Text(line).font(.system(size: 11)).foregroundStyle(Brand.netText).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

/// The Presenter card while a picture streams (S10.27): three labelled facts in a fixed grid (so a changing value never moves
/// the row), then one amber warning that wraps and says what to do. It observes the stats object itself, so a tick redraws this
/// view only, not the console. The words come from `PresenterCardRules`.
private struct PresenterFactsView: View {
    let fallback: String
    @ObservedObject private var monitor = PresenterVideoMonitor.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let q = monitor.quality {
                let f = PresenterCardRules.facts(q, verdict: monitor.verdict, sharp: monitor.sharp, connectionLine: monitor.connection)
                HStack(alignment: .top, spacing: 8) {
                    fact(f.sharp ? "Picture \u{00B7} \(PresenterCardRules.sharpWord)" : "Picture", f.picture, help: f.pictureHelp)
                    fact("Speed", f.speed, help: f.speedHelp)
                    fact("Connection", f.connection.rawValue, help: f.connectionHelp)
                }
                if let warning = q.warning {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill").imageScale(.small).foregroundStyle(Brand.net)
                            .accessibilityHidden(true)
                        Text(warning).font(.system(size: 11)).foregroundStyle(Brand.netText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                Text(fallback).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { monitor.watch(true) }
        .onDisappear { monitor.watch(false) }
    }

    /// Small label over a value in tabular figures; every fact takes an equal third, so nothing shifts as values change.
    private func fact(_ label: String, _ value: String, help: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased()).font(.system(size: 9, weight: .semibold, design: .monospaced)).tracking(0.5)
                .foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            Text(value).font(.system(size: 13, weight: .medium).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(help)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label): \(value)")
    }
}


/// A plain button that copies its first choice: pointer cursor on hover, a copy icon beside the label that fades in, and the
/// label reading "Copied" for a moment after. The label swap is an overlay swap, so nothing changes size. Right-click lists all choices.
struct CopyHoverButton<Content: View>: View {
    let label: String
    let labelFont: Font
    let labelColor: Color?
    let showsIcon: Bool
    /// Where the words sit in the width the button is given: centred (the Team card) or at the leading edge (the Questions card).
    var alignment: HorizontalAlignment = .center
    let choices: [QuestionsRules.CopyChoice]
    let accessibility: String
    let help: String
    @ViewBuilder let content: () -> Content
    @State private var hovering = false
    @State private var copied = false
    @State private var pushed = false

    var body: some View {
        Button { copy(choices.first) } label: {
            VStack(alignment: alignment, spacing: 2) {
                labelView
                content()
            }
            .frame(maxWidth: .infinity, alignment: alignment == .leading ? .leading : .center)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hovering = inside
            if inside, !pushed { NSCursor.pointingHand.push(); pushed = true }
            if !inside, pushed { NSCursor.pop(); pushed = false }
        }
        .onDisappear { if pushed { NSCursor.pop(); pushed = false } }
        .contextMenu {
            ForEach(choices, id: \.title) { choice in Button(choice.title) { copy(choice) } }
        }
        .help(help)
        .accessibilityLabel(accessibility)
    }

    /// Both words are laid out (one hidden) so the width is the wider of the two; the icon sits outside the centred label.
    private var labelView: some View {
        ZStack {
            Text(label).lineLimit(1).truncationMode(.middle).opacity(copied ? 0 : 1)
            Text(QuestionsRules.copiedLabel).foregroundStyle(Brand.green).opacity(copied ? 1 : 0)
        }
        .font(labelFont)
        .foregroundStyle(labelColor.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
        .overlay(alignment: .trailing) {
            if showsIcon {
                Image(systemName: "doc.on.doc").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                    .opacity(hovering && !copied ? 1 : 0).offset(x: 16)
                    .animation(.easeOut(duration: 0.15), value: hovering)
                    .accessibilityHidden(true)
            }
        }
    }

    private func copy(_ choice: QuestionsRules.CopyChoice?) {
        guard let choice else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(choice.text, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + QuestionsRules.copiedSeconds) { copied = false }
    }
}
