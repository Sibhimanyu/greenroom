import Foundation

// SessionRun: the take half of running a session (docs/specs/session-phase.md, crash-safe-recording.md R2).
//
// One module owns the recorder for the life of a session and every way a take begins, pauses, resumes and ends. The
// coordinator used to do this inline in four places that each spelled the same steps a little differently (a meeting's
// Record button, End Session, a Record-mode stop, the recorder ending itself). Callers now cross one small interface:
//
//     attach(recorder) / detach()            the recorder lives with the picture
//     beginTake()  togglePause()             the tape
//     stopTake(style)  finishAtMeetingEnd()  every ending, with its own words
//     recorderEndedItself(message)           the writer gave up (disk full)
//
// A take that ends itself is closing until the recorder's `stop()` returns: the phase says saving, so Record, quit
// and `stillSaving` wait as for a normal save.
//
// What it cannot own comes through two seams: `TakeRecorder` (the film-maker, adapted by `SessionRecorder`) and
// `SessionRunHost` (the coordinator's published state, sound routes, layer events, Zoom's audio, notifications).
// Foundation only, so the tests drive it with fakes.

/// Everything a take's recorder is told before it rolls, frozen at that moment (the recorder reads it once, so a
/// setting changed mid-take waits for the next take).
struct TakeSettings {
    var microphoneUID: String?
    var recordsSystemAudio = false
    var recordsMeetingAudio = false
    var recordsShareSound = false
    var recordsVoices = false
    /// A room: your own voice has its file from the first second, kept only if somebody else's is (TakeVoices).
    var ownerVoiceFromStart = false
    var recordsOwnShareTrack = false
    /// R122: a Wi-Fi phone is paired, so the take opens a voice file for its microphone.
    var recordsPhoneMic = false
    /// docs/specs/multiple-mics.md: the enabled microphones besides Main, each on its own track.
    var extraMics: [ExtraMicRules.Pick] = []
    var voiceOwnerName = ""
    var voiceOwnerUserID: UInt32 = 0
    var voiceNameLookup: (UInt32, @escaping (String?) -> Void) -> Void = { _, done in done(nil) }
    var recordsChat = false
    var recordsReactions = false
    /// What was open when the take began (stage-questions Q2.3), written at second 0.
    var questionSeed: [QuestionLogEvent] = []
    var recordsLayers = false
    /// R78: the pieces the take's first frame waits for.
    var firstFramePieces = FirstFramePieces.none
}

/// The film-maker, as `SessionRun` sees it. `SessionRecorder` is the one real adapter.
protocol TakeRecorder: AnyObject {
    var isPaused: Bool { get }
    var recordingURL: URL? { get }
    var elapsedMilliseconds: Int? { get }
    var pausedSeconds: TimeInterval { get }
    func configure(_ settings: TakeSettings)
    func start(in folder: URL) throws
    func pause() -> Bool
    func resume() -> Bool
    func stop() async -> URL?
}

/// What the coordinator gives `SessionRun`: its phase to read and write through events, and the effects a take
/// triggers that live elsewhere (sound routes, layer events, Zoom's audio, the clip store, the upload hand-off).
@MainActor
protocol SessionRunHost: AnyObject {
    var phase: SessionPhase { get }
    var sessionFolder: URL? { get }
    func apply(_ event: SessionPhase.Event)
    func log(_ line: String)
    func notify(title: String, body: String)
    /// "Recording saved", for this file.
    func notifySaved(title: String, body: String, file: URL)
    /// "Recording started" where it can be seen (the body names the stop shortcut).
    func announceTakeStarted()
    /// Warns (never refuses) about low disk space before the tape rolls.
    func checkFreeSpace()
    /// Freezes this take's sound settings and clears the once-per-take refusal flag; returns what the recorder is told.
    func prepareTake() -> TakeSettings
    /// The recorder is rolling: sound routes, layer events, and Zoom's audio when the take wants it, in that order.
    func takeIsRolling(wantsMeetingAudio: Bool)
    func stopMeetingAudio()
    func stopLayerEvents()
    func refreshSoundRoutes()
    func noteLayerPause(_ paused: Bool)
    /// Marries pending clip marks to the finished file; returns how many.
    func adoptPendingClips(recordedAt path: String) -> Int
    /// The upload hand-off and the after-session card (`recordingFinished`).
    func recordingFinished(path: String)
    /// A notification body with the take's sound note added.
    func savedBody(_ base: String) -> String
    /// Before a take looks for its folder, with no file open: a room gives each take a new one.
    func readyTakeFolder()
    /// The recorder refused to start.
    func takeDidNotStart()
    /// A take's file is closed and everything it hands on has been handed on. `folder` is the one it was recorded in.
    func takeClosed(in folder: URL)
}

extension SessionRunHost {
    func notifySaved(title: String, body: String, file: URL) { notify(title: title, body: body) }
    // The everyday app: a session keeps its folder for all its takes.
    func readyTakeFolder() {}
    func takeDidNotStart() {}
    func takeClosed(in folder: URL) {}
}

@MainActor
final class SessionRun {

    /// How a take's end is worded and what follows it.
    enum EndStyle: Equatable {
        /// The Record button in a meeting: marks named in the notice, upload hand-off, "Recording stopped." on nothing.
        case meetingButton
        /// A Record-mode take (the caller tidies the folder and the picture).
        case recordTake
    }

    private let host: SessionRunHost
    private(set) var recorder: TakeRecorder?
    /// When the tape began; nil between takes. The timers read `elapsed(at:)`, not this.
    private(set) var takeStartedAt: Date?
    /// The close of a take the recorder is ending itself; its value is the saved path.
    private var closing: Task<String?, Never>?
    /// End Session took that close over: its caller hands the file off, so the close does not.
    private var closingHandedOver = false
    /// Where the rolling take is being written.
    private var takeFolder: URL?

    init(host: SessionRunHost) { self.host = host }

    // MARK: The recorder's life

    func attach(_ recorder: TakeRecorder) { self.recorder = recorder }
    func detach() { recorder = nil }

    // MARK: The tape

    /// Starts the tape into the session's folder. Throws when there is no recorder, no folder, or the recorder refuses.
    func beginTake() throws {
        host.checkFreeSpace()
        // Right before the tape rolls, not at session setup: this is the first moment we know a recording is
        // actually going to happen. The recorder creates the folder if it is not there.
        guard let recorder else {
            throw NSError(domain: "Greenroom", code: 12, userInfo: [
                NSLocalizedDescriptionKey: "The picture isn't running, so there is nothing to record."
            ])
        }
        if !host.phase.isRecording && !host.phase.isSavingRecording { host.readyTakeFolder() }
        // A recording belongs in a session folder, always. With none (the session has ended) there is nothing to
        // record into: refuse rather than drop a loose file in the root of Documents/Greenroom.
        guard let folder = host.sessionFolder else {
            host.log("Not recording: there is no session folder (the session has ended).")
            throw RecorderError.noFolder
        }
        guard !host.phase.isSavingRecording else { throw RecorderError.stillSaving }
        let settings = host.prepareTake()
        recorder.configure(settings)
        do {
            try recorder.start(in: folder)
        } catch {
            host.takeDidNotStart()
            throw error
        }
        takeFolder = folder
        host.takeIsRolling(wantsMeetingAudio: settings.recordsMeetingAudio)
        host.apply(.takeBegan)
        takeStartedAt = Date()
        host.log("Recording\u{2026} (screen + webcam composite)")
        // Confirmation where it can be seen - mid-session the main window is buried behind the main app.
        host.announceTakeStarted()
    }

    /// Pauses the recording file, or carries on. Only the file.
    func togglePause() {
        let step = SessionRunRules.pauseStep(rolling: host.phase.isRecording, saving: host.phase.isSavingRecording,
                                             hasRecorder: recorder != nil, paused: host.phase.isRecordingPaused)
        guard let recorder else { return }
        switch step {
        case .none: return
        case .resume:
            guard recorder.resume() else { return }
            host.refreshSoundRoutes()
            host.noteLayerPause(false)
            host.apply(.takeResumed)
            host.log("Recording resumed.")
        case .pause:
            guard recorder.pause() else { return }
            host.refreshSoundRoutes()
            host.noteLayerPause(true)
            host.apply(.takePaused)
            host.log("Recording paused \u{2014} nothing is being saved until you resume.")
        }
    }

    /// Seconds of recording so far: the file's own clock once its first frame is written (first frame to now, minus
    /// pauses), until then the time since Record. Frozen while paused.
    func elapsed(at now: Date = Date()) -> TimeInterval? {
        guard host.phase.isRecording, let started = takeStartedAt else { return nil }
        if let ms = recorder?.elapsedMilliseconds { return TimeInterval(ms) / 1000 }
        return max(0, now.timeIntervalSince(started) - (recorder?.pausedSeconds ?? 0))
    }

    // MARK: Endings

    /// Stops the tape now and finishes its file; the caller's await is the file closing. Returns the saved path.
    @discardableResult
    func stopTake(_ style: EndStyle) async -> String? {
        guard host.phase.isRecording else { return nil }
        host.apply(.takeFinishing)
        host.stopMeetingAudio()
        host.stopLayerEvents()
        let folder = takeFolder
        let url = await recorder?.stop()
        host.apply(.takeSaved)
        takeStartedAt = nil
        defer { if let folder { host.takeClosed(in: folder) } }
        guard let url else {
            host.log(style == .meetingButton ? "Recording stopped."
                                             : "Recording stopped, but no picture was written \u{2014} nothing was saved.")
            return nil
        }
        let path = url.path
        let marks = host.adoptPendingClips(recordedAt: path)
        host.log(SessionRunRules.savedLine(path: path, marks: marks))
        switch style {
        case .meetingButton:
            host.recordingFinished(path: path)
            host.notifySaved(title: "Recording saved",
                        body: host.savedBody(SessionRunRules.savedBody(fileName: url.lastPathComponent, marks: marks,
                                                                        folder: SessionRunRules.folderWords(url))), file: url)
        case .recordTake:
            host.notifySaved(title: "Recording saved",
                        body: host.savedBody(SessionRunRules.plainSavedBody(fileName: url.lastPathComponent,
                                                                             folder: SessionRunRules.folderWords(url))), file: url)
        }
        return path
    }

    /// End Session with a take rolling: the tape stops now and the file closes in the background. The task's value
    /// is the saved path (nil when nothing was saved); the take reads as saved only once the file is closed.
    func finishAtMeetingEnd() -> Task<String?, Never>? {
        if let closing {
            closingHandedOver = true
            return closing
        }
        guard host.phase.isRecording, let rec = recorder else { return nil }
        host.stopMeetingAudio()
        host.stopLayerEvents()
        host.apply(.takeFinishingAtMeetingEnd)
        let folder = takeFolder
        return Task { [weak self] in
            let url = await rec.stop()
            guard let self else { return url?.path }
            var saved: String?
            if let url {
                // End Session stops the tape too, so marks have to be adopted here as well or a class ended the
                // ordinary way would strand them in pending-clips.json.
                let marks = self.host.adoptPendingClips(recordedAt: url.path)
                self.host.log(SessionRunRules.savedLine(path: url.path, marks: marks))
                self.host.notifySaved(title: "Recording saved",
                                 body: self.host.savedBody(SessionRunRules.plainSavedBody(fileName: url.lastPathComponent,
                                                                             folder: SessionRunRules.folderWords(url))), file: url)
                saved = url.path
            } else {
                self.host.log("Recording stopped, but no picture was written \u{2014} nothing was saved.")
            }
            self.host.apply(.takeSaved)
            if let folder { self.host.takeClosed(in: folder) }
            return saved
        }
    }

    /// The recorder is stopping on its own (disk nearly full, the writer failed) and its file is still closing. What
    /// was written is kept; this says so once, waits for the close, and tidies up the way a normal stop would.
    func recorderEndedItself(_ message: String) {
        guard SessionRunRules.recorderEndedItselfMatters(rolling: host.phase.isRecording), let recorder else {
            // A Stop got there in the same instant and is closing the file: the reason is still said.
            if closing == nil, host.phase.isSavingRecording { host.notify(title: "Recording stopped", body: message) }
            return
        }
        host.stopMeetingAudio()
        host.stopLayerEvents()
        host.apply(.takeFinishing)
        takeStartedAt = nil
        host.notify(title: "Recording stopped", body: message)
        closingHandedOver = false
        let folder = takeFolder
        closing = Task { [weak self] in
            let url = await recorder.stop()
            guard let self else { return url?.path }
            var saved: String?
            if let url, FileManager.default.fileExists(atPath: url.path) {
                let marks = self.host.adoptPendingClips(recordedAt: url.path)
                self.host.log(SessionRunRules.keptLine(path: url.path, marks: marks))
                saved = url.path
            }
            self.host.apply(.takeSaved)
            self.closing = nil
            if let saved, !self.closingHandedOver { self.host.recordingFinished(path: saved) }
            if let folder { self.host.takeClosed(in: folder) }
            return saved
        }
    }
}
