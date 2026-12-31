//
//  GuestSound.swift
//  Greenroom Rooms
//
//  The direct guests' sound (plans/rooms/briefs/step20-L-design.md, "Who hears whom"), on one 10 ms clock: each guest
//  is recorded on their own and in one mix, is heard on this Mac, and hears everyone but themselves. The host's voice
//  for them is a separate, echo-cancelled reading of the microphone; the recording keeps reading the plain microphone
//  as before, so its quality does not change.
//
import AudioToolbox
import AVFoundation
import CoreAudio
import CoreMedia
import Foundation

/// The Mac's own side: the host's cleaned voice in, the guests out of the speakers. A stand-in in the tests.
protocol GuestHostAudio: AnyObject {
    func start() throws
    func stop()
    /// The next 10 ms of the host's voice; silence when there is none.
    func voice() -> [Int16]
    func play(_ block: [Int16])
    /// Told when the reading dies under it.
    func whenLost(_ handler: @escaping () -> Void)
}

extension GuestHostAudio {
    func whenLost(_ handler: @escaping () -> Void) {}
}

final class GuestSound: @unchecked Sendable {
    /// One guest's block for their own file, and all guests as one for the recording's mix. Host-clock seconds.
    /// Set on the main thread while the sound thread calls them, so both go through the lock.
    var recordGuest: (UInt32, [Float], Double) -> Void {
        get { lock.withLock { guestSink } }
        set { lock.withLock { guestSink = newValue } }
    }
    var recordMix: ([Float], Double) -> Void {
        get { lock.withLock { mixSink } }
        set { lock.withLock { mixSink = newValue } }
    }
    /// Who is talking, told when it changes, whoever started last first. `hostID` stands for the host.
    var talkingChanged: ([UInt32]) -> Void {
        get { lock.withLock { talkingSink } }
        set { lock.withLock { talkingSink = newValue } }
    }
    /// One 10 ms block (one channel) of the phone that is your second camera: its own voice file and the recording\u{2019}s
    /// mix. Nobody hears it: not this Mac, not the guests, not the call.
    var recordHere: (UInt32, [Float], Double) -> Void {
        get { lock.withLock { hereSink } }
        set { lock.withLock { hereSink = newValue } }
    }
    private var hereSink: (UInt32, [Float], Double) -> Void = { _, _, _ in }
    private var here: Set<UInt32> = []

    func mark(_ guest: UInt32, here on: Bool) {
        lock.lock(); defer { lock.unlock() }
        if on { here.insert(guest) } else { here.remove(guest) }
    }

    /// False while only your phone is connected: nobody is there to hear you, so no microphone is read here.
    var hearsHost = true {
        didSet {
            guard hearsHost != oldValue, thread != nil else { return }
            if hearsHost { open() } else { shut() }
        }
    }

    private func shut() {
        round += 1
        retry = RoomRetry()
        cannotHear(false)
        lock.lock(); let old = audio; audio = nil; host = [Int16](repeating: 0, count: GuestLinkRules.blockSamples); lock.unlock()
        old?.stop()
    }

    static let hostID: UInt32 = 0
    private var talkingSink: ([UInt32]) -> Void = { _ in }
    private var voices = GuestTalking()
    private var talking: [UInt32] = []
    private var guestSink: (UInt32, [Float], Double) -> Void = { _, _, _ in }
    private var mixSink: ([Float], Double) -> Void = { _, _ in }

    private let lock = NSLock()
    private var incoming: [UInt32: [Int16]] = [:]
    private var current: [UInt32: [Int16]] = [:]
    /// Moved to the call, removed or left. Their connection takes a moment to close and still brings sound; an id is
    /// never given to anyone else.
    private var gone: Set<UInt32> = []
    /// Muted by the host: nothing of theirs is heard or recorded until their page says their microphone is on again.
    private var silenced: Set<UInt32> = []

    func silence(_ guest: UInt32, _ on: Bool) {
        lock.lock(); defer { lock.unlock() }
        if on { silenced.insert(guest); arrivals[guest] = nil; incoming[guest] = nil; current[guest] = nil; voices.forget(guest) } else { silenced.remove(guest) }
    }
    private var host = [Int16](repeating: 0, count: GuestLinkRules.blockSamples)
    private var audio: GuestHostAudio?
    private var thread: Thread?
    private var muted = false
    private var clock = GuestLinkRules.BeatClock()
    private(set) var microphone = ""
    /// The Mac's side for a microphone; a stand-in in the tests.
    var make: (String) -> GuestHostAudio = { VoiceHub.shared.seat(microphone: $0) }
    /// When that will not start: the plain microphone.
    var makePlain: (String) -> GuestHostAudio = { VoiceHub.plain.seat(microphone: $0) }
    /// Neither will: the guests can't hear the host, and the room says so. Told on the main thread.
    var cannotHear: (Bool) -> Void = { _ in }
    /// The wait before the next try, run on the main thread; the tests hold it.
    var later: (TimeInterval, @escaping () -> Void) -> Void = { wait, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }
    private var retry = RoomRetry()
    /// Which opening is current: a loss or a try from an older one is ignored.
    private var round = 0
    /// The next 10 ms of the sound you share, for the guests alone.
    var sharedSound: () -> [Int16] = { GuestShareFeed.shared.pop() }
    private var shared: [Int16] = []
    /// A room presenter\u{2019}s computer sound: the next 10 ms for the guests, and for your speakers beside theirs.
    var presenterSound: () -> [Int16] = { PresenterSoundCore.shared.popForGuests() }
    var presenterEars: () -> [Int16] = { PresenterSoundCore.shared.popForEars() }
    private var presented: [Int16] = []

    /// The room's Mute: from this press the guests get silence in the host's place.
    func setMuted(_ on: Bool) {
        lock.lock(); defer { lock.unlock() }
        muted = on
        if on { host = [Int16](repeating: 0, count: GuestLinkRules.blockSamples) }
    }

    /// The room's chosen microphone, now and when it changes.
    func follow(microphone uid: String) {
        guard uid != microphone else { return }
        microphone = uid
        guard thread != nil, hearsHost else { return }
        lock.lock(); let old = audio; audio = nil; lock.unlock()
        old?.stop()
        open()
    }

    /// The cleaned microphone, else the plain one; else said, and tried again after a longer wait each time.
    private func open() {
        round += 1
        let mine = round
        for factory in [make, makePlain] {
            let made = factory(microphone)
            made.whenLost { [weak self] in
                DispatchQueue.main.async { self?.lost(mine) }
            }
            do { try made.start() } catch { made.stop(); continue }
            lock.lock(); audio = made; lock.unlock()
            retry.worked(at: ProcessInfo.processInfo.systemUptime)
            cannotHear(false)
            return
        }
        cannotHear(true)
        later(retry.failed(at: ProcessInfo.processInfo.systemUptime)) { [weak self] in
            guard let self, self.round == mine, self.thread != nil, self.hearsHost else { return }
            self.open()
        }
    }

    /// The reading died: let it go and make another.
    func lost(_ opening: Int) {
        guard opening == round, thread != nil, hearsHost else { return }
        lock.lock(); let old = audio; audio = nil; lock.unlock()
        old?.stop()
        open()
    }

    /// Never more than 200 ms waiting: late sound is dropped, not queued.
    private static let limit = GuestLinkRules.blockSamples * 20

    /// `at`: when the block was played out here, host-clock seconds. Kept for your phone\u{2019}s: its sound is stamped
    /// with that, like its picture, however long it waits for a beat.
    func heard(_ guest: UInt32, _ block: [Int16], at: Double? = nil) {
        lock.lock(); defer { lock.unlock() }
        guard !gone.contains(guest), !silenced.contains(guest) else { return }
        var waiting = incoming[guest] ?? []
        waiting += block
        if waiting.count > Self.limit { waiting.removeFirst(waiting.count - Self.limit) }
        incoming[guest] = waiting
        guard here.contains(guest), let at else { return }
        arrivals[guest, default: []].append(at)
        let held = (waiting.count + GuestLinkRules.blockSamples - 1) / GuestLinkRules.blockSamples
        let over = (arrivals[guest]?.count ?? 0) - held
        if over > 0 { arrivals[guest]?.removeFirst(over) }
    }

    private var arrivals: [UInt32: [Double]] = [:]
    private var stamped: [UInt32: Double] = [:]

    /// The time of your phone\u{2019}s next block: on from the last one while it came about then (thread wake-ups are a
    /// few milliseconds out), else when it came, so a gap stays a gap. `beat` when it was not told. Under `lock`.
    private func phoneStamp(_ guest: UInt32, beat: Double) -> Double {
        guard arrivals[guest]?.isEmpty == false, let came = arrivals[guest]?.removeFirst() else { return beat }
        let due = stamped[guest].map { $0 + 0.01 }
        let at = due.map { abs(came - $0) <= 0.03 ? $0 : came } ?? came
        stamped[guest] = at
        return at
    }

    func mix(for guest: UInt32) -> [Int16] {
        lock.lock(); defer { lock.unlock() }
        // Someone removed hears nothing in the moment before their connection closes.
        if gone.contains(guest) || here.contains(guest) {
            return [Int16](repeating: 0, count: GuestLinkRules.blockSamples)
        }
        return GuestLinkRules.hears(guest, host: host, guests: current, other: [shared, presented])
    }

    func forget(_ guest: UInt32) {
        lock.lock(); gone.insert(guest); arrivals[guest] = nil; stamped[guest] = nil; incoming[guest] = nil; current[guest] = nil; voices.forget(guest); lock.unlock()
    }

    /// One beat: what each said in the last 10 ms goes to the recording, the speakers and the others.
    func beat(at now: Double) {
        lock.lock(); let audio = self.audio; lock.unlock()
        let voice = audio?.voice() ?? []
        let played = sharedSound()
        let slides = presenterSound(), ears = presenterEars()
        lock.lock()
        // Guests only: never the speakers here (it already plays) nor the recording (it has its own copy).
        shared = played
        presented = slides
        let seconds = clock.stamp(now)
        current = [:]
        for (guest, waiting) in incoming where waiting.count >= GuestLinkRules.blockSamples {
            current[guest] = Array(waiting.prefix(GuestLinkRules.blockSamples))
            incoming[guest] = Array(waiting.dropFirst(GuestLinkRules.blockSamples))
        }
        host = GuestLinkRules.mix([muted ? [] : voice])
        // Your phone\u{2019}s goes only to the recording.
        let phones = current.filter { here.contains($0.key) }
        var times: [UInt32: Double] = [:]
        for guest in phones.keys { current[guest] = nil; times[guest] = phoneStamp(guest, beat: seconds) }
        let blocks = current
        for (guest, block) in blocks { voices.hear(guest, block, at: seconds) }
        voices.hear(Self.hostID, host, at: seconds)
        let said = voices.talking(at: seconds)
        let changed = Set(said) != Set(talking) || said.first != talking.first
        if changed { talking = said }
        let tell = talkingSink
        let voiceForGuests = host
        let keep = hereSink
        lock.unlock()
        if changed { tell(said) }
        for (guest, block) in phones.sorted(by: { $0.key < $1.key }) { keep(guest, block.map { Float($0) / 32_768 }, times[guest] ?? seconds) }
        guard !blocks.isEmpty else {
            if !ears.isEmpty { audio?.play(ears) }
            PresenterSoundCore.shared.guestsHeard([], host: voiceForGuests, at: seconds)
            return
        }
        for (guest, block) in blocks.sorted(by: { $0.key < $1.key }) {
            recordGuest(guest, GuestLinkRules.stereo(block), seconds)
        }
        let ordered = blocks.sorted { $0.key < $1.key }
        let all = GuestLinkRules.mix(ordered.map(\.value))
        recordMix(GuestLinkRules.stereo(all), seconds)
        audio?.play(ears.isEmpty ? all : GuestLinkRules.mix([all, ears]))
        PresenterSoundCore.shared.guestsHeard(all, host: voiceForGuests, at: seconds)
    }

    func start() {
        guard thread == nil else { return }
        GuestShareFeed.shared.clear()
        let clock = Thread { [weak self] in
            var next = ProcessInfo.processInfo.systemUptime
            while let self, self.thread === Thread.current {
                self.beat(at: CMClockGetTime(CMClockGetHostTimeClock()).seconds)
                next = GuestLinkRules.nextBeat(after: next, now: ProcessInfo.processInfo.systemUptime)
                Thread.sleep(forTimeInterval: max(0, next - ProcessInfo.processInfo.systemUptime))
            }
        }
        clock.name = "greenroom.guest.sound"
        clock.qualityOfService = .userInteractive
        thread = clock
        clock.start()
        if hearsHost { open() }
    }

    func stop() {
        thread = nil
        round += 1
        retry = RoomRetry()
        cannotHear(false)
        lock.lock(); let old = audio; audio = nil; lock.unlock()
        old?.stop()
        lock.lock()
        incoming = [:]; current = [:]; arrivals = [:]; stamped = [:]; voices = GuestTalking()
        let had = !talking.isEmpty, tell = talkingSink
        talking = []
        lock.unlock()
        if had { tell([]) }
    }
}

/// The sound you share, waiting for the guests who came by link: filled as it is captured, taken 10 ms at a time.
final class GuestShareFeed: @unchecked Sendable {
    static let shared = GuestShareFeed()
    private let lock = NSLock()
    private var waiting: [Int16] = []

    /// Interleaved stereo Float at 48 kHz. Never more than 200 ms waiting.
    func push(_ samples: [Float]) {
        var mono = [Int16](repeating: 0, count: samples.count / 2)
        for i in mono.indices { mono[i] = Int16(max(-1, min(1, (samples[2 * i] + samples[2 * i + 1]) / 2)) * 32_767) }
        lock.lock(); defer { lock.unlock() }
        waiting += mono
        if waiting.count > GuestLinkRules.blockSamples * 20 { waiting.removeFirst(waiting.count - GuestLinkRules.blockSamples * 20) }
    }

    func pop() -> [Int16] {
        lock.lock(); defer { lock.unlock() }
        guard waiting.count >= GuestLinkRules.blockSamples else { return [] }
        let block = Array(waiting.prefix(GuestLinkRules.blockSamples))
        waiting.removeFirst(GuestLinkRules.blockSamples)
        return block
    }

    func clear() { lock.withLock { waiting = [] } }
}

/// An AVAudioEngine stops by itself when a device comes or goes (headphones pulled, the Mac's default changed, a
/// wake) and stays stopped. This starts it again, trying a few times while the new device settles.
final class GuestEngineKeeper {
    private var token: NSObjectProtocol?
    private let running: () -> Bool
    private let restart: () -> Void
    private let gaveUp: () -> Void
    private let delay: TimeInterval
    private var waiting = false
    static let tries = 5

    /// `running` and `restart` are asked on the main thread.
    init(watching engine: AnyObject, delay: TimeInterval = 0.5, running: @escaping () -> Bool, restart: @escaping () -> Void,
         gaveUp: @escaping () -> Void = {}) {
        self.gaveUp = gaveUp
        self.running = running
        self.restart = restart
        self.delay = delay
        token = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine,
                                                       queue: nil) { [weak self] _ in
            DispatchQueue.main.async { self?.look(left: Self.tries) }
        }
    }

    deinit { if let token { NotificationCenter.default.removeObserver(token) } }

    private func look(left: Int) {
        guard !waiting, left > 0 else { return }
        waiting = true
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.waiting = false
            guard !self.running() else { return }
            self.restart()
            if !self.running() {
                if left > 1 { self.look(left: left - 1) } else { self.gaveUp() }
            }
        }
    }
}

/// Apple's voice processing: what is played here is taken back out of what the microphone hears.
final class VoiceProcessedAudio: VoiceEngine, @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!
    var onVoice: ([Int16]) -> Void = { _ in }
    var onLost: () -> Void = {}
    /// Set on the tap's thread just before `onVoice`: when the block's first frame reached the microphone, the
    /// processing's own delay taken off.
    private(set) var voiceTime: Double?
    private let microphone: String
    private let processed: Bool
    private var useSpeaker = true
    private var keeper: GuestEngineKeeper?
    /// Started and stopped on the hub’s queue, started again (a device changed) on the main thread: one at a time.
    private let turn = NSLock()
    private var stopped = false

    /// `microphone` is the room's chosen one; empty or unknown leaves the Mac's default. `processed: false` is the
    /// same reading with no voice processing.
    init(microphone: String = "", processed: Bool = true) { self.microphone = microphone; self.processed = processed }

    private func useChosenMicrophone() {
        guard !microphone.isEmpty, let unit = engine.inputNode.audioUnit else { return }
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var uid = microphone as CFString
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let found = withUnsafeMutablePointer(to: &uid) {
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                       UInt32(MemoryLayout<CFString>.size), $0, &size, &device)
        }
        guard found == noErr, device != 0 else { return }
        AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                             &device, UInt32(MemoryLayout<AudioDeviceID>.size))
    }

    func start() throws {
        if processed {
            try engine.inputNode.setVoiceProcessingEnabled(true)
            // Other sound on this Mac (the video you share) is turned down as little as voice processing allows.
            engine.inputNode.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        }
        engine.attach(player)
        do { try run() } catch {
            guard useSpeaker else { throw error }
            useSpeaker = false
            halt()
            try run()
        }
        // Some pairs of devices will not run together: the Mac's own output then, rather than silence.
        if useSpeaker && !engine.isRunning { useSpeaker = false; halt(); try? run() }
        // No microphone at all: said, rather than sit here reading nothing.
        guard engine.isRunning else {
            halt()
            throw NSError(domain: "Greenroom.VoiceAudio", code: 1, userInfo: [NSLocalizedDescriptionKey: "no microphone to read"])
        }
        keeper = GuestEngineKeeper(watching: engine, running: { [weak self] in self?.engine.isRunning ?? true },
                                   restart: { [weak self] in
            guard let self else { return }
            self.turn.lock(); defer { self.turn.unlock() }
            guard !self.stopped else { return }
            self.halt()
            try? self.run()
        }, gaveUp: { [weak self] in self?.onLost() })
    }

    private func run() throws {
        useChosenMicrophone()
        // After the microphone: with voice processing the two share one unit.
        if useSpeaker { RoomSpeaker.route(engine.outputNode.audioUnit) }
        engine.connect(player, to: engine.mainMixerNode, format: format)
        let input = engine.inputNode.outputFormat(forBus: 0)
        // No microphone at all for a moment: a tap on that format would crash.
        guard input.sampleRate > 0, let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: input.sampleRate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: mono, to: format) else { return }
        engine.inputNode.installTap(onBus: 0, bufferSize: 480, format: input) { [weak self] buffer, when in
            // Voice processing hands back several channels; the first is the voice.
            guard let self, let first = buffer.floatChannelData?[0],
                  let one = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength) else { return }
            one.frameLength = buffer.frameLength
            one.floatChannelData?[0].update(from: first, count: Int(buffer.frameLength))
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * 48_000 / input.sampleRate) + 16
            guard let out = AVAudioPCMBuffer(pcmFormat: self.format, frameCapacity: capacity) else { return }
            var given = false
            converter.convert(to: out, error: nil) { _, status in
                status.pointee = given ? .noDataNow : .haveData
                defer { given = true }
                return given ? nil : one
            }
            guard let data = out.floatChannelData?[0] else { return }
            let samples = (0..<Int(out.frameLength)).map { Int16(max(-1, min(1, data[$0])) * 32_767) }
            self.voiceTime = when.isHostTimeValid
                ? AVAudioTime.seconds(forHostTime: when.hostTime) - self.engine.inputNode.presentationLatency : nil
            self.onVoice(samples)
        }
        engine.prepare()
        try engine.start()
        player.play()
    }

    func stop() {
        turn.lock(); defer { turn.unlock() }
        stopped = true
        keeper = nil
        halt()
    }

    private func halt() {
        engine.inputNode.removeTap(onBus: 0)
        player.stop()
        engine.stop()
    }

    func play(_ block: [Int16]) {
        guard engine.isRunning, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(block.count)),
              let data = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = buffer.frameCapacity
        for (i, v) in block.enumerated() { data[i] = Float(v) / 32_768 }
        player.scheduleBuffer(buffer)
    }
}
