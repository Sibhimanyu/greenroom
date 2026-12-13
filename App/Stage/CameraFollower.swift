//
//  CameraFollower.swift
//  Greenroom
//
//  Follow me on stage (docs/specs/studio-recording.md, R59): finds the person in ONE camera's frames and keeps the
//  crop (`FollowFraming`, the pure rules) that frames them. `FollowMeHub` owns one per followed camera and applies
//  the crop wherever the camera picture is drawn (Zoom's picture, every scene's My camera box, Me).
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
    private var cost = FollowMeRules.Cost()
    private var released = false
    /// What it says about itself (cost line); set once by the hub, any thread.
    var label = "camera"
    var onLog: ((String) -> Void)?

    /// On or off. R59.6: off does not jump; the crop eases out to the whole frame and then `crop(now:)` answers nil.
    func setEnabled(_ on: Bool) {
        lock.lock(); defer { lock.unlock() }
        guard enabled != on else { return }
        enabled = on
        released = !on
        if on { return }
        framing?.release()
    }

    /// Off and back to the whole frame: nothing is left to ease or to draw.
    var isIdle: Bool { lock.lock(); defer { lock.unlock() }; return !enabled && framing == nil }

    /// Forget the framing (the camera closed or changed): the next camera starts on the whole frame.
    func reset() {
        lock.lock(); framing = nil; lock.unlock()
    }

    /// A frame of this camera is being drawn (any queue). Cheap: it may start one detection pass.
    func offer(_ buffer: CVPixelBuffer) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        guard enabled, !busy, now - lastPass >= Self.detectInterval else { lock.unlock(); return }
        busy = true; lastPass = now
        lock.unlock()
        queue.async { [self] in
            let started = DispatchTime.now().uptimeNanoseconds
            let found = detect(in: buffer)
            let spent = DispatchTime.now().uptimeNanoseconds - started
            let size = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
            let at = ProcessInfo.processInfo.systemUptime
            lock.lock()
            busy = false
            if enabled, let found {
                if framing == nil || framing!.sourceWidth != Double(size.width) || framing!.sourceHeight != Double(size.height) {
                    var config = FollowFraming.Config()
                    config.outputAspect = Double(size.width / max(size.height, 1))   // the picture keeps its own shape (R55)
                    framing = FollowFraming(sourceSize: size, config: config)
                    _ = framing!.advance(to: at)
                }
                framing!.ingest(found, at: at)
            }
            let line = found == nil ? nil : cost.add(nanoseconds: spent, label: label)   // R59.5
            let log = onLog
            lock.unlock()
            if let line, let log { log(line) }
        }
    }

    /// The crop to draw now, normalized with a top-left origin; nil while off or before the first frame (the whole
    /// frame). Steps the spring to `now`, so call it with the real clock for every drawn frame.
    func crop(now: TimeInterval) -> CGRect? {
        lock.lock(); defer { lock.unlock() }
        guard framing != nil else { return nil }
        let crop = framing!.advance(to: now)
        if released, framing!.isFullFrame { framing = nil; return nil }   // eased out: whole frame again
        return crop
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
}
