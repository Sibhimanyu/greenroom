//
//  PackageTools.swift
//
//  The two things the agent cannot do itself when it turns a recording into its package (src/record/): AAC from the
//  Opus it kept, and a picture of a video. Run as a program, not over the socket:
//
//    GreenroomLabHelper --encode-aac IN OUT CHANNELS SAMPLES
//        IN:  u64 sample position (48 kHz) | u32 length | one Opus packet, big endian, in order of position
//        OUT: u32 priming samples, then u32 length | one AAC-LC access unit (1024 samples) until the end
//    GreenroomLabHelper --thumbnail VIDEO OUT.jpg SECONDS
//
//  "-" for a file is standard input or output: the service opens both itself and runs this as an account that can
//  open nothing of its own. No window, no permission, no network. Gaps between packets are silence.
//
import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum PackageTools {
    static let rate = 48_000.0
    /// A packet this far after what is written is a gap; nearer is the clock's jitter.
    static let gapFrames = 960

    struct Failure: Error { var reason: String }

    /// The exit code.
    static func run(_ args: [String]) -> Int32? {
        do {
            switch args.first {
            case "--encode-aac":
                guard args.count == 5, let channels = Int(args[3]), channels == 1 || channels == 2, let samples = Int(args[4]), samples >= 0 else { return 64 }
                let input = try args[1] == "-" ? FileHandle.standardInput : FileHandle(forReadingFrom: URL(fileURLWithPath: args[1]))
                try encodeAAC(input, to: try output(args[2]), channels: channels, samples: samples)
            case "--thumbnail":
                guard args.count == 4, let seconds = Double(args[3]) else { return 64 }
                try thumbnail(args[1], to: try output(args[2]), seconds: seconds)
            default:
                return nil
            }
            return 0
        } catch {
            FileHandle.standardError.write(Data("package: \((error as? Failure)?.reason ?? error.localizedDescription)\n".utf8))
            return 1
        }
    }

    private static func output(_ path: String) throws -> FileHandle {
        if path == "-" {
            // Kept for the result alone: whatever else a framework prints goes with the errors.
            let kept = dup(STDOUT_FILENO)
            guard kept >= 0, dup2(STDERR_FILENO, STDOUT_FILENO) >= 0 else { throw Failure(reason: "no output") }
            return FileHandle(fileDescriptor: kept, closeOnDealloc: true)
        }
        guard FileManager.default.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw Failure(reason: "the file cannot be written") }
        return try FileHandle(forWritingTo: URL(fileURLWithPath: path))
    }

    // MARK: AAC

    /// Interleaved 48 kHz floats from the packet file: silence where there is no packet, `samples` long in all.
    private final class Timeline {
        private let input: FileHandle
        private let channels: Int
        private let total: Int
        private let decoder: AVAudioConverter
        private let opus: AVAudioFormat
        private let pcm: AVAudioFormat
        private var pending: [Float] = []
        private var position = 0      // frames handed out or waiting in `pending`
        private var next: (at: Int, data: Data)?
        private var ended = false

        init(_ input: FileHandle, channels: Int, samples: Int) throws {
            self.input = input
            self.channels = channels
            total = samples
            var asbd = AudioStreamBasicDescription(mSampleRate: PackageTools.rate, mFormatID: kAudioFormatOpus, mFormatFlags: 0, mBytesPerPacket: 0,
                                                   mFramesPerPacket: 960, mBytesPerFrame: 0, mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 0, mReserved: 0)
            guard let o = AVAudioFormat(streamDescription: &asbd),
                  let p = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: PackageTools.rate, channels: AVAudioChannelCount(channels), interleaved: true),
                  let d = AVAudioConverter(from: o, to: p) else { throw Failure(reason: "no Opus decoder") }
            opus = o; pcm = p; decoder = d
            next = try read()
        }

        private func read() throws -> (at: Int, data: Data)? {
            guard let head = try input.read(upToCount: 12), head.count == 12 else { return nil }
            let at = head.prefix(8).reduce(0) { $0 << 8 | Int($1) }
            let length = head.suffix(4).reduce(0) { $0 << 8 | Int($1) }
            guard length > 0, length < 1 << 20, let data = try input.read(upToCount: length), data.count == length else { return nil }
            return (at, data)
        }

        private func decode(_ packet: Data) -> [Float] {
            let compressed = AVAudioCompressedBuffer(format: opus, packetCapacity: 1, maximumPacketSize: packet.count)
            packet.withUnsafeBytes { raw in
                if let base = raw.baseAddress { memcpy(compressed.data, base, packet.count) }
            }
            compressed.byteLength = UInt32(packet.count)
            compressed.packetCount = 1
            compressed.packetDescriptions?[0] = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(packet.count))
            guard let out = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: 5760) else { return [] }
            var given = false
            var error: NSError?
            let status = decoder.convert(to: out, error: &error) { _, outStatus in
                if given { outStatus.pointee = .noDataNow; return nil }
                given = true; outStatus.pointee = .haveData; return compressed
            }
            guard status != .error, error == nil, out.frameLength > 0, let data = out.floatChannelData else { return [] }
            return Array(UnsafeBufferPointer(start: data[0], count: Int(out.frameLength) * channels))
        }

        /// Exactly `frames` frames, fewer only at the very end; empty when all has been handed out.
        func take(_ frames: Int) throws -> [Float] {
            while pending.count < frames * channels, !ended {
                if let packet = next, packet.at < total {
                    if packet.at > position + PackageTools.gapFrames {
                        let silence = min(packet.at - position, PackageTools.rate.intValue)     // a long gap goes a second at a time
                        pending.append(contentsOf: repeatElement(0, count: silence * channels))
                        position += silence
                        continue
                    }
                    var sound = decode(packet.data)
                    // One that overlaps what is written loses the overlap.
                    let overlap = position - packet.at
                    if overlap > PackageTools.gapFrames { sound.removeFirst(min(sound.count, overlap * channels)) }
                    sound.removeLast(max(0, sound.count - (total - position) * channels))
                    pending.append(contentsOf: sound)
                    position += sound.count / channels
                    next = try read()
                } else if position < total {
                    let silence = min(total - position, PackageTools.rate.intValue)
                    pending.append(contentsOf: repeatElement(0, count: silence * channels))
                    position += silence
                } else {
                    ended = true
                }
            }
            let out = Array(pending.prefix(frames * channels))
            pending.removeFirst(out.count)
            return out
        }
    }

    static func encodeAAC(_ source: FileHandle, to output: FileHandle, channels: Int, samples: Int) throws {
        let timeline = try Timeline(source, channels: channels, samples: samples)
        var asbd = AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatMPEG4AAC, mFormatFlags: 0, mBytesPerPacket: 0, mFramesPerPacket: 1024,
                                               mBytesPerFrame: 0, mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 0, mReserved: 0)
        guard let aac = AVAudioFormat(streamDescription: &asbd),
              let pcm = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: AVAudioChannelCount(channels), interleaved: true),
              let converter = AVAudioConverter(from: pcm, to: aac) else { throw Failure(reason: "no AAC encoder") }
        converter.bitRate = channels == 1 ? 64_000 : 128_000
        func word(_ v: Int) -> Data { withUnsafeBytes(of: UInt32(v).bigEndian) { Data($0) } }
        try output.write(contentsOf: word(Int(converter.primeInfo.leadingFrames)))

        var failure: Error?
        while true {
            let buffer = AVAudioCompressedBuffer(format: aac, packetCapacity: 64, maximumPacketSize: converter.maximumOutputPacketSize)
            var error: NSError?
            let status = converter.convert(to: buffer, error: &error) { wanted, outStatus in
                do {
                    let block = try timeline.take(Int(wanted))
                    guard !block.isEmpty, let input = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: AVAudioFrameCount(block.count / channels)),
                          let data = input.floatChannelData else { outStatus.pointee = .endOfStream; return nil }
                    block.withUnsafeBufferPointer { data[0].update(from: $0.baseAddress!, count: block.count) }
                    input.frameLength = AVAudioFrameCount(block.count / channels)
                    outStatus.pointee = .haveData
                    return input
                } catch {
                    failure = error
                    outStatus.pointee = .endOfStream
                    return nil
                }
            }
            if let failure { throw failure }
            if status == .error || error != nil { throw Failure(reason: error?.localizedDescription ?? "the sound could not be converted") }
            var packets = Data()
            for i in 0..<Int(buffer.packetCount) {
                guard let d = buffer.packetDescriptions?[i] else { continue }
                packets.append(word(Int(d.mDataByteSize)))
                packets.append(Data(bytes: buffer.data.advanced(by: Int(d.mStartOffset)), count: Int(d.mDataByteSize)))
            }
            try output.write(contentsOf: packets)
            if status == .endOfStream { break }
        }
    }

    // MARK: Thumbnail

    static func thumbnail(_ video: String, to output: FileHandle, seconds: Double) throws {
        // Standard input has no name to tell the kind of file from, so it is said.
        let asset = video == "-"
            ? AVURLAsset(url: URL(fileURLWithPath: "/dev/fd/0"), options: [AVURLAssetOverrideMIMETypeKey: "video/mp4"])
            : AVURLAsset(url: URL(fileURLWithPath: video))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: 1280, height: 1280)
        generator.appliesPreferredTrackTransform = true
        let image = try generator.copyCGImage(at: CMTime(seconds: max(0, seconds), preferredTimescale: 600), actualTime: nil)
        let jpeg = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(jpeg, UTType.jpeg.identifier as CFString, 1, nil) else { throw Failure(reason: "the picture cannot be written") }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Failure(reason: "the picture cannot be written") }
        try output.write(contentsOf: jpeg as Data)
    }
}

private extension Double {
    var intValue: Int { Int(self) }
}
