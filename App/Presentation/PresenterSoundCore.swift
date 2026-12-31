//
//  PresenterSoundCore.swift
//  Greenroom Rooms
//
//  Where the presenter's computer sound goes. It comes in from the laptop on air (`PresenterSoundDevice`) and goes to
//  the call (the call's share, and the guests who came by link), to your ears, and into the recording: its own track
//  and the mix. Muted by you, or found to have the call in it, it goes nowhere at all. It is kept out of the call
//  alone while the first look is pending and people are talking. Any thread; everything is behind one lock, the echo check behind its own.
//

import Foundation

final class PresenterSoundCore: @unchecked Sendable {
    static let shared = PresenterSoundCore()

    /// Your controls for one laptop's sound.
    struct Control: Equatable {
        var muted = false
        var volume: Float = 1
        /// Found to have the call in it.
        var echo = false
        /// You pressed Unmute on that: it is not muted by itself again.
        var trusted = false
        var isOut: Bool { muted || echo }
    }

    /// What the room shows for a laptop that is sending sound.
    struct Shown: Equatable {
        var muted: Bool
        var volume: Float
        var echo: Bool
    }

    /// Where it goes. Set once by the app; nothing without it.
    struct Outlets {
        /// The call\u{2019}s own share, stereo.
        var call: ([Float]) -> Void = { _ in }
        /// Your speakers, when the guests\u{2019} sound isn\u{2019}t already playing on them.
        var ears: ([Float]) -> Void = { _ in }
        /// The recording: the track as it came, the mix at your volume.
        var record: (_ slot: Int, _ name: String, _ track: [Float], _ mix: [Float], _ time: Double) -> Void = { _, _, _, _, _ in }
        /// Something the room shows changed.
        var changed: () -> Void = {}
    }

    /// The room as it is now.
    struct Room: Equatable {
        /// The laptop whose screen is what is shared; nil: none, and no sound goes anywhere.
        var shared: Int?
        var name = ""
        var zoomCall = false
        /// Guests who came by link are in: they are a call too, and their sound is already on your speakers.
        var guests = false
    }

    private let lock = NSLock()
    /// The echo check\u{2019}s, taken before `lock`: two laptops\u{2019} threads are in `take` for a moment while the shared screen
    /// changes hands. The call\u{2019}s sound never takes it.
    private let detectorLock = NSLock()
    private var outlets = Outlets()
    private var room = Room()
    private var pages: [Int: (has: Bool, on: Bool)] = [:]
    private var controls: [Int: Control] = [:]
    /// What the call played and your microphone heard, waiting to be compared.
    private var waiting: [(kind: PresenterEchoDetector.Heard, samples: [Float], time: Double)] = []
    private var detector = PresenterEchoDetector()
    private var detecting: Int?
    private var passed = false
    private var talkedAt = -Double.infinity
    private var callHeardAt = -Double.infinity
    private var spokeAt = -Double.infinity
    private var guestBlocks: [Int16] = []
    private var earBlocks: [Int16] = []
    private var guestsReady = false, earsReady = false

    /// How long after the last word an echo of it can still arrive.
    static let tail = 1.5
    /// The call\u{2019}s sound counts as known while it came this recently.
    private static let known = 2.0
    private static let speaking: Float = 0.01
    private static let block = 480
    private static let mostBlocks = 480 * 20
    /// Waited for before the first block is handed on, and again after running dry: the taker's clock and the
    /// laptop's are two threads, and with nothing spare every late wake would be a hole.
    private static let spare = 480 * 3

    func use(_ new: Outlets) { lock.withLock { outlets = new } }

    var sending: Bool { lock.withLock { pages.values.contains { $0.on } } }

    /// What the laptop\u{2019}s page says.
    func said(slot: Int, has: Bool, on: Bool) {
        let changed: (() -> Void)? = lock.withLock {
            let before = pages[slot]
            pages[slot] = has ? (has, on) : nil
            if pages.values.allSatisfy({ !$0.on }) { waiting = []; guestBlocks = []; earBlocks = [] }
            return before?.has != pages[slot]?.has || before?.on != pages[slot]?.on ? outlets.changed : nil
        }
        changed?()
    }

    /// The laptop left, or was removed: its place is somebody else\u{2019}s next.
    func forget(slot: Int) {
        lock.withLock { controls[slot] = nil; if detecting == slot { detecting = nil } }
        said(slot: slot, has: false, on: false)
    }

    /// The room closed.
    func reset() {
        detectorLock.lock(); defer { detectorLock.unlock() }
        lock.withLock {
            room = Room(); pages = [:]; controls = [:]; waiting = []; detector = PresenterEchoDetector(); detecting = nil
            passed = false; guestBlocks = []; earBlocks = []
            talkedAt = -.infinity; callHeardAt = -.infinity; spokeAt = -.infinity
        }
    }

    func look(_ new: Room) { lock.withLock { room = new; if !new.guests { guestBlocks = []; earBlocks = [] } } }

    /// Someone in the call is talking, you included (the call\u{2019}s own word for it).
    func talking(at now: Double) { lock.withLock { talkedAt = now } }

    /// Only laptops with their sound on, for the room\u{2019}s controls.
    var shown: [Int: Shown] {
        lock.withLock {
            var all: [Int: Shown] = [:]
            for (slot, page) in pages where page.on {
                let c = controls[slot] ?? Control()
                all[slot] = Shown(muted: c.isOut, volume: c.volume, echo: c.echo)
            }
            return all
        }
    }

    /// The laptop on the stage whose sound was muted for having the call in it.
    var echoed: String? {
        lock.withLock {
            guard let slot = room.shared, pages[slot]?.on == true, controls[slot]?.echo == true else { return nil }
            return room.name
        }
    }

    func setMuted(_ muted: Bool, slot: Int) {
        let changed = lock.withLock { () -> () -> Void in
            var c = controls[slot] ?? Control()
            // Unmuting what was muted by itself: your word is taken from now on.
            if !muted && c.echo { c.echo = false; c.trusted = true }
            c.muted = muted
            controls[slot] = c
            return outlets.changed
        }
        changed()
    }

    func unmuteEcho() {
        guard let slot = lock.withLock({ room.shared }) else { return }
        setMuted(false, slot: slot)
    }

    func setVolume(_ volume: Float, slot: Int) {
        let changed = lock.withLock { () -> () -> Void in
            controls[slot, default: Control()].volume = min(1, max(0, volume))
            return outlets.changed
        }
        changed()
    }

    // MARK: What the call played

    /// The call\u{2019}s sound as it reaches this Mac, stereo at 48 kHz, or your own voice.
    func heard(_ kind: PresenterEchoDetector.Heard, _ stereo: [Float], at time: Double) {
        lock.lock(); defer { lock.unlock() }
        guard pages.values.contains(where: { $0.on }) else { return }
        var peak: Float = 0
        for v in stereo { peak = max(peak, abs(v)) }
        if peak >= Self.speaking { spokeAt = time }
        if kind == .call { callHeardAt = time }
        waiting.append((kind, stereo, time))
        if waiting.count > 600 { waiting.removeFirst(waiting.count - 600) }
    }

    /// The guests who came by link, and your voice as they get it: mono, 10 ms.
    func guestsHeard(_ guests: [Int16], host: [Int16], at time: Double) {
        guard sending else { return }
        heard(.guests, GuestSoundBlocks.stereo(guests.isEmpty ? [Int16](repeating: 0, count: Self.block) : guests), at: time)
        if !host.isEmpty { heard(.own, GuestSoundBlocks.stereo(host), at: time) }
    }

    // MARK: The laptop\u{2019}s sound

    /// A block from the laptop in `slot`, stereo at 48 kHz, `time` in host seconds. One thread for each laptop.
    func take(slot: Int, _ stereo: [Float], at time: Double) {
        detectorLock.lock()
        lock.lock()
        guard room.shared == slot, pages[slot]?.on == true else { lock.unlock(); detectorLock.unlock(); return }
        var c = controls[slot] ?? Control()
        let now = room, out = outlets
        if detecting != slot { detecting = slot; detector = PresenterEchoDetector(); passed = false }
        let new = waiting
        waiting = []
        lock.unlock()
        var verdict: PresenterEchoDetector.Verdict?
        // The comparing is done outside `lock`: the call\u{2019}s sound never waits for it.
        if !c.isOut {
            for block in new { detector.hear(block.kind, block.samples, at: block.time) }
            if (now.zoomCall || now.guests) && !c.trusted { verdict = detector.sent(stereo, at: time) }
        }
        detectorLock.unlock()
        guard !c.isOut else { return }
        switch verdict {
        case .echo:
            c.echo = true
            lock.withLock { controls[slot, default: Control()].echo = true }
            out.changed()
            return
        case .clean: lock.withLock { passed = true }
        case nil: break
        }
        let mixed = c.volume == 1 ? stereo : stereo.map { $0 * c.volume }
        out.record(slot, now.name, stereo, mixed, time)
        lock.lock()
        let held = !c.trusted && !passed && time - spokeAt < Self.tail
        // A call whose sound this Mac isn\u{2019}t given (it is, while recording): nothing to compare with, so the sound
        // makes way for whoever talks.
        let gated = now.zoomCall && time - callHeardAt > Self.known && time - talkedAt < Self.tail
        if now.guests {
            let mono = GuestSoundBlocks.mono(mixed)
            Self.keep(mono, in: &earBlocks)
            if !held { Self.keep(mono, in: &guestBlocks) }
        }
        lock.unlock()
        if !now.guests { out.ears(mixed) }
        if now.zoomCall && !held && !gated { out.call(mixed) }
    }

    private static func keep(_ mono: [Int16], in blocks: inout [Int16]) {
        blocks += mono
        if blocks.count > mostBlocks { blocks.removeFirst(blocks.count - mostBlocks) }
    }

    /// The next 10 ms for the guests who came by link, and for your speakers beside them. Empty: none.
    func popForGuests() -> [Int16] { lock.withLock { Self.pop(&guestBlocks, ready: &guestsReady) } }
    func popForEars() -> [Int16] { lock.withLock { Self.pop(&earBlocks, ready: &earsReady) } }

    private static func pop(_ blocks: inout [Int16], ready: inout Bool) -> [Int16] {
        if blocks.count >= spare { ready = true }
        if blocks.count < block { ready = false }
        guard ready else { return [] }
        let next = Array(blocks.prefix(block))
        blocks.removeFirst(block)
        return next
    }
}

/// Mono 16-bit (the guests\u{2019} sound) and interleaved stereo Float (the recording\u{2019}s).
enum GuestSoundBlocks {
    static func stereo(_ mono: [Int16]) -> [Float] {
        var out = [Float](repeating: 0, count: mono.count * 2)
        for (i, v) in mono.enumerated() { let f = Float(v) / 32_768; out[2 * i] = f; out[2 * i + 1] = f }
        return out
    }

    static func mono(_ stereo: [Float]) -> [Int16] {
        var out = [Int16](repeating: 0, count: stereo.count / 2)
        for i in out.indices {
            let v = (stereo[2 * i] + stereo[2 * i + 1]) / 2
            out[i] = v.isFinite ? Int16(max(-1, min(1, v)) * 32_767) : 0
        }
        return out
    }
}
