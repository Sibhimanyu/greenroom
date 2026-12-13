//
//  CameraFollower.swift
//  Greenroom
//
//  Follow the speaker (docs/specs/studio-recording.md, R36): finds the person in Camera 2's frames and keeps the
//  crop (`FollowFraming`, the pure rules) that frames them. It works on ANY frame handed to
//  `ProgramCompositor.offerCamera2`, whichever source made it.
//
//  Threads. `offer` runs on the camera's capture queue and only decides whether this frame is the next one to
//  look at; the Vision work runs on this object's own serial queue on a copy of the frame shrunk to about 640 px
//  wide, about 9 times a second, and frames that arrive while it is busy are dropped. `crop(now:)` is called from
//  the program's and the previews' drawing queues for every drawn frame and only steps the spring. Never the main
//  thread, never the Stage's render queue. One lock guards the framing state; nothing is held while Vision runs.
//

import CoreImage
import CoreVideo
import Foundation
import Vision

final class CameraFollower {
    /// Detection runs at most this often (seconds between passes).
    static let detectInterval: TimeInterval = 0.11
    /// Width of the copy Vision looks at.
    static let detectWidth = 640

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "greenroom.camera-follow", qos: .userInitiated)
    private var enabled = false
    private var framing: FollowFraming?
    private var busy = false
    private var lastPass: TimeInterval = 0
    /// Queue-confined: the small copy's buffer and the converter.
    private var small: CVPixelBuffer?
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var passes = 0
    private var debugSince: TimeInterval = 0

    /// On or off. Off drops the framing, so the picture is the whole frame again.
    func setEnabled(_ on: Bool) {
        lock.lock(); defer { lock.unlock() }
        guard enabled != on else { return }
        enabled = on
        framing = nil
    }

    /// Forget the framing (Camera 2 closed or changed): the next camera starts on the whole frame.
    func reset() {
        lock.lock(); framing = nil; lock.unlock()
    }

    /// A Camera 2 frame arrived (its capture queue). Cheap: it may start one detection pass.
    func offer(_ buffer: CVPixelBuffer) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        guard enabled, !busy, now - lastPass >= Self.detectInterval else { lock.unlock(); return }
        busy = true; lastPass = now
        lock.unlock()
        queue.async { [self] in
            let found = detect(in: buffer)
            let size = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
            let at = ProcessInfo.processInfo.systemUptime
            lock.lock()
            busy = false
            if enabled, let found {
                if framing == nil || framing!.sourceWidth != Double(size.width) || framing!.sourceHeight != Double(size.height) {
                    framing = FollowFraming(sourceSize: size)
                    _ = framing!.advance(to: at)
                }
                framing!.ingest(found, at: at)
                passes += 1
            }
            #if DEBUG
            logDebug(now: at)
            #endif
            lock.unlock()
        }
    }

    /// The crop to draw now, normalized with a top-left origin; nil while off or before the first frame (the whole
    /// frame). Steps the spring to `now`, so call it with the real clock for every drawn frame.
    func crop(now: TimeInterval) -> CGRect? {
        lock.lock(); defer { lock.unlock() }
        guard enabled, framing != nil else { return nil }
        return framing!.advance(to: now)
    }

    // MARK: Vision (queue only)

    /// People in `buffer` as detections, nil when the pass could not run.
    private func detect(in buffer: CVPixelBuffer) -> [FollowFraming.Detection]? {
        guard let small = shrunk(buffer) else { return nil }
        let handler = VNImageRequestHandler(cvPixelBuffer: small, options: [:])
        let humans = VNDetectHumanRectanglesRequest()
        humans.upperBodyOnly = false
        do { try handler.perform([humans]) } catch { return nil }
        let bodies = (humans.results ?? []).map { FollowFraming.Detection.fromVision($0.boundingBox, confidence: $0.confidence) }
        if !bodies.isEmpty { return bodies }
        // No body found: a face stands in for one.
        let faces = VNDetectFaceRectanglesRequest()
        do { try handler.perform([faces]) } catch { return [] }
        return (faces.results ?? []).map {
            FollowFraming.Detection.fromVision($0.boundingBox, confidence: $0.confidence).bodyFromFace()
        }
    }

    /// `buffer` scaled to `detectWidth` pixels wide, in a buffer that is reused while the size stays the same.
    private func shrunk(_ buffer: CVPixelBuffer) -> CVPixelBuffer? {
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        guard w > 0, h > 0 else { return nil }
        let outW = min(Self.detectWidth, w), outH = max(1, Int((Double(h) * Double(outW) / Double(w)).rounded()))
        if small == nil || CVPixelBufferGetWidth(small!) != outW || CVPixelBufferGetHeight(small!) != outH {
            var made: CVPixelBuffer?
            CVPixelBufferCreate(nil, outW, outH, kCVPixelFormatType_32BGRA, nil, &made)
            small = made
        }
        guard let small else { return nil }
        let scale = Double(outW) / Double(w)
        let image = CIImage(cvPixelBuffer: buffer).transformed(by: CGAffineTransform(scaleX: scale, y: Double(outH) / Double(h)))
        context.render(image, to: small)
        return small
    }

    #if DEBUG
    /// R36.6: one line every 5 seconds. Under `lock`.
    private func logDebug(now: TimeInterval) {
        if debugSince == 0 { debugSince = now; return }
        let span = now - debugSince
        guard span >= 5 else { return }
        let rate = Double(passes) / span
        let line = framing.map { "Follow: subject=\($0.subjectCount) \($0.debugDescription) detections/s=\(String(format: "%.1f", rate))" }
            ?? "Follow: no framing yet detections/s=\(String(format: "%.1f", rate))"
        passes = 0; debugSince = now
        DispatchQueue.main.async { CoordinatorController.sessionLog(line) }
    }
    #endif
}
