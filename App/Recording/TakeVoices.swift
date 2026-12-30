//
//  TakeVoices.swift
//  Greenroom
//
//  One AAC file per person for a take (docs/specs/recording-voices-and-chat.md).
//
//  Every file starts at the take's first video frame and runs to its end, so
//  any voice laid under the MP4 in an editor lines up. Each block of audio
//  arrives already moved by the take's pauses (the recorder does that with
//  `PauseClock`, as for the MP4's audio) and is placed on a 48 kHz grid by its
//  own time (`VoiceTrack`): silence fills before a person's first sound, while
//  they are away and after they leave.
//
//  Everything here runs on the recorder's one writer queue, except `finish`,
//  which runs after the take has been detached from it. Mono 48 kHz AAC at 64
//  kbps: one microphone is one channel (Zoom's stereo is a copy of it), it is
//  half the size of stereo, and 48 kHz is what Zoom sends, so nothing is
//  resampled. Written in 1 s fragments (crash-safe-recording R1): a crash
//  loses the last piece, not the file.
//

import AVFoundation
import CoreMedia
import Foundation

final class TakeVoices {
    /// Who a block belongs to.
    enum Speaker: Hashable {
        /// The owner, from Greenroom's microphone.
        case owner
        /// Someone else, from Zoom's one-way stream for their user id.
        case user(UInt32)
        /// Computer sound someone shares with their screen (meeting-audio R10): its own file, named after the sharer.
        case sharedSound(UInt32)
        /// The owner's own computer sound while they share (meeting-audio R11): a file called "You".
        case ownSharedSound
        /// The Wi-Fi phone's own microphone (studio-recording R122): a file called "<phone name> mic". Its id is the
        /// phone's device id, so a phone that reconnects mid-take goes on in the same file.
        case phoneMic(id: String, name: String)
        /// Another microphone of this Mac turned on beside the Main one (docs/specs/multiple-mics.md): a file called
        /// "<device> mic". Its id is the CoreAudio uid, so a device that comes back mid-take goes on in the same file.
        case extraMic(uid: String, name: String)
        /// The computer sound of a room presenter's laptop, in slot `slot`: "<name>, computer sound".
        case presenterSound(slot: Int, name: String)
    }

    /// Asks the app for a display name; the answer may come on any queue.
    typealias NameLookup = (UInt32, @escaping (String?) -> Void) -> Void

    private final class Voice {
        let speaker: Speaker
        var name: String
        let userID: UInt32
        var url: URL?
        var writer: AVAssetWriter?
        var input: AVAssetWriterInput?
        var track = VoiceTrack()
        var activity = VoiceActivity()
        var failed = false
        /// Blocks that arrived while the name was being looked up.
        var waiting: [(samples: [Float], time: Double)] = []
        var named: Bool
        /// Blocks the writer was not ready for, oldest first (`keepsWaitingBlocks`).
        var behind: [(samples: [Float], time: Double)] = []

        /// Sound that makes your own file worth keeping beside the recording: somebody else's, or your shared one,
        /// which the recording's sound then holds with your voice (day 30).
        var isGuest: Bool {
            switch speaker { case .user, .sharedSound, .presenterSound, .ownSharedSound: return true; default: return false }
        }
        var isPhoneMic: Bool { if case .phoneMic = speaker { return true } else { return false } }
        /// A microphone beside the recording's own sound: the phone's, or one of this Mac's extra microphones.
        var isBesideMic: Bool {
            switch speaker { case .phoneMic, .extraMic: return true; default: return false }
        }

        var isShared: Bool {
            switch speaker { case .sharedSound, .ownSharedSound: return true; default: return false }
        }

        init(speaker: Speaker, name: String, userID: UInt32, named: Bool) {
            self.speaker = speaker; self.name = name; self.userID = userID; self.named = named
        }
    }

    private let folder: URL
    private let ownerName: String
    private let ownerUserID: UInt32
    private let queue: DispatchQueue
    private let lookup: NameLookup
    private let log: (String) -> Void

    private var voices: [Voice] = []
    private var bySpeaker: [Speaker: Voice] = [:]
    private var namer = VoiceNamer()
    private var firstFrame: Double?
    private var held: [(speaker: Speaker, samples: [Float], time: Double)] = []
    private var overCap = Set<UInt32>()
    private var folderMade = false
    private var discarded = false
    /// The meeting's voices are over (permission or the feed was lost part way): what was saved stays.
    private var meetingClosed = false
    /// The files opened so far, kept in `VoiceStore.liveName` for crash recovery.
    private var live: [VoiceEntry] = []
    /// Where the take was at the last `tick`: a block stamped far past it is a broken stamp (R104.3).
    private var position = 0.0
    private static let maxHeld = 500
    /// Silence is encoded in 100 ms blocks: a fragment closes when the next block passes its edge, so small blocks
    /// keep a quiet voice's last fragment close behind the take (crash-safe-recording R1).
    private static let silenceBlock = VoiceRules.sampleRate / 10
    private static let silence = [Float](repeating: 0, count: silenceBlock)

    init(folder: URL, ownerName: String, ownerUserID: UInt32, queue: DispatchQueue,
         lookup: @escaping NameLookup, log: @escaping (String) -> Void, ownerOnlyIfJoined: Bool = false) {
        self.folder = folder
        self.ownerName = ownerName
        self.ownerUserID = ownerUserID
        self.queue = queue
        self.lookup = lookup
        self.log = log
        self.ownerOnlyIfJoined = ownerOnlyIfJoined
    }

    /// A room take: your own file is for mixing against other people's. With none of theirs kept, it repeats the
    /// recording's own sound, so it goes and the take is as any take of you alone.
    private let ownerOnlyIfJoined: Bool
    /// A room's take: a microphone beside the Main one is in the mix as well (`VoiceEntry.inMix`). Set on `queue`.
    var besideMicsAreInMix = false
    /// A room's take: a block the writer is not ready for waits for the next one instead of being lost. A voice that
    /// begins in the middle of a take is first filled with silence up to there, and while the writer took that, its
    /// first blocks were dropped. Set on `queue`.
    var keepsWaitingBlocks = false
    /// A room whose second camera is a phone: one of the files is kept for its microphone. Set on `queue`.
    var holdsSecondCameraPlace = false
    /// How the second camera\u{2019}s voice is named (`RoomSecondCameraRules.trackName`); only a room gives that name.
    static let secondCameraPrefix = "Second camera, "
    private static func isSecondCamera(_ speaker: Speaker) -> Bool {
        if case .phoneMic(_, let name) = speaker { return name.hasPrefix(secondCameraPrefix) }
        return false
    }
    /// The second camera\u{2019}s microphone is always a track of its own, even one chosen after every file was taken.
    private func hasPlace(for speaker: Speaker) -> Bool {
        if Self.isSecondCamera(speaker) { return true }
        let held = holdsSecondCameraPlace && !voices.contains { Self.isSecondCamera($0.speaker) }
        return voices.count < VoiceRules.maxVoices - (held ? 1 : 0)
    }
    /// Five seconds of 10 ms blocks.
    private static let mostWaiting = 500

    // MARK: On the recorder's queue

    /// R5.8: the take's first frame, on the paused-adjusted clock. Replays what was held.
    #if DEBUG
    /// For the recording proof, which feeds faster than real time: whether every file can take more.
    var isReady: Bool { voices.allSatisfy { $0.input?.isReadyForMoreMediaData ?? true } }
    #endif

    func setFirstFrame(_ time: Double) {
        guard firstFrame == nil else { return }
        firstFrame = time
        let replay = held
        held = []
        for block in replay { add(block.speaker, stereo: block.samples, at: block.time, downmixed: true) }
    }

    /// Interleaved stereo Float32 at 48 kHz, `time` already moved for pauses
    /// (host-clock seconds). Anything else about the block is decided here.
    func add(_ speaker: Speaker, stereo: [Float], at time: Double, downmixed: Bool = false) {
        guard !discarded else { return }
        if meetingClosed { switch speaker { case .user, .sharedSound: return; default: break } }
        guard let first = firstFrame else {
            if held.count < Self.maxHeld {
                held.append((speaker, downmixed ? stereo : Self.mono(stereo), time))
            }
            return
        }
        let mono = downmixed ? stereo : Self.mono(stereo)
        guard let voice = voice(for: speaker) else { return }
        guard voice.named else {
            if voice.waiting.count < Self.maxHeld { voice.waiting.append((mono, time)) }
            return
        }
        write(mono, at: time - first, to: voice)
    }

    /// Keeps files growing while people are quiet, so the end of a long take
    /// does not have to encode hours of silence. `position` is the take's position now.
    func tick(position: Double) {
        if position.isFinite { self.position = max(self.position, position) }
        let upTo = position - 1   // late blocks must still find their place
        guard upTo > 0 else { return }
        for voice in voices where voice.named && !voice.failed { pad(voice, toSeconds: upTo) }
    }

    private func voice(for speaker: Speaker) -> Voice? {
        if let existing = bySpeaker[speaker] { return existing }
        guard hasPlace(for: speaker) else {
            if case .user(let id) = speaker, overCap.insert(id).inserted {
                log("Not saving a separate voice for another person (Zoom user \(id)): \(VoiceRules.maxVoices) voices is the most. They are still in the recording.")
            }
            return nil
        }
        switch speaker {
        case .owner:
            let v = Voice(speaker: speaker, name: ownerName, userID: ownerUserID, named: true)
            register(v, isOwner: true)
            return v
        case .ownSharedSound:
            let v = Voice(speaker: speaker, name: OwnSharedSoundRules.ownerLabel, userID: ownerUserID, named: true)
            register(v, isOwner: false)
            return v
        case .phoneMic(_, let name), .extraMic(_, let name), .presenterSound(_, let name):
            let v = Voice(speaker: speaker, name: name, userID: 0, named: true)
            register(v, isOwner: false)
            return v
        case .user(let id), .sharedSound(let id):
            let v = Voice(speaker: speaker, name: "", userID: id, named: false)
            voices.append(v); bySpeaker[speaker] = v
            lookup(id) { [weak self, weak v] name in
                self?.queue.async {
                    guard let self, let v, !self.discarded else { return }
                    v.name = name ?? ""
                    self.register(v, isOwner: false, alreadyListed: true)
                    let waiting = v.waiting
                    v.waiting = []
                    guard let first = self.firstFrame else { return }
                    for block in waiting { self.write(block.samples, at: block.time - first, to: v) }
                }
            }
            return v
        }
    }

    /// Names the voice and opens its file.
    private func register(_ v: Voice, isOwner: Bool, alreadyListed: Bool = false) {
        if !alreadyListed { voices.append(v); bySpeaker[v.speaker] = v }
        v.named = true
        let file = namer.claim(displayName: v.isShared ? SharedSoundRules.fileLabel(sharer: v.name) : v.name, isOwner: isOwner)
        if !folderMade {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            folderMade = true
        }
        let url = folder.appendingPathComponent(file)
        v.url = url
        do {
            let writer = try AVAssetWriter(outputURL: url, fileType: .m4a)
            // Crash safety (docs/specs/crash-safe-recording.md R1): a header, then a self-contained piece every
            // 1 s, so a file that was never closed still plays up to its last finished piece.
            RecordingSafety.apply(to: writer, fragmentSeconds: VoiceRules.fragmentSeconds)
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: VoiceRules.sampleRate,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 64_000,
            ])
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else { throw RecorderError.writerRejected("voice input") }
            var started = false
            if let why = GRCatch({
                writer.add(input)
                started = writer.startWriting()
                if started { writer.startSession(atSourceTime: .zero) }
            }) { throw RecorderError.writerRejected(why) }
            guard started else { throw writer.error ?? RecorderError.writerRejected("voice file") }
            v.writer = writer; v.input = input
            // Written as each file opens: after a crash nothing else says which tracks sit beside the recording's sound.
            live.append(VoiceEntry(name: shownName(v), userID: v.userID, file: file, firstHeardMs: 0, secondsHeard: 0,
                                   beside: v.isBesideMic ? true : nil,
                                   inMix: v.isBesideMic && besideMicsAreInMix ? true : nil,
                                   ifJoined: ownerOnlyIfJoined && v.speaker == .owner ? true : nil,
                                   guest: v.isGuest ? true : nil))
            VoiceStore.saveLive(live, in: folder)
        } catch {
            v.failed = true
            log("A separate voice file would not start (\(file): \(error.localizedDescription)); "
                + (v.isBesideMic ? "that microphone is not saved." : "that voice is only in the recording."))
        }
    }

    private func write(_ mono: [Float], at seconds: Double, to v: Voice) {
        guard !v.failed, let input = v.input else { return }
        // A stamp that is NaN or hours past the take would be filled with silence block by block: refuse it (R104.3).
        guard SoundGuards.voiceBlockIsPlaceable(seconds: seconds, position: position) else { return }
        guard keepsWaitingBlocks else { _ = place(mono, at: seconds, to: v, input: input); return }
        if v.behind.count < Self.mostWaiting { v.behind.append((mono, seconds)) }
        catchUp(v)
    }

    /// Writes what is waiting, as far as the writer takes it. A block written in part is placed again: the part that
    /// reached the file is then an overlap, and cut.
    private func catchUp(_ v: Voice) {
        guard !v.failed, let input = v.input else { v.behind = []; return }
        while let next = v.behind.first {
            guard place(next.samples, at: next.time, to: v, input: input) else { return }
            v.behind.removeFirst()
        }
    }

    /// False when the writer did not take all of it.
    private func place(_ mono: [Float], at seconds: Double, to v: Voice, input: AVAssetWriterInput) -> Bool {
        let place = v.track.place(fileSeconds: seconds, frames: mono.count)
        var cursor = v.track.written - place.silence - place.keep
        var ok = append(silence: place.silence, to: v, input: input, cursor: &cursor)
        if ok, place.keep > 0 {
            let kept = place.skip == 0 ? mono : Array(mono[place.skip...])
            if append(kept, to: v, input: input, cursor: &cursor) {
                v.activity.observe(kept, atFrame: cursor - kept.count)
            } else { ok = false }
        }
        if !ok { v.track.confirm(written: cursor) }
        check(v)
        return ok
    }

    private func pad(_ v: Voice, toSeconds seconds: Double) {
        catchUp(v)
        guard !v.failed, v.behind.isEmpty, let input = v.input else { return }
        let before = v.track.written
        var probe = v.track
        let missing = probe.pad(toSeconds: seconds)
        guard missing > 0 else { return }
        var cursor = before
        if append(silence: missing, to: v, input: input, cursor: &cursor) { v.track = probe }
        else { v.track.confirm(written: cursor) }
        check(v)
    }

    private func append(silence frames: Int, to v: Voice, input: AVAssetWriterInput, cursor: inout Int) -> Bool {
        var left = frames
        while left > 0 {
            let n = min(left, Self.silenceBlock)
            let chunk = n == Self.silenceBlock ? Self.silence : Array(Self.silence[0..<n])
            guard append(chunk, to: v, input: input, cursor: &cursor) else { return false }
            left -= n
        }
        return true
    }

    private func append(_ samples: [Float], to v: Voice, input: AVAssetWriterInput, cursor: inout Int) -> Bool {
        guard !samples.isEmpty else { return true }
        guard input.isReadyForMoreMediaData, let buffer = Self.monoBuffer(samples, atFrame: cursor),
              Self.appended(buffer, to: input) else { return false }
        cursor += samples.count
        return true
    }

    private func shownName(_ v: Voice) -> String {
        v.isShared ? SharedSoundRules.title(sharer: v.name)
            : (v.name.isEmpty ? (v.speaker == .owner ? ownerName : "Guest") : v.name)
    }

    /// What a failed writer costs: a voice in the mix is still in the recording, a microphone beside it is not.
    private func consequence(_ v: Voice) -> String {
        v.isBesideMic ? "that track stops there" : "that voice is only in the recording"
    }

    /// No more sound for the meeting's people and their shared sound; the files so far are closed with the take.
    func closeMeetingVoices() { meetingClosed = true }

    /// Test seam: a voice whose writer is treated as failed (a real failure cannot be asked for).
    func markFailedForTesting(_ speaker: Speaker) { bySpeaker[speaker]?.failed = true }

    /// R6.3: a writer that failed stops that voice only.
    private func check(_ v: Voice) {
        guard let writer = v.writer, writer.status == .failed, !v.failed else { return }
        v.failed = true
        log("A separate voice file stopped (\(v.url?.lastPathComponent ?? "voice"): \(writer.error?.localizedDescription ?? "writer failed")); \(consequence(v)).")
    }

    /// No voices for this take after all: stop every writer and delete the folder.
    func discard() {
        for v in voices {
            // markAsFinished on an input whose writer already failed raises an Objective-C exception (R104.5);
            // cancelWriting alone ends an input anyway.
            if v.writer?.status == .writing { v.input?.markAsFinished() }
            v.writer?.cancelWriting()
        }
        discarded = true
        voices = []; bySpeaker = [:]; held = []
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: After the take is detached from the queue

    /// Pads every voice to `seconds`, closes the files, deletes silent voices
    /// (R3.4) and writes `voices.json`. Returns the voices kept.
    @discardableResult
    func finish(totalSeconds seconds: Double) async -> [VoiceEntry] {
        // Blocks still waiting for a name get the fallback now.
        for v in voices where !v.named { v.name = ""; register(v, isOwner: false, alreadyListed: true) }
        var entries: [VoiceEntry] = []
        var heardAGuest = false
        // One limit for all the voices together: the recording is already saved, and what each file holds is kept.
        let closeBy = Date().addingTimeInterval(8)
        for v in voices {
            guard let writer = v.writer, let input = v.input, let url = v.url else {
                if let url = v.url { try? FileManager.default.removeItem(at: url) }   // never opened: nothing in it
                continue
            }
            // A failed writer is left alone: what it wrote in fragments is still on disk.
            var closed = false
            let waitFor = Date().addingTimeInterval(2)
            while !v.behind.isEmpty, !v.failed, writer.status == .writing, Date() < waitFor {
                catchUp(v)
                if !v.behind.isEmpty { try? await Task.sleep(nanoseconds: 5_000_000) }
            }
            if !v.failed, writer.status == .writing {
                // Silence to the take's length, waiting for the writer when it is behind.
                var probe = v.track
                var cursor = v.track.written
                var left = probe.pad(toSeconds: seconds)
                let deadline = Date().addingTimeInterval(10)
                while left > 0, writer.status == .writing, Date() < deadline {
                    if input.isReadyForMoreMediaData {
                        let n = min(left, Self.silenceBlock)
                        let chunk = n == Self.silenceBlock ? Self.silence : Array(Self.silence[0..<n])
                        if let buffer = Self.monoBuffer(chunk, atFrame: cursor), Self.appended(buffer, to: input) {
                            cursor += n; left -= n
                        } else { break }
                    } else {
                        try? await Task.sleep(nanoseconds: 5_000_000)
                    }
                }
                if writer.status == .writing {
                    let answered = await StageEncoder.within(max(0.5, closeBy.timeIntervalSinceNow)) {
                        await withCheckedContinuation { c in
                            DispatchQueue(label: "greenroom.voice.finish").async {
                                if GRCatch({ input.markAsFinished(); writer.finishWriting { c.resume() } }) != nil { c.resume() }
                            }
                        }
                    }
                    closed = answered && writer.status == .completed
                }
            }
            var readable: Double?
            if !closed {
                let why = writer.error?.localizedDescription ?? "writer failed"
                readable = await Self.readableSeconds(url)
                guard let kept = readable else {
                    log("A separate voice file could not be read back (\(url.lastPathComponent): \(why)); it is left out, \(consequence(v)).")
                    try? FileManager.default.removeItem(at: url)
                    continue
                }
                log("A separate voice file did not close cleanly (\(url.lastPathComponent): \(why)); its first \(Int(kept.rounded())) s are kept, \(consequence(v)).")
            }
            if v.activity.wasSilent {
                try? FileManager.default.removeItem(at: url)
                continue
            }
            if v.isGuest { heardAGuest = true }
            entries.append(VoiceEntry(name: shownName(v), userID: v.userID, file: url.lastPathComponent,
                                      firstHeardMs: v.activity.firstHeardMs,
                                      secondsHeard: min(v.activity.secondsHeard, readable ?? .infinity),
                                      beside: v.isBesideMic ? true : nil,
                                      inMix: v.isBesideMic && besideMicsAreInMix ? true : nil))
        }
        if ownerOnlyIfJoined, !heardAGuest, let owner = bySpeaker[.owner], let url = owner.url {
            entries.removeAll { $0.file == url.lastPathComponent }
            try? FileManager.default.removeItem(at: url)
        }
        if entries.isEmpty || VoiceStore.save(entries, in: folder) { VoiceStore.removeLive(in: folder) }
        if entries.isEmpty {
            // Nothing worth keeping: no empty folder left behind.
            let rest = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            if rest.isEmpty { try? FileManager.default.removeItem(at: folder) }
        }
        return entries
    }

    /// `append` raises on a writer in the wrong state: that is a block not written.
    private static func appended(_ buffer: CMSampleBuffer, to input: AVAssetWriterInput) -> Bool {
        var ok = false
        return GRCatch({ ok = input.append(buffer) }) == nil && ok
    }

    /// The seconds that play from a file, nil when it cannot be read.
    private static func readableSeconds(_ url: URL) async -> Double? {
        guard let duration = try? await AVURLAsset(url: url).load(.duration), duration.isNumeric else { return nil }
        return duration.seconds > 0 ? duration.seconds : nil
    }

    // MARK: Samples

    static func mono(_ stereo: [Float]) -> [Float] {
        let frames = stereo.count / 2
        var out = [Float](repeating: 0, count: frames)
        for i in 0..<frames { out[i] = (stereo[i * 2] + stereo[i * 2 + 1]) * 0.5 }
        return out
    }

    /// A mono Float32 48 kHz sample buffer whose first frame is `frame` on the file's grid.
    static func monoBuffer(_ samples: [Float], atFrame frame: Int) -> CMSampleBuffer? {
        let frames = samples.count
        guard frames > 0 else { return nil }
        var asbd = AudioStreamBasicDescription(
            mSampleRate: Double(VoiceRules.sampleRate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
            mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
        var format: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil,
                                             magicCookieSize: 0, magicCookie: nil, extensions: nil,
                                             formatDescriptionOut: &format) == noErr,
              let format else { return nil }
        let bytes = frames * 4
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes,
                                                 blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
                                                 dataLength: bytes, flags: 0, blockBufferOut: &block) == noErr,
              let block else { return nil }
        let copied = samples.withUnsafeBytes {
            CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block,
                                          offsetIntoDestination: 0, dataLength: bytes)
        }
        guard copied == noErr else { return nil }
        var out: CMSampleBuffer?
        let time = CMTime(value: Int64(frame), timescale: Int32(VoiceRules.sampleRate))
        let status = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: frames,
            presentationTimeStamp: time, packetDescriptions: nil, sampleBufferOut: &out)
        return status == noErr ? out : nil
    }
}
