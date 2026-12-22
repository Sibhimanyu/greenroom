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
//  If voice processing will not start, talk-back plays without it: an echo is better than silence.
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
    private var micConverter: AVAudioConverter?
    private var tapInstalled = false

    func start(voiceProcessing: Bool, onMic: (([Float], Double) -> Void)?) -> TalkStart {
        if voiceProcessing, open(voiceProcessing: true, onMic: onMic) { return .echoCancelled }
        return open(voiceProcessing: false, onMic: nil) ? .plain : .failed
    }

    private func open(voiceProcessing: Bool, onMic: (([Float], Double) -> Void)?) -> Bool {
        stop()
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        if voiceProcessing {
            do { try engine.inputNode.setVoiceProcessingEnabled(true) } catch { return false }
            // The tester's own sound stays as loud as the system allows.
            engine.inputNode.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        if voiceProcessing, let onMic {
            let input = engine.inputNode
            let inFormat = input.outputFormat(forBus: 0)
            if inFormat.sampleRate > 0, let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: inFormat.sampleRate, channels: 1, interleaved: false),
               let converter = AVAudioConverter(from: mono, to: format) {
                micConverter = converter
                input.installTap(onBus: 0, bufferSize: 1024, format: inFormat) { [weak self] buffer, when in
                    self?.deliverMic(buffer, when: when, onMic: onMic)
                }
                tapInstalled = true
            }
        }
        self.engine = engine
        self.player = player
        do { try engine.start() } catch { stop(); return false }
        player.play()
        return true
    }

    private func deliverMic(_ buffer: AVAudioPCMBuffer, when: AVAudioTime, onMic: ([Float], Double) -> Void) {
        let frames = Int(buffer.frameLength)
        guard let converter = micConverter, frames > 0, let channels = buffer.floatChannelData,
              let mono = AVAudioPCMBuffer(pcmFormat: converter.inputFormat, frameCapacity: buffer.frameLength), let into = mono.floatChannelData,
              let out = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: AVAudioFrameCount(Double(frames) * 48_000 / buffer.format.sampleRate) + 64) else { return }
        let first = TalkRules.firstChannel(channels, frames: frames, interleavedStride: buffer.stride)
        first.withUnsafeBufferPointer { into[0].update(from: $0.baseAddress!, count: frames) }
        mono.frameLength = buffer.frameLength
        var given = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true; status.pointee = .haveData; return mono
        }
        guard error == nil, out.frameLength > 0, let ch = out.floatChannelData else { return }
        let seconds = when.isHostTimeValid ? AVAudioTime.seconds(forHostTime: when.hostTime) : CMClockGetTime(CMClockGetHostTimeClock()).seconds
        onMic(Array(UnsafeBufferPointer(start: ch[0], count: Int(out.frameLength))), seconds)
    }

    func play(opus packet: Data) {
        guard let engine, let player, let decoder else { return }
        let samples = decoder.decode(packet)
        guard !samples.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)), let ch = buffer.floatChannelData else { return }
        // The engine stops itself when the audio route changes (headphones in or out).
        if !engine.isRunning {
            do { try engine.start() } catch { return }
            lock.lock(); queuedFrames = 0; lock.unlock()
        }
        lock.lock()
        let room = TalkRules.accepts(queuedFrames: queuedFrames)
        if room { queuedFrames += samples.count }
        lock.unlock()
        if !room { return }
        samples.withUnsafeBufferPointer { ch[0].update(from: $0.baseAddress!, count: samples.count) }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        let n = samples.count
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            self?.lock.lock(); self?.queuedFrames -= n; self?.lock.unlock()
        }
        if !player.isPlaying { player.play() }
    }

    func stop() {
        if tapInstalled { engine?.inputNode.removeTap(onBus: 0); tapInstalled = false }
        player?.stop()
        engine?.stop()
        engine = nil; player = nil; micConverter = nil
        lock.lock(); queuedFrames = 0; lock.unlock()
    }
}
