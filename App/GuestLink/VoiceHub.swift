//
//  VoiceHub.swift
//  Greenroom Rooms
//
//  One voice-processed reading of the microphone, however many want it: the guests who came by link (`GuestSound`) and
//  the shared sound's microphone in a call (`OwnMicReader`). Two voice-processing engines are never run at once. The
//  engine starts with the first seat and stops with the last. Engines are started and stopped on the hub's own queue:
//  Apple's voice processing takes a second or more to start, which the main thread must not sit through (day 29).
//

import Foundation

/// Apple's voice processing, or a stand-in in the tests.
protocol VoiceEngine: AnyObject {
    /// The cleaned voice as it comes, 48 kHz mono. Set before `start`.
    var onVoice: ([Int16]) -> Void { get set }
    /// The engine stopped and could not be started again.
    var onLost: () -> Void { get set }
    func start() throws
    func stop()
    func play(_ block: [Int16])
    /// The host time the block `onVoice` is being handed was spoken; nil where the engine does not say.
    var voiceTime: Double? { get }
}

extension VoiceEngine {
    var voiceTime: Double? { nil }
}

final class VoiceSeat: GuestHostAudio, @unchecked Sendable {
    let microphone: String
    private let hub: VoiceHub
    private let lock = NSLock()
    private var waiting: [Int16] = []
    private var sink: (([Int16]) -> Void)?
    private var timed: (([Int16], Double?) -> Void)?
    private var lost: () -> Void = {}

    fileprivate init(hub: VoiceHub, microphone: String) { self.hub = hub; self.microphone = microphone }

    /// Set to be handed each block as it comes; unset, blocks wait for `voice()`.
    var onVoice: (([Int16]) -> Void)? {
        get { lock.withLock { sink } }
        set { lock.withLock { sink = newValue } }
    }
    /// The same with the time each block was spoken (a room's recording).
    var onTimed: (([Int16], Double?) -> Void)? {
        get { lock.withLock { timed } }
        set { lock.withLock { timed = newValue } }
    }
    var onLost: () -> Void {
        get { lock.withLock { lost } }
        set { lock.withLock { lost = newValue } }
    }
    func whenLost(_ handler: @escaping () -> Void) { onLost = handler }

    func start() throws { try hub.join(self) }
    /// The same, without waiting for it: `then` hears on the main thread, with the error when it would not start.
    func start(then: @escaping (Error?) -> Void) { hub.join(self, then: then) }
    func stop() { hub.leave(self) }
    func play(_ block: [Int16]) { hub.play(block) }

    fileprivate func take(_ samples: [Int16], at time: Double?) {
        lock.lock()
        if let timed { lock.unlock(); return timed(samples, time) }
        if let sink { lock.unlock(); return sink(samples) }
        waiting += samples
        if waiting.count > 9_600 { waiting.removeFirst(waiting.count - 9_600) }
        lock.unlock()
    }

    func voice() -> [Int16] {
        lock.lock(); defer { lock.unlock() }
        guard waiting.count >= GuestLinkRules.blockSamples else { return [] }
        let block = Array(waiting.prefix(GuestLinkRules.blockSamples))
        waiting.removeFirst(GuestLinkRules.blockSamples)
        return block
    }
}

final class VoiceHub: @unchecked Sendable {
    static let shared = VoiceHub { VoiceProcessedAudio(microphone: $0) }

    private let make: (String) -> VoiceEngine
    private let lock = NSLock()
    /// Joins, leaves and losses take their turn here; `reading` is touched nowhere else.
    private let work = DispatchQueue(label: "greenroom.voice", qos: .userInitiated)
    private var engine: VoiceEngine?
    private var reading = ""
    private var seats: [VoiceSeat] = []
    /// The same reading with no voice processing, for when that will not start.
    static let plain = VoiceHub { VoiceProcessedAudio(microphone: $0, processed: false) }

    init(make: @escaping (String) -> VoiceEngine) { self.make = make }

    func seat(microphone: String) -> VoiceSeat { VoiceSeat(hub: self, microphone: microphone) }

    private var sitting: [VoiceSeat] { lock.withLock { seats } }

    private func started(_ microphone: String) throws -> VoiceEngine {
        let made = make(microphone)
        made.onVoice = { [weak self, weak made] samples in
            let time = made?.voiceTime
            self?.sitting.forEach { $0.take(samples, at: time) }
        }
        made.onLost = { [weak self, weak made] in
            self?.work.async {
                guard let self, let made, self.lock.withLock({ self.engine === made }) else { return }
                self.dropAll()
            }
        }
        try made.start()
        return made
    }

    /// The reading is gone: every seat is told, and the next to sit starts a new one.
    private func dropAll() {
        let gone: (VoiceEngine?, [VoiceSeat]) = lock.withLock {
            defer { engine = nil; seats = [] }
            return (engine, seats)
        }
        gone.0?.stop()
        gone.1.forEach { $0.onLost() }
    }

    /// The newest ask's microphone is the one read: both users follow the room's one choice. One that will not start
    /// leaves those already here on the old one.
    fileprivate func join(_ seat: VoiceSeat) throws { try work.sync { try sit(seat) } }

    fileprivate func join(_ seat: VoiceSeat, then: @escaping (Error?) -> Void) {
        work.async { [self] in
            var failed: Error?
            do { try sit(seat) } catch { failed = error }
            DispatchQueue.main.async { then(failed) }
        }
    }

    private func sit(_ seat: VoiceSeat) throws {
        let old = lock.withLock { engine }
        if old == nil || reading != seat.microphone {
            old?.stop()
            do {
                let made = try started(seat.microphone)
                lock.withLock { engine = made }
                reading = seat.microphone
            } catch {
                if old != nil, let back = try? started(reading) {
                    lock.withLock { engine = back }
                } else {
                    dropAll()
                }
                throw error
            }
        }
        lock.withLock { if !seats.contains(where: { $0 === seat }) { seats.append(seat) } }
    }

    /// Not waited for either: stopping takes a while too.
    fileprivate func leave(_ seat: VoiceSeat) { work.async { [self] in rise(seat) } }

    /// Until the joins and leaves asked for so far are done. For the tests.
    func settle() { work.sync {} }

    private func rise(_ seat: VoiceSeat) {
        let last: VoiceEngine? = lock.withLock {
            seats.removeAll { $0 === seat }
            guard seats.isEmpty else { return nil }
            defer { engine = nil }
            return engine
        }
        last?.stop()
    }

    fileprivate func play(_ block: [Int16]) { lock.withLock { engine }?.play(block) }

    /// Another speaker: what is running is started again, so it plays there. Nothing to do while nobody sits.
    func speakerChanged() {
        work.async { [self] in
            guard let old = lock.withLock({ engine }) else { return }
            old.stop()
            guard let made = try? started(reading) else { return dropAll() }
            lock.withLock { engine = made }
        }
    }
}
