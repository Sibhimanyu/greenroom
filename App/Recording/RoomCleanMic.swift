//
//  RoomCleanMic.swift
//  Greenroom Rooms
//
//  Which microphone a room's take hears (day 30). While a shared sound goes into the recording and comes out of
//  loudspeakers, the plain microphone would record it a second time, so the take's microphone is read through Apple's
//  voice processing (`VoiceHub`). Otherwise the plain one, as ever. The plain tap stays open the whole time: whatever
//  the cleaned one does, there is something to write. All of it runs on the recorder's writer queue.
//

import CoreAudio
import Foundation

/// Do the Mac's sounds come out of loudspeakers? A wrong "yes" only cleans a voice that did not need it.
enum RoomOutputRules {
    static func loudspeakers(transport: UInt32, dataSource: UInt32?, name: String) -> Bool {
        if transport == kAudioDeviceTransportTypeHDMI || transport == kAudioDeviceTransportTypeDisplayPort
            || transport == kAudioDeviceTransportTypeAirPlay { return true }
        if let dataSource {
            if dataSource == code("hdpn") { return false }
            if dataSource == code("ispk") || dataSource == code("espk") { return true }
        }
        let name = name.lowercased()
        if name.contains("speaker") { return true }
        return !["headphone", "headset", "earphone", "airpods", "earbuds", "buds", "wh-1000", "wf-1000", "quietcomfort"]
            .contains { name.contains($0) }
    }

    static func code(_ text: String) -> UInt32 { text.utf8.reduce(0) { $0 << 8 | UInt32($1) } }

    /// The Mac's default output, or the speaker chosen for the room (`RoomSpeaker`), now.
    static func now() -> Bool {
        var device = AudioDeviceID(0)
        guard read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice,
                   kAudioObjectPropertyScopeGlobal, &device), device != 0 else { return true }
        return RoomSpeakerRules.loud(macs: loudspeakers(device), chosen: RoomSpeaker.device(RoomSpeaker.inUse).map(loudspeakers))
    }

    private static func loudspeakers(_ device: AudioDeviceID) -> Bool {
        var transport: UInt32 = 0, source: UInt32 = 0
        _ = read(device, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal, &transport)
        let hasSource = read(device, kAudioDevicePropertyDataSource, kAudioDevicePropertyScopeOutput, &source)
        var name: Unmanaged<CFString>?
        _ = read(device, kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal, &name)
        return loudspeakers(transport: transport, dataSource: hasSource ? source : nil,
                            name: name.map { $0.takeRetainedValue() as String } ?? "")
    }

    private static func read<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope, _ value: inout T) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) == noErr
        }
    }
}

/// Changes the take's microphone from plain to cleaned and back with no gap, no overlap and no move in time. Both are
/// placed on one 48 kHz grid by their own host time. Stereo Float throughout.
struct CleanMicSplice {
    struct Piece: Equatable { var samples: [Float]; var time: Double }

    static let rate = 48_000.0
    static let fade = 960                 // 20 ms
    /// The one not being written may run this far ahead before the writing one counts as stalled. Under the 0.7 s a
    /// room's mixer waits, so nothing held here arrives too late for it.
    static let patience = 24_000          // 0.5 s
    private static let tolerance = 480    // 10 ms of stamp jitter
    private static let hole = 12_000      // a gap or overlap this big is a broken stream

    private enum State { case plain, joining, cleaned, leaving }
    private var state = State.plain
    private var origin: Double?
    /// The next frame to be written.
    private var cursor = 0
    private var held = Lane(), clean = Lane()

    private struct Lane {
        var start = 0
        var samples: [Float] = []
        /// `start` means something: an emptied lane goes on from where it was.
        var begun = false
        var end: Int { start + samples.count / 2 }
        var isEmpty: Bool { samples.isEmpty }

        /// False: the stamp is nowhere near what came before.
        mutating func add(_ new: [Float], at frame: Int) -> Bool {
            if !begun { start = frame; samples = new; begun = true; return true }
            let gap = frame - end
            guard abs(gap) <= CleanMicSplice.hole else { return false }
            if gap > CleanMicSplice.tolerance { samples += [Float](repeating: 0, count: gap * 2) }
            samples += gap < -CleanMicSplice.tolerance ? Array(new.dropFirst(min(new.count, -gap * 2))) : new
            return true
        }
        mutating func trim(to frame: Int) {
            let drop = min(max(0, frame - start), samples.count / 2)
            samples.removeFirst(drop * 2)
            start += drop
        }
        func slice(_ from: Int, _ to: Int) -> [Float] { Array(samples[(from - start) * 2..<(to - start) * 2]) }
    }

    /// The take's blocks no longer go straight through: give them to `plain(_:at:)`.
    var isHolding: Bool { state != .plain }
    /// The cleaned one is what is being written.
    var isCleaned: Bool { state == .cleaned }

    private mutating func frame(_ time: Double) -> Int {
        if origin == nil { origin = time }
        return Int(((time - origin!) * Self.rate).rounded())
    }

    private func piece(_ samples: [Float], at frame: Int) -> Piece {
        Piece(samples: samples, time: (origin ?? 0) + Double(frame) / Self.rate)
    }

    /// A plain block that was written as it came.
    mutating func passed(_ frames: Int, at time: Double) { cursor = frame(time) + frames }

    mutating func plain(_ samples: [Float], at time: Double) -> [Piece] {
        let at = frame(time)
        if state == .plain { cursor = at + samples.count / 2; return [piece(samples, at: at)] }
        if !held.add(samples, at: at) { return finish() + plain(samples, at: time) }
        held.trim(to: cursor)
        return advance()
    }

    /// Nil: the cleaned stream broke; finish and give it up.
    mutating func cleaned(_ samples: [Float], at time: Double) -> [Piece]? {
        let at = frame(time)
        guard clean.add(samples, at: at) else { return nil }
        if state == .plain {
            // Hold the plain one from here until the cleaned one has caught up with what is written.
            state = .joining
            held = Lane(start: cursor, begun: true)
        }
        clean.trim(to: cursor)
        return advance()
    }

    /// Back to the plain one, at the next cleaned block.
    mutating func leave() -> [Piece] {
        if state == .cleaned { state = .leaving; return advance() }
        if state == .joining { return finish() }
        return []
    }

    /// Back to the plain one now: everything held is written, and the cleaned one is forgotten.
    mutating func finish() -> [Piece] {
        defer { state = .plain; held = Lane(); clean = Lane() }
        guard state != .plain else { return [] }
        held.trim(to: cursor)
        guard !held.isEmpty else { return [] }
        let out = piece(held.samples, at: max(held.start, cursor))
        cursor = held.end
        return [out]
    }

    /// The plain one has run too far ahead of the cleaned one.
    var isStalled: Bool { state != .plain && held.end - cursor > Self.patience }

    private mutating func advance() -> [Piece] {
        var out: [Piece] = []
        switch state {
        case .plain: break
        case .joining:
            guard !clean.isEmpty, !held.isEmpty else { break }
            // The cleaned one starts later than what is written: the plain one up to there.
            if clean.start > cursor {
                let to = min(clean.start, held.end)
                guard to > cursor, held.start <= cursor else { break }
                out.append(piece(held.slice(cursor, to), at: cursor))
                cursor = to
                held.trim(to: cursor)
            }
            guard clean.start <= cursor, held.start <= cursor,
                  clean.end >= cursor + Self.fade, held.end >= cursor + Self.fade else { break }
            out.append(piece(Self.crossfade(held.slice(cursor, cursor + Self.fade), clean.slice(cursor, cursor + Self.fade)), at: cursor))
            cursor += Self.fade
            state = .cleaned
            out += advance()
        case .cleaned:
            if clean.end > cursor, clean.start <= cursor {
                out.append(piece(clean.slice(cursor, clean.end), at: cursor))
                cursor = clean.end
                clean.trim(to: cursor)
                held.trim(to: cursor)
            }
        case .leaving:
            guard clean.start <= cursor, held.start <= cursor,
                  clean.end >= cursor + Self.fade, held.end >= cursor + Self.fade else { break }
            out.append(piece(Self.crossfade(clean.slice(cursor, cursor + Self.fade), held.slice(cursor, cursor + Self.fade)), at: cursor))
            cursor += Self.fade
            out += finish()
        }
        return out
    }

    private static func crossfade(_ from: [Float], _ to: [Float]) -> [Float] {
        let frames = from.count / 2
        return from.indices.map { i in
            let t = Float(i / 2 + 1) / Float(frames + 1)
            return from[i] * (1 - t) + to[i] * t
        }
    }
}

/// A seat on the voice hub, or a stand-in in the tests.
protocol CleanMicSeat: AnyObject {
    /// Mono 48 kHz, with the host time its first frame was spoken where the engine knows it.
    var onTimed: (([Int16], Double?) -> Void)? { get set }
    var onLost: () -> Void { get set }
    func start(then: @escaping (Error?) -> Void)
    func stop()
}

extension VoiceSeat: CleanMicSeat {}

/// When the take's microphone is the cleaned one. Only the recorder's writer queue touches it.
final class RoomCleanMic: @unchecked Sendable {
    /// A share that stops and starts again within this does not change the microphone.
    static let hold = 4.0
    /// Voice processing that has given no sound by now is not coming (it takes about 1.1 s).
    static let patience = 4.0
    /// Where the engine gives no time: how late a block arrives.
    static let unstampedDelay = 0.05

    var makeSeat: (String) -> CleanMicSeat = { VoiceHub.shared.seat(microphone: $0) }
    var loudspeakers: () -> Bool = { RoomOutputRules.now() }
    /// The microphone being recorded, nil while none is.
    var microphone: () -> String? = { nil }
    var now: () -> Double = { ProcessInfo.processInfo.systemUptime }
    var write: ([CleanMicSplice.Piece]) -> Void = { _ in }
    var log: (String) -> Void = { _ in }
    /// Off in the tests, which call `tick` themselves.
    var runsTimer = true

    private let queue: DispatchQueue
    private(set) var splice = CleanMicSplice()
    private var sharing = false
    private var presenterAt = -Double.infinity
    private var shareAt = -Double.infinity
    private var seat: CleanMicSeat?
    private var seatMicrophone = ""
    private var askedAt = 0.0
    private var heard = false
    private var leaving = false
    private var failed = false
    private var said = ""
    private var timer: DispatchSourceTimer?

    init(queue: DispatchQueue) { self.queue = queue }

    deinit { seat?.stop(); timer?.cancel() }

    /// Your own shared sound is going into the recording.
    func share(_ on: Bool) {
        if sharing, !on { shareAt = now() }
        sharing = on
        if on { wake() }
    }

    /// A presenter's computer sound came, and is played aloud here.
    func presenterSound() {
        presenterAt = now()
        if timer == nil { wake() }
    }

    private func wake() {
        if runsTimer, timer == nil {
            let made = DispatchSource.makeTimerSource(queue: queue)
            made.schedule(deadline: .now() + 0.25, repeating: 0.25, leeway: .milliseconds(100))
            made.setEventHandler { [weak self] in self?.tick() }
            timer = made
            made.resume()
        }
        tick()
    }

    func tick() {
        let at = now()
        if sharing { shareAt = at }
        let wanted = at - max(shareAt, presenterAt) < Self.hold
        guard wanted else {
            failed = false
            back("no shared sound")
            if seat == nil { timer?.cancel(); timer = nil }
            return
        }
        guard let uid = microphone() else { return drop() }
        guard loudspeakers() else { failed = false; return back("headphones") }
        if seat != nil, uid != seatMicrophone { drop() }
        if failed { return }
        if seat != nil {
            leaving = false
            if !heard, at - askedAt > Self.patience { give(up: "no sound came") }
            return
        }
        ask(uid, at)
    }

    private func ask(_ uid: String, _ at: Double) {
        let made = makeSeat(uid)
        seat = made
        seatMicrophone = uid
        askedAt = at
        heard = false
        leaving = false
        made.onTimed = { [weak self, weak made] samples, time in
            guard let self else { return }
            let stamp = time ?? (Self.hostSeconds() - Double(samples.count) / CleanMicSplice.rate - Self.unstampedDelay)
            self.queue.async { if let made, made === self.seat { self.cleaned(samples, at: stamp) } }
        }
        made.onLost = { [weak self, weak made] in
            self?.queue.async { if let self, let made, made === self.seat { self.give(up: "voice processing stopped") } }
        }
        made.start { [weak self, weak made] error in
            guard let error else { return }
            self?.queue.async { if let self, let made, made === self.seat { self.give(up: error.localizedDescription) } }
        }
    }

    /// Host seconds, the clock the plain microphone's blocks are stamped with.
    private static func hostSeconds() -> Double {
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        return Double(mach_absolute_time()) * Double(base.numer) / Double(base.denom) / 1e9
    }

    private func cleaned(_ samples: [Int16], at time: Double) {
        // A reading that is all noughts has delivered nothing yet.
        if !heard { guard samples.contains(where: { $0 != 0 }) else { return }; heard = true }
        var stereo = [Float](repeating: 0, count: samples.count * 2)
        for (i, v) in samples.enumerated() { let f = Float(v) / 32_768; stereo[2 * i] = f; stereo[2 * i + 1] = f }
        guard let pieces = splice.cleaned(stereo, at: time) else { return give(up: "its sound jumped") }
        send(pieces)
    }

    /// A plain block: false when it is to be written as it came.
    func plain(_ samples: @autoclosure () -> (samples: [Float], time: Double)?, frames: Int, at time: Double) -> Bool {
        guard SoundGuards.isSaneTime(time) else { return false }
        guard splice.isHolding, let block = samples() else { splice.passed(frames, at: time); return false }
        send(splice.plain(block.samples, at: block.time))
        if splice.isStalled { give(up: "it stalled") }
        return true
    }

    private func send(_ pieces: [CleanMicSplice.Piece]) {
        if !pieces.isEmpty { write(pieces) }
        if splice.isCleaned { say("cleaned (the speakers\u{2019} sound taken out)") }
        if leaving, !splice.isHolding { release() }
    }

    /// The plain one, with a crossfade.
    private func back(_ reason: String) {
        if reason != "no shared sound" || !said.isEmpty { say("plain: \(reason)") }
        guard seat != nil else { return }
        leaving = true
        send(splice.leave())
    }

    private func give(up why: String) {
        failed = true
        drop()
        say("plain: could not (\(why))")
    }

    /// The plain one at once: what is held is written and the seat is given up.
    private func drop() {
        finish()
        release()
    }

    private func release() {
        seat?.onTimed = nil
        seat?.stop()
        seat = nil
        leaving = false
    }

    /// The microphone was opened again, or another one chosen.
    func microphoneChanged() {
        drop()
        failed = false
    }

    /// The take is closing: nothing is left waiting.
    func finish() {
        let pieces = splice.finish()
        if !pieces.isEmpty { write(pieces) }
    }

    private func say(_ what: String) {
        guard said != what else { return }
        said = what
        log("The recording\u{2019}s microphone: \(what).")
    }
}
