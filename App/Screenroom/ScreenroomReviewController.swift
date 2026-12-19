//
//  ScreenroomReviewController.swift
//  Greenroom
//
//  The second half of Screenroom: opening a presentation that has already
//  happened, marking it, running the pass over the notes, and producing the
//  report.
//
//  Everything it holds comes off disk and goes straight back to disk. There is
//  no unsaved state to lose and no Save button to forget: a score is written
//  the moment it is given, because the alternative is a teacher who marked
//  twelve students and closed the window.
//
import AVFoundation
import Combine
import Foundation
import SwiftUI

@MainActor
final class ScreenroomReviewController: ObservableObject {

    @Published private(set) var presentations: [ScreenroomPresentation] = []
    @Published private(set) var selected: ScreenroomPresentation?

    @Published private(set) var notes: [ScreenroomNote] = []
    /// The host's private messages with the crew, read only, from the session folder's `crew.json` (K7.2).
    @Published private(set) var crewMessages: [CrewRules.Message] = []
    /// What the audience tapped, read only, from the session folder's `reactions.json` (K9.3); nil when nobody tapped.
    @Published private(set) var reactionSummary: ReactionsRules.Summary?
    @Published var scoring: ScreenroomScoring = ScreenroomScoring(rubric: ScreenroomRubricStore.current())
    @Published private(set) var analysis: ScreenroomAnalysis?
    @Published private(set) var cohortFindings: [ScreenroomCohort.Finding] = []

    @Published private(set) var isAnalysing = false
    /// The "Feedback settings" sheet is open (the Ready popover's More settings
    /// link, or "Feedback settings" in More). It only changes choices; it runs nothing.
    /// Closing it brings the Ready popover back when it was opened from there.
    @Published var showingSetup = false {
        didSet {
            guard oldValue, !showingSetup, reopenPopoverAfterSetup else { return }
            reopenPopoverAfterSetup = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self, !self.isAnalysing else { return }
                self.runPopoverOpen = true
            }
        }
    }
    private var reopenPopoverAfterSetup = false
    /// Where the one run popover hangs: the toolbar's Get feedback capsule, or
    /// the Transcript tab's Transcribe button when that is where it began.
    enum PopoverAnchor: Equatable { case toolbar, transcribeButton }
    /// The one popover (Ready, then progress). Only the anchor named by
    /// `popoverAnchor` shows it, so two are never open together.
    @Published var runPopoverOpen = false
    @Published private(set) var popoverAnchor: PopoverAnchor = .toolbar

    /// Binding for an anchor's `.popover`: true only while the popover is open
    /// AND belongs to that anchor.
    func popoverBinding(for anchor: PopoverAnchor) -> Binding<Bool> {
        Binding(get: { self.runPopoverOpen && self.popoverAnchor == anchor },
                set: { if !$0, self.popoverAnchor == anchor { self.runPopoverOpen = false } })
    }
    /// Which run the Ready state is for: Transcribe's one step, or the full run.
    @Published private(set) var popoverTranscribeOnly = false

    /// Bumped each time a pass finishes, so the window can open the report
    /// on a NEW analysis without also opening it every time a presentation
    /// that already had one is selected.
    @Published private(set) var analysisRuns = 0

    /// The annotated video is the one thing in Screenroom that re-encodes, so it
    /// is the one thing that takes minutes. Its progress is reported rather
    /// than spun at - DESIGN.md asks that a wait say how much is left.
    @Published private(set) var isExportingVideo = false
    @Published private(set) var videoProgress: Double = 0

    // MARK: Material for a deeper pass

    @Published private(set) var metrics: ScreenroomSpeechMetrics?

    /// What the camera saw, counted by Vision. Nil when the pass has not run
    /// or there was no recording to run it over.
    @Published private(set) var presence: ScreenroomPresence?

    /// Every word with its timing, for the transcript that marks its own
    /// fillers. Held rather than re-read per frame: the report scrolls, and
    /// re-decoding a twenty-minute word list on each pass would be felt.
    @Published private(set) var words: [ScreenroomSpokenWord] = []
    @Published private(set) var frameCount = 0

    /// The stills themselves, not just how many.
    ///
    /// They were extracted for the agent to read and then never shown to the
    /// person who recorded them, which was a waste of the one thing on this
    /// page that is literally a picture of the presentation.
    @Published private(set) var frames: [URL] = []
    @Published private(set) var hasTranscript = false

    /// Every OTHER talk's speech figures and camera figures, for the
    /// "faster than 3 of 5 other talks" line under each reading. Read once
    /// per selection, from files already on disk.
    @Published private(set) var peerMetrics: [ScreenroomSpeechMetrics] = []
    @Published private(set) var peerPresence: [ScreenroomPresence] = []

    /// One run, one step name, one bar. DESIGN.md: name the step, never just
    /// spin - a pass stuck on transcription should look different from one
    /// about to finish.
    @Published private(set) var step = ""
    @Published private(set) var progress: Double = 0

    /// Where this step sits in the run, so a wait has a shape: "3 of 4" says
    /// more about how much is left than any bar can when the bar cannot move.
    @Published private(set) var stepIndex = 0
    @Published private(set) var stepCount = 0

    /// The steps of this run, in order, so the popover can show which are
    /// done, which is running and which are still to come. The last one is
    /// swapped for "Writing the report" if the agent fails over.
    @Published private(set) var plannedSteps: [ScreenroomRunStep] = []

    /// Stop has been pressed and the run is winding down. The button greys
    /// out so a second press does nothing, and the pill says so.
    @Published private(set) var isStopping = false

    /// The running pass is Transcribe, not Get feedback: the pill and popover
    /// say "Transcribing".
    @Published private(set) var isTranscribeOnly = false

    /// Where the run is, as one value the pill and the popover both read.
    /// `fraction` is the running step's own, nil when it cannot report one.
    struct RunProgress: Equatable {
        /// "Getting feedback", "Transcribing" or "Stopping": the popover's title.
        var heading: String
        /// The running step's own name.
        var title: String
        var stepLine: String?
        var fraction: Double?
        var overall: Double
        var elapsed: TimeInterval
        var isStopping: Bool
    }

    var runProgress: RunProgress {
        let fraction: Double? = isDeterminate ? progress : nil
        return RunProgress(
            heading: ScreenroomRunRules.runTitle(transcribeOnly: isTranscribeOnly, stopping: isStopping),
            title: step.isEmpty ? "Working\u{2026}" : step,
            stepLine: ScreenroomRunRules.stepLine(index: stepIndex, count: stepCount),
            fraction: fraction,
            overall: ScreenroomRunRules.overall(stepIndex: stepIndex, stepCount: stepCount,
                                                stepFraction: fraction),
            elapsed: elapsed,
            isStopping: isStopping)
    }

    /// Tokens the agent has reported so far this run. Nil before the agent
    /// step, and for a command that streams no JSON.
    @Published private(set) var runUsage: AnalysisUsage?
    /// The notes pass is the writer: no cloud tokens, said so in the popover.
    @Published private(set) var writerIsOnDevice = false

    /// The popover's tokens line, or nil when there is nothing to say.
    var usageLine: String? {
        if let runUsage, !runUsage.isEmpty { return runUsage.liveLine }
        return writerIsOnDevice ? AnalysisUsage.onDeviceLine : nil
    }

    /// The running step, for deciding what a Stop may remove.
    private var runningKind: ScreenroomRunStep.Kind?
    /// What the folder held before this run began.
    private var existedBefore: Set<String> = []

    /// False for a step that genuinely cannot report progress - an agent
    /// thinking, or Apple's recogniser working through a file. A determinate
    /// bar pinned at zero for two minutes is not a progress bar, it is a
    /// picture of a hang, and that is exactly how it was read.
    @Published private(set) var isDeterminate = true

    /// Seconds since the run started, ticked once a second. The single most
    /// useful "is this stuck" signal there is, and the cheapest.
    @Published private(set) var elapsed: TimeInterval = 0
    private var elapsedTimer: Timer?

    /// What the running step is and when it began, the steps still to come,
    /// and how long the recording is - everything an estimate of the rest is
    /// made from. See ScreenroomETA.
    private var stage: ScreenroomStage?
    private var stageStarted = Date()
    private var upcoming: [ScreenroomStage] = []
    private var recordingSeconds: TimeInterval = 0

    /// Roughly how much is left, or nil when there is no honest way to say.
    /// Read on every tick of `elapsed`, so it moves with the clock.
    var eta: ScreenroomETA.Estimate? {
        guard let stage else { return nil }
        let current = ScreenroomETA.currentStep(
            stage: stage, determinate: isDeterminate, progress: progress,
            stepElapsed: Date().timeIntervalSince(stageStarted),
            expected: ScreenroomTimings.expected(stage, recordingSeconds: recordingSeconds))
        return ScreenroomETA.estimate(
            current: current,
            upcoming: upcoming.map { ScreenroomTimings.expected($0, recordingSeconds: recordingSeconds) })
    }

    /// The whole run, so it can be stopped.
    private var runTask: Task<Void, Never>?
    /// The child process, if a step has one. Cancelling a Task does not kill
    /// a CLI: whisper would keep burning a core and an agent would keep
    /// spending tokens on an answer nobody is waiting for.
    private var childProcess: Process?

    var isCancellable: Bool { runTask != nil }

    /// What the outside tools are saying as they say it. whisper prints its
    /// progress and agents go quiet for minutes at a time; a window that
    /// showed nothing until the end would be indistinguishable from one that
    /// had hung.
    /// The last few COMPLETE lines the running tool printed.
    ///
    /// Lines rather than a character count: taking the last 280 characters cut
    /// words in half and showed the middle of whatever was being written, which
    /// reads as corruption rather than as progress.
    @Published private(set) var log = ""

    /// The raw stream, kept apart from what is shown.
    ///
    /// Folding the two together was a bug: the displayed value is three lines
    /// joined WITHOUT a trailing newline, so the next chunk to arrive was
    /// concatenated onto the end of the last line and the two ran together.
    /// Caught by a test, not by looking.
    private var logBuffer = ""

    private func note(_ piece: String) {
        logBuffer += piece
        // Bounded: whisper prints a line per segment and would otherwise grow
        // this without limit over a long recording.
        if logBuffer.count > 4_000 { logBuffer = String(logBuffer.suffix(2_000)) }
        let lines = logBuffer
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        log = lines.suffix(3).joined(separator: "\n")
    }

    private func clearLog() {
        logBuffer = ""
        log = ""
    }

    /// What just happened, in a sentence, under the actions that caused it.
    /// DESIGN.md asks that a result land on the surface the user was already
    /// watching rather than in a log somewhere else.
    @Published fileprivate(set) var status: String?

    let player = AVPlayer()

    /// The recording the window has SELECTED, which is not always the one
    /// the folder's artifacts describe.
    ///
    /// A class folder can hold more than one recording - the tape was
    /// stopped and restarted - and every artifact in it (analysis-transcript.txt,
    /// speech.json, notes.jsonl, frames/) is folder-level, so it describes
    /// exactly one of them: whichever ScreenroomLibrary picked, the longest.
    /// Selecting the other one and analysing used to bind the transcript, the
    /// metrics and every note offset to a file you were not watching, with
    /// nothing said about it.
    @Published var selectedRecording: URL?

    /// The recording this folder's artifacts describe.
    var analysisTarget: URL? { selected?.recording }

    /// True when the window is showing one recording and the analysis would
    /// be about another.
    var selectionMismatch: Bool {
        guard let selectedRecording, let analysisTarget else { return false }
        return selectedRecording != analysisTarget
    }

    /// Where the window's player currently is, in milliseconds. Set by
    /// whoever owns the picture, so a note added while watching back lands at
    /// the frame on screen rather than at the end of the file.
    var currentPosition: (() -> Int)?

    /// Set by whichever window owns the picture.
    ///
    /// Screenroom's analysis now lives inside the Sessions window, which has
    /// its own player with its own scrubber, so a note must seek THAT rather
    /// than a second one nobody can see. Milliseconds in, because the caller
    /// knows about AVPlayer and this does not need to.
    var externalSeek: ((Int) -> Void)?

    /// Sets the playing speed of that same player. "Hear it slower" is the
    /// fastest way to show a fast talker what their pace costs a listener.
    var externalRate: ((Float) -> Void)?

    /// Plays the recording from the start, jumping over every filler as it
    /// comes. Hearing your own talk with the "um"s gone is the argument for
    /// pausing instead, made in your own voice.
    var externalSkip: (([ClosedRange<Double>]) -> Void)?

    func playWithoutFillers() {
        let ranges = fillerRanges
        guard !ranges.isEmpty else { return }
        externalSkip?(ranges)
    }

    /// Each filler's span in seconds, from the word timings, padded a
    /// little either side so the cut does not leave half a syllable.
    var fillerRanges: [ClosedRange<Double>] {
        guard let metrics, metrics.verbatim else { return [] }
        var out: [ClosedRange<Double>] = []
        for filler in metrics.fillers {
            let length = filler.word.split(separator: " ").count
            for at in filler.atMs {
                guard let index = words.firstIndex(where: { $0.atMs == at }) else { continue }
                let last = words[min(words.count - 1, index + length - 1)]
                out.append((Double(max(0, at - 60)) / 1000)...(Double(last.endMs + 60) / 1000))
            }
        }
        return out.sorted { $0.lowerBound < $1.lowerBound }
    }

    /// Moments the Sessions scrubber should mark for this recording: every
    /// filler and every note, in milliseconds. Empty when the selected take
    /// is not the one analysed, since the times would point at the wrong one.
    var scrubberMarks: (fillers: [Int], notes: [Int]) {
        guard !selectionMismatch else { return ([], []) }
        return ((metrics?.verbatim ?? false) ? metrics?.fillers.flatMap(\.atMs) ?? [] : [],
                notes.map(\.atMs))
    }

    /// Plays from a moment at a given speed, on whichever player is showing.
    func play(fromMs ms: Int, rate: Float) {
        seek(toMs: ms, lead: 0)
        if let externalRate {
            externalRate(rate)
        } else {
            player.rate = rate
        }
    }

    /// One instance. The review window and the report window are two views
    /// of one presentation, and SwiftUI scenes do not otherwise share state.
    static let shared = ScreenroomReviewController()

    init() {
        _ = ScreenroomDefaults.migrated
        refresh()
    }

    // MARK: Loading

    func refresh() {
        presentations = ScreenroomLibrary.presentations()
        if let selected, let again = presentations.first(where: { $0.folder == selected.folder }) {
            self.selected = again
        } else if selected == nil {
            select(presentations.first)
        }
    }

    /// Points the analysis at a folder the Sessions window has selected.
    /// Cheap and idempotent: re-selecting the same folder does nothing, which
    /// matters because SwiftUI will call this on every redraw.
    func select(folder: URL?) {
        guard selected?.folder != folder else { return }
        refresh()
        select(presentations.first { $0.folder == folder })
    }

    func select(_ presentation: ScreenroomPresentation?) {
        selected = presentation
        status = nil
        guard let presentation else {
            notes = []
            crewMessages = []
            reactionSummary = nil
            analysis = nil
            metrics = nil
            presence = nil
            words = []
            frames = []
            frameCount = 0
            cohortFindings = []
            player.replaceCurrentItem(with: nil)
            return
        }

        notes = presentation.notes()
        reactionSummary = ReactionsRules.summary(ReactionsRules.decode(try? Data(contentsOf: presentation.folder.appendingPathComponent(ReactionsRules.fileName))))
        crewMessages = CrewMessagesRules.hostMessages(
            CrewRules.decode(try? Data(contentsOf: presentation.folder.appendingPathComponent(CrewRules.fileName))).messages)
        // An existing rubric is this presentation's own snapshot. A new one
        // starts from whatever the teacher is marking the rest of the cohort
        // on - see ScreenroomRubric for why the snapshot then stops following it.
        scoring = presentation.scoring() ?? ScreenroomScoring(rubric: ScreenroomRubricStore.current())
        analysis = presentation.analysis()
        metrics = ScreenroomSpeechMetrics.load(in: presentation.folder)
        presence = ScreenroomPresence.load(in: presentation.folder)
        words = ScreenroomTranscriber.loadWords(in: presentation.folder)
        frames = ScreenroomFrames.existing(in: presentation.folder)
        frameCount = frames.count
        let others = presentations.filter { $0.folder != presentation.folder }
        peerMetrics = others.compactMap { ScreenroomSpeechMetrics.load(in: $0.folder) }
            .filter { $0.wordCount > 0 }
        peerPresence = others.compactMap { ScreenroomPresence.load(in: $0.folder) }
            .filter { $0.sampleCount > 0 }
        hasTranscript = ScreenroomTranscriptFile.url(in: presentation.folder) != nil
        log = ""

        if let recording = presentation.recording {
            player.replaceCurrentItem(with: AVPlayerItem(url: recording))
        } else {
            player.replaceCurrentItem(with: nil)
        }
        recomputeCohort()
    }

    // MARK: The player

    /// Jumps the recording to a note. The whole reason the offsets are exact.
    ///
    /// Lands slightly BEFORE the note for the same reason clips do: the note
    /// was stamped when the evaluator started typing, so the moment it
    /// describes is just behind it.
    /// Jumps the recording to a moment, landing a little before it.
    ///
    /// Everything on the report that names a time is clickable, so the same
    /// lead-in every note gets applies to a filler word and to a stretch of
    /// looking away: you need the run-up to hear or see what is being
    /// pointed at.
    func seek(toMs ms: Int, lead: Int = 2_000) {
        let target = max(0, ms - lead)
        if let externalSeek {
            externalSeek(target)
            return
        }
        guard player.currentItem != nil else { return }
        player.seek(to: CMTime(seconds: Double(target) / 1000, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero)
        player.play()
    }

    func seek(to note: ScreenroomNote) {
        // Exactly the note's time. A pre-roll lands on the previous note when
        // two are close together; the stamp is already the first keystroke.
        let target = max(0, note.atMs)
        if let externalSeek {
            externalSeek(target)
            return
        }
        guard player.currentItem != nil else { return }
        player.seek(to: CMTime(seconds: Double(target) / 1000, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero)
        player.play()
    }

    // MARK: Marking

    func setScore(_ value: Int?, for criterion: ScreenroomCriterion) {
        scoring.set(value, for: criterion)
        persistScoring()
    }

    func setComment(_ text: String, for criterion: ScreenroomCriterion) {
        scoring.setComment(text, for: criterion)
        persistScoring()
    }

    /// Written on every keystroke's worth of change. The file is a couple of
    /// hundred bytes and the alternative is losing an afternoon's marking to a
    /// closed window.
    private func persistScoring() {
        guard let folder = selected?.folder else { return }
        scoring.save(in: folder)
        // The rubric the teacher is actually using, for the next student.
        ScreenroomRubricStore.save(scoring.rubric)
        recomputeCohort()
        refreshSelectedRow()
    }

    private func refreshSelectedRow() {
        guard let folder = selected?.folder else { return }
        presentations = ScreenroomLibrary.presentations()
        selected = presentations.first { $0.folder == folder } ?? selected
    }

    // MARK: Consistency

    /// Recomputed locally rather than stored, because it is a statement about
    /// the cohort as it stands right now and the cohort grows all term. What
    /// gets frozen is the copy written into analysis.json at the moment a
    /// report was produced.
    func recomputeCohort() {
        guard let selected, scoring.markedCount > 0 else {
            cohortFindings = []
            return
        }
        var entries = ScreenroomLibrary.cohortEntries()
        // The version on disk may be a keystroke behind what is on screen.
        entries.removeAll { $0.folder == selected.folder }
        let subject = ScreenroomCohort.Entry(folder: selected.folder,
                                        presenter: selected.presenter,
                                        scoring: scoring,
                                        markedAt: scoring.markedAt ?? selected.presentedAt)
        cohortFindings = ScreenroomCohort.findings(for: subject, among: entries + [subject])
    }

    // MARK: The pass

    /// THE pipeline. One button, one order, no decisions.
    ///
    /// The six controls this replaced - whisper or Apple, prepare or not,
    /// agent or not, which agent, its command, and a separate "read the
    /// notes" - were six ways of asking the same question, which is "make me
    /// a report". Setup is a setting; running is a button.
    ///
    /// Every stage is best-effort and the next one still runs. A Mac with no
    /// whisper still gets stills, a presentation with no recording still gets
    /// a report from the notes alone, and a failed agent still leaves the
    /// on-device pass to write something. The report says which engine wrote
    /// each part, so a degraded run is visible rather than silent.
    func analyse() async {
        guard let selected, !isAnalysing else { return }

        let task = Task { await run(selected, transcribeOnly: false) }
        runTask = task
        await task.value
        runTask = nil
    }

    /// Only the transcription step of the run: the same engine the full run
    /// would use, the same files (`analysis-transcript.txt`, `words.json`,
    /// `speech.json`), and nothing else - no stills, no camera pass, no
    /// `analysis.json`, no report. A later Get feedback reuses the transcript.
    func transcribeOnly() async {
        guard let selected, !isAnalysing, selected.recording != nil else { return }

        let task = Task { await run(selected, transcribeOnly: true) }
        runTask = task
        await task.value
        runTask = nil
    }

    /// Opens the Ready popover for the selected folder. Nothing runs until
    /// Start. While a run is going the same popover shows its progress, so
    /// this just reopens it.
    func openRunPopover(transcribeOnly: Bool = false, anchor: PopoverAnchor = .toolbar) {
        if !isAnalysing { popoverTranscribeOnly = transcribeOnly }
        popoverAnchor = anchor
        runPopoverOpen = true
    }

    /// The toolbar capsule while a run is going: reopens progress there (from
    /// wherever it hangs), or closes it when it is already open there.
    func toggleProgressFromToolbar() {
        if runPopoverOpen && popoverAnchor == .toolbar { runPopoverOpen = false; return }
        popoverAnchor = .toolbar
        runPopoverOpen = true
    }

    /// Ready's Start: the choices have been seen (shown inline the first
    /// time), so remember that, then run. The popover stays open and
    /// crossfades to progress.
    func startFromPopover() {
        guard !isAnalysing else { return }
        let only = popoverTranscribeOnly
        // Transcribe never shows the writer choices, so only a full run
        // counts as having seen them.
        if !only { AnalysisSetup.markSeen() }
        Task { if only { await transcribeOnly() } else { await analyse() } }
    }

    /// Change (and "Feedback settings" in More): change a choice, run
    /// nothing. From the popover it closes first and returns after.
    func openSetup() {
        reopenPopoverAfterSetup = runPopoverOpen && !isAnalysing
        runPopoverOpen = false
        showingSetup = true
    }

    /// Stops the run and kills whatever it started.
    ///
    /// Both, and in that order. Cancelling the Task alone leaves the CLI
    /// running - whisper burning a core, an agent still spending tokens on an
    /// answer nobody will read - because a child process knows nothing about
    /// Swift concurrency.
    func cancel() {
        guard isAnalysing, !isStopping else { return }
        isStopping = true
        // The task first, so nothing new starts, then the tool: terminate,
        // then kill after a short grace period (see ScreenroomProcessReaper).
        runTask?.cancel()
        if let child = childProcess { ScreenroomProcessReaper.stop(child) }
        childProcess = nil
        step = "Stopping"
        CoordinatorController.sessionLog("Analyse: stop pressed during \(runningKind?.rawValue ?? "setup")")
    }

    /// Stop was pressed: keep the steps that finished, remove what the
    /// running step had begun writing (only files this run created), say so.
    /// Never touches the recording or the notes - see ScreenroomRunRules.
    private func finishStopped(in folder: URL) {
        for name in ScreenroomRunRules.cleanup(inFlight: runningKind, existedBefore: existedBefore) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
        status = "Stopped. Steps that had finished are kept."
        CoordinatorController.sessionLog("Analyse: stopped after \(Int(elapsed))s")
    }

    private func run(_ selected: ScreenroomPresentation, transcribeOnly: Bool) async {
        isAnalysing = true
        isTranscribeOnly = transcribeOnly
        isStopping = false
        runUsage = nil
        writerIsOnDevice = false
        clearLog()
        status = nil
        startClock()
        runningKind = nil
        existedBefore = Set((try? FileManager.default.contentsOfDirectory(atPath: selected.folder.path)) ?? [])

        // Counted up front so the readout can say "2 of 4" rather than
        // leaving the length of the wait a mystery.
        let agentSettings = ScreenroomAgentSettings.load()
        // A transcript this folder already holds is reused by a full run, not
        // made again; a transcribe-only run exists to make one.
        let reuseTranscript = !transcribeOnly && ScreenroomRunRules.canReuseTranscript(existing: existedBefore)
        let whisperReady = ScreenroomTranscriberSettings.whisperIsReady
        if transcribeOnly {
            plannedSteps = ScreenroomRunRules.transcribeOnlySteps(whisper: whisperReady)
        } else {
            plannedSteps = ScreenroomRunRules.steps(
                hasRecording: selected.recording != nil,
                whisper: whisperReady,
                agent: agentSettings.enabled && !agentSettings.command.trimmingCharacters(in: .whitespaces).isEmpty,
                reuseTranscript: reuseTranscript)
        }
        stepCount = plannedSteps.count
        stepIndex = 0
        CoordinatorController.sessionLog(transcribeOnly
            ? "Transcribe: started"
            : "Analyse: started, \(stepCount) steps\(reuseTranscript ? " (transcript reused)" : "")")
        upcoming = Self.plan(for: selected, transcribeOnly: transcribeOnly, reuseTranscript: reuseTranscript)
        recordingSeconds = 0
        if let recording = selected.recording {
            recordingSeconds = (try? await AVURLAsset(url: recording).load(.duration))?.seconds ?? 0
        }
        defer {
            CoordinatorController.sessionLog("Analyse: run ended after \(Int(elapsed))s")
            isAnalysing = false
            isTranscribeOnly = false
            isStopping = false
            plannedSteps = []
            runningKind = nil
            step = ""
            progress = 0
            stepIndex = 0
            isDeterminate = true
            stage = nil
            upcoming = []
            childProcess = nil
            stopClock()
        }

        if transcribeOnly {
            guard let recording = selected.recording else { return }
            await transcribe(recording, into: selected.folder)
            if Task.isCancelled { finishStopped(in: selected.folder); return }
            if hasTranscript, ScreenroomRunRules.canReuseTranscript(
                existing: Set((try? FileManager.default.contentsOfDirectory(atPath: selected.folder.path)) ?? [])) {
                status = "Transcript written."
            }
            refreshSelectedRow()
            return
        }

        if let recording = selected.recording {
            if !reuseTranscript {
                await transcribe(recording, into: selected.folder)
                if Task.isCancelled { finishStopped(in: selected.folder); return }
            }
            await takeStills(recording, into: selected.folder)
            if Task.isCancelled { finishStopped(in: selected.folder); return }
            await watch(recording, into: selected.folder)
            if Task.isCancelled { finishStopped(in: selected.folder); return }
        }

        begin("Comparing against the group", .cohort, determinate: true, kind: .cohort)
        recomputeCohort()

        let consistency = cohortFindings.map { "\($0.headline). \($0.detail)" }
        guard let produced = await write(consistency: consistency, for: selected),
              !Task.isCancelled else {
            finishStopped(in: selected.folder)
            return
        }

        if !produced.marks.isEmpty {
            scoring.apply(produced.marks.map { ($0.title, $0.score, $0.reason) },
                          by: produced.engine)
            scoring.save(in: selected.folder)
            ScreenroomRubricStore.save(scoring.rubric)
            recomputeCohort()
        }

        produced.save(in: selected.folder)
        analysis = produced
        analysisRuns += 1
        status = "\(produced.engine)."
        refreshSelectedRow()
    }

    /// The steps a run over this presentation expects to take, in order.
    /// The agent can still fail over to the notes pass; the estimate simply
    /// follows whichever step actually begins.
    private static func plan(for selected: ScreenroomPresentation, transcribeOnly: Bool,
                             reuseTranscript: Bool) -> [ScreenroomStage] {
        let transcribe: ScreenroomStage = ScreenroomTranscriberSettings.whisperIsReady
            ? .transcribeWhisper : .transcribeApple
        if transcribeOnly { return [transcribe] }
        var stages: [ScreenroomStage] = []
        if selected.recording != nil {
            stages += reuseTranscript ? [.stills, .watch] : [transcribe, .stills, .watch]
        }
        stages.append(.cohort)
        let agent = ScreenroomAgentSettings.load()
        if agent.enabled, !agent.command.trimmingCharacters(in: .whitespaces).isEmpty {
            stages.append(.agent(agent.kind.rawValue))
        } else {
            stages.append(.notes)
        }
        return stages
    }

    /// Moves to the next step, naming it and saying whether its bar can move.
    private func begin(_ name: String, _ stage: ScreenroomStage, determinate: Bool,
                       kind: ScreenroomRunStep.Kind) {
        // The notes pass that follows a failed agent is the same step again,
        // not a sixth one ("Step 6 of 5").
        if !(kind == .write && runningKind == .write) { stepIndex += 1 }
        step = name
        runningKind = kind
        // The notes pass takes the agent's place in the list when it fails over.
        if stepIndex >= 1, stepIndex <= plannedSteps.count, plannedSteps[stepIndex - 1].kind == kind {
            plannedSteps[stepIndex - 1].title = name
            plannedSteps[stepIndex - 1].reportsFraction = determinate
        }
        CoordinatorController.sessionLog("Analyse: step \(stepIndex) of \(stepCount), \(name)")
        progress = 0
        isDeterminate = determinate
        self.stage = stage
        stageStarted = Date()
        if let index = upcoming.firstIndex(of: stage) {
            upcoming.removeFirst(index + 1)
        }
        clearLog()
    }

    /// Remembers what the running step took, for the next run's estimate.
    /// Only on success: a step that failed in two seconds says nothing about
    /// how long it takes to work.
    private func finishStage() {
        guard let stage, !Task.isCancelled else { return }
        ScreenroomTimings.record(stage, seconds: Date().timeIntervalSince(stageStarted),
                                 recordingSeconds: recordingSeconds)
    }

    private func startClock() {
        elapsed = 0
        elapsedTimer?.invalidate()
        let started = Date()
        elapsedTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.elapsed = Date().timeIntervalSince(started) }
        }
    }

    private func stopClock() {
        elapsedTimer?.invalidate()
        elapsedTimer = nil
    }

    // MARK: The stages

    private func transcribe(_ recording: URL, into folder: URL) async {
        let whisper = ScreenroomTranscriberSettings.whisperIsReady
        // whisper reports how far through the file it is; Apple's recogniser
        // does not until it finishes.
        begin(whisper ? "Transcribing with Whisper" : "Transcribing with Apple Speech",
              whisper ? .transcribeWhisper : .transcribeApple, determinate: whisper, kind: .transcribe)
        do {
            _ = try await ScreenroomTranscriber.transcribe(
                recording: recording, into: folder,
                settings: ScreenroomTranscriberSettings.resolved(),
                onProgress: { [weak self] fraction in self?.progress = fraction },
                onStart: { [weak self] process in
                    Task { @MainActor in self?.childProcess = process }
                },
                onOutput: { [weak self] piece in self?.log += piece })
            finishStage()
            hasTranscript = true
            metrics = ScreenroomSpeechMetrics.load(in: folder)
            words = ScreenroomTranscriber.loadWords(in: folder)
        } catch {
            // Not fatal. The notes are still the most valuable thing here,
            // and a report built from them alone is the thing this started as.
            status = error.localizedDescription
        }
    }

    private func takeStills(_ recording: URL, into folder: URL) async {
        begin("Picking stills", .stills, determinate: true, kind: .stills)
        do {
            let frames = try await ScreenroomFrames.extract(
                from: recording, into: folder,
                onProgress: { [weak self] done, total in
                    self?.progress = total > 0 ? Double(done) / Double(total) : 0
                })
            finishStage()
            self.frames = frames
            frameCount = frames.count
        } catch {
            status = error.localizedDescription
        }
    }

    /// Counts what the camera saw: how often the presenter faced the room,
    /// how often their hands were up and moving.
    ///
    /// Not fatal when it fails, like every other stage here. A recording of
    /// a screen share with no person in it produces a presence file full of
    /// "no face", which is the correct answer, and the report simply leaves
    /// the section out rather than printing a zero that reads as a failing
    /// grade for someone who was never on camera.
    private func watch(_ recording: URL, into folder: URL) async {
        begin("Watching the recording", .watch, determinate: true, kind: .watch)
        do {
            let seen = try await ScreenroomPresence.measure(
                recording: recording,
                onProgress: { [weak self] done, total in
                    self?.progress = total > 0 ? Double(done) / Double(total) : 0
                })
            if Task.isCancelled { return }
            finishStage()
            if seen.samples.contains(where: { $0.face || $0.body }) {
                seen.save(in: folder)
                presence = seen
            } else {
                // Nobody in shot. Remove any file from an earlier run rather
                // than leaving a stale one to be read as current.
                try? FileManager.default.removeItem(at: ScreenroomPresence.url(in: folder))
                presence = nil
            }
        } catch {
            status = error.localizedDescription
        }
    }

    /// The engine ladder, walked automatically: the agent when one is set up,
    /// Apple's on-device model when it is not, and arithmetic when neither is
    /// available. Never a question put to the teacher mid-presentation.
    /// Hands the last usage from the reader thread to the main actor's code.
    private final class UsageBox: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: AnalysisUsage?
        func set(_ usage: AnalysisUsage) { lock.lock(); stored = usage; lock.unlock() }
        var value: AnalysisUsage? { lock.lock(); defer { lock.unlock() }; return stored }
    }

    private func write(consistency: [String], for presentation: ScreenroomPresentation) async -> ScreenroomAnalysis? {
        let settings = ScreenroomAgentSettings.load()
        if settings.enabled, !settings.command.trimmingCharacters(in: .whitespaces).isEmpty {
            // An agent reports nothing until it answers, so the bar is not
            // pretended into existence. Elapsed time and its own last line
            // carry the wait instead.
            begin("Your agent is writing the report", .agent(settings.kind.rawValue), determinate: false, kind: .write)
            let brief = ScreenroomAgent.brief(presenter: presentation.presenter,
                                              notes: notes,
                                              metrics: metrics,
                                              presence: presence,
                                              scoring: scoring,
                                              frameCount: frameCount,
                                              hasTranscript: hasTranscript)
            ScreenroomAgent.writeBrief(brief, in: presentation.folder)
            let usageBox = UsageBox()
            do {
                let output = try await ScreenroomAgent.run(
                    settings: settings, brief: brief, in: presentation.folder,
                    onStart: { [weak self] process in
                        Task { @MainActor in self?.childProcess = process }
                    },
                    onOutput: { [weak self] piece in self?.note(piece) },
                    onUsage: { [weak self] usage in
                        usageBox.set(usage)
                        Task { @MainActor in self?.runUsage = usage }
                    })
                finishStage()
                ScreenroomAgent.writeReport(output, in: presentation.folder)
                var written = ScreenroomAgent.analysis(from: output,
                                                       engine: settings.kind.label,
                                                       consistency: consistency)
                    .agreeing(with: metrics, presence: presence)
                // Read from the box, not the published value: the main-actor
                // hop may not have landed yet.
                if let usage = usageBox.value, !usage.isEmpty { written.usage = usage }
                return written
            } catch {
                // Falls through to the on-device pass rather than failing the
                // run. A missing CLI should cost the extra detail, not the
                // report.
                if Task.isCancelled { return nil }
                status = error.localizedDescription
            }
        }

        begin("Writing the report", .notes, determinate: false, kind: .write)
        // A failed agent may have reported some tokens before it died; the
        // notes pass that took over used none.
        writerIsOnDevice = true
        let analysis = await ScreenroomAnalyst.analyse(notes: notes,
                                                       scoring: scoring,
                                                       presenter: presentation.presenter,
                                                       consistency: consistency,
                                                       measured: ScreenroomInsights.verdicts(metrics: metrics, presence: presence))
        finishStage()
        // Strict only when the small model wrote it; the counted pass has
        // nothing to contradict.
        return analysis.agreeing(with: metrics, presence: presence,
                                 strict: analysis.engine == ScreenroomAnalyst.writtenEngine)
    }
}

// MARK: - Handing the presentation over as video

extension ScreenroomReviewController {

    /// Writes the recording again with the notes drawn into the picture.
    ///
    /// Reading "at 6:40 you lost the thread" and WATCHING yourself lose the
    /// thread while the sentence appears are not the same feedback, and the
    /// second needs no cross-referencing between a document and a scrubber.
    func exportAnnotatedVideo() async {
        guard let selected, let recording = selected.recording,
              !notes.isEmpty, !isExportingVideo else { return }
        isExportingVideo = true
        videoProgress = 0
        status = "Rendering the feedback into the video\u{2026}"
        defer { isExportingVideo = false; videoProgress = 0 }

        let output = selected.folder.appendingPathComponent(ScreenroomVideoExport.annotatedFileName)
        do {
            let written = try await ScreenroomVideoExport.exportAnnotated(
                recording: recording,
                notes: notes,
                presenter: selected.presenter,
                presentedAt: selected.presentedAt,
                to: output,
                onProgress: { [weak self] progress in self?.videoProgress = progress })
            status = "Wrote \(written.lastPathComponent)."
            refreshSelectedRow()
        } catch {
            status = error.localizedDescription
        }
    }

    /// Writes the notes as subtitles beside the recording. Seconds rather than
    /// minutes, because nothing is re-encoded.
    func exportSubtitles() async {
        guard let selected, let recording = selected.recording, !notes.isEmpty else { return }
        let duration = (try? await AVURLAsset(url: recording).load(.duration))?.seconds ?? 0
        guard let written = ScreenroomVideoExport.writeSubtitles(
            for: notes, duration: duration, in: selected.folder) else {
            status = "The subtitles could not be written."
            return
        }
        status = "Wrote \(written.lastPathComponent)."
        refreshSelectedRow()
    }
}

extension ScreenroomReviewController {

    /// The report as text, for whichever audience. Built on demand rather
    /// than held, so it can never be stale against the notes on screen.
    func reportMarkdown(for audience: ScreenroomReport.Audience) -> String? {
        guard let selected else { return nil }
        return ScreenroomReport.markdown(presenter: selected.presenter,
                                         presentedAt: selected.presentedAt,
                                         notes: notes,
                                         scoring: scoring.markedCount > 0 ? scoring : nil,
                                         analysis: analysis,
                                         metrics: metrics,
                                         presence: presence,
                                         questions: questionTrack,
                                         for: audience)
    }

    /// What happened to audience questions in the selected take (stage-questions Q3.3); empty for a take without a log.
    var questionTrack: QuestionTrack {
        guard let recording = selected?.recording else { return QuestionTrack() }
        let end = Double(metrics?.durationMs ?? 0) / 1000
        return QuestionTrack.read(QuestionLogStore.load(for: recording), takeEnd: end)
    }

    /// Says what just happened, on whichever surface is watching.
    func report(_ message: String) { status = message }
}

// MARK: - Notes, added while watching it back

extension ScreenroomReviewController {

    /// Where a note typed right now would land.
    var notePosition: Int { currentPosition?() ?? 0 }

    /// Adds a note, at the moment the caller says rather than at the moment
    /// it is committed.
    ///
    /// `at` is where the player was when the first character was typed. The
    /// earlier version read the playhead here, at Return, which was wrong
    /// whenever the recording was still running: a note about something at
    /// 3:12 landed at 3:31, having drifted by however long the sentence took
    /// to write. The live window has always stamped from the first keystroke;
    /// this is the same rule, arrived at from the other direction.
    func addNote(_ text: String, at ms: Int? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let folder = selected?.folder else { return }
        notes = ScreenroomNotesFile.add(
            ScreenroomNote(atMs: ms ?? notePosition, text: trimmed, markedAt: Date()),
            in: folder)
        refreshSelectedRow()
    }

    /// Edits one note by id, from what is on disk now, so fields this view
    /// does not show (id, markedAt, timedFrom) are written back as they were.
    /// Blank text is ignored. analysis.json is left alone.
    func updateNote(_ id: UUID, text: String? = nil, atMs: Int? = nil) {
        guard let folder = selected?.folder else { return }
        var all = ScreenroomNotesFile.load(in: folder)
        if let text { guard let next = SessionNoteEditRules.edited(all, id: id, text: text) else { return }; all = next }
        if let atMs { guard let next = SessionNoteEditRules.retimed(all, id: id, atMs: atMs) else { return }; all = next }
        ScreenroomNotesFile.replace(all, in: folder)
        notes = ScreenroomNotesFile.load(in: folder)
        refreshSelectedRow()
    }

    func restoreNote(_ note: ScreenroomNote) {
        guard let folder = selected?.folder else { return }
        ScreenroomNotesFile.replace(SessionNoteEditRules.restored(ScreenroomNotesFile.load(in: folder), note: note), in: folder)
        notes = ScreenroomNotesFile.load(in: folder)
        refreshSelectedRow()
    }

    func deleteNote(_ note: ScreenroomNote) {
        guard let folder = selected?.folder else { return }
        notes = ScreenroomNotesFile.remove(note.id, in: folder)
        refreshSelectedRow()
    }
}
