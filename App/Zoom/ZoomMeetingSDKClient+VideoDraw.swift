//
//  ZoomMeetingSDKClient+VideoDraw.swift
//  Greenroom
//
//  The drawing check for the view windows' elements (docs/specs/video-subscriptions.md
//  R6.2, R6.3, R8.6): once a second, while an element is not known to draw, a
//  screenshot of OUR OWN window is read where the element sits (8x8 luminance,
//  VideoDrawWatch decides). The first drawing is logged with the time since the
//  element was made or taken back warm, so time-to-video can be measured
//  (scripts/video-first-drawing.py).
//
//  Only our own window is read, and only when screen recording is already
//  allowed (CGPreflightScreenCaptureAccess, which never asks). Without it the
//  fallback is "presumed" (data type Video, quiet for 3 s), logged as such.
//
import AppKit
import Foundation
import ScreenCaptureKit
import ZoomSDK

@MainActor
extension ZoomMeetingSDKClient {

    /// Called by the view windows' tick, once a second.
    func checkViewVideoDrawing() {
        let now = Date()
        var due: [ViewVideoStore.Entry] = []
        for entry in viewVideo.entries.values {
            let view = entry.element.getVideoView()
            guard view.window?.isVisible == true else { continue }
            let isVideo = entry.element.getDataType() == VideoRenderDataType_Video
            if entry.draw.notePresumed(videoDataType: isVideo, refusalPending: entry.watch.refusedUntil != nil, at: now) {
                Self.viewLog("presumed video key=\(entry.key.text) user=\(entry.userID) \(Self.tag(entry.element))"
                    + " after=\(String(format: "%.2f", entry.draw.timeToPresumed ?? 0))s via=dataType reused=\(entry.draw.reused)"
                    + " requests=\(entry.draw.requests) refusals=\(entry.draw.refusals) tier=\(entry.tier.rawValue)p")
            }
            if entry.draw.samplingGaveUp, !entry.loggedNoDrawing {
                entry.loggedNoDrawing = true
                Self.viewLog("no drawing seen key=\(entry.key.text) user=\(entry.userID) \(Self.tag(entry.element))"
                    + " samples=\(entry.draw.taken) dataType=\(entry.element.getDataType().rawValue)"
                    + " since=\(String(format: "%.1f", now.timeIntervalSince(entry.draw.since)))s")
            }
            if isVideo, entry.draw.wantsSample(at: now) { due.append(entry) }
        }
        guard !due.isEmpty, !viewVideo.capturing, CGPreflightScreenCaptureAccess() else { return }
        let groups = Dictionary(grouping: due) { $0.element.getVideoView().window?.windowNumber ?? 0 }
        viewVideo.capturing = true
        Task { @MainActor in
            for (number, entries) in groups where number > 0 {
                await self.sampleViewVideo(windowNumber: number, entries: entries)
            }
            self.viewVideo.capturing = false
        }
    }

    private func sampleViewVideo(windowNumber: Int, entries: [ViewVideoStore.Entry]) async {
        guard let window = entries.first?.element.getVideoView().window else { return }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let scWindow = content.windows.first(where: { $0.windowID == CGWindowID(windowNumber) }) else { return }
            let scale = window.backingScaleFactor
            let config = SCStreamConfiguration()
            config.width = Int(window.frame.width * scale)
            config.height = Int(window.frame.height * scale)
            config.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(
                contentFilter: SCContentFilter(desktopIndependentWindow: scWindow), configuration: config)
            let now = Date()
            let frameHeight = window.frame.height
            for entry in entries {
                let view = entry.element.getVideoView()
                // Released, parked or moved while the screenshot was taken.
                guard viewVideo.entries[entry.key] === entry, view.window === window else { continue }
                let rect = view.convert(view.bounds, to: nil)
                // Window points (y up) to image pixels (y down), inset 10% so no edge is read.
                let inset = rect.insetBy(dx: rect.width * 0.1, dy: rect.height * 0.1)
                let crop = CGRect(x: inset.minX * scale, y: (frameHeight - inset.maxY) * scale,
                                  width: inset.width * scale, height: inset.height * scale)
                guard let pixels = Self.lumas(of: image, in: crop) else { continue }
                if entry.draw.add(pixels, at: now) {
                    let px = Self.backingSize(entry.element)
                    Self.viewLog("first drawing key=\(entry.key.text) user=\(entry.userID) \(Self.tag(entry.element))"
                        + " after=\(String(format: "%.2f", entry.draw.timeToFirstDrawing ?? 0))s via=pixels reused=\(entry.draw.reused)"
                        + " requests=\(entry.draw.requests) refusals=\(entry.draw.refusals) tier=\(entry.tier.rawValue)p"
                        + " viewPx=\(Int(px.width))x\(Int(px.height))")
                }
            }
        } catch {
            if !viewVideo.captureFailedLogged {
                viewVideo.captureFailedLogged = true
                Self.viewLog("drawing check unavailable (\(error.localizedDescription)); presumed only")
            }
        }
    }

    /// The crop drawn into an 8x8 grey bitmap: 64 luminance values.
    static func lumas(of image: CGImage, in crop: CGRect) -> VideoPixels? {
        guard let part = image.cropping(to: crop.integral) else { return nil }
        var bytes = [UInt8](repeating: 0, count: 64)
        let drawn: Bool = bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 8,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            context.interpolationQuality = .medium
            context.draw(part, in: CGRect(x: 0, y: 0, width: 8, height: 8))
            return true
        }
        return drawn ? VideoPixels(lumas: bytes) : nil
    }
}
