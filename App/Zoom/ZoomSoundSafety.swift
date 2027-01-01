//
//  ZoomSoundSafety.swift
//  Greenroom
//
//  The thread-safe, Zoom-free cores behind the Zoom half of the sound path (docs/specs/studio-recording.md R105). The classes
//  that talk to the SDK (`ZoomMeetingAudioFeed`, `ZoomOwnSoundRoute`, `ZoomShareAudioSource`) only translate SDK types and
//  call into these, so everything that can crash a long meeting is testable without a meeting:
//    - `MeetingAudioIntake`: what the SDK's audio callbacks do (any thread, any time, also after stop).
//    - `SoundTapLifecycle` and `OwnSoundMicCore`: the shared sound mixed into the microphone, and its start/stop races.
//    - `OwnSoundMicWatch`: when Zoom's microphone may be ours, and when it goes back because no voice reaches Zoom (R105.6).
//    - `ShareAudioSenderSlot`: Zoom's share-audio sender, taken only while a share channel is armed.
//  Foundation only; the tests compile this file as it is.
//

import Foundation

// MARK: The meeting's raw audio, as the SDK calls in

/// What Zoom's audio callbacks do. Callbacks arrive on SDK threads at any moment, including after `end()`, while a handler
/// is being set on the main thread, and from more than one thread at once. Rules: nothing is read or written outside the
/// lock; a handler is copied out under the lock and called outside it (never hold a lock while calling out); a block that
/// arrives while not running is dropped; a block is converted before it is stamped and only a good one is stamped.
// Spec: studio-recording R105.1
final class MeetingAudioIntake {
    typealias Samples = ([Float], Double) -> Void
    typealias Voice = (UInt32, [Float], Double) -> Void

    private let lock = NSLock()
    private var running = false
    private var clock = MeetingAudioClock()
    private var reportedUnusable = false
    private var voiceClocks = SharedSoundClocks()
    private var shareClocks = SharedSoundClocks()
    private var localUserID: UInt32?
    private var samplesHandler: Samples?
    private var voiceHandler: Voice?
    private var shareHandler: Voice?
    private var unusableHandler: ((MeetingAudioRefusal) -> Void)?

    // The four handlers are set on the main thread and read on SDK threads: every access takes the lock.
    var onSamples: Samples? {
        get { lock.lock(); defer { lock.unlock() }; return samplesHandler }
        set { lock.lock(); samplesHandler = newValue; lock.unlock() }
    }
    var onVoiceSamples: Voice? {
        get { lock.lock(); defer { lock.unlock() }; return voiceHandler }
        set { lock.lock(); voiceHandler = newValue; lock.unlock() }
    }
    var onShareSamples: Voice? {
        get { lock.lock(); defer { lock.unlock() }; return shareHandler }
        set { lock.lock(); shareHandler = newValue; lock.unlock() }
    }
    var onUnusable: ((MeetingAudioRefusal) -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return unusableHandler }
        set { lock.lock(); unusableHandler = newValue; lock.unlock() }
    }

    var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return running }

    /// A fresh run: clocks start over, `local` (the host's own id) is the voice that is never handed on.
    func begin(localUserID local: UInt32?) {
        lock.lock()
        clock.reset(); reportedUnusable = false; voiceClocks.reset(); shareClocks.reset()
        localUserID = local; running = true
        lock.unlock()
    }

    /// After this, every callback is dropped. Safe to call again.
    func end() {
        lock.lock(); running = false; lock.unlock()
    }

    /// Zoom's mixed stream (everyone but us).
    func mixed(bytes: UnsafeRawBufferPointer, sampleRate: UInt32, channels: UInt32, arrival: Double) {
        let converted = MeetingAudioPCM.floats(bytes: bytes, sampleRate: sampleRate, channels: channels)
        lock.lock()
        guard running else { lock.unlock(); return }
        switch converted {
        case .success(let samples):
            let stamp = clock.stamp(arrival: arrival, frames: samples.count / 2)
            let handler = samplesHandler
            lock.unlock()
            handler?(samples, stamp)
        case .failure(let why):
            let first = !reportedUnusable
            reportedUnusable = true
            let handler = unusableHandler
            lock.unlock()
            if first { handler?(.badFormat(why.words)) }
        }
    }

    /// One person's own stream; never the local user's. A bad block is just skipped (the mixed stream reports formats).
    func oneWay(userID: UInt32, bytes: UnsafeRawBufferPointer, sampleRate: UInt32, channels: UInt32, arrival: Double) {
        lock.lock()
        let wanted = running && userID != localUserID && voiceHandler != nil
        lock.unlock()
        guard wanted,
              case .success(let samples) = MeetingAudioPCM.floats(bytes: bytes, sampleRate: sampleRate, channels: channels)
        else { return }
        lock.lock()
        guard running else { lock.unlock(); return }
        let stamp = voiceClocks.stamp(userID: userID, arrival: arrival, frames: samples.count / 2).seconds
        let handler = voiceHandler
        lock.unlock()
        handler?(userID, samples, stamp)
    }

    /// Computer sound someone else shares. Returns true for that sharer's first block (the feed logs it).
    @discardableResult
    func shared(userID: UInt32, bytes: UnsafeRawBufferPointer, sampleRate: UInt32, channels: UInt32, arrival: Double) -> Bool {
        lock.lock()
        let wanted = running && SharedSoundRules.accepts(userID: userID, localUserID: localUserID) && shareHandler != nil
        lock.unlock()
        guard wanted,
              case .success(let samples) = MeetingAudioPCM.floats(bytes: bytes, sampleRate: sampleRate, channels: channels)
        else { return false }
        lock.lock()
        guard running else { lock.unlock(); return false }
        let stamped = shareClocks.stamp(userID: userID, arrival: arrival, frames: samples.count / 2)
        let handler = shareHandler
        lock.unlock()
        handler?(userID, samples, stamped.seconds)
        return stamped.isFirst
    }
}

// MARK: The shared sound mixed into the microphone

/// One start of the tap that reads the microphone for the shared-sound route. A start is asynchronous (the tap answers on its
/// own queue), so a stop, or a second start, can land in between. Each start gets a generation; an answer from an older one
/// is stale and ignored; a second start while one is in flight joins it instead of answering "running" too early (which
/// would replace Zoom's microphone before ours reads anything).
// Spec: studio-recording R105.3
struct SoundTapLifecycle: Equatable {
    enum Phase: Equatable { case idle, starting, running }
    enum Begin: Equatable { case start(generation: Int), joinStarting, alreadyRunning }
    enum Finish: Equatable { case running, failed, stale }

    private(set) var phase: Phase = .idle
    private(set) var generation = 0

    mutating func begin() -> Begin {
        switch phase {
        case .running: return .alreadyRunning
        case .starting: return .joinStarting
        case .idle:
            generation &+= 1
            phase = .starting
            return .start(generation: generation)
        }
    }

    /// The tap answered for `generation`.
    mutating func finish(generation g: Int, ok: Bool) -> Finish {
        guard g == generation, phase == .starting else { return .stale }
        phase = ok ? .running : .idle
        return ok ? .running : .failed
    }

    /// Whether blocks and events of `g` still count.
    func isCurrent(_ g: Int) -> Bool { g == generation && phase != .idle }

    /// Anything in flight becomes stale.
    mutating func stop() {
        generation &+= 1
        phase = .idle
    }
}

/// The shared sound waiting to be mixed into the microphone, and the tap's lifecycle, behind one lock. The microphone's queue,
/// the sound router's queue, the SDK's threads and main all reach it.
// Spec: studio-recording R105.3
final class OwnSoundMicCore {
    enum Start { case begin(generation: Int), joined, answered }

    private let lock = NSLock()
    private var ring = ShareSoundRing()
    private var lifecycle = SoundTapLifecycle()
    private var sending = false
    private var waiters: [(Bool) -> Void] = []

    var phase: SoundTapLifecycle.Phase { lock.lock(); defer { lock.unlock() }; return lifecycle.phase }
    var ringCount: Int { lock.lock(); defer { lock.unlock() }; return ring.count }
    var isSending: Bool { lock.lock(); defer { lock.unlock() }; return sending }

    // The shared sound arrives from the router's queue.
    func push(_ samples: [Float]) { lock.lock(); ring.push(samples); lock.unlock() }
    func clearRing() { lock.lock(); ring.clear(); lock.unlock() }
    func setSending(_ on: Bool) { lock.lock(); sending = on; lock.unlock() }

    /// A start is asked for. `.begin` means the caller makes the tap; `.joined` means the answer comes with the one in flight.
    /// `.answered` means it already runs (`completion` is not kept; the caller answers it).
    func start(completion: @escaping (Bool) -> Void) -> Start {
        lock.lock(); defer { lock.unlock() }
        switch lifecycle.begin() {
        case .alreadyRunning: return .answered
        case .joinStarting: waiters.append(completion); return .joined
        case .start(let g): waiters = [completion]; return .begin(generation: g)
        }
    }

    /// The tap's answer. The waiting completions to call (empty when stale: a stop got there first and nobody waits).
    func finish(generation g: Int, ok: Bool) -> (live: Bool, waiters: [(Bool) -> Void]) {
        lock.lock(); defer { lock.unlock() }
        guard lifecycle.finish(generation: g, ok: ok) != .stale else { return (false, []) }
        let out = waiters
        waiters = []
        return (true, out)
    }

    /// One block of the microphone (from the tap of `generation`) with the shared sound added, as the bytes to send. Nil when
    /// the tap is stale, Zoom has not asked for the microphone, or there is nothing to send.
    /// `held`: a room's Mute. Your part is silence; the shared sound goes on.
    func block(mic: [Float], generation g: Int, held: Bool = false) -> Data? {
        mixed(mic: mic, generation: g, held: held)?.data
    }

    /// The same, with the shared sound that went into it.
    func mixed(mic: [Float], generation g: Int, held: Bool = false) -> (data: Data, share: [Float])? {
        lock.lock()
        guard lifecycle.isCurrent(g), sending else { lock.unlock(); return nil }
        let share = ring.pop(mic.count)
        lock.unlock()
        let voice = held ? [Float](repeating: 0, count: mic.count) : mic
        let data = OwnSharedSoundRules.int16Bytes(ShareDeliveryRules.mix(mic: voice, share: share))
        return data.isEmpty ? nil : (data, share)
    }

    func isCurrent(_ g: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return lifecycle.isCurrent(g) }

    /// Anything in flight is stale; what waited is let go; nobody is told (the caller that stops knows).
    /// The reading died: it is not kept (`isReading` turns false), and what the SDK asked of us stands.
    func readerLost() { stop(keepSending: true) }

    /// `keepSending`: only our reading is replaced; the SDK still has our microphone and will not ask for it again.
    func stop(keepSending: Bool = false) {
        lock.lock()
        lifecycle.stop(); ring.clear(); waiters = []
        if !keepSending { sending = false }
        lock.unlock()
    }
}

/// When Zoom's microphone may be replaced by ours, looked at about twice a second while the shared sound belongs in it.
/// Put in before the join, Zoom never asks for its sound and nobody hears the owner (2026-12-24: 8 of 8), so it goes in only
/// once the owner is in the meeting's audio, in a room only once it has been for `settle` (2026-12-31: put in the moment of
/// joining, Zoom never asked). If the owner is unmuted and nothing reaches Zoom, Zoom's own microphone comes back: the voice
/// matters more than the shared sound.
// Spec: studio-recording R105.6
struct OwnSoundMicWatch: Equatable {
    enum Route: Equatable { case off, starting, on }
    enum Action: Equatable {
        case none, install
        /// In the audio, not for long enough yet. Said once for each wait.
        case waitToSettle
        /// Zoom is asking for our microphone's sound. Said once for each time ours is in.
        case heard
        /// Out of the meeting's audio (a reconnect): take ours out, and put it in again after the next join.
        case takeOut
        /// No voice reaches Zoom: Zoom's own microphone back. This watch tries nothing more; a room makes another
        /// (`RoomSoundTries`), everyday Greenroom waits for the choice or the microphone to change.
        case giveUp
    }

    static let silenceLimit: TimeInterval = 3
    static let outLimit: TimeInterval = 2
    /// A room: how long in the meeting's audio, without a break, before ours goes in.
    static let roomSettle: TimeInterval = 1.5

    /// How this watch goes about it. The plain ones are everyday Greenroom's.
    struct Terms: Equatable {
        var settle: TimeInterval = 0
        /// How long no voice may reach Zoom while it has not asked for ours. Once it has asked, `silenceLimit`.
        var unaskedLimit: TimeInterval = OwnSoundMicWatch.silenceLimit
        /// A room's "try n of 3", for the log.
        var tryNumber: Int?
    }
    var terms = Terms()

    private(set) var gaveUp = false
    private var silentSince: TimeInterval?
    private var outSince: TimeInterval?
    private var inSince: TimeInterval?
    private var saidWaiting = false
    private var saidHeard = false

    /// `inAudio`: the meeting is InMeeting and the owner is in its audio. `asked`: Zoom is asking for our microphone's sound.
    /// `sentRecently`: a block of our microphone was taken by Zoom within the last second or so.
    mutating func step(now: TimeInterval, inAudio: Bool, muted: Bool, route: Route, sentRecently: Bool,
                       asked: Bool = false) -> Action {
        guard !gaveUp else { return .none }
        if route != .on { saidHeard = false }
        guard inAudio else {
            silentSince = nil
            inSince = nil
            saidWaiting = false
            guard route == .on else { outSince = nil; return .none }
            let since = outSince ?? now
            outSince = since
            guard now - since >= Self.outLimit else { return .none }
            outSince = nil
            return .takeOut
        }
        outSince = nil
        let since = inSince ?? now
        inSince = since
        switch route {
        case .off:
            silentSince = nil
            guard now - since >= terms.settle else {
                guard !saidWaiting else { return .none }
                saidWaiting = true
                return .waitToSettle
            }
            return .install
        case .starting: silentSince = nil; return .none
        case .on:
            if asked && !saidHeard {
                saidHeard = true
                silentSince = nil
                return .heard
            }
            guard !muted, !sentRecently else { silentSince = nil; return .none }
            let since = silentSince ?? now
            silentSince = since
            guard now - since >= (asked ? Self.silenceLimit : terms.unaskedLimit) else { return .none }
            gaveUp = true
            return .giveUp
        }
    }

    /// The route could not start, or its microphone was lost.
    mutating func fail() { gaveUp = true }
}

// MARK: The share's audio sender

/// Zoom's share-audio sender, held only while a share channel is armed. Zoom can call `onStartSendAudio` late, after the
/// channel is gone; a sender taken then would be fed sound for a share that no longer exists.
// Spec: studio-recording R105.4
struct ShareAudioSenderSlot<Sender: AnyObject> {
    private(set) var armed = false
    private(set) var sender: Sender?

    /// A share channel is starting.
    mutating func arm() { armed = true; sender = nil }
    /// The channel ended (or was refused).
    mutating func disarm() { armed = false; sender = nil }
    /// Zoom offers a sender. True when it is kept.
    mutating func offer(_ new: Sender?) -> Bool {
        guard armed, let new else { return false }
        sender = new
        return true
    }
    mutating func withdraw() { sender = nil }
}
