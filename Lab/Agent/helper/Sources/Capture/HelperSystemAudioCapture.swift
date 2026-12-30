//
//  HelperSystemAudioCapture.swift
//
//  Everything this Mac plays, through ScreenCaptureKit (settings in `HelperSoundRules`), apart from what this
//  process plays itself (and, on This Mac, what Greenroom Lab plays). Its own SCStream, so choosing another display or restarting the picture never cuts the
//  sound. Needs the Screen Recording permission the picture needs; a missing one is reported, never prompted.
//
//  Needs a window server and the permission: untested by the build.
//
import CoreMedia
import Foundation
import ScreenCaptureKit

final class HelperSystemAudioCapture: NSObject, SystemAudioSource, SCStreamOutput, SCStreamDelegate, InterruptibleSource {
    var onInterrupt: ((CaptureInterruption, String) -> Void)?
    private var stream: SCStream?
    private let queue = DispatchQueue(label: "greenroom.lab.helper.sound", qos: .userInteractive)
    private let lock = NSLock()
    private var wanted = false
    private var onSamples: (([Float], Double) -> Void)?
    private var onState: ((HelperCaptureStatus, String?) -> Void)?
    private let leftOut: Int32?

    init(leftOut: Int32? = nil) { self.leftOut = leftOut }

    func start(onSamples: @escaping ([Float], Double) -> Void, onState: @escaping (HelperCaptureStatus, String?) -> Void) {
        lock.lock(); wanted = true; self.onSamples = onSamples; self.onState = onState; lock.unlock()
        guard CGPreflightScreenCaptureAccess() else { onState(.denied, HelperScreenCapture.permissionMessage); return }
        Task { await run() }
    }

    private func run() async {
        let content: SCShareableContent
        do { content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) }
        catch { HelperScreenCapture.reportStartError(error, what: "sound", to: onState); return }
        guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first else {
            onState?(.unavailable, "No screen was found, so the sound cannot be captured."); return
        }
        var filter = SCContentFilter(display: display, excludingWindows: [])
        if let leftOut {
            guard let apps = await HelperLeaveOut.applications(leftOut: leftOut, andOwn: false) else {
                lock.lock(); let was = wanted; lock.unlock()
                if was { onInterrupt?(.failed, ThisMacRules.soundWaiting) }
                return
            }
            filter = SCContentFilter(display: display, excludingApplications: apps, exceptingWindows: [])
        }
        let stream = SCStream(filter: filter, configuration: HelperSoundRules.configuration(), delegate: self)
        do {
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)     // taken and dropped
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
            try await stream.startCapture()
        } catch {
            HelperScreenCapture.reportStartError(error, what: "sound", to: onState)
            return
        }
        lock.lock()
        let stillWanted = wanted
        if stillWanted { self.stream = stream }
        lock.unlock()
        if stillWanted { onState?(.running, "System audio") }
        else { try? await stream.stopCapture() }
    }

    func stop() {
        lock.lock(); wanted = false; let s = stream; stream = nil; onSamples = nil; lock.unlock()
        if let s { Task { try? await s.stopCapture() } }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid else { return }
        lock.lock(); let handler = onSamples; lock.unlock()
        guard let handler else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        try? sampleBuffer.withAudioBufferList { list, _ in
            // Planar Float32: one buffer per channel.
            let planes = list.map { buffer -> [Float] in
                guard let data = buffer.mData else { return [] }
                return Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: Int(buffer.mDataByteSize) / MemoryLayout<Float>.size))
            }
            handler(HelperSoundRules.interleaved(planes), time)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        lock.lock(); let was = wanted; lock.unlock()
        guard was else { return }
        let why = "The sound capture stopped: \(error.localizedDescription)"
        if let onInterrupt { onInterrupt(HelperScreenCapture.kind(of: error), why) } else { onState?(.unavailable, why) }
    }
}
