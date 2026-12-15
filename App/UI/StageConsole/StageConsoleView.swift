//
//  StageConsoleView.swift
//  Greenroom
//
//  The Stage console (docs/specs/stage-mode.md S10): the one large window that runs a Stage take. It is drawn from
//  plain values (`StageConsoleModel`) and hands every press to `StageConsoleActions`, so the live window
//  (`StageConsoleLive`) and the off-screen render (scripts/render/stage-console.sh) draw the same view. It owns no
//  decisions: which surface shows and what a tile says are in `StageConsoleRules`; the picture is the real program
//  (`ProgramPreviewView`), the layout cards are Home's (`RecordLayoutRules.cards`), questions are the panel's rows
//  (`QuestionRow`), the meters are the meeting's (`LevelMeterView`), and the stop question is the bar's
//  (`EndConfirmStrip`). Content sits on the window's own backdrop; nothing here is glass.
//
import AppKit
import SwiftUI

// MARK: - What the view is given

struct StageConsoleActions {
    var togglePause: () -> Void = {}
    var toggleNotes: () -> Void = {}
    /// The End session button and, once armed, its Confirm (the coordinator's two-step).
    var end: () -> Void = {}
    /// The Record button (S14.4): the countdown, then a take, inside the session.
    var record: () -> Void = {}
    /// Stop recording and, once armed, its Confirm (the coordinator's two-step); the session stays up.
    var stopRecording: () -> Void = {}
    var keepRecording: () -> Void = {}
    var pickLayout: (RecordLayoutRules.Preset) -> Void = { _ in }
    var toggleCamera: (String) -> Void = { _ in }
    var usePresentation: () -> Void = {}
    var goToSlide: (Int) -> Void = { _ in }
    var setJoinCard: (Bool) -> Void = { _ in }
    var clearQuestion: () -> Void = {}
    var perform: (QuestionAction, String) -> Void = { _, _ in }
    var startFresh: () -> Void = {}
    var allowKnock: (String) -> Void = { _ in }
    var declineKnock: (String) -> Void = { _ in }
    var copyQuestionsLink: () -> Void = {}
    var pickMic: (String) -> Void = { _ in }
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

    // The top bar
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
    var notesOn = false
    var pauseHelp = "Pause recording"
    var notesHelp = "Open the notes bar"
    var endHelp = StageSessionRules.endSessionHelp
    /// The session has started: the audience can ask (S14.7); before that the Questions card waits.
    var sessionStarted = true
    var phase: PresentationRules.Phase = .waiting
    var code: String?
    /// The presenter waiting longest at the door (S12.4); the rest wait behind it.
    var knock: Knock?

    // Program
    var layoutCards: [RecordLayoutRules.Card] = []
    var cameraShape: RecordingCameraShape = .rounded

    // On the screen
    var screenPicture: NSImage?
    var showJoinCard = false
    var shownQuestion: AudienceQuestion?

    // Questions
    var questions: [AudienceQuestion] = []
    var questionsProblem: String?
    var hasQuestionsLink = false

    // Sources
    var presentation = StageConsoleRules.presentationTile(.waiting, isSource: true)
    var cameras: [StageConsoleRules.CameraTile] = []
    var cameraNote: String?

    // Sound
    var sounds: [StageConsoleRules.SoundRow] = StageConsoleRules.soundRows(recordsMacSound: false)
    /// 0...1 per sound row id, already smoothed.
    var levels: [String: Double] = [:]
    var microphones: [(id: String, name: String)] = []
    var micSelection = ""
    var micName = "System default"

    var actions = StageConsoleActions()
}

// MARK: - The console

struct StageConsoleView: View {
    let model: StageConsoleModel
    let program: ProgramPreviewFeed

    @State private var order: QuestionOrder = .top

    private static let gap: CGFloat = 16
    /// The three window buttons sit at the left of the top bar (the window has full-size content).
    private static let lights: CGFloat = 78

    var body: some View {
        GeometryReader { geo in
            let density = StageConsoleRules.density(width: geo.size.width)
            let side = StageConsoleRules.sideColumnWidth(for: geo.size.width)
            VStack(spacing: Self.gap) {
                topBar
                HStack(alignment: .top, spacing: Self.gap) {
                    programColumn(density)
                    VStack(spacing: Self.gap) {
                        onTheScreenCard(density)
                        questionsCard
                    }
                    .frame(width: side)
                }
                .frame(maxHeight: .infinity)
                HStack(alignment: .top, spacing: Self.gap) {
                    sourcesCard(density)
                    soundCard.frame(width: side)
                }
                .frame(height: StageConsoleRules.stripHeight(for: geo.size.height))
            }
            .padding(.horizontal, Self.gap)
            .padding(.bottom, Self.gap)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(StageConsoleRules.consoleTitle)
    }

    // MARK: Top bar

    private var topBar: some View {
        let bar = StageSessionRules.topBar(recording: model.recording, countingDown: model.countingDown,
                                           takeBusy: model.takeBusy, saving: model.saving)
        return HStack(spacing: 10) {
            if let ask = model.endAsk {
                EndConfirmStrip(title: ask.title, keep: ask.keep, confirm: ask.confirm, detail: ask.detail,
                                startedAt: ask.startedAt, timeout: ask.timeout,
                                onKeep: model.actions.keepRecording,
                                onConfirm: ask.kind == .stopRecording ? model.actions.stopRecording : model.actions.end)
            } else {
                if bar.showsTake {
                    recPill
                    BarIconButton(symbol: model.paused ? "play.fill" : "pause.fill", width: 28, help: model.pauseHelp,
                                  spoken: model.paused ? "Resume recording" : "Pause recording") { model.actions.togglePause() }
                    BarLabelledButton(symbol: "stop.circle", title: StageSessionRules.stopRecordingTitle, width: 128, filled: true,
                                      help: StageSessionRules.stopRecordingHelp, spoken: "Stop recording") { model.actions.stopRecording() }
                        .disabled(model.takeBusy)
                } else {
                    notRecordingPill
                    BarRedButton(title: StageSessionRules.recordTitle, width: 70, help: model.recordHelp,
                                 spoken: "Record") { model.actions.record() }
                        .disabled(bar.recordDisabled)
                        .opacity(bar.recordDisabled ? 0.5 : 1)
                }
                BarLabelledButton(symbol: "note.text", title: "Notes", width: 74, on: model.notesOn, help: model.notesHelp,
                                  spoken: model.notesOn ? "Close the notes bar" : "Open the notes bar") { model.actions.toggleNotes() }
                presenterChip
                if let knock = model.knock { knockRow(knock) }
                Spacer(minLength: 8)
                if let code = model.code {
                    HStack(spacing: 6) {
                        Text("Code").font(.system(size: 11)).foregroundStyle(.secondary)
                        Text(code).font(.system(size: 14, weight: .bold, design: .monospaced)).tracking(1.5)
                    }
                    .help("The code presenters and the audience type at \(QuestionsRules.shortAddress)")
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Code \(code)")
                }
                BarRedButton(title: StageSessionRules.endSessionTitle, width: 92, help: model.endHelp,
                             spoken: "End the session") { model.actions.end() }
                    .disabled(model.takeBusy)
            }
        }
        .padding(.leading, Self.lights)
        .frame(height: 52)
        .animation(.easeOut(duration: 0.15), value: model.endAsk != nil)
    }

    /// S14.4: the time's place while nothing records.
    private var notRecordingPill: some View {
        HStack(spacing: 6) {
            BarRecDot(live: false)
            Text(StageSessionRules.notRecording).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
        }
        .frame(width: 122, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(StageSessionRules.notRecording)
    }

    private var recPill: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let clock = MeetingBarModel.clock(model.elapsed(context.date) ?? 0)
            HStack(spacing: 6) {
                BarRecDot(live: !model.paused)
                Text(StageConsoleRules.recordingWord(paused: model.paused)).font(.system(size: 12, weight: .semibold))
                Text(clock).font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundStyle(model.paused ? Color.secondary : Color.primary)
            }
            .frame(width: 122, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.paused ? "Recording paused at \(clock)" : "Recording \(clock)")
        }
    }

    /// One knock at a time, oldest first: who, then Decline and Allow (the prominent one).
    private func knockRow(_ knock: Knock) -> some View {
        HStack(spacing: 8) {
            Text(StageKnockRules.wantsToPresent(knock.label))
                .font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.tail)
            Button(StageKnockRules.decline) { model.actions.declineKnock(knock.id) }
            Button(StageKnockRules.allow) { model.actions.allowKnock(knock.id) }.buttonStyle(.borderedProminent)
        }
        .controlSize(.small)
        .accessibilityElement(children: .contain)
    }

    private var presenterChip: some View {
        let p = StageConsoleRules.presenter(model.phase)
        return HStack(spacing: 6) {
            Circle().fill(p.tone == .live ? AnyShapeStyle(Brand.green) : AnyShapeStyle(.secondary)).frame(width: 7, height: 7)
            Text(p.text).font(.system(size: 12, weight: .medium)).lineLimit(1)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Capsule().fill(Color.primary.opacity(0.07)))
        .help(PresentationRules.statusText(model.phase))
        .accessibilityElement(children: .combine)
    }

    // MARK: Program and layouts

    private func programColumn(_ density: StageConsoleRules.Density) -> some View {
        VStack(spacing: 12) {
            ProgramPreviewView(feed: program)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
                .accessibilityLabel("The recording picture")
            layoutsRow(density)
        }
    }

    private func layoutsRow(_ density: StageConsoleRules.Density) -> some View {
        let width: CGFloat = density == .roomy ? 112 : 88
        return Group {
            if model.layoutCards.isEmpty {
                Text("Layouts appear once a camera or the slides are in the recording.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(model.layoutCards) { card in
                            Button { if let preset = card.preset { model.actions.pickLayout(preset) } } label: {
                                VStack(spacing: 4) {
                                    SceneSchematic(design: card.design)
                                        .environment(\.recordingCameraShape, model.cameraShape)
                                    Text(card.title)
                                        .font(.system(size: 11, weight: card.selected ? .semibold : .regular))
                                        .foregroundStyle(card.selected ? .primary : .secondary)
                                        .lineLimit(1).minimumScaleFactor(0.8)
                                }
                                .padding(6)
                                .frame(width: width)
                            }
                            .greenroomTile(role: .choice(selected: card.selected), radius: 10)
                            .help(card.title)
                            .accessibilityLabel(card.title)
                            .accessibilityAddTraits(card.selected ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 1)
                }
            }
        }
    }

    // MARK: On the screen

    private func onTheScreenCard(_ density: StageConsoleRules.Density) -> some View {
        card(StageConsoleRules.onTheScreenTitle) {
            HStack(alignment: .top, spacing: 10) {
                screenThumbnail.frame(width: density == .roomy ? 150 : 120)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.presentation.detail).font(.system(size: 12, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                    if model.shownQuestion != nil {
                        Text("Question showing").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            HomeTileToggleRow(title: StageConsoleRules.joinCardTitle,
                              isOn: Binding(get: { model.showJoinCard }, set: { model.actions.setJoinCard($0) }),
                              help: StageConsoleRules.joinCardHelp)
            if let q = model.shownQuestion {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(q.text).font(.system(size: 12)).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                        if !q.name.isEmpty { Text(q.name).font(.system(size: 11)).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength: 4)
                    Button("Clear") { model.actions.clearQuestion() }.controlSize(.small).help(StageConsoleRules.clearHelp)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Brand.green.opacity(0.18)))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Brand.green, lineWidth: 1))
            } else {
                Text(StageConsoleRules.nothingShownText).font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var screenThumbnail: some View {
        ZStack {
            Color.black.opacity(0.85)
            if let image = model.screenPicture {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: "play.rectangle").font(.system(size: 18)).foregroundStyle(.secondary)
            }
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
        .accessibilityLabel("What the presenter\u{2019}s screen shows now")
    }

    // MARK: Questions

    private var questionsCard: some View {
        let rows = QuestionsRules.ordered(model.questions, by: order)
        return card("Questions", trailing: {
            // DESIGN.md: anything sent to a hosted service reads amber.
            Image(systemName: "arrow.up.right.circle.fill").foregroundStyle(Brand.net).imageScale(.small)
                .help("Questions and the session code go through a hosted service, so phones on any network can reach them.")
                .accessibilityLabel("Goes through a hosted service")
        }) {
            HStack(spacing: 8) {
                if QuestionsRules.showsList(sessionStarted: model.sessionStarted) {
                    GreenroomSegmented("Order", selection: $order, options: QuestionOrder.allCases) { Text($0.rawValue) }
                }
                Spacer(minLength: 0)
                if model.hasQuestionsLink {
                    CopyButton("Copy link", iconOnly: true) { model.actions.copyQuestionsLink() }
                }
                if QuestionsRules.showsStartFresh(sessionStarted: model.sessionStarted) {
                    Button(QuestionsRules.startFreshTitle) { model.actions.startFresh() }.controlSize(.small)
                        .help(QuestionsRules.startFreshHelp)
                }
            }
            if let problem = model.questionsProblem {
                Text(problem).font(.system(size: 11)).foregroundStyle(Brand.netText).fixedSize(horizontal: false, vertical: true)
            }
            if !QuestionsRules.showsList(sessionStarted: model.sessionStarted) {
                // S14.7: the code is on screen; the list exists once the session starts.
                Text(QuestionsRules.waitingText).font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            } else if rows.isEmpty {
                Text(QuestionsRules.emptyListText).font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(rows) { q in QuestionRow(question: q) { model.actions.perform($0, q.id) } }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    // MARK: Sources

    private func sourcesCard(_ density: StageConsoleRules.Density) -> some View {
        let width: CGFloat = density == .roomy ? 168 : 148
        let tile = model.presentation
        return card("Sources") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    presentationTile(tile, width: width)
                    ForEach(model.cameras) { camera in
                        sourceTile(symbol: camera.symbol, title: camera.name, detail: camera.on ? "On" : "Off",
                                   on: camera.on, width: width) { model.actions.toggleCamera(camera.id) }
                            .help(camera.on ? "Take \(camera.name) out of the recording" : "Put \(camera.name) in the recording")
                    }
                    if let note = model.cameraNote {
                        Text(note).font(.system(size: 11)).foregroundStyle(Brand.netText).frame(width: 150, alignment: .leading)
                    }
                }
                .padding(1)
            }
        }
    }

    private func presentationTile(_ tile: StageConsoleRules.PresentationTile, width: CGFloat) -> some View {
        VStack(spacing: 4) {
            Button { model.actions.usePresentation() } label: {
                tileFace(symbol: "play.rectangle.on.rectangle", title: "Presentation", detail: tile.detail, width: width)
            }
            .greenroomTile(role: .choice(selected: tile.isSource), radius: 10)
            .help(tile.isSource ? "The slides are in the recording" : "Put the slides in the recording")
            .accessibilityAddTraits(tile.isSource ? .isSelected : [])
            if tile.stepping {
                HStack(spacing: 6) {
                    Button { if let to = StageConsoleRules.slideTarget(model.phase, delta: -1) { model.actions.goToSlide(to) } } label: {
                        Label("Previous", systemImage: "chevron.left").labelStyle(.iconOnly).frame(maxWidth: .infinity)
                    }
                    .disabled(!tile.canPrevious).help("Previous slide").accessibilityLabel("Previous slide")
                    Button { if let to = StageConsoleRules.slideTarget(model.phase, delta: 1) { model.actions.goToSlide(to) } } label: {
                        Label("Next", systemImage: "chevron.right").labelStyle(.iconOnly).frame(maxWidth: .infinity)
                    }
                    .disabled(!tile.canNext).help("Next slide").accessibilityLabel("Next slide")
                }
                .controlSize(.small)
                .frame(width: width)
            }
        }
    }

    private func sourceTile(symbol: String, title: String, detail: String, on: Bool, width: CGFloat,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) { tileFace(symbol: symbol, title: title, detail: detail, width: width) }
            .greenroomTile(role: .choice(selected: on), radius: 10)
            .accessibilityAddTraits(on ? .isSelected : [])
            .accessibilityValue(detail)
    }

    private func tileFace(symbol: String, title: String, detail: String, width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Image(systemName: symbol).font(.system(size: 16)).foregroundStyle(.secondary).frame(height: 20)
            Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: width - 20, alignment: .leading)
        .padding(10)
        .frame(width: width, alignment: .leading)
    }

    // MARK: Sound

    private var soundCard: some View {
        card("Sound") {
            ForEach(model.sounds) { row in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: row.kind == .microphone ? "mic.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 16)
                        if row.kind == .microphone {
                            micMenu
                        } else {
                            Text(row.title).font(.system(size: 12, weight: .medium))
                        }
                        Spacer(minLength: 0)
                    }
                    ConsoleMeter(level: model.levels[row.id] ?? 0)
                        .frame(height: 10)
                        .accessibilityLabel("\(row.title) level")
                        .accessibilityValue("\(Int(((model.levels[row.id] ?? 0) * 100).rounded())) percent")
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
            Text(model.micName).font(.system(size: 12, weight: .medium)).lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Choose the microphone")
        .accessibilityLabel("Microphone: \(model.micName)")
    }

    // MARK: Card chrome

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        card(title, trailing: { EmptyView() }, content: content)
    }

    private func card<Trailing: View, Content: View>(_ title: String, @ViewBuilder trailing: () -> Trailing,
                                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(title.uppercased()).font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(0.8)
                    .foregroundStyle(.secondary)
                trailing()
                Spacer(minLength: 0)
            }
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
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
