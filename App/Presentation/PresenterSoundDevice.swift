//
//  PresenterSoundDevice.swift
//  Greenroom Rooms
//
//  The "sound card" of one presenter\u{2019}s connection (as `GuestAudioDevice` is for a guest): nothing real is opened and
//  nothing is recorded. What WebRTC would play is that laptop\u{2019}s computer sound, pulled 10 ms at a time, stereo at
//  48 kHz. It is pulled, and so decoded, only while wanted (the laptop is on air and sending). The pulling thread
//  allocates nothing: blocks go into a ring, and another queue reads them out.
//
import CoreMedia
import Foundation
import WebRTC

final class PresenterSoundDevice: NSObject, RTCAudioDevice {
    private static let frames = PresenterSoundRing.frames

    private let lock = NSLock()
    private var delegate: RTCAudioDeviceDelegate?
    private var playing = false, playoutReady = false, wanted = false
    private var thread: Thread?

    private let ring = PresenterSoundRing()
    private let block = UnsafeMutablePointer<Int16>.allocate(capacity: frames * 2)
    private let ready = DispatchSource.makeUserDataAddSource(queue: DispatchQueue(label: "greenroom.presenter.sound", qos: .userInteractive))

    /// Interleaved stereo Float at 48 kHz and its host-clock seconds, on this device\u{2019}s reading queue.
    init(onBlock: @escaping ([Float], Double) -> Void) {
        super.init()
        block.initialize(repeating: 0, count: Self.frames * 2)
        ready.setEventHandler { [weak self] in
            while let self, let next = self.ring.take() { onBlock(next.samples, next.time) }
        }
        ready.resume()
    }

    deinit {
        ready.cancel()
        block.deallocate()
    }

    /// Pull (and decode) or leave be. Any thread.
    func want(_ on: Bool) {
        lock.lock(); wanted = on; lock.unlock()
        run()
    }

    var deviceInputSampleRate: Double { 48_000 }
    var inputIOBufferDuration: TimeInterval { 0.01 }
    var inputNumberOfChannels: Int { 1 }
    var inputLatency: TimeInterval { 0 }
    var deviceOutputSampleRate: Double { 48_000 }
    var outputIOBufferDuration: TimeInterval { 0.01 }
    var outputNumberOfChannels: Int { 2 }
    var outputLatency: TimeInterval { 0 }

    var isInitialized: Bool { lock.withLock { delegate != nil } }
    func initialize(with delegate: RTCAudioDeviceDelegate) -> Bool { lock.withLock { self.delegate = delegate }; return true }
    func terminateDevice() -> Bool { lock.withLock { playing = false; delegate = nil; thread = nil }; return true }
    var isPlayoutInitialized: Bool { lock.withLock { playoutReady } }
    func initializePlayout() -> Bool { lock.withLock { playoutReady = true }; return true }
    var isPlaying: Bool { lock.withLock { playing } }
    func startPlayout() -> Bool { lock.withLock { playing = true }; run(); return true }
    func stopPlayout() -> Bool { lock.withLock { playing = false }; return true }
    var isRecordingInitialized: Bool { false }
    func initializeRecording() -> Bool { true }
    var isRecording: Bool { false }
    func startRecording() -> Bool { true }
    func stopRecording() -> Bool { true }

    /// The thread lives only while there is something to pull.
    private func run() {
        lock.lock(); defer { lock.unlock() }
        guard wanted, playing, delegate != nil else { thread = nil; return }
        guard thread == nil else { return }
        let made = Thread { [weak self] in
            var sample = 0.0
            var next = ProcessInfo.processInfo.systemUptime
            while let self, self.lock.withLock({ self.thread === Thread.current && self.wanted && self.playing }) {
                self.tick(sample)
                sample += Double(Self.frames)
                next = GuestLinkRules.nextBeat(after: next, now: ProcessInfo.processInfo.systemUptime)
                Thread.sleep(forTimeInterval: max(0, next - ProcessInfo.processInfo.systemUptime))
            }
        }
        made.name = "greenroom.presenter.audio"
        made.qualityOfService = .userInteractive
        thread = made
        made.start()
    }

    private func tick(_ sample: Double) {
        lock.lock(); let delegate = self.delegate; lock.unlock()
        guard let delegate else { return }
        var flags = AudioUnitRenderActionFlags()
        var stamp = AudioTimeStamp()
        stamp.mSampleTime = sample
        stamp.mFlags = .sampleTimeValid
        let bytes = Self.frames * 2 * MemoryLayout<Int16>.size
        memset(block, 0, bytes)
        var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(bytes), mData: UnsafeMutableRawPointer(block)))
        _ = delegate.getPlayoutData(&flags, &stamp, 0, UInt32(Self.frames), &list)
        let time = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        ring.write(block, now: time)
        ready.add(data: 1)
    }
}
