//
//  GuestAudioDevice.swift
//  Greenroom Rooms
//
//  One direct guest's "sound card": nothing real is opened. What WebRTC plays is that guest alone (their file, their
//  meter); what it records is the mix made for them (never their own voice). One factory has one device, so each guest
//  has a factory (step 20 L). The blocks are 10 ms of 48 kHz mono.
//
import AudioToolbox
import Foundation
import WebRTC

final class GuestAudioDevice: NSObject, RTCAudioDevice {
    /// What this guest is to hear, asked every 10 ms on the device's thread.
    var toGuest: () -> [Int16] = { [] }
    /// What this guest said, on the device's thread.
    var fromGuest: ([Int16]) -> Void = { _ in }

    private let lock = NSLock()
    private var delegate: RTCAudioDeviceDelegate?
    private var playing = false, recording = false, playoutReady = false, recordingReady = false
    private var thread: Thread?

    var deviceInputSampleRate: Double { 48_000 }
    var inputIOBufferDuration: TimeInterval { 0.01 }
    var inputNumberOfChannels: Int { 1 }
    var inputLatency: TimeInterval { 0 }
    var deviceOutputSampleRate: Double { 48_000 }
    var outputIOBufferDuration: TimeInterval { 0.01 }
    var outputNumberOfChannels: Int { 1 }
    var outputLatency: TimeInterval { 0 }

    var isInitialized: Bool { lock.withLock { delegate != nil } }
    func initialize(with delegate: RTCAudioDeviceDelegate) -> Bool { lock.withLock { self.delegate = delegate }; return true }
    func terminateDevice() -> Bool { lock.withLock { playing = false; recording = false; delegate = nil; thread = nil }; return true }
    var isPlayoutInitialized: Bool { lock.withLock { playoutReady } }
    func initializePlayout() -> Bool { lock.withLock { playoutReady = true }; return true }
    var isPlaying: Bool { lock.withLock { playing } }
    func startPlayout() -> Bool { lock.withLock { playing = true }; run(); return true }
    func stopPlayout() -> Bool { lock.withLock { playing = false }; return true }
    var isRecordingInitialized: Bool { lock.withLock { recordingReady } }
    func initializeRecording() -> Bool { lock.withLock { recordingReady = true }; return true }
    var isRecording: Bool { lock.withLock { recording } }
    func startRecording() -> Bool { lock.withLock { recording = true }; run(); return true }
    func stopRecording() -> Bool { lock.withLock { recording = false }; return true }

    /// One thread for both directions, as WebRTC wants.
    private func run() {
        lock.lock(); defer { lock.unlock() }
        guard thread == nil else { return }
        let made = Thread { [weak self] in
            var sample = 0.0
            var next = ProcessInfo.processInfo.systemUptime
            while let self, self.lock.withLock({ self.thread === Thread.current }) {
                self.tick(sample)
                sample += Double(GuestLinkRules.blockSamples)
                next = GuestLinkRules.nextBeat(after: next, now: ProcessInfo.processInfo.systemUptime)
                Thread.sleep(forTimeInterval: max(0, next - ProcessInfo.processInfo.systemUptime))
            }
        }
        made.name = "greenroom.guest.audio"
        made.qualityOfService = .userInteractive
        thread = made
        made.start()
    }

    private func tick(_ sample: Double) {
        lock.lock(); let delegate = self.delegate, playing = self.playing, recording = self.recording; lock.unlock()
        guard let delegate else { return }
        let count = GuestLinkRules.blockSamples
        var flags = AudioUnitRenderActionFlags()
        var stamp = AudioTimeStamp()
        stamp.mSampleTime = sample
        stamp.mFlags = .sampleTimeValid
        func withList(_ data: inout [Int16], _ body: (inout AudioBufferList) -> Void) {
            data.withUnsafeMutableBytes { raw in
                var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                    mNumberChannels: 1, mDataByteSize: UInt32(raw.count), mData: raw.baseAddress))
                body(&list)
            }
        }
        if recording {
            var data = toGuest()
            if data.count != count { data = GuestLinkRules.mix([data]) }
            withList(&data) { _ = delegate.deliverRecordedData(&flags, &stamp, 1, UInt32(count), &$0, nil, nil) }
        }
        if playing {
            var data = [Int16](repeating: 0, count: count)
            withList(&data) { _ = delegate.getPlayoutData(&flags, &stamp, 0, UInt32(count), &$0) }
            fromGuest(data)
        }
    }
}
