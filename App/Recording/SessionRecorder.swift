//
//  SessionRecorder.swift
//  Greenroom
//
//  Records the stage and keeps the clip buffer, with no outside program.
//
//  A `StageFrameSink` (see StageFrames.swift): BGRA frames in, a fragmented
//  H.264/AAC .mp4 out, with the chosen microphone.
//
//  Two writers, because the two jobs differ: the recording is one file on
//  disk that must survive a crash, and the clip buffer is segments in memory
//  that must leave nothing behind. While both run, the picture is encoded
//  twice on the hardware encoder, which a Mac does without noticing at 1080p.
//  The coordinator marks clips on the master while recording (as it does
//  today), so the buffer is for when nothing is recording; it still works
//  during a recording if asked.
//
//  Never blocks the render queue: `stageDidRender` takes a lock, bumps a
//  counter and hands the frame to a private serial queue. If two frames are
//  already waiting, or the encoder is not ready, the frame is dropped and
//  counted, and the counts are logged in plain words at stop.
//
//  Pause (phase 4 of the Recorditor port): the writer is never stopped. While
//  paused, frames and audio are dropped, and everything after is moved back by
//  the paused time (`PauseClock`), so the file is one continuous take. The
//  clip buffer skips paused time too: the pause means "do not keep this", and
//  the buffer is what a clip shortcut would otherwise hand back. System sound
//  (`appendMix(.system)`) and the meeting's audio (`appendMix(.meeting)`) are
//  mixed with the microphone into the one audio track by `AudioMixer`.
//
//  No app-only dependencies: this file and its siblings compile with
//  StageFrames.swift alone, which is how they are measured.
//

import AVFoundation
import CoreMedia
import Foundation

final class SessionRecorder: StageFrameSink, StageLayerSink, StageTakeSink {

    // MARK: Configuration

    /// The microphone, as a CoreAudio uid (`AVCaptureDevice.uniqueID`); empty
    /// is the system's input, nil is no audio at all. Read when a recording
    /// or the buffer starts,, like the other sources.
    var microphoneUID: String? {
        get { micUIDLock.withLock { _microphoneUID } }
        set {
            let old = micUIDLock.withLock { () -> String? in
                let o = _microphoneUID; _microphoneUID = newValue; return o
            }
            guard MicRules.deviceChangeNeedsRestart(old: old, new: newValue) else { return }
            microphoneChanged()
        }
    }
    /// Backing store for `microphoneUID`: its own lock (never `lock`, which callers hold while reading it).
    private let micUIDLock = NSLock()
    private var _microphoneUID: String?
    /// Called on the main thread when `micState` changes. The coordinator publishes it.
    var onMicState: ((MicState) -> Void)?
    /// Also record the Mac's own sound (the sound router feeds it through
    /// `appendMix(.system)`). Read when a recording or the buffer starts.
    var recordsSystemAudio = false
    /// Also record everyone else's voices (Zoom's raw mixed audio, fed through
    /// `appendMix(.meeting)`; docs/specs/meeting-audio.md). Read when a recording
    /// or the buffer starts.
    var recordsMeetingAudio = false
    /// Also mix in the owner's own computer sound while they share (meeting-audio R11), fed through
    /// `appendMix(.share)`; in a meeting recording and in Record mode. Read when a recording or the buffer starts.
    var recordsShareSound = false
    /// Also save one AAC file per person beside the recording (docs/specs/recording-voices-and-chat.md).
    /// Needs `recordsMeetingAudio`; Zoom's one-way streams arrive through `appendTrack`, the
    /// owner's voice is the microphone. Read when a recording starts.
    var recordsVoices = false
    /// A room take: your own voice file starts with the take, so guests who come later have yours beside theirs from
    /// the beginning. A take nobody else is heard in ends without it (`TakeVoices.ownerOnlyIfJoined`).
    var recordsOwnerFromStart = false
    /// Record mode (no meeting): only the owner's own shared sound gets a file, "Shared sound - You"
    /// (meeting-audio R11.10). In a meeting it rides with `recordsVoices`.
    var recordsOwnShareTrack = false
    /// R122: a Wi-Fi phone is paired: the take opens its separate voices so the phone's microphone has a file.
    var recordsPhoneMic = false
    /// A room\u{2019}s second camera is a phone: one voice file is kept for it (`TakeVoices.holdsSecondCameraPlace`).
    var holdsSecondCameraVoice = false {
        didSet {
            let held = holdsSecondCameraVoice
            queue.async { [weak self] in self?.voices?.holdsSecondCameraPlace = held }
        }
    }
    /// Several microphones (docs/specs/multiple-mics.md): the enabled devices besides Main, each recorded as its own voice
    /// file for the take. Frozen at the take's start.
    var extraMics: [ExtraMicRules.Pick] = []
    /// A room hears its extra microphones in the take's own sound, as it does its phones.
    var mixesExtraMics = false
    private let extraMicTaps = ExtraMicTaps()
    /// A room is muted: your microphones are written as silence.
    var ownerMuted: Bool {
        get { lock.lock(); defer { lock.unlock() }; return ownerMuted_ }
        set {
            lock.lock()
            let changed = ownerMuted_ != newValue
            ownerMuted_ = newValue
            muteLog.set(newValue, at: Self.hostSeconds())
            let follows = changed && bufferKeepsThroughTakes && bufferActive && !recordingActive
            lock.unlock()
            // Muted with only the buffer wanting it, the microphone is let go.
            if follows { syncPlumbing(); followExtraMics() }
        }
    }
    private var ownerMuted_ = false
    private var muteLog = MuteLog()
    /// Muted now, or when a block starting at `time` was spoken (`MuteLog`).
    private func mutedSound(at time: Double, seconds: Double) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return ownerMuted_ || muteLog.muted(from: time, seconds: seconds)
    }
    /// Greenroom Rooms: the clip buffer runs on through recordings and hears what a room's recording hears, so a clip
    /// asked for across Record or Stop is whole. False everywhere else: it sleeps while a take records (R64.6).
    var bufferKeepsThroughTakes = false
    /// Under `lock`.
    private var clipReactions = ClipReactions()
    /// A room's phone is in the mix of this take, so the take needs the mixer. Set before Record when one is on already.
    var mixesPhones: Bool {
        get { lock.lock(); defer { lock.unlock() }; return mixesPhones_ }
        set { lock.lock(); mixesPhones_ = newValue; lock.unlock() }
    }
    private var mixesPhones_ = false
    /// Where the sound written straight from the microphone ends: the mixer, made later, starts after it.
    private var directSoundEnd = 0.0
    /// The owner's name for "<name> (you).m4a", and their Zoom user id for `voices.json`.
    var voiceOwnerName = ""
    var voiceOwnerUserID: UInt32 = 0
    /// Asks the app for a person's display name (any queue may answer).
    var voiceNameLookup: TakeVoices.NameLookup = { _, done in done(nil) }
    /// Also keep the screen, the camera and the layout as layers beside the recording, for editing later
    /// (docs/specs/recording-layers.md). Needs a source that is a `StageLayerSource`. Read when a recording starts.
    var recordsLayers = false
    /// Also keep the chat (`appendChat`). Read when a recording starts.
    var recordsChat = false
    /// Also keep the Zoom reactions (`appendReaction`; studio-recording R63.3). Read when a recording starts.
    var recordsReactions = false
    /// Where a clip-buffer save lands. Defaults to the recording's folder,
    /// then the temporary folder. Set it to the session folder.
    var clipBufferFolder: URL?
    /// One line of plain words for the coordinator's log.
    var log: (String) -> Void
    /// The recording is ending without being asked to (disk full, writer failure).
    /// The file so far is kept and is still closing: `stop()` waits for it.
    /// Called on an arbitrary queue.
    var onUnexpectedStop: ((String) -> Void)?
    /// The take's editing layers stopped before the take did (once a take). Called on an arbitrary queue.
    var onLayersStopped: ((String) -> Void)?
    /// An extra microphone that was recording went away (its name). Called on an arbitrary queue.
    var onExtraMicLost: ((String) -> Void)?
    /// Greenroom Rooms: the main microphone went away (its name); another may be opened. Nil everywhere else.
    /// Called on an arbitrary queue.
    var onMicLost: ((String) -> Void)?
    /// Greenroom Rooms: how free space is asked (`RoomsFolderRules.Probe.real`). Nil everywhere else.
    var asksFreeSpace: ((URL) -> Int64?)?
    /// A recording has begun (its file is chosen; the first frame may not have
    /// been written yet). On the main thread. For `InputEventTracker`.
    var onRecordingStarted: (@MainActor () -> Void)?
    /// A recording has ended, for any reason, with the finished file or nil
    /// when nothing was kept. On the main thread, after the file is closed.
    var onRecordingEnded: (@MainActor (URL?) -> Void)?

    /// One second, so a saved clip is at most a second behind the moment it was
    /// asked for (the buffer's keyframes are one second apart to match).
    static let segmentInterval: TimeInterval = 1
    /// Below this the recording stops itself rather than write into a full disk.
    static let minimumFreeBytes: Int64 = 200_000_000

    private let source: StageFrameSource
    /// The stage, when it can also give layers (R2.2). SessionRecorder compiles with StageFrames.swift alone.
    private var layerSource: StageLayerSource? { source as? StageLayerSource }
    private let queue = DispatchQueue(label: "greenroom.recorder.writer", qos: .userInitiated)
    private let mic = MicrophoneTap()
    /// A room's microphone with the speakers' sound taken out, while a shared one is recorded (`RoomCleanMic`). On `queue`.
    private(set) lazy var cleanMic = RoomCleanMic(queue: queue)
    /// Greenroom Rooms: your own shared sound is going into the mix. Main thread.
    var sharedSoundInTake = false {
        didSet {
            let on = sharedSoundInTake
            guard on != oldValue else { return }
            queue.async { [weak self] in self?.cleanMic.share(on) }
        }
    }

    // MARK: State
    // `lock` guards the flags the render queue reads. Everything else lives on `queue`.

    private let lock = NSLock()
    private var recordingActive = false
    /// stop() (or the recorder itself) has taken the recording and is still closing the file.
    private var stopping = false
    /// The close of a take that ended by itself (disk full, writer failure): `stop()` awaits this one and gets its
    /// URL. Kept until the next start. Under `lock`.
    private var closing: Task<URL?, Never>?
    private var bufferActive = false
    private var pendingFrames = 0
    private var droppedBusy = 0
    /// The source's own count of frames it merged away (the program), at this take's start.
    private var mergedAtStart = 0
    /// The file's first frame, in the paused-adjusted clock (its own timestamp
    /// minus the pauses before it), so `now - paused - firstFrameTime` is the
    /// position in the file.
    private var firstFrameTime: CMTime?
    /// Pauses as the recording sees them (reset at each start) and as the clip
    /// buffer sees them (reset when the buffer is armed; it outlives recordings).
    private let recordingClock = PauseClock()
    private let bufferClock = PauseClock()
    /// Present while system sound is on; owns the mix of it and the microphone.
    private var mixer: AudioMixer?
    /// The take's separate voices, its chat and the timer that keeps voice files growing. On `queue`.
    private var voices: TakeVoices?
    private var voiceTimer: DispatchSourceTimer?
    /// Sound from the meeting's feed has reached this take (under `lock`).
    private var meetingSoundArrived = false
    /// The take's layers, on `queue`; `layersActive` and the hop counters are under `lock`.
    private var layers: TakeLayers?
    private var layersActive = false
    /// R78: the take's first frame waits for the pieces it is going to have (under `lock`). `firstFramePieces` is what
    /// the coordinator expects, read at start; `layerSinkAdded` says this recorder is on the layer feed (for the layers
    /// or only to watch for the pieces).
    var firstFramePieces = FirstFramePieces.none
    private var firstFrameGate = FirstFrameGate(expected: .none, startedAt: 0)
    private var layerSinkAdded = false
    private var pendingLayerHops = 0
    private var handOffDrops = 0
    private var chatEntries: [ChatLogEntry] = []
    private var reactionEntries: [ReactionLogEntry] = []
    private var reactionsURL: URL?
    private var chatURL: URL?
    /// The take's question log, on `queue` (stage-questions Q2). `questionSeed` is what was open when the take began.
    private var questionEvents: [QuestionLogEvent] = []
    private var questionsURL: URL?
    var questionSeed: [QuestionLogEvent] = []
    /// R63.6: the take's layout and overlay timeline, on `queue`; `latestLayout` (the newest the program reported, even between
    /// takes, so a take starts with the layout in force) is under `lock`.
    private var layoutTimeline: ProgramLayoutTimeline?
    private var layoutURL: URL?
    private var latestLayout: ProgramLayoutSnapshot?

    private var recording: StageEncoder?
    private var recordingURL_: URL?
    private var bufferEncoder: StageEncoder?
    private var ring: ClipRing?
    private var bufferSeconds = 300
    private var diskCheck = SteadyInterval()
    private var micRunning = false
    /// The microphone is wanted for a check before any take or buffer needs it (Record mode's pre-check).
    private var micProbe = false
    private var micStarting = false
    /// Bumped for every start attempt; an answer from an older attempt is ignored.
    private var micGeneration = 0
    private var micFellBack = false
    private var micState: MicState = .off
    private var micPoll: DispatchSourceTimer?
    /// Sample arrival, for the sound check. Its own lock: the tap's queue writes it for every buffer.
    private let flowLock = NSLock()
    private var flowRunningSince: Double?
    private var flowLastSample: Double?
    private var flowLastLoud: Double?
    private var flowLevelAt = 0.0
    private var flowLevelDB: Double?
    private var macSoundLevel: (dB: Double, at: Double)?
    /// The take's own sample bookkeeping (gaps in the microphone), reset at each take start.
    private var takeOn = false
    /// Nil until the take's first sample: the mic's opening time is not a dropout.
    private var takeLastSample: Double?
    private var takeSamples = 0
    private var takeGapSeconds = 0.0
    /// What the last finished take's sound was like, in words (nil when it was fine). Read after `stop()`.
    private(set) var lastTakeSoundNote: String?
    private var micFailures = 0
    private var micAttempt = SteadyInterval()
    private var attached = false
    private var recordingHadAudio = false
    /// Sound waiting to run on the writer queue. A stalled disk must cost a gap in the sound, never a queue that grows
    /// until the app is killed (R104.4). About 10 s of every source together.
    private let soundBacklog = SoundBacklog(limit: 4_000)
    private var sizeMismatches = 0
    private var bufferFailed = SteadyInterval()

    init(source: StageFrameSource, microphoneUID: String? = "", log: @escaping (String) -> Void = { _ in }) {
        self.source = source
        self._microphoneUID = microphoneUID
        self.log = log
        mic.onSamples = { [weak self] buffer in
            self?.noteMicSample(buffer)
            guard let self, self.soundBacklog.enter() else { return }
            self.queue.async { [weak self] in
                defer { self?.soundBacklog.leave() }
                self?.handleMicrophone(buffer)
            }
        }
        mic.onEvent = { [weak self] event in self?.micEvent(event) }
        cleanMic.log = { [weak self] line in self?.log(line) }
        cleanMic.microphone = { [weak self] in self?.recordedMicrophone() }
        cleanMic.write = { [weak self] pieces in
            for piece in pieces {
                let stamp = CMTime(value: Int64((piece.time * AudioMixer.sampleRate).rounded()), timescale: Int32(AudioMixer.sampleRate))
                if let buffer = AudioMixer.sampleBuffer(samples: piece.samples, at: stamp) { self?.writeMicrophone(buffer) }
            }
        }
    }

    /// The uid being recorded from, nil while no microphone is.
    private func recordedMicrophone() -> String? {
        lock.lock(); defer { lock.unlock() }
        guard recordingActive || bufferActive else { return nil }
        if hasMadeUpMicrophone { return "" }
        guard micRunning else { return nil }
        return MicRules.effectiveUID(chosen: microphoneUID, fellBack: micFellBack)
    }

    private static func hostSeconds() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

    // MARK: Observable state

    /// A recording is being written.
    var isRecording: Bool { lock.lock(); defer { lock.unlock() }; return recordingActive }
    var isClipBufferArmed: Bool { lock.lock(); defer { lock.unlock() }; return bufferActive }
    /// The file being written (or just finished).
    var recordingURL: URL? { lock.lock(); defer { lock.unlock() }; return recordingURL_ }
    /// When the take being written began (`ProcessInfo.systemUptime`); nil while nothing records.
    var takeBegan: Double? { lock.lock(); defer { lock.unlock() }; return recordingActive ? takeBegan_ : nil }
    private var takeBegan_: Double = 0

    /// Where the recording is, in seconds from the start of the file: what
    /// a clip mark is taken against. Measured against the host clock from the
    /// first frame written, minus the time spent paused, so it keeps counting if
    /// the picture stalls (the file's own timeline does) but not through a
    /// pause. While paused it holds the moment the pause began.
    var elapsed: TimeInterval {
        lock.lock(); defer { lock.unlock() }
        guard recordingActive, let first = firstFrameTime else { return 0 }
        return fileSeconds(first: first)
    }
    /// `elapsed` in whole milliseconds, nil when not recording or no frame has
    /// been written yet (`SessionClip.startMs/endMs` are milliseconds).
    var elapsedMilliseconds: Int? {
        lock.lock(); defer { lock.unlock() }
        guard recordingActive, let first = firstFrameTime else { return nil }
        return Int(fileSeconds(first: first) * 1000)
    }
    /// Called with `lock` held.
    private func fileSeconds(first: CMTime) -> Double {
        recordingClock.position(at: Self.hostSeconds(), firstFrame: first.seconds)
    }

    /// The recording is paused (the file is not growing; the meeting, if any, is untouched).
    var isPaused: Bool { recordingClock.isPaused }
    /// Seconds spent paused so far in this recording, a pause in progress included.
    var pausedSeconds: TimeInterval { recordingClock.pausedSeconds(at: Self.hostSeconds()) }

    /// Pauses the recording file. False when nothing is recording or it is already paused.
    @discardableResult
    func pause() -> Bool {
        guard isRecording else { return false }
        let now = Self.hostSeconds()
        guard recordingClock.pause(at: now) else { return false }
        bufferClock.pause(at: now)
        return true
    }

    /// Carries on after a pause.
    @discardableResult
    func resume() -> Bool {
        let now = Self.hostSeconds()
        guard recordingClock.resume(at: now) else { return false }
        bufferClock.resume(at: now)
        return true
    }

    /// Frames lost so far in this recording because the encoder was behind.
    var droppedFrames: Int {
        lock.lock(); defer { lock.unlock() }
        return droppedBusy + mergedByTheSource
    }

    /// Frames the source (the program) lost on its way here since this take began. Under `lock`.
    private var mergedByTheSource: Int {
        max(0, ((source as? StageDropCounting)?.framesMerged ?? 0) - mergedAtStart)
    }

    /// The name of a recording (`yyyy-MM-dd HH-mm-ss`), the same shape the
    /// folders have always held.
    static func fileName(for date: Date, prefix: String = "") -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH-mm-ss"
        return "\(prefix)\(f.string(from: date)).mp4"
    }

    // MARK: Recording

    /// Starts the recording. Throws if a recording is
    /// already running, the folder cannot be made, or the writer refuses.
    func start(in folder: URL) throws {
        lock.lock()
        if recordingActive { lock.unlock(); throw RecorderError.alreadyRecording }
        if stopping { lock.unlock(); throw RecorderError.stillSaving }
        lock.unlock()

        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        var url = folder.appendingPathComponent(Self.fileName(for: Date()))
        var counter = 2
        while manager.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent(Self.fileName(for: Date())
                .replacingOccurrences(of: ".mp4", with: " (\(counter)).mp4"))
            counter += 1
        }
        let withAudio = wantsAudio
        let encoder = try StageEncoder(output: .file(url), size: source.outputSize,
                                       frameRate: source.frameRate, withAudio: withAudio)
        encoder.fillsSoundGaps = keepsSoundTrack
        if microphoneUID != nil, !MicrophoneTap.isAuthorized {
            log(recordsSystemAudio || recordsMeetingAudio || recordsShareSound
                ? "Recording without the microphone \u{2014} Greenroom does not have microphone permission. The other sound you asked for is still recorded."
                : "Recording without sound \u{2014} Greenroom does not have microphone permission.")
        }
        recordingClock.reset()
        // Crash safety (docs/specs/crash-safe-recording.md R2): say a take is running before any media is written.
        TakeMarkerStore.write(TakeMarker(file: url.lastPathComponent, startedAt: Date(), pid: getpid()), in: folder)

        // Async, never sync: this is called from the main thread, and the
        // queue may be busy. Frames only start once `recordingActive` is set
        // below, and their handlers queue behind this block.
        let wantsVoices = (recordsVoices && (recordsMeetingAudio || recordsOwnerFromStart)) || recordsOwnShareTrack
            || recordsPhoneMic || !extraMics.isEmpty
        let wantsChat = recordsChat
        let wantsReactions = recordsReactions
        let seed = questionSeed
        questionSeed = []
        let wantsLayers = LayerRules.wantsLayers(setting: recordsLayers, fullTake: true, hasLayerSource: layerSource != nil)
        let ownerName = voiceOwnerName, ownerID = voiceOwnerUserID, lookup = voiceNameLookup
        let ownerIfJoined = recordsOwnerFromStart
        let wantsLayout = overlaysSeparate
        lock.lock(); let startLayout = latestLayout; lock.unlock()
        queue.async { [self] in
            recording = encoder
            directSoundEnd = 0
            // R64.6: the clip buffer sleeps while a take records (a clip key marks the take instead); what it held ends at the
            // take's start, so it starts over, empty, when the take ends.
            if !bufferKeepsThroughTakes, ClipBufferRules.dropsBufferWhenTakeStarts(armed: bufferActive_()) { dropClipBufferEncoder() }
            // R63.6: the marker first, so even a take with no change says its chat and reactions are not in the picture.
            if wantsLayout {
                layoutTimeline = ProgramLayoutTimeline()
                layoutURL = url
                ProgramLayoutStore.begin(for: url)
                if let startLayout { appendLayout(layout: startLayout, at: 0) }
            }
            recordingHadAudio = withAudio
            diskCheck.reset()
            sizeMismatches = 0
            chatEntries = []
            chatURL = wantsChat ? url : nil
            reactionEntries = []
            reactionsURL = wantsReactions ? url : nil
            questionEvents = []
            questionsURL = url
            let began = Date()
            for event in seed { self.keepQuestion(QuestionLogRules.stamped(event, t: 0, now: began)) }
            if wantsLayers {
                let made = TakeLayers(folder: LayerStore.folder(for: url), takeName: url.lastPathComponent,
                                      canvas: source.outputSize, frameRate: source.frameRate,
                                      freeBytes: { [weak self] in self?.freeBytes() }, log: log,
                                      notify: { [weak self] message in self?.onLayersStopped?(message) },
                                      // R148.6: asked on this queue, where the layers are offered and `recording` lives.
                                      mp4Drops: { [weak self] in (self?.droppedFrames ?? 0) + (self?.recording?.videoNotReady ?? 0) })
                layers = made
                #if DEBUG
                LayerCostLog.start(layers: made, mainDropped: { [weak self] in self?.droppedFrames ?? 0 })
                #endif
            }
            if wantsVoices {
                voices = TakeVoices(folder: VoiceStore.folder(for: url), ownerName: ownerName,
                                    ownerUserID: ownerID, queue: queue, lookup: lookup, log: log,
                                    ownerOnlyIfJoined: ownerIfJoined)
                voices?.besideMicsAreInMix = mixesExtraMics
                voices?.keepsWaitingBlocks = keepsSoundTrack
                voices?.holdsSecondCameraPlace = holdsSecondCameraVoice
                startVoiceTimer()
            }
        }
        lock.lock()
        recordingActive = true
        takeBegan_ = ProcessInfo.processInfo.systemUptime
        recordingURL_ = url
        closing = nil
        meetingSoundArrived = false
        firstFrameTime = nil
        droppedBusy = 0
        mergedAtStart = (source as? StageDropCounting)?.framesMerged ?? 0
        layersActive = wantsLayers
        pendingLayerHops = 0
        handOffDrops = 0
        // R78: nothing to watch for without a layer feed.
        let watched = layerSource != nil ? firstFramePieces : .none
        firstFrameGate = FirstFrameGate(expected: watched, startedAt: Self.hostSeconds())
        let joinsLayerFeed = wantsLayers || !watched.isEmpty
        layerSinkAdded = joinsLayerFeed
        lock.unlock()
        beginTakeSoundCheck()
        startExtraMics()
        refreshMicAtTakeStart()
        syncPlumbing()
        if joinsLayerFeed { layerSource?.addLayerSink(self) }
        if let started = onRecordingStarted {
            if Thread.isMainThread { MainActor.assumeIsolated { started() } }
            else { DispatchQueue.main.async { MainActor.assumeIsolated { started() } } }
        }
    }

    /// Sound is wanted when the microphone can be heard, or the Mac's sound or the meeting's audio is on.
    private var wantsAudio: Bool {
        (microphoneUID != nil && MicrophoneTap.isAuthorized) || recordsSystemAudio || recordsMeetingAudio || recordsShareSound
            || mixesPhones || keepsSoundTrack || hasMadeUpMicrophone
    }

    /// A room's file always has a sound track: a phone turned on in the middle of a take that began with no sound
    /// source still gets into it. Read when a recording starts.
    var keepsSoundTrack = false
    #if DEBUG
    // Seams for the recording proof (Tests/RoomRecordProofTests.swift): made-up sound and a made-up disk, no device.
    var hasMadeUpMicrophone = false
    var freeBytesForTests: (() -> Int64?)?
    func hearMadeUpMicrophone(_ buffer: CMSampleBuffer) { mic.onSamples?(buffer) }
    /// Waits for the writer queue; false while the file cannot take more.
    func settle() -> Bool {
        queue.sync { (recording.map { $0.isReady && $0.isAudioReady } ?? true) && voices?.isReady != false && bufferEncoder?.isReady != false }
    }
    #else
    private var hasMadeUpMicrophone: Bool { false }
    #endif

    /// The recording's own file is closed and safe; the files beside it may still be closing. On the main actor.
    var onMainFileSaved: (@MainActor (URL) -> Void)?

    /// A pause still open when the recording ends must not carry on into the clip buffer.
    private func closePause() {
        let now = Self.hostSeconds()
        recordingClock.resume(at: now)
        bufferClock.resume(at: now)
    }

    private func announceEnd(_ url: URL?) async {
        guard let ended = onRecordingEnded else { return }
        await MainActor.run { ended(url) }
    }

    /// Stops the recording and returns the finished file. Nil when nothing was
    /// recording or no frame ever arrived (the empty file is removed). When the
    /// take ended by itself, waits for that close and returns its file.
    @discardableResult
    func stop() async -> URL? {
        let (was, url, ending): (Bool, URL?, Task<URL?, Never>?) = lock.withLock {
            let was = recordingActive
            recordingActive = false
            if was { stopping = true }
            return (was, recordingURL_, closing)
        }
        guard was else { return await ending?.value }
        extraMicTaps.stop()
        defer { lock.withLock { stopping = false } }
        guard let url else { await announceEnd(nil); return nil }
        let soundFacts = endTakeSoundCheck()
        lock.withLock { lastTakeSoundNote = nil }
        closePause()
        syncPlumbing()
        if bufferKeepsThroughTakes { followExtraMics() }

        let taken: (StageEncoder?, DetachedTake) = await withCheckedContinuation { cont in
            queue.async { [self] in
                cleanMic.finish()
                // The mixer holds back the last 150 ms; hand them over first.
                mixer?.flush()
                let e = recording; recording = nil
                let detached = detachTake()
                cont.resume(returning: (e, detached))
            }
        }
        let encoder = taken.0, detached = taken.1
        guard let encoder else {
            detached.layers?.discard()
            await Self.closeTake(detached, seconds: 0, log: log)
            Self.takeClosed(url)
            await announceEnd(nil)
            return nil
        }
        // The recording is closed first and alone: nothing the files beside it do can delay or fail it. The layers
        // close after it, on their own clock and with their own time limits (R10.4).
        let closed = await encoder.finish()
        // "Saved" is said now; the files beside the recording are finished behind it, and until this call returns the
        // take still counts as saving, so nothing starts, closes or quits over them.
        if closed, encoder.framesWritten > 0, let said = onMainFileSaved { await MainActor.run { said(url) } }
        let layersTask: Task<TakeLayers.Summary, Never>? = detached.layers.map { l in Task { await l.finish() } }
        if !closed {
            log("The recording file did not finish closing within \(Int(StageEncoder.finishTimeout)) s; carrying on. The file is written in fragments, so it still plays.")
        }

        let written = encoder.framesWritten
        let busy = lock.withLock { droppedBusy }
        let programBusy = lock.withLock { mergedByTheSource }
        let notReady = encoder.videoNotReady
        let seconds = encoder.startTime.flatMap { start in encoder.lastVideoTime.map { $0.seconds - start.seconds } } ?? 0
        if let failure = encoder.failure { log("The recording hit a problem (\(failure)); what was written so far is kept.") }
        guard written > 0 else {
            _ = await layersTask?.value
            try? FileManager.default.removeItem(at: url)
            await Self.closeTake(detached, seconds: 0, log: log)
            TakeFolder.removeRecordingLeftovers(of: url)
            log("Recording stopped before any picture arrived; nothing was saved.")
            Self.takeClosed(url)
            await announceEnd(nil)
            return nil
        }
        var line = "Recording stopped: \(written) frames over \(Int(seconds.rounded())) s."
        let lost = busy + programBusy + notReady
        if lost == 0 {
            line += " No frames were dropped."
        } else {
            line += " Dropped \(lost) frame\(lost == 1 ? "" : "s")"
            let why = DirectorRules.dropReasons(busy: busy, programBusy: programBusy, notReady: notReady)
            line += " (\(why.joined(separator: ", ")))."
        }
        if recordingHadAudio, encoder.audioWritten == 0 {
            line += " No microphone sound arrived, so the file is silent."
            lock.withLock { lastTakeSoundNote = "Recording has no sound \u{2014} check your microphone." }
        } else if microphoneUID != nil,
                  let note = SoundCheckRules.endOfTakeNote(hadAudioTrack: recordingHadAudio, micSentSound: soundFacts.sent,
                                                           gapSeconds: soundFacts.gap, takeSeconds: seconds) {
            line += " " + note
            lock.withLock { lastTakeSoundNote = note }
        }
        // The voices close beside the layers, so two hung files are not waited for one after the other.
        async let voicesKept = Self.closeTake(detached, seconds: seconds, log: log)
        let layerSummary = await layersTask?.value
        let kept = await voicesKept
        if kept > 0 { line += " Saved \(kept) separate voice\(kept == 1 ? "" : "s")." }
        if let layerSummary, layerSummary.kept {
            line += " Saved layers: \(layerSummary.screen.frames) screen, \(layerSummary.camera.frames) camera"
                + (layerSummary.camera2.map { " and \($0.frames) camera 2" } ?? "") + " frames."
            // R148: counts only, no names in the log.
            if !layerSummary.people.isEmpty { line += " \(PeopleRules.countText(layerSummary.people.count)) saved for editing." }
            if layerSummary.share != nil { line += " The shared screen is saved for editing too." }
            // R64.4: the measured size, once.
            if let cost = TakeLayerRules.costLine(bytes: layerSummary.bytes, seconds: seconds) { line += " " + cost }
        }
        log(line)
        Self.takeClosed(url)
        await announceEnd(url)
        return url
    }

    // MARK: Clip buffer

    /// Starts keeping the last few minutes in memory.
    func armClipBuffer(seconds: Int = 300) {
        lock.lock()
        if bufferActive { lock.unlock(); return }
        bufferActive = true
        clipReactions.empty()
        lock.unlock()
        bufferClock.reset()
        // Turned on in the middle of a pause: the pause is not kept.
        if recordingClock.isPaused { bufferClock.pause(at: Self.hostSeconds()) }
        queue.async { [self] in
            bufferSeconds = seconds
            ring = ClipRing(window: TimeInterval(seconds), segmentInterval: Self.segmentInterval)
            bufferEncoder = nil // made at the first frame, which sets its clock
        }
        syncPlumbing()
        if bufferKeepsThroughTakes { followExtraMics() }
    }

    /// Stops the clip buffer. Forgets everything buffered.
    func disarmClipBuffer() {
        lock.lock()
        let was = bufferActive
        bufferActive = false
        clipReactions.empty()
        lock.unlock()
        guard was else { return }
        syncPlumbing()
        if bufferKeepsThroughTakes { followExtraMics() }
        // Detach at once, then let the writer die elsewhere: cancelling the
        // segmented writer joins a MediaToolbox thread and has taken a minute,
        // and everything else (the next start, stop) queues behind this block.
        queue.async { [self] in
            let old = bufferEncoder, oldRing = ring
            bufferEncoder = nil
            ring = nil
            old?.cancel(label: "clip buffer", keepAlive: oldRing, log: log)
            oldRing?.reset()
        }
    }

    /// On `queue`: lets go of the buffer's encoder and what it held; the next frame the buffer is allowed to take starts a
    /// fresh one (R64.6). The buffer stays armed.
    private func dropClipBufferEncoder() {
        let old = bufferEncoder
        bufferEncoder = nil
        old?.cancel(label: "clip buffer", keepAlive: ring, log: log)
        ring?.reset()
    }

    /// Writes the newest
    /// `lastSeconds` (default: all of it) as `Replay <stamp>.mp4` and returns
    /// it. The file is whole segments, so it can be a few seconds longer than
    /// asked, never shorter (unless less is buffered); `SessionClipExporter
    /// .exportTail` then trims it.
    func saveClipBuffer(lastSeconds: Int? = nil) async throws -> URL {
        guard isClipBufferArmed else { throw RecorderError.clipBufferNotArmed }
        let ring: ClipRing? = await withCheckedContinuation { cont in
            queue.async { [self] in cont.resume(returning: self.ring) }
        }
        guard let ring else { throw RecorderError.clipBufferNotArmed }
        let folder = clipBufferFolder ?? recordingURL?.deletingLastPathComponent()
            ?? FileManager.default.temporaryDirectory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var url = folder.appendingPathComponent(Self.fileName(for: Date(), prefix: "Replay "))
        var counter = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent(Self.fileName(for: Date(), prefix: "Replay ")
                .replacingOccurrences(of: ".mp4", with: " (\(counter)).mp4"))
            counter += 1
        }
        let wanted = Double(lastSeconds ?? bufferSeconds)
        let covered = try ring.write(lastSeconds: wanted, to: url)
        // R63.6: the replay is the picture without chat or reactions. While a take with a timeline is rolling, say where in it
        // this file ends, so its clip can have them drawn in (`FinishedVideo.replay`). Within a segment or two of the truth.
        if isRecording, overlaysSeparate, let take = recordingURL { FinishedVideo.noteReplay(url, of: take, endsAt: elapsed) }
        log("Clip buffer saved: \(Int(covered.rounded())) s.")
        return url
    }

    /// Greenroom Rooms: how much is in the buffer now.
    var clipBufferSeconds: Double { queue.sync { ring?.bufferedSeconds ?? 0 } }
    var clipBufferBytes: Int { queue.sync { ring?.bufferedBytes ?? 0 } }

    /// Greenroom Rooms: the newest `lastSeconds` as a file in `folder`, how long it is, and the reactions of that time.
    func saveRoomClip(lastSeconds: Int, into folder: URL) async throws -> (file: URL, seconds: Double, reactions: [ReactionLogEntry]) {
        let (ring, begun): (ClipRing?, Double?) = await withCheckedContinuation { cont in
            queue.async { [self] in cont.resume(returning: (self.ring, self.bufferEncoder?.startTime?.seconds)) }
        }
        guard isClipBufferArmed, let ring else { throw RecorderError.clipBufferNotArmed }
        let held = await ring.newestWithThisMoment(Double(lastSeconds))
        // Where the newest piece held ends, on the buffer\u{2019}s clock: the file stops there.
        let end = begun.map { $0 + held.end }
        let file = folder.appendingPathComponent(Self.fileName(for: Date(), prefix: "Replay "))
        do {
            let covered = try held.write(to: file)
            let reactions = lock.withLock { end.map { clipReactions.within(end: $0, seconds: covered) } ?? [] }
            return (file, covered, reactions)
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    /// The extra microphones are open for a take, and for a room's buffer while you are not muted.
    private func followExtraMics() {
        let (taking, keeping) = lock.withLock { (recordingActive, bufferActive && bufferKeepsThroughTakes && !ownerMuted_) }
        if taking || keeping { openExtraMics(extraMics) } else { extraMicTaps.stop() }
    }

    /// A room's list changed while only the buffer hears it. Main thread.
    func keepExtraMics(_ picks: [ExtraMicRules.Pick]) {
        guard picks != extraMics, !isRecording else { return }
        extraMics = picks
        followExtraMics()
    }

    // MARK: Plumbing

    /// Attach to the stage and start the microphone while either job needs
    /// them; let both go when neither does.
    private func syncPlumbing() {
        // The flags are decided under the lock and the (possibly slow) calls
        // made outside it, so a start on the main thread never waits on a
        // stop that is closing the microphone on another thread.
        lock.lock()
        let needed = recordingActive || bufferActive
        // A room muted while only the buffer wants the microphone: it is not opened for that.
        let micNeeded = recordingActive || micProbe || (bufferActive && !(bufferKeepsThroughTakes && ownerMuted_))
        var attach = false, detach = false, micOn = false, micOff = false
        if needed, !attached { attached = true; attach = true }
        else if !needed, attached { attached = false; detach = true }
        // Marked running only once the tap says so (see `micStarted`): a
        // refused start must stay retryable. `micStarting` keeps two callers
        // from opening it at once.
        let configured = microphoneUID != nil
        if MicRules.shouldStart(needed: micNeeded, configured: configured, running: micRunning || micStarting) {
            micStarting = true; micOn = true; micGeneration += 1
        } else if MicRules.shouldStop(needed: micNeeded, running: micRunning || micStarting) {
            micRunning = false; micStarting = false; micOff = true; micGeneration += 1
        }
        let uid = MicRules.effectiveUID(chosen: microphoneUID, fellBack: micFellBack)
        let generation = micGeneration
        // A room has its mixer from the start and waits for a phone from the start: made only when one is turned on,
        // what the microphone had already written left no place for the phone's first, late, half second.
        let wantsMixer = needed && (recordsSystemAudio || recordsMeetingAudio || recordsShareSound || mixesPhones_ || keepsSoundTrack)
        let waitsForPhones = mixesPhones_ || keepsSoundTrack
        lock.unlock()
        queue.async { [self] in
            if wantsMixer, mixer == nil {
                let m = AudioMixer()
                m.onChunk = { [weak self] chunk in self?.handleMixed(chunk) }
                m.waitsForPhones = waitsForPhones
                mixer = m
            } else if !wantsMixer, mixer != nil {
                // A room's mixer waits up to 0.7 s for a phone: what it still holds goes into the file first.
                if keepsSoundTrack { mixer?.flush() }
                mixer = nil
            }
        }
        if attach { source.addSink(self) }
        if detach { source.removeSink(self) }
        if micOn, let uid {
            mic.start(uid: uid) { [weak self] result in self?.micStarted(result, generation: generation) }
        }
        if micOff { mic.stop(); flowLock.withLock { flowRunningSince = nil }; setMicState(.off) }
        updateMicPoll()
    }

    // MARK: The meeting's lane, part-way through a take

    /// The first guest came into a take that was recording without them: opens the meeting's lane, and only that,
    /// in the same file. Nothing when no take is rolling or the lane is open already. Main thread.
    @discardableResult
    func openMeetingLane() -> Bool {
        lock.lock()
        let opens = AudioMixer.opensMeetingLane(rolling: recordingActive, open: recordsMeetingAudio)
        if opens { recordsMeetingAudio = true }
        lock.unlock()
        if opens { syncPlumbing() }   // makes the mixer if nothing needed one until now
        return opens
    }

    /// Guests came into a room recording that began without them: the chat and reactions are kept from now on, on
    /// the recording's own clock. Nothing when no take is rolling or they are kept already. Main thread.
    func openChatLog() {
        lock.lock(); let url = recordingActive ? recordingURL_ : nil; lock.unlock()
        guard let url, !recordsChat else { return }
        recordsChat = true
        recordsReactions = true
        queue.async { [weak self] in
            guard let self else { return }
            if self.chatURL == nil { self.chatEntries = []; self.chatURL = url }
            if self.reactionsURL == nil { self.reactionEntries = []; self.reactionsURL = url }
        }
    }

    // MARK: Microphone upkeep

    private func micStarted(_ result: MicStartOutcome, generation: Int) {
        let outcome = MicRules.outcome(result)
        lock.lock()
        guard generation == micGeneration else { lock.unlock(); return }   // a newer attempt owns the answer
        micStarting = false
        micRunning = outcome.isRunning
        if case .failed = outcome.state { micFailures += 1; micAttempt.mark() } else { micFailures = 0 }
        lock.unlock()
        flowLock.withLock {
            flowRunningSince = outcome.isRunning ? Self.hostSeconds() : nil
            flowLastSample = nil; flowLastLoud = nil; flowLevelDB = nil
        }
        setMicState(outcome.state)
        updateMicPoll()
    }

    // MARK: Sound check (sample arrival and level)

    /// Every microphone buffer, on the tap's queue. Cheap: a lock and a clock read; the level only about ten times a second.
    private func noteMicSample(_ buffer: CMSampleBuffer) {
        let now = Self.hostSeconds()
        let wantLevel: Bool = flowLock.withLock {
            // Not running (stopped, or reopening): a late buffer must not revive the reading.
            guard flowRunningSince != nil else { return false }
            flowLastSample = now
            if takeOn {
                if let gap = SoundCheckRules.gapSeconds(lastSample: takeLastSample, now: now) { takeGapSeconds += gap }
                takeLastSample = now
                takeSamples += 1
            }
            guard now - flowLevelAt >= 0.1 else { return false }
            flowLevelAt = now
            return true
        }
        guard wantLevel else { return }
        var peak: Float = 0
        if let converted = AudioMixer.floats(from: buffer) {
            for v in converted.samples { peak = max(peak, abs(v)) }
        }
        let dB = SoundCheckRules.decibels(peak: peak)
        flowLock.withLock {
            flowLevelDB = dB
            if SoundCheckRules.isLoud(dB: dB) { flowLastLoud = now }
        }
    }

    /// How sound is arriving right now; nil while the microphone is not running.
    func micFlow() -> (secondsWithoutSamples: TimeInterval, secondsQuiet: TimeInterval, levelDB: Double?, gotSamples: Bool)? {
        let now = Self.hostSeconds()
        return flowLock.withLock {
            guard let since = flowRunningSince else { return nil }
            return (now - max(flowLastSample ?? since, since), now - max(flowLastLoud ?? since, since), flowLevelDB, flowLastSample != nil)
        }
    }

    /// A probe (the sound check, a meter someone watches) holds the microphone open.
    var micProbeOn: Bool { lock.withLock { micProbe } }

    /// A take or the clip buffer needs the microphone (a probe does not count).
    var needsMic: Bool { lock.withLock { recordingActive || bufferActive } }

    /// Opens (or lets go of) the microphone with no take and no clip buffer, to check that sound arrives
    /// before a take rolls. A take that starts meanwhile keeps the same open mic.
    func setMicProbe(_ on: Bool) {
        lock.lock()
        let changed = micProbe != on
        micProbe = on
        let closed = !(micRunning || micStarting)
        lock.unlock()
        // A fresh probe starts from "off": an old failure must not pass for this attempt's answer.
        if changed, on, closed { setMicState(.off) }
        if changed { syncPlumbing() }
    }

    private func beginTakeSoundCheck() {
        flowLock.withLock {
            takeOn = true
            takeLastSample = nil
            takeSamples = 0
            takeGapSeconds = 0
        }
    }

    /// At stop: did the microphone send anything, and how long was it silent in between or at the end.
    private func endTakeSoundCheck() -> (sent: Bool, gap: TimeInterval) {
        let now = Self.hostSeconds()
        return flowLock.withLock {
            takeOn = false
            var gap = takeGapSeconds
            if let tail = SoundCheckRules.gapSeconds(lastSample: takeLastSample, now: now) { gap += tail }
            return (takeSamples > 0, gap)
        }
    }

    /// Publishes and logs a change of state (once per change, so a poll that keeps failing stays quiet).
    private func setMicState(_ new: MicState) {
        lock.lock()
        let changed = micState != new
        micState = new
        lock.unlock()
        guard changed else { return }
        if let line = MicRules.logLine(for: new) { log(line) }
        let callback = onMicState
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // Publish what is current, not what this dispatch saw, so out-of-order hops cannot leave a stale state.
            callback?(self.lock.withLock { self.micState })
        }
    }

    /// Opens the take's extra microphones; their blocks go to their own voice files, moved by the take's pauses like the rest.
    private func startExtraMics() {
        extraMicTaps.stop()
        openExtraMics(extraMics)
    }

    /// A room's list changed while it records: heard from now on, or closed from now on. The take must have opened its
    /// voice files (a room's always does). Main thread.
    func changeExtraMics(_ picks: [ExtraMicRules.Pick]) {
        guard lock.withLock({ recordingActive }) else { return }
        extraMics = picks
        openExtraMics(picks)
    }

    private func openExtraMics(_ picks: [ExtraMicRules.Pick]) {
        extraMicTaps.change(to: picks, deliver: { [weak self] pick, samples, time in
            let muted = self?.mutedSound(at: time, seconds: Double(samples.count / 2) / AudioMixer.sampleRate) == true
            let heard = muted ? [Float](repeating: 0, count: samples.count) : samples
            self?.appendTrack(.extraMic(uid: pick.uid, name: pick.name), heard, at: time)
            if self?.mixesExtraMics == true {
                self?.appendPhoneMix("mic:" + pick.uid, ExtraMicRules.mono(heard), at: time)   // its Mute is the phones' too
            }
        }, log: log, onLost: { [weak self] pick in self?.onExtraMicLost?(pick.name) })
    }

    /// The current state, for callers that want it now.
    var currentMicState: MicState { lock.withLock { micState } }

    /// Drops the running flag and starts again with whatever is configured now.
    private func restartMic() {
        lock.lock()
        let had = micRunning || micStarting
        micRunning = false; micStarting = false
        micGeneration += 1
        micFailures = 0
        lock.unlock()
        queue.async { [weak self] in self?.cleanMic.microphoneChanged() }
        // No reading while it reopens: `micStarted` starts it again.
        if had { mic.stop(); flowLock.withLock { flowRunningSince = nil; flowLastSample = nil; flowLastLoud = nil } }
        syncPlumbing()
    }

    /// Every take: forget an earlier fall-back (the chosen mic may be back), and
    /// re-resolve "System default" in case it moved while nothing was listening.
    /// A tap that is not running is started by the `syncPlumbing` that follows.
    private func refreshMicAtTakeStart() {
        lock.lock()
        let wasFallback = micFellBack
        micFellBack = false
        micFailures = 0
        let uid = MicRules.effectiveUID(chosen: microphoneUID, fellBack: false)
        let open = micRunning || micStarting
        lock.unlock()
        let moved = MicRules.restartAtTakeStart(effectiveUID: uid, activeDeviceUID: mic.activeDeviceUID,
                                                defaultUID: MicrophoneTap.systemDefaultUID)
        if open, wasFallback || moved { restartMic() }
    }

    /// The chosen microphone changed (the coordinator sets `microphoneUID`): follow it now if the tap is open.
    private func microphoneChanged() {
        lock.lock()
        micFellBack = false
        micFailures = 0
        let open = micRunning || micStarting
        lock.unlock()
        if open { log("Microphone changed, moving the recording's microphone."); restartMic() }
        else { syncPlumbing() }
    }

    private func micEvent(_ event: MicrophoneTap.Event) {
        lock.lock()
        let uid = MicRules.effectiveUID(chosen: microphoneUID, fellBack: micFellBack)
        let chosen = microphoneUID, fellBack = micFellBack
        lock.unlock()
        switch event {
        case .defaultInputChanged:
            guard MicRules.followsDefault(effectiveUID: uid) else { return }
            if let active = mic.activeDeviceUID, active == MicrophoneTap.systemDefaultUID { return }
            // Unplugged while followed as the system's own: macOS can tell of the new default first.
            if onMicLost != nil, let active = mic.activeDeviceUID, AVCaptureDevice(uniqueID: active) == nil { noteMicLost() }
            log("The system microphone changed, following it.")
            restartMic()
        case .deviceLost(let why):
            noteMicLost()
            switch MicRules.lossResponse(chosen: chosen, fellBack: fellBack) {
            case .useSystemDefault:
                log("The microphone was lost (\(why)); using the system microphone instead.")
                lock.lock(); micFellBack = true; lock.unlock()
                restartMic()
            case .giveUp:
                log("The microphone was lost (\(why)) and none is available; will keep looking.")
                lock.lock()
                micRunning = false; micStarting = false; micGeneration += 1
                lock.unlock()
                mic.stop()
                flowLock.withLock { flowRunningSince = nil }
                setMicState(.noDevice)
                updateMicPoll()
            }
        }
    }

    private func noteMicLost() {
        if case .running(let name) = currentMicState { onMicLost?(name) }
    }

    /// A slow timer (2 s) that exists only while the microphone is wanted and
    /// not running. It retries once macOS reports permission, or a device has
    /// come back. Never prompts.
    private func updateMicPoll() {
        lock.lock()
        let needed = recordingActive || micProbe || (bufferActive && !(bufferKeepsThroughTakes && ownerMuted_))
        let want = MicRules.shouldPoll(needed: needed, configured: microphoneUID != nil,
                                       running: micRunning || micStarting)
        var stale: DispatchSourceTimer?
        var fresh: DispatchSourceTimer?
        if want, micPoll == nil {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 2, repeating: 2, leeway: .milliseconds(500))
            timer.setEventHandler { [weak self] in self?.micPollTick() }
            stale = micPoll       // nil here; kept so any replaced timer is always cancelled
            micPoll = timer
            fresh = timer
        } else if !want, let timer = micPoll {
            stale = timer
            micPoll = nil
        }
        lock.unlock()
        stale?.cancel()
        fresh?.resume()
    }

    private func micPollTick() {
        let auth: MicAuth
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: auth = .authorized
        case .notDetermined: auth = .notDetermined
        default: auth = .denied
        }
        lock.lock()
        let failures = micFailures, since = micAttempt.since()
        lock.unlock()
        guard MicRules.retryDue(state: currentMicState, auth: auth, failures: failures, sinceLastAttempt: since) else { return }
        syncPlumbing()
    }

    // MARK: StageFrameSink

    func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) {
        lock.lock()
        guard recordingActive || bufferActive else { lock.unlock(); return }
        if pendingFrames >= 2 {
            if recordingActive { droppedBusy += 1 }
            lock.unlock()
            return
        }
        // R78: the take's first frame has to have every piece the take is going to have.
        var lateness: [String]?
        if recordingActive, !firstFrameGate.isOpen {
            switch firstFrameGate.admit(frameTime: time.seconds, now: Self.hostSeconds()) {
            case .hold:
                // The take waits for its pieces; a room's buffer does not.
                guard bufferActive && bufferKeepsThroughTakes else { lock.unlock(); return }
                pendingFrames += 1
                lock.unlock()
                queue.async { [self] in
                    handle(frame, at: time, take: false)
                    lock.lock(); pendingFrames -= 1; lock.unlock()
                }
                return
            case .writeAnyway(let missing): lateness = missing
            case .write: break
            }
        }
        pendingFrames += 1
        lock.unlock()
        if let lateness, !lateness.isEmpty {
            log("The recording started without its \(lateness.joined(separator: " and ")) picture: it had not arrived after \(Int(FirstFrameGate.patience)) s.")
        }
        queue.async { [self] in
            handle(frame, at: time)
            lock.lock(); pendingFrames -= 1; lock.unlock()
        }
    }

    // MARK: StageLayerSink (docs/specs/recording-layers.md)

    /// On the render queue: a lock, a counter, and a hop to the writer queue. The hop is behind the frame's own
    /// `stageDidRender`, so the MP4's first frame is known before the layers decide about the same tick.
    func stageDidCompose(_ frame: StageLayerFrame) {
        lock.lock()
        if recordingActive, !firstFrameGate.isOpen {
            firstFrameGate.noteLayers(have: FirstFramePieces(screen: frame.screen != nil, camera: frame.camera != nil,
                                                             camera2: frame.camera2 != nil),
                                      at: frame.time.seconds)
        }
        guard recordingActive, layersActive else { lock.unlock(); return }
        if pendingLayerHops >= 3 { handOffDrops += 1; lock.unlock(); return }
        pendingLayerHops += 1
        lock.unlock()
        queue.async { [self] in
            handle(layers: frame)
            lock.lock(); pendingLayerHops -= 1; lock.unlock()
        }
    }

    /// On `queue`. The tick is moved by the same pauses as the MP4's frame, so both carry the same timestamp (R7).
    private func handle(layers frame: StageLayerFrame) {
        guard let layers else { return }
        lock.lock(); let behind = handOffDrops; handOffDrops = 0; lock.unlock()
        for _ in 0..<behind { layers.noteHandOffDrop() }
        let moved = recordingClock.offset(at: frame.time.seconds)
        layers.offer(frame, mapped: moved.map { PauseClock.shifted(frame.time, by: $0) })
    }

    /// A moment for the layout timeline (camera state, layout switch, share, pause), stamped with the take's
    /// position now, the chat's clock (R8.3). Any queue. Does nothing without layers.
    func noteLayerEvent(_ type: String, _ fields: [String: LayerValue] = [:]) {
        lock.lock()
        let wanted = recordingActive && layersActive
        let t = recordingActive && firstFrameTime != nil ? fileSeconds(first: firstFrameTime!) : 0
        lock.unlock()
        guard wanted else { return }
        queue.async { [weak self] in self?.layers?.note(type, fields: fields, at: t) }
    }

    private func handle(_ frame: CVPixelBuffer, at time: CMTime, take: Bool = true) {
        let width = CVPixelBufferGetWidth(frame), height = CVPixelBufferGetHeight(frame)
        guard CGFloat(width) == source.outputSize.width, CGFloat(height) == source.outputSize.height else {
            sizeMismatches += 1
            return
        }

        if take, let encoder = recording {
            // Paused: the frame is dropped; after a pause it is moved back by
            // the time paused so the file has no gap (PauseClock).
            if let moved = recordingClock.offset(at: time.seconds) {
                let mapped = PauseClock.shifted(time, by: moved)
                let first = encoder.startTime == nil
                RoomPictureCount.shared.add(.recorder)
                if encoder.appendVideo(frame, at: mapped), first {
                    lock.lock(); firstFrameTime = mapped; lock.unlock()
                    voices?.setFirstFrame(mapped.seconds)
                    layers?.setFirstFrame(mapped)
                }
            }
            if let failure = encoder.failure {
                endUnexpectedly("The recording stopped: \(failure). What was written so far is kept.", encoder: encoder)
            } else if diskCheck.due(after: 5) {
                if let drive = recordingURL.flatMap(Self.driveOf), !FileManager.default.fileExists(atPath: drive) {
                    // Nothing more can be written, and a still picture would not make the encoder say so.
                    endUnexpectedly("The recording stopped: the drive was disconnected. What was written so far is on it.",
                                    encoder: encoder)
                } else if let free = freeBytes(), free < Self.minimumFreeBytes {
                    endUnexpectedly("The recording stopped: the disk is almost full. What was written so far is kept.",
                                    encoder: encoder)
                }
            }
        }

        // The clip buffer follows its own copy of the pauses (it outlives a recording).
        let takeRecording = isRecording && !bufferKeepsThroughTakes
        if takeRecording, bufferEncoder != nil { dropClipBufferEncoder() }   // a frame that raced the take's start
        if ClipBufferRules.encodesFrames(armed: bufferActive_(), takeRecording: takeRecording),
           let ring, let moved = bufferClock.offset(at: time.seconds) {
            let mapped = PauseClock.shifted(time, by: moved)
            if bufferEncoder == nil, bufferFailed.since() > 5 {
                ring.reset()
                bufferEncoder = try? StageEncoder(
                    output: .segments(interval: Self.segmentInterval, start: mapped, delegate: ring),
                    size: source.outputSize, frameRate: source.frameRate,
                    withAudio: wantsAudio)
                bufferEncoder?.fillsSoundGaps = bufferKeepsThroughTakes
                if bufferEncoder == nil {
                    bufferFailed.mark()
                    log("The clip buffer could not start; it will try again in a few seconds.")
                }
            }
            bufferEncoder?.appendVideo(frame, at: mapped)
            if bufferKeepsThroughTakes { fillBufferSilence(upTo: mapped) }
            if let failure = bufferEncoder?.failure {
                log("The clip buffer hit a problem (\(failure)); it is starting over.")
                bufferEncoder?.cancel(label: "clip buffer", keepAlive: ring, log: log)
                bufferEncoder = nil
                bufferFailed.mark()
            }
        }
    }

    /// A room muted with nothing else to hear writes no sound at all; the buffer's sound track is kept going with
    /// silence, well behind the picture so that nothing real is ever late for it. On `queue`.
    private func fillBufferSilence(upTo now: CMTime) {
        guard let encoder = bufferEncoder, let start = encoder.startTime,
              (now - (encoder.lastAudioEnd ?? start)).seconds > 1.2 else { return }
        let at = encoder.lastAudioEnd == nil ? start : now - CMTime(value: 1, timescale: 1)
        let quiet = [Float](repeating: 0, count: Int(AudioMixer.sampleRate / 5))
        guard let buffer = AudioMixer.sampleBuffer(samples: quiet, at: at) else { return }
        encoder.appendAudio(buffer)
    }

    // MARK: Audio

    /// One block into the take's mix (and the clip buffer's): interleaved stereo Float32 at 48 kHz, its first frame on the
    /// host clock. Any queue; hops to the writer queue. The sound router decides who gets what (`SoundRoutes`); the lane
    /// must also have been asked for at start (`recordsSystemAudio`, `recordsMeetingAudio`, `recordsShareSound`), else the
    /// block is dropped. Paused time is dropped by `PauseClock` downstream like every other audio, so the file has no gap.
    /// `.share` is the owner's own shared sound and other people's, both into one lane.
    func appendMix(_ lane: AudioMixer.Source, _ samples: [Float], at time: Double) {
        switch lane {
        case .system: guard recordsSystemAudio else { return }
        case .presenter: guard keepsSoundTrack else { return }
        case .meeting, .guests: guard recordsMeetingAudio else { return }
        case .share: guard recordsMeetingAudio || recordsShareSound else { return }
        case .microphone, .phone: return   // `appendPhoneMix`
        }
        if lane == .system { noteMacSoundLevel(samples) }   // the meter reads before a take and when the backlog drops a block
        lock.lock()
        let wanted = recordingActive || bufferActive
        if lane == .meeting, recordingActive { meetingSoundArrived = true }
        lock.unlock()
        guard wanted else { return }
        guard soundBacklog.enter() else { return }
        queue.async { [weak self] in
            defer { self?.soundBacklog.leave() }
            self?.mixer?.add(samples, at: time, from: lane)
        }
    }

    /// A room's phone into the mix, in its own lane; `samples` are one channel. Its own file is `appendTrack`'s.
    /// The room's Mute writes silence, as in its file.
    func appendPhoneMix(_ id: String, _ samples: [Float], at time: Double) {
        lock.lock()
        let wanted = recordingActive || (bufferActive && bufferKeepsThroughTakes)
        let opens = wanted && !mixesPhones_
        if opens { mixesPhones_ = true }
        let muted = ownerMuted_ || muteLog.muted(from: time, seconds: Double(samples.count) / AudioMixer.sampleRate)
        lock.unlock()
        guard wanted else { return }
        if opens { syncPlumbing() }   // makes the mixer if nothing needed one until now
        guard soundBacklog.enter() else { return }
        var stereo = [Float](repeating: 0, count: samples.count * 2)
        if !muted { for (i, v) in samples.enumerated() { stereo[i * 2] = v; stereo[i * 2 + 1] = v } }
        queue.async { [weak self] in
            defer { self?.soundBacklog.leave() }
            self?.mixer?.add(stereo, at: time, from: .phone(id))
        }
    }

    /// A room presenter\u{2019}s computer sound: its own file as it came, and the mix (at your volume). A room's take only.
    func appendPresenterSound(slot: Int, name: String, track: [Float], mix: [Float], at time: Double) {
        guard keepsSoundTrack else { return }
        queue.async { [weak self] in self?.cleanMic.presenterSound() }
        appendMix(.presenter, mix, at: time)
        appendTrack(.presenterSound(slot: slot, name: name), track, at: time)
    }

    /// The microphone, opened again: after the Mac slept it can be running and sending nothing.
    func reopenMic() { restartMic() }

    /// The Mac's sound as the Stage console's meter reads it (S10.4): the loudest sample of the latest block, in dBFS, and
    /// when it arrived. Never touches the mix.
    private func noteMacSoundLevel(_ samples: [Float]) {
        var peak: Float = 0
        for v in samples { peak = max(peak, abs(v)) }
        let dB = SoundCheckRules.decibels(peak: peak)
        let now = Self.hostSeconds()
        flowLock.withLock { macSoundLevel = (dB, now) }
    }

    /// The Mac's sound level in dBFS right now; nil when no block came in the last half second (nothing is playing).
    func macSoundLevelDB() -> Double? {
        let now = Self.hostSeconds()
        return flowLock.withLock {
            guard let last = macSoundLevel, now - last.at < 0.5 else { return nil }
            return last.dB
        }
    }

    /// One block into a voice's own file (the meeting's people, someone's shared sound, "You" for the owner's shared
    /// sound): the same format and clock. Any queue; hops to the writer queue. Dropped while paused, like every other audio,
    /// and when this take has no voice files (`recordsVoices`, `recordsOwnShareTrack`, `dropVoices`).
    /// `mono`: the samples are one channel (the phone's microphone) rather than interleaved stereo.
    func appendTrack(_ speaker: TakeVoices.Speaker, _ samples: [Float], at time: Double, mono: Bool = false) {
        lock.lock()
        let wanted = recordingActive
        if wanted { switch speaker { case .user, .sharedSound: meetingSoundArrived = true; default: break } }
        lock.unlock()
        guard wanted, soundBacklog.enter() else { return }
        var heard = samples
        if case .phoneMic = speaker {   // a room's Mute
            heard = RoomMute.samples(samples, muted: mutedSound(at: time, seconds: Double(samples.count) / AudioMixer.sampleRate))
        }
        queue.async { [weak self] in
            defer { self?.soundBacklog.leave() }
            guard let self, let voices = self.voices, let moved = self.recordingClock.offset(at: time) else { return }
            voices.add(speaker, stereo: heard, at: time - moved, downmixed: mono)
        }
    }

    /// The meeting's audio feed stopped or was refused. Once its sound has reached the take (permission lost part
    /// way), only new meeting sound stops: what was saved while allowed is kept and the owner's track goes on. A
    /// refusal before any sound: no separate voices for this take (docs/specs/recording-voices-and-chat.md R2.1),
    /// and whatever was started is deleted.
    func dropVoices() {
        lock.lock(); let flowed = recordingActive && meetingSoundArrived; lock.unlock()
        if flowed {
            queue.async { [weak self] in self?.voices?.closeMeetingVoices() }
            return
        }
        // A room take's own voice goes on: the meeting can still be heard later in the same take.
        if recordsOwnerFromStart { return }
        recordsVoices = false
        recordsOwnShareTrack = false
        queue.async { [weak self] in
            guard let self else { return }
            // R122: the phone's microphone keeps its voices open; only the meeting's people and the owner's file go.
            guard !self.recordsPhoneMic, self.extraMics.isEmpty else { return }
            self.voiceTimer?.cancel(); self.voiceTimer = nil
            self.voices?.discard()
            self.voices = nil
        }
    }

    // MARK: Layout and overlay timeline (R63.6, R64.1)

    /// The program draws without chat and reactions for this recorder (it is its source); the take then says so.
    var overlaysSeparate: Bool { source is ProgramCompositor }

    /// The take's position now, as the chat log stamps it; nil when no take is rolling.
    private func positionNow() -> Double? {
        lock.lock(); defer { lock.unlock() }
        guard recordingActive else { return nil }
        return firstFrameTime != nil ? fileSeconds(first: firstFrameTime!) : 0
    }

    /// On `queue`.
    private func appendLayout(layout: ProgramLayoutSnapshot, at t: Double) {
        guard let url = layoutURL, var timeline = layoutTimeline else { return }
        if let entry = timeline.noteLayout(layout, at: t), let line = ProgramLayoutStore.jsonLine(entry) {
            ProgramLayoutStore.append(line, for: url)
        }
        layoutTimeline = timeline
    }

    /// The program's layout or overlay style changed. Any queue.
    func noteProgramLayout(_ layout: ProgramLayoutSnapshot) {
        lock.lock(); latestLayout = layout; lock.unlock()
        guard let t = positionNow() else { return }
        queue.async { [weak self] in self?.appendLayout(layout: layout, at: t) }
    }

    /// A chat message went on the overlay (or came off), or a reaction arrived that could be shown. `age`: seconds it had
    /// already been up (a message from before the take, R133), so it replays as old as it was. `picture`: the chat picture
    /// the entry names, written into the take's chat folder first (R149.8). Any queue.
    func noteOverlayEvent(_ entry: ProgramLayoutEntry, age: Double = 0, picture: OverlayPicture? = nil) {
        guard let t = positionNow() else { return }
        var e = entry
        e.t = t - age
        queue.async { [weak self] in
            guard let self, let url = self.layoutURL, let line = ProgramLayoutStore.jsonLine(e) else { return }
            if let picture, OverlayRules.isPictureFileName(picture.name) {
                // A picture that cannot be written leaves the file row on playback.
                let folder = TakeFiles.chatFolder(for: url)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? picture.data.write(to: folder.appendingPathComponent(picture.name), options: .atomic)
            }
            self.layoutTimeline?.entries.append(e)
            ProgramLayoutStore.append(line, for: url)
        }
    }

    /// One chat message, in or out. `positionMs` is set here: the take's position now (the
    /// moment a pause began, during one; 0 before the first frame). Needs `recordsChat`.
    func appendChat(_ message: ChatLogEntry) {
        guard recordsChat else { return }
        lock.lock()
        let wanted = recordingActive
        var entry = message
        entry.positionMs = recordingActive && firstFrameTime != nil
            ? Int(fileSeconds(first: firstFrameTime!) * 1000) : 0
        lock.unlock()
        guard wanted else { return }
        queue.async { [weak self] in
            guard let self, let url = self.chatURL else { return }
            self.chatEntries.append(entry)
            ChatLogStore.append(entry, for: url)
        }
    }

    /// Seconds into the take now, the question log's own clock; nil when no take is rolling. Any queue.
    func questionClock() -> Double? {
        lock.lock(); defer { lock.unlock() }
        guard recordingActive else { return nil }
        return firstFrameTime != nil ? fileSeconds(first: firstFrameTime!) : 0
    }

    /// What happened to questions (Q2): stamped with the take's position now and the wall time, kept in the log. True when a
    /// take is rolling and kept them; false when none is (nothing is logged without a timeline, Q2.4). Any queue.
    @discardableResult
    func appendQuestionEvents(_ events: [QuestionLogEvent]) -> Bool {
        lock.lock()
        let wanted = recordingActive
        let t = recordingActive && firstFrameTime != nil ? fileSeconds(first: firstFrameTime!) : 0
        lock.unlock()
        guard wanted, !events.isEmpty else { return wanted }
        let now = Date()
        let stamped = events.map { QuestionLogRules.stamped($0, t: t, now: now) }
        queue.async { [weak self] in
            for event in stamped { self?.keepQuestion(event) }
        }
        return true
    }

    /// On `queue`.
    private func keepQuestion(_ event: QuestionLogEvent) {
        guard let url = questionsURL else { return }
        questionEvents.append(event)
        QuestionLogStore.append(event, for: url)
    }

    /// One Zoom reaction. `positionMs` is stamped here, as for chat (R63.3). Needs `recordsReactions`.
    func appendReaction(_ reaction: ReactionLogEntry) {
        if bufferKeepsThroughTakes {
            let now = Self.hostSeconds()
            // None during a pause: that time is not kept.
            if let moved = bufferClock.offset(at: now) {
                lock.lock()
                if bufferActive { clipReactions.add(reaction, at: now - moved, window: Double(bufferSeconds)) }
                lock.unlock()
            }
        }
        guard recordsReactions else { return }
        lock.lock()
        let wanted = recordingActive
        var entry = reaction
        entry.positionMs = recordingActive && firstFrameTime != nil
            ? Int(fileSeconds(first: firstFrameTime!) * 1000) : 0
        // A room\u{2019}s entries (they say their source) say so when they came in a pause: kept, never drawn.
        if entry.source != nil, recordingClock.isPaused { entry.paused = true }
        lock.unlock()
        guard wanted else { return }
        queue.async { [weak self] in
            guard let self, let url = self.reactionsURL else { return }
            self.reactionEntries.append(entry)
            ReactionLogStore.append(entry, for: url)
        }
    }

    /// Microphone buffer, on `queue`. With system sound on it goes through the
    /// mixer; without, straight to the writers as it always did.
    private func handleMicrophone(_ heard: CMSampleBuffer) {
        if keepsSoundTrack, cleanMic.plain(AudioMixer.floats(from: heard), frames: CMSampleBufferGetNumSamples(heard),
                                            at: CMSampleBufferGetPresentationTimeStamp(heard).seconds) { return }
        writeMicrophone(heard)
    }

    /// The microphone's block as it goes into the take, plain or cleaned. On `queue`.
    private func writeMicrophone(_ heard: CMSampleBuffer) {
        // A room's Mute: silence in the mix, the file and your voice file, in step with the picture.
        let spoken = CMSampleBufferGetPresentationTimeStamp(heard).seconds, lasts = CMSampleBufferGetDuration(heard).seconds
        let muted = mutedSound(at: spoken, seconds: lasts.isFinite ? lasts : 0)
        guard let buffer = muted ? RoomMute.silenced(heard) : heard else { return }
        if mixer != nil || voices != nil {
            if let converted = AudioMixer.floats(from: buffer) {
                // What a presenter's laptop would send back if it were in the call (`PresenterSoundCore`).
                if keepsSoundTrack { PresenterSoundCore.shared.heard(.own, converted.samples, at: converted.time) }
                mixer?.add(converted.samples, at: converted.time, from: .microphone)
                // The owner's own file: the microphone, moved by the pauses like the MP4's audio.
                if recordsVoices, let voices, let moved = recordingClock.offset(at: converted.time) {
                    voices.add(.owner, stereo: converted.samples, at: converted.time - moved)
                }
            }
            if mixer != nil { return }
        }
        let duration = CMSampleBufferGetDuration(buffer).seconds
        directSoundEnd = CMSampleBufferGetPresentationTimeStamp(buffer).seconds + (duration.isFinite ? duration : 0)
        route(audio: buffer)
    }

    /// A 10 ms piece of the mix, on `queue`.
    private func handleMixed(_ chunk: AudioMixer.Chunk) {
        // Sound stamped before what is already in the file would break it.
        guard chunk.start >= directSoundEnd - 0.005 else { return }
        let stamp = CMTime(value: Int64((chunk.start * AudioMixer.sampleRate).rounded()),
                           timescale: Int32(AudioMixer.sampleRate))
        guard let buffer = AudioMixer.sampleBuffer(samples: chunk.samples, at: stamp) else { return }
        route(audio: buffer)
    }

    /// Hands a buffer to each writer, moved for that writer's pauses, or not
    /// at all while it is paused.
    private func route(audio buffer: CMSampleBuffer) {
        let pts = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
        if let recording, let moved = recordingClock.offset(at: pts),
           let adjusted = PauseClock.retimed(buffer, by: moved) {
            recording.appendAudio(adjusted)
        }
        if let bufferEncoder, let moved = bufferClock.offset(at: pts),
           let adjusted = PauseClock.retimed(buffer, by: moved) {
            bufferEncoder.appendAudio(adjusted)
        }
    }

    // MARK: Voices and chat at the end of a take

    /// What `stop` and an unexpected stop take off the queue: the voices to close and the chat to write.
    struct DetachedTake {
        var voices: TakeVoices?
        var chat: [ChatLogEntry] = []
        var chatURL: URL?
        var reactions: [ReactionLogEntry] = []
        var reactionsURL: URL?
        var questions: [QuestionLogEvent] = []
        var questionsURL: URL?
        var layers: TakeLayers?
        var layout: ProgramLayoutTimeline?
        var layoutURL: URL?
    }

    /// On `queue`. Takes the voices and chat; stops the timer. The chat is written here (small).
    private func detachTake() -> DetachedTake {
        voiceTimer?.cancel(); voiceTimer = nil
        let taken = DetachedTake(voices: voices, chat: chatEntries, chatURL: chatURL,
                                 reactions: reactionEntries, reactionsURL: reactionsURL,
                                 questions: questionEvents, questionsURL: questionsURL, layers: layers,
                                 layout: layoutTimeline, layoutURL: layoutURL)
        layoutTimeline = nil; layoutURL = nil
        voices = nil; chatEntries = []; chatURL = nil
        reactionEntries = []; reactionsURL = nil
        questionEvents = []; questionsURL = nil
        lock.lock(); let hadLayerSink = layerSinkAdded; layerSinkAdded = false; lock.unlock()
        if hadLayerSink { layerSource?.removeLayerSink(self) }
        if layers != nil {
            layers = nil
            lock.lock(); layersActive = false; lock.unlock()
            #if DEBUG
            LayerCostLog.stop()
            #endif
        }
        if let url = taken.chatURL { ChatLogStore.finish(taken.chat, for: url) }
        if let url = taken.reactionsURL { ReactionLogStore.finish(taken.reactions, for: url) }
        if let url = taken.questionsURL { QuestionLogStore.finish(taken.questions, for: url) }
        if let url = taken.layoutURL { ProgramLayoutStore.finish(taken.layout, for: url) }
        return taken
    }

    /// R2: the take's files are all closed and final: the next launch has nothing to recover.
    private static func takeClosed(_ recording: URL) {
        TakeMarkerStore.remove(in: recording.deletingLastPathComponent())
    }

    /// Closes the voice files (padded to `seconds`); returns how many were kept.
    @discardableResult
    private static func closeTake(_ take: DetachedTake, seconds: Double, log: (String) -> Void) async -> Int {
        guard let voices = take.voices else { return 0 }
        return await voices.finish(totalSeconds: seconds).count
    }

    /// Every half second (crash-safe-recording R1), pad each voice to just behind the take's position.
    private func startVoiceTimer() {
        voiceTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + VoiceRules.padTickSeconds, repeating: VoiceRules.padTickSeconds)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.voices?.tick(position: self.elapsed)
        }
        voiceTimer = timer
        timer.resume()
    }

    private func bufferActive_() -> Bool { lock.lock(); defer { lock.unlock() }; return bufferActive }

    /// "/Volumes/Name" for a file on a drive that can be unplugged; nil for one on this Mac's own disk.
    static func driveOf(_ file: URL) -> String? {
        let parts = file.standardizedFileURL.pathComponents
        return parts.count > 2 && parts[1] == "Volumes" ? "/Volumes/\(parts[2])" : nil
    }

    private func freeBytes() -> Int64? {
        #if DEBUG
        if let freeBytesForTests { return freeBytesForTests() }
        #endif
        guard let url = recordingURL else { return nil }
        if let asksFreeSpace { return asksFreeSpace(url.deletingLastPathComponent()) }
        let values = try? url.deletingLastPathComponent()
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    /// On `queue`. A take that ends itself has one owner: this claims it (unless `stop()` already has it), and one
    /// task closes it. `onUnexpectedStop` is told at once; `stop()` waits for the close.
    private func endUnexpectedly(_ message: String, encoder: StageEncoder) {
        lock.lock()
        guard recordingActive, let url = recordingURL_ else { lock.unlock(); return }   // stop() closes it as usual
        recordingActive = false
        stopping = true
        closing = Task { [self] () -> URL? in
            let detached: DetachedTake = await withCheckedContinuation { cont in
                queue.async { [self] in cont.resume(returning: detachTake()) }
            }
            await encoder.finish()
            _ = await detached.layers?.finish()
            let seconds = encoder.startTime.flatMap { start in encoder.lastVideoTime.map { $0.seconds - start.seconds } } ?? 0
            await Self.closeTake(detached, seconds: seconds, log: log)
            Self.takeClosed(url)
            syncPlumbing()
            await announceEnd(url)
            lock.withLock { stopping = false }
            return url
        }
        lock.unlock()
        // The sound the mixer still holds (up to 0.7 s) goes into the file before it is let go of.
        cleanMic.finish()
        mixer?.flush()
        recording = nil
        extraMicTaps.stop()
        if bufferKeepsThroughTakes { followExtraMics() }
        closePause()
        log(message)
        onUnexpectedStop?(message)
    }
}
