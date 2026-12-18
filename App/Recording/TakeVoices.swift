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
    /// Where the take was at the last `tick`: a block stamped far past it is a broken stamp (R104.3).
    private var position = 0.0
    private static let maxHeld = 500
    /// Silence is encoded in 100 ms blocks: a fragment closes when the next block passes its edge, so small blocks
    /// keep a quiet voice's last fragment close behind the take (crash-safe-recording R1).
    private static let silenceBlock = VoiceRules.sampleRate / 10
    private static let silence = [Float](repeating: 0, count: silenceBlock)

    init(folder: URL, ownerName: String, ownerUserID: UInt32, queue: DispatchQueue,
         lookup: @escaping NameLookup, log: @escaping (String) -> Void) {
        self.folder = folder
        self.ownerName = ownerName
        self.ownerUserID = ownerUserID
        self.queue = queue
        self.lookup = lookup
        self.log = log
    }

    // MARK: On the recorder's queue

    /// R5.8: the take's first frame, on the paused-adjusted clock. Replays what was held.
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
        guard voices.count < VoiceRules.maxVoices else {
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
        case .phoneMic(_, let name), .extraMic(_, let name):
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
            writer.add(input)
            guard writer.startWriting() else { throw writer.error ?? RecorderError.writerRejected("voice file") }
            writer.startSession(atSourceTime: .zero)
            v.writer = writer; v.input = input
        } catch {
            v.failed = true
            log("A separate voice file would not start (\(file): \(error.localizedDescription)); that voice is only in the recording.")
        }
    }

    private func write(_ mono: [Float], at seconds: Double, to v: Voice) {
        guard !v.failed, let input = v.input else { return }
        // A stamp that is NaN or hours past the take would be filled with silence block by block: refuse it (R104.3).
        guard SoundGuards.voiceBlockIsPlaceable(seconds: seconds, position: position) else { return }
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
    }

    private func pad(_ v: Voice, toSeconds seconds: Double) {
        guard !v.failed, let input = v.input else { return }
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
              input.append(buffer) else { return false }
        cursor += samples.count
        return true
    }

    /// R6.3: a writer that failed stops that voice only.
    private func check(_ v: Voice) {
        guard let writer = v.writer, writer.status == .failed, !v.failed else { return }
        v.failed = true
        log("A separate voice file stopped (\(v.url?.lastPathComponent ?? "voice"): \(writer.error?.localizedDescription ?? "writer failed")); that voice is only in the recording.")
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
        for v in voices {
            guard let writer = v.writer, let input = v.input, !v.failed, let url = v.url else {
                if let url = v.url { try? FileManager.default.removeItem(at: url) }
                continue
            }
            // Silence to the take's length, waiting for the writer when it is behind.
            var probe = v.track
            var cursor = v.track.written
            var left = probe.pad(toSeconds: seconds)
            let deadline = Date().addingTimeInterval(10)
            while left > 0, writer.status == .writing, Date() < deadline {
                if input.isReadyForMoreMediaData {
                    let n = min(left, Self.silenceBlock)
                    let chunk = n == Self.silenceBlock ? Self.silence : Array(Self.silence[0..<n])
                    if let buffer = Self.monoBuffer(chunk, atFrame: cursor), input.append(buffer) {
                        cursor += n; left -= n
                    } else { break }
                } else {
                    try? await Task.sleep(nanoseconds: 5_000_000)
                }
            }
            guard writer.status == .writing else {
                log("A separate voice file stopped before the end (\(url.lastPathComponent): \(writer.error?.localizedDescription ?? "writer failed")); it is left out.")
                writer.cancelWriting()
                try? FileManager.default.removeItem(at: url)
                continue
            }
            input.markAsFinished()
            await writer.finishWriting()
            if writer.status != .completed {
                log("A separate voice file did not close cleanly (\(url.lastPathComponent): \(writer.error?.localizedDescription ?? "unknown")); it is left out.")
                try? FileManager.default.removeItem(at: url)
                continue
            }
            if v.activity.wasSilent {
                try? FileManager.default.removeItem(at: url)
                continue
            }
            let shown = v.isShared ? SharedSoundRules.title(sharer: v.name)
                : (v.name.isEmpty ? (v.speaker == .owner ? ownerName : "Guest") : v.name)
            entries.append(VoiceEntry(name: shown,
                                      userID: v.userID, file: url.lastPathComponent,
                                      firstHeardMs: v.activity.firstHeardMs, secondsHeard: v.activity.secondsHeard,
                                      beside: v.isBesideMic ? true : nil))
        }
        if entries.isEmpty {
            // Nothing worth keeping: no empty folder left behind.
            let rest = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            if rest.isEmpty { try? FileManager.default.removeItem(at: folder) }
        } else {
            VoiceStore.save(entries, in: folder)
        }
        return entries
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
