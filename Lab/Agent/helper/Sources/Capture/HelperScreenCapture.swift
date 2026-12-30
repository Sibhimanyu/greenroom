//
//  HelperScreenCapture.swift
//
//  The whole display through ScreenCaptureKit, BGRA, complete frames only, with every window of the helper left out of
//  the picture (the overlay, and a permission card that comes up during a test) so marks never feed back into the stream.
//  On This Mac Greenroom Lab is left out too, and nothing is captured until it can be.
//
//  Origin: a trimmed copy of `StageScreenSource` (App/Stage/StageScreenSource.swift), the `.display` target, which
//  cannot be compiled in: it logs through `CoordinatorController` and leans on Stage's share-window rules. What is
//  kept: one display, `showsCursor`, complete frames only (SCFrameStatus.complete), a small queue, the permission
//  words, the "stopped under us" callback. What is dropped: app and window targets, slide-show following, sound.
//  The Lab host's `LabScreenCapture` (Lab/App/LabMacCapture.swift) is the same trim.
//
//  Needs Screen Recording permission for this app; a missing permission is reported as `.denied`, never prompted
//  from here (the person grants it once in System Settings).
//
import AppKit
import CoreMedia
import Foundation
import ScreenCaptureKit

final class HelperScreenCapture: NSObject, PictureSource, SCStreamOutput, SCStreamDelegate, InterruptibleSource {
    static let permissionMessage = "Screen Recording is off for Greenroom Lab Helper. Allow it in System Settings \u{2192} Privacy & Security \u{2192} Screen & System Audio Recording."

    private let excludingWindow: () -> UInt32?
    var onInterrupt: ((CaptureInterruption, String) -> Void)?
    private var stream: SCStream?
    private let queue = DispatchQueue(label: "greenroom.lab.helper.screen", qos: .userInteractive)
    private let lock = NSLock()
    private var wanted = false
    private var onFrame: ((CVPixelBuffer, Double) -> Void)?
    private var onState: ((HelperCaptureStatus, String?) -> Void)?

    private let displayID: UInt32?

    /// Greenroom Lab on This Mac.
    private let leftOut: Int32?

    init(displayID: UInt32? = nil, leftOut: Int32? = nil, excludingWindow: @escaping () -> UInt32?) {
        self.displayID = displayID; self.leftOut = leftOut; self.excludingWindow = excludingWindow
    }

    func start(maxDimension: Int?, fps: Int, onFrame: @escaping (CVPixelBuffer, Double) -> Void, onState: @escaping (HelperCaptureStatus, String?) -> Void) {
        lock.lock(); wanted = true; self.onFrame = onFrame; self.onState = onState; lock.unlock()
        guard CGPreflightScreenCaptureAccess() else { onState(.denied, Self.permissionMessage); return }
        Task { await run(maxDimension: maxDimension, fps: fps) }
    }

    private func run(maxDimension: Int?, fps: Int) async {
        let content: SCShareableContent
        do { content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) }
        catch { Self.reportStartError(error, what: "screen", to: onState); return }
        guard let display = content.displays.first(where: { $0.displayID == (displayID ?? CGMainDisplayID()) }) ?? content.displays.first else {
            onState?(.unavailable, "No screen was found to capture."); return
        }
        let filter: SCContentFilter
        if let leftOut {
            guard let apps = await HelperLeaveOut.applications(leftOut: leftOut, andOwn: true) else { waitForLab(); return }
            filter = SCContentFilter(display: display, excludingApplications: apps, exceptingWindows: [])
        } else {
            filter = await ownWindowsLeftOut(display: display, content: content)
        }
        let configuration = SCStreamConfiguration()
        let scale = max(1, CGFloat(filter.pointPixelScale))
        let size = VideoSizeRules.fit(width: Int(filter.contentRect.width * scale), height: Int(filter.contentRect.height * scale), maxDimension: maxDimension)
        configuration.width = size.width
        configuration.height = size.height
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.showsCursor = true
        configuration.queueDepth = 4
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        do {
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            try await stream.startCapture()
        } catch {
            Self.reportStartError(error, what: "screen", to: onState)
            return
        }
        lock.lock()
        let stillWanted = wanted
        if stillWanted { self.stream = stream }
        lock.unlock()
        if stillWanted { onState?(.running, "Display \(display.displayID), \(size.width)\u{00D7}\(size.height)") }
        else { try? await stream.stopCapture() }
    }

    /// Said as a failure, so the controller tries again with a new source until Lab is listed.
    private func waitForLab() {
        lock.lock(); let was = wanted; lock.unlock()
        guard was else { return }
        if let onInterrupt { onInterrupt(.failed, ThisMacRules.pictureWaiting) } else { onState?(.unavailable, ThisMacRules.pictureWaiting) }
    }

    private func ownWindowsLeftOut(display: SCDisplay, content: SCShareableContent) async -> SCContentFilter {
        // The overlay panel was shown just before this; ScreenCaptureKit can need a moment to list it.
        var excluded: [SCWindow] = []
        var shareable = content
        for attempt in 0..<8 {
            if let id = excludingWindow(), id != 0 {
                excluded = shareable.windows.filter { $0.windowID == CGWindowID(id) }
                if !excluded.isEmpty { break }
            } else { break }
            try? await Task.sleep(nanoseconds: 120_000_000)
            if attempt < 7, let again = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) { shareable = again }
        }
        // Leave out the whole helper, not only the overlay: a permission card that comes up during a test is a window of
        // its own and must not be in the recording either. Falls back to the overlay's window if macOS does not list us.
        let all = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let ourselves = all?.applications.filter { $0.processID == getpid() } ?? []
        return ourselves.isEmpty
            ? SCContentFilter(display: display, excludingWindows: excluded)
            : SCContentFilter(display: display, excludingApplications: ourselves, exceptingWindows: [])
    }

    func stop() {
        lock.lock(); wanted = false; let s = stream; stream = nil; onFrame = nil; lock.unlock()
        if let s { Task { try? await s.stopCapture() } }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
              let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lock.lock(); let handler = onFrame; lock.unlock()
        handler?(buffer, CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        lock.lock(); let was = wanted; lock.unlock()
        guard was else { return }
        let why = "The screen capture stopped: \(error.localizedDescription)"
        if let onInterrupt { onInterrupt(Self.kind(of: error), why) } else { onState?(.unavailable, why) }
    }

    /// Only a refused permission is `.denied`; anything else is worth another try.
    static func reportStartError(_ error: Error, what: String, to onState: ((HelperCaptureStatus, String?) -> Void)?) {
        let e = error as NSError
        let refused = e.domain == SCStreamErrorDomain && e.code == SCStreamError.Code.userDeclined.rawValue
        if refused || !CGPreflightScreenCaptureAccess() { onState?(.denied, permissionMessage) }
        else { onState?(.unavailable, "The \(what) could not be captured: \(error.localizedDescription)") }
    }

    /// The menu bar's "Stop Sharing" arrives as `userStopped`.
    static func kind(of error: Error) -> CaptureInterruption {
        let e = error as NSError
        return e.domain == SCStreamErrorDomain && e.code == SCStreamError.Code.userStopped.rawValue ? .userStopped : .failed
    }
}
