//
//  HelperSpeaker.swift
//
//  Talk-back: the control room's voice, played on the tester's device. Opus packets (one per WifiCamWire kind-4
//  message, 20 ms, 48 kHz mono) are decoded with Greenroom's `OpusPacketDecoder` (App/WifiCam/WifiMicIngest.swift,
//  compiled in place) and scheduled on an AVAudioPlayerNode.
//
//  Echo: with no headset on the output, the microphone would hear the loudspeaker and send the control room its own
//  voice back. Voice processing (VoiceProcessingIO: acoustic echo cancellation, noise suppression) is switched on the
//  engine's input node (`setVoiceProcessingEnabled`), which also covers its output. Only audio that comes through
//  that input is echo-cancelled, so while talk-back runs with voice processing the engine's input tap supplies the
//  microphone (`onMic`) and the helper stops using `MicrophoneTap` for the duration.
//
//  Needs audio hardware and the microphone permission: untested by the build.
//
import AVFoundation
import Foundation

final class HelperSpeaker: TalkPlaying {
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private let decoder = OpusPacketDecoder(channels: 1)
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!
    private let lock = NSLock()
    private var queuedFrames = 0
    /// Longer than this queued and the oldest-not-yet-played voice is skipped (a stall would otherwise delay it for good).
    private let maxQueuedSeconds = 0.4
    private var micConverter: AVAudioConverter?
    private var tapInstalled = false

    func start(voiceProcessing: Bool, onMic: (([Float], Double) -> Void)?) -> Bool {
        stop()
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        if voiceProcessing {
            do { try engine.inputNode.setVoiceProcessingEnabled(true) } catch { return false }
        }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        if voiceProcessing, let onMic {
            let input = engine.inputNode
            let inFormat = input.outputFormat(forBus: 0)
            if inFormat.sampleRate > 0, let converter = AVAudioConverter(from: inFormat, to: AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!) {
                micConverter = converter
                input.installTap(onBus: 0, bufferSize: 1024, format: inFormat) { [weak self] buffer, when in
                    self?.deliverMic(buffer, when: when, onMic: onMic)
                }
                tapInstalled = true
            }
        }
        do { try engine.start() } catch { return false }
        player.play()
        self.engine = engine
        self.player = player
        return true
    }

    private func deliverMic(_ buffer: AVAudioPCMBuffer, when: AVAudioTime, onMic: ([Float], Double) -> Void) {
        guard let converter = micConverter,
              let out = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * 48_000 / buffer.format.sampleRate) + 64) else { return }
        var given = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true; status.pointee = .haveData; return buffer
        }
        guard error == nil, out.frameLength > 0, let ch = out.floatChannelData else { return }
        let seconds = when.isHostTimeValid ? AVAudioTime.seconds(forHostTime: when.hostTime) : CMClockGetTime(CMClockGetHostTimeClock()).seconds
        onMic(Array(UnsafeBufferPointer(start: ch[0], count: Int(out.frameLength))), seconds)
    }

    func play(opus packet: Data) {
        guard let player, let decoder else { return }
        let samples = decoder.decode(packet)
        guard !samples.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)), let ch = buffer.floatChannelData else { return }
        lock.lock()
        let tooMuch = Double(queuedFrames) / 48_000 > maxQueuedSeconds
        if !tooMuch { queuedFrames += samples.count }
        lock.unlock()
        if tooMuch { return }
        samples.withUnsafeBufferPointer { ch[0].update(from: $0.baseAddress!, count: samples.count) }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        let n = samples.count
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            self?.lock.lock(); self?.queuedFrames -= n; self?.lock.unlock()
        }
    }

    func stop() {
        if tapInstalled { engine?.inputNode.removeTap(onBus: 0); tapInstalled = false }
        player?.stop()
        engine?.stop()
        engine = nil; player = nil; micConverter = nil
        lock.lock(); queuedFrames = 0; lock.unlock()
    }
}
