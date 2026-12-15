//
//  ZoomShareAudioSource.swift
//  Greenroom
//
//  The owner's shared computer sound, into the meeting (docs/specs/meeting-audio.md R11.3).
//  Passed to `setExternalShareSource(_:shareAudioSource:)` with the share channel; Zoom calls
//  `onStartSendAudio` with a sender when it wants sound and `onStopSendAudio` when it does not.
//  `send` takes interleaved stereo Float32 at 48 kHz from any thread, makes 16-bit PCM of it
//  (`OwnSharedSoundRules.int16Bytes`) and hands it to Zoom; with no sender it does nothing.
//  Zoom types stay in this file.
//
import Foundation
import ZoomSDK

final class ZoomShareAudioSource: NSObject, ZoomSDKShareAudioSourceDelegate {
    private let lock = NSLock()
    private var slot = ShareAudioSenderSlot<ZoomSDKShareAudioSender>()
    private var failures = 0

    private static func note(_ message: String) { ZoomShareSender.log("Shared sound: \(message)") }

    /// A share channel is starting: Zoom may now offer a sender (R105.4).
    func arm() {
        lock.lock(); slot.arm(); failures = 0; lock.unlock()
    }

    /// The share channel ended: the sender is let go, and one Zoom offers late is refused (R105.4).
    func disarm() {
        lock.lock(); slot.disarm(); failures = 0; lock.unlock()
    }

    var isSending: Bool { lock.lock(); defer { lock.unlock() }; return slot.sender != nil }

    func send(_ stereo: [Float]) {
        lock.lock(); let current = slot.sender; lock.unlock()
        guard let current else { return }
        var data = OwnSharedSoundRules.int16Bytes(stereo)
        guard !data.isEmpty else { return }
        let length = UInt32(data.count)
        let result = data.withUnsafeMutableBytes { raw -> ZoomSDKError in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: CChar.self) else { return ZoomSDKError_InvalidParameter }
            return current.sendShareAudio(base, dataLength: length, sampleRate: 48_000, audioChannel: ZoomSDKAudioChannel_Stereo)
        }
        guard result != ZoomSDKError_Success else { return }
        lock.lock(); failures += 1; let first = failures == 1; lock.unlock()
        if first { Self.note("Zoom refused a block of the shared sound (\(ZoomMeetingSDKClient.errorName(result))); the share carries on, and may be silent.") }
    }

    // MARK: ZoomSDKShareAudioSourceDelegate

    func onStartSendAudio(_ shareAudioSender: ZoomSDKShareAudioSender?) {
        lock.lock(); let kept = slot.offer(shareAudioSender); if kept { failures = 0 }; lock.unlock()
        Self.note(kept ? "Zoom asked for the share's sound." : "Zoom asked for the share's sound; no share channel is waiting for it, so it is ignored.")
    }

    func onStopSendAudio() {
        lock.lock(); slot.withdraw(); lock.unlock()
        Self.note("Zoom stopped asking for the share's sound.")
    }
}
