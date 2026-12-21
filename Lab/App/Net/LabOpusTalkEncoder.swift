//
//  LabOpusTalkEncoder.swift
//
//  The control room's voice as Opus, for the `talk` stream (PROTOCOL.md section 8: one 20 ms, 48 kHz mono packet per message).
//  Nothing here is new: `OpusBlocker` (exact 20 ms blocks with a gap rule) and `OpusEncoder` (the system's own Opus through
//  AVAudioConverter, the mirror of Greenroom's `OpusPacketDecoder`) are the session helper's files, Lab/Agent/helper/Sources/
//  Rules/HelperMediaRules.swift and Media/OpusEncoder.swift, compiled into Lab in place. Their output decodes with the helper's
//  speaker (`OpusPacketDecoder`), which is the other end of the same wire.
//
import Foundation

final class LabOpusTalkEncoder: LabTalkEncoder {
    private let lock = NSLock()
    private var blocker = OpusBlocker()
    private let encoder: OpusEncoder?

    init(bitRate: Int = 32_000) { encoder = OpusEncoder(bitRate: bitRate) }

    var isAvailable: Bool { encoder != nil }

    func encode(_ mono48k: [Float], hostStart: Double) -> [Data] {
        guard let encoder else { return [] }
        lock.lock(); defer { lock.unlock() }
        return blocker.push(mono48k, hostSeconds: hostStart).compactMap { encoder.encode($0.block) }
    }

    func reset() { lock.lock(); blocker = OpusBlocker(); lock.unlock() }
}
