//
//  RoomLiveHearing.swift
//  Greenroom Rooms
//
//  The live page\u{2019}s ears: the Mac\u{2019}s microphone into Apple\u{2019}s on-device `SpeechAnalyzer` (`Transcriber`), with words as
//  they are still being heard and how loud the voice is. Sound never leaves the Mac and nothing of it is kept. It has
//  its own tap, so an open room\u{2019}s microphone and recording are untouched. Never built or started by a test. Given a
//  sound file it hears that in place of the microphone, at the file\u{2019}s own pace, with everything after unchanged: how
//  speech is measured without a microphone (`.build/tmp/voice/`).
//

import AVFoundation
import Foundation
import Speech

@available(macOS 26.0, *)
@MainActor final class RoomLiveHearing: RoomHearingSource {
    /// What people say on this page, so it is not heard as something else.
    private static let words = ["screen share", "shared screen", "audience screen", "cutout", "recording layout", "recording",
                                "chat", "questions", "participants", "private display", "presenter’s laptop"]
    private let assets = ModelAssets()
    private var transcriber: Transcriber?
    private var engine: AVAudioEngine?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var events: AsyncStream<RoomHearingEvent>.Continuation?
    private var reader: Task<Void, Never>?
    /// Counts `stop`s, so that a microphone still opening when one comes is shut again.
    private var stops = 0

    /// Heard in place of the microphone.
    private let file: URL?
    private var feeding: Task<Void, Never>?
    /// When the file\u{2019}s first sound went in.
    private(set) var began: ContinuousClock.Instant?

    init(file: URL? = nil) { self.file = file }

    private struct Running: @unchecked Sendable { let engine: AVAudioEngine }

    var refused: Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        return status == .denied || status == .restricted
    }

    func availability() async -> RoomHearingAvailability {
        await assets.refresh(preferredLocale: "")
        switch assets.status {
        case .installed: return .ready
        case .notDownloaded, .failed: return .download
        case .downloading(let done): return .downloading(done)
        case .unsupported, .unknown: return .none
        }
    }

    func download(progress: @escaping (RoomHearingAvailability) -> Void) async {
        let watch = assets.$status.sink { if case .downloading(let done) = $0 { progress(.downloading(done)) } }
        await assets.download(preferredLocale: "")
        watch.cancel()
    }

    func start() async -> AsyncStream<RoomHearingEvent>? {
        stop()
        let mine = stops
        if file == nil { guard await AVCaptureDevice.requestAccess(for: .audio) else { return nil } }
        let locale = assets.resolvedLocale
        let module = Transcriber.makeTranscriber(locale: locale, fast: true)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else { return nil }
        let (stream, events) = AsyncStream<RoomHearingEvent>.makeStream()
        let (buffers, input) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(64))
        if let file {
            guard let feed = feed(file, format: format, events: events, input: input) else { return nil }
            feeding = feed
        } else {
            // Opening the microphone can take a tenth of a second and more: not on the thread that draws.
            let opened = await Task.detached(priority: .userInitiated) {
                Self.open(format: format, events: events, input: input)
            }.value
            guard let engine = opened?.engine else { return nil }
            guard mine == stops, !Task.isCancelled else {
                engine.inputNode.removeTap(onBus: 0)
                engine.stop()
                return nil
            }
            self.engine = engine
        }
        self.input = input
        self.events = events
        let transcriber = Transcriber()
        self.transcriber = transcriber
        let heard = transcriber.start(input: .buffers(buffers), locale: locale, words: Self.words, fast: true)
        reader = Task {
            for await event in heard {
                switch event {
                case .volatile(let words): events.yield(.partial(words))
                case .final(let words): events.yield(.final(words))
                case .failed(let why): events.yield(.failed(why))
                case .speech, .finished: break
                }
            }
        }
        return stream
    }

    private nonisolated static func open(format: AVAudioFormat, events: AsyncStream<RoomHearingEvent>.Continuation,
                                         input: AsyncStream<AnalyzerInput>.Continuation) -> Running? {
        let engine = AVAudioEngine()
        let node = engine.inputNode
        let source = node.inputFormat(forBus: 0)
        guard source.sampleRate > 0, source.channelCount > 0, let converter = AVAudioConverter(from: source, to: format) else { return nil }
        tap(node, source: source, converter: converter, format: format, events: events, input: input)
        do { try engine.start() } catch {
            node.removeTap(onBus: 0)
            return nil
        }
        return Running(engine: engine)
    }

    /// Outside the main actor: the tap is called on the audio thread.
    private nonisolated static func tap(_ node: AVAudioInputNode, source: AVAudioFormat, converter: AVAudioConverter,
                                        format: AVAudioFormat, events: AsyncStream<RoomHearingEvent>.Continuation,
                                        input: AsyncStream<AnalyzerInput>.Continuation) {
        node.installTap(onBus: 0, bufferSize: 2048, format: source) { buffer, _ in
            pass(buffer, converter: converter, format: format, events: events, input: input)
        }
    }

    /// One piece of sound on its way to the recogniser, the microphone\u{2019}s or a file\u{2019}s.
    private nonisolated static func pass(_ buffer: AVAudioPCMBuffer, converter: AVAudioConverter, format: AVAudioFormat,
                                         events: AsyncStream<RoomHearingEvent>.Continuation,
                                         input: AsyncStream<AnalyzerInput>.Continuation) {
        if let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 {
            var sum: Float = 0
            for i in 0..<Int(buffer.frameLength) { sum += samples[i] * samples[i] }
            events.yield(.level(min(1, Double((sum / Float(buffer.frameLength)).squareRoot()) * 8)))
        }
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 16
        guard let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        var given = false
        var error: NSError?
        converter.convert(to: converted, error: &error) { _, status in
            status.pointee = given ? .noDataNow : .haveData
            if given { return nil }
            given = true
            return buffer
        }
        if error == nil && converted.frameLength > 0 { input.yield(AnalyzerInput(buffer: converted)) }
    }

    /// The file\u{2019}s sound, 2048 samples at a time as a microphone gives it, then quiet until stopped.
    private func feed(_ url: URL, format: AVAudioFormat, events: AsyncStream<RoomHearingEvent>.Continuation,
                      input: AsyncStream<AnalyzerInput>.Continuation) -> Task<Void, Never>? {
        guard let sound = try? AVAudioFile(forReading: url),
              let converter = AVAudioConverter(from: sound.processingFormat, to: format) else { return nil }
        let start = ContinuousClock.now
        began = start
        return Task.detached(priority: .userInitiated) {
            let rate = sound.processingFormat.sampleRate
            var given = 0.0
            while !Task.isCancelled {
                guard let buffer = AVAudioPCMBuffer(pcmFormat: sound.processingFormat, frameCapacity: 2048) else { return }
                if sound.framePosition < sound.length { try? sound.read(into: buffer, frameCount: 2048) }
                if buffer.frameLength == 0 {
                    buffer.frameLength = 2048
                    buffer.floatChannelData?[0].update(repeating: 0, count: 2048)
                }
                // A microphone hands a piece over once it has all of it.
                given += Double(buffer.frameLength) / rate
                try? await Task.sleep(until: start + .seconds(given), clock: .continuous)
                Self.pass(buffer, converter: converter, format: format, events: events, input: input)
            }
        }
    }

    func stop() {
        stops += 1
        feeding?.cancel()
        feeding = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        input?.finish()
        input = nil
        events?.finish()
        events = nil
        reader?.cancel()
        reader = nil
        if let transcriber { Task { await transcriber.stop() } }
        transcriber = nil
    }
}
