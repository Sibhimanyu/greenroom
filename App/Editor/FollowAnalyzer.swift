//
//  FollowAnalyzer.swift
//  Greenroom
//
//  Follow person (docs/specs/editor-layers.md R22): the analysis pass over a take's camera layer file. Apple Vision finds
//  the people (`VNDetectHumanRectanglesRequest`, upper body off, so the whole body) and follows the picked one between
//  detections (`VNTrackObjectRequest`); a detection is re-run about every half second to recover. Every decision about which
//  box is the person (identity, people on the slides, lost) is `FollowRules`; this file only reads pictures and hands boxes
//  and small colour measurements over. The result is a `FollowTrack` (crops over time) saved with the edit: playback and
//  export never run Vision again. Not compiled in the tests (AVFoundation + Vision); the render script type-checks it.
//
//  Vision boxes have their origin at the bottom left; everything in `FollowRules` is top left, converted here.
//
import AVFoundation
import CoreImage
import Foundation
import Vision

enum FollowAnalyzer {
    struct Layer {
        var url: URL
        /// Seconds from the take's first picture to this file's first frame (`TakeComposeSource.File.offset`).
        var offset: Double
    }

    /// The people found at one moment, and what the rules need to tell them from people on the slides.
    struct Scene {
        var people: [FollowDetection]
        var regions: [BrightRegion]
        var screen: ScreenSample?
        var sourceWidth: Double
        var sourceHeight: Double
    }

    /// A picture reduced to at most `maxWidth` pixels across, as BGRA bytes: enough for a colour histogram and a brightness grid.
    struct Small {
        var bgra: [UInt8]
        var width: Int
        var height: Int

        var luma: [Double] {
            var out = [Double](repeating: 0, count: width * height)
            for i in 0..<(width * height) {
                out[i] = (0.114 * Double(bgra[i * 4]) + 0.587 * Double(bgra[i * 4 + 1]) + 0.299 * Double(bgra[i * 4 + 2])) / 255
            }
            return out
        }

        var meanLuma: Double { let l = luma; return l.isEmpty ? 0 : l.reduce(0, +) / Double(l.count) }

        init?(buffer: CVPixelBuffer, maxWidth: Int = 192) {
            guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA else { return nil }
            let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
            guard w > 0, h > 0 else { return nil }
            let sw = min(w, maxWidth), sh = max(1, h * sw / w)
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return nil }
            let stride = CVPixelBufferGetBytesPerRow(buffer)
            var out = [UInt8](repeating: 255, count: sw * sh * 4)
            for y in 0..<sh {
                let sy = min(h - 1, y * h / sh)
                for x in 0..<sw {
                    let sx = min(w - 1, x * w / sw)
                    let from = sy * stride + sx * 4, to = (y * sw + x) * 4
                    out[to] = base[from]; out[to + 1] = base[from + 1]; out[to + 2] = base[from + 2]
                }
            }
            bgra = out; width = sw; height = sh
        }

        init?(image: CGImage, maxWidth: Int = 192) {
            let sw = min(image.width, maxWidth), sh = max(1, image.height * sw / max(image.width, 1))
            var out = [UInt8](repeating: 255, count: sw * sh * 4)
            let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
            let ok = out.withUnsafeMutableBytes { raw -> Bool in
                guard let ctx = CGContext(data: raw.baseAddress, width: sw, height: sh, bitsPerComponent: 8, bytesPerRow: sw * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else { return false }
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: sw, height: sh))
                return true
            }
            guard ok else { return nil }
            bgra = out; width = sw; height = sh
        }
    }

    enum Failure: Error { case noPicture, noCamera }

    // MARK: Vision

    static func detectPeople(_ handler: VNImageRequestHandler, _ small: Small?) -> [FollowDetection] {
        let request = VNDetectHumanRectanglesRequest()
        request.upperBodyOnly = false
        try? handler.perform([request])
        return (request.results ?? []).filter { $0.confidence >= 0.3 }.map { o in
            let box = topLeft(o.boundingBox)
            return FollowDetection(box: box, appearance: small.map { FollowRules.histogram(bgra: $0.bgra, width: $0.width, height: $0.height, box: box) } ?? [])
        }
    }

    static func topLeft(_ r: CGRect) -> FollowBox { FollowBox(x: Double(r.minX), y: Double(1 - r.maxY), w: Double(r.width), h: Double(r.height)) }
    static func bottomLeft(_ b: FollowBox) -> CGRect { CGRect(x: b.x, y: 1 - b.maxY, width: b.w, height: b.h) }

    // MARK: Finding people at a moment (the toggle, and the click)

    /// The people in the camera at recording time `t`, with the bright rectangles there and the screen layer's look at the same
    /// time. People who stood still over the next three seconds while another moved, and people on the slides, are left out
    /// (`FollowRules.offered`).
    static func findPeople(camera: Layer, screen: Layer?, at t: Double, tuning: FollowTuning = FollowTuning()) async throws -> Scene {
        let asset = AVURLAsset(url: camera.url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .init(seconds: 0.1, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = .init(seconds: 0.1, preferredTimescale: 600)
        generator.maximumSize = CGSize(width: 960, height: 960)
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        var shots: [(detections: [FollowDetection], small: Small?, image: CGImage)] = []
        for dt in [0.0, 1.5, 3.0] {
            let fileTime = min(max(0, t + dt - camera.offset), max(0, duration - 0.05))
            guard let image = try? await generator.image(at: CMTime(seconds: fileTime, preferredTimescale: 600)).image else {
                if dt == 0 { throw Failure.noPicture }
                continue
            }
            let small = Small(image: image)
            shots.append((detectPeople(VNImageRequestHandler(cgImage: image), small), small, image))
            try Task.checkCancellation()
        }
        guard let first = shots.first else { throw Failure.noPicture }
        let aspect = Double(first.image.width) / Double(max(first.image.height, 1))
        // How far each person moved over the three seconds: the range of the centre across the shots that found them.
        let movement: [Double?] = first.detections.map { person in
            var xs = [person.box.midX], ys = [person.box.midY]
            for shot in shots.dropFirst() {
                if let match = shot.detections.min(by: { dist($0.box, person.box) < dist($1.box, person.box) }),
                   dist(match.box, person.box) < max(person.box.w, 0.05) * 1.5 {
                    xs.append(match.box.midX); ys.append(match.box.midY)
                }
            }
            guard xs.count >= 2 else { return nil }
            return max(xs.max()! - xs.min()!, ys.max()! - ys.min()!)
        }
        let regions = (first.small.flatMap { s in FollowRules.brightRegion(luma: s.luma, width: s.width, height: s.height, tuning: tuning) }).map { [$0] } ?? []
        var sample: ScreenSample?
        if let screen { sample = await screenSample(of: screen, at: t) }
        let offered = FollowRules.offered(first.detections, movement: movement, regions: regions, screen: sample,
                                          cameraAspect: aspect, tuning: tuning)
        return Scene(people: offered, regions: regions, screen: sample,
                     sourceWidth: Double(first.image.width), sourceHeight: Double(first.image.height))
    }

    private static func dist(_ a: FollowBox, _ b: FollowBox) -> Double { hypot(a.midX - b.midX, a.midY - b.midY) }

    /// The screen layer's shape and brightness at a recording time; nil when it cannot be read.
    static func screenSample(of layer: Layer, at t: Double) async -> ScreenSample? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: layer.url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 192, height: 192)
        generator.requestedTimeToleranceBefore = .init(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = .init(seconds: 0.5, preferredTimescale: 600)
        guard let image = try? await generator.image(at: CMTime(seconds: max(0, t - layer.offset), preferredTimescale: 600)).image,
              let small = Small(image: image) else { return nil }
        return ScreenSample(aspect: Double(image.width) / Double(max(image.height, 1)), meanLuma: small.meanLuma)
    }

    // MARK: The pass

    /// Follows `seed` (a person found at `seedT`) through the camera file until `end` (recording time) and returns the crops.
    /// `aspect` and `outputWidth` are the camera box's shape and pixel width in the saved picture. Cancel the task to stop
    /// it; `progress` gets 0 to 1 about every tenth of a second of video.
    static func follow(seed: FollowDetection, seedT: Double, end: Double, camera: Layer, screen: Layer?, source: (w: Double, h: Double),
                       aspect: Double, outputWidth: Double, tuning: FollowTuning = FollowTuning(),
                       progress: @escaping @Sendable (Double) -> Void) async throws -> FollowTrack {
        let asset = AVURLAsset(url: camera.url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.noCamera }
        let reader = try AVAssetReader(asset: asset)
        let from = max(0, seedT - camera.offset), to = max(from + 0.1, end - camera.offset)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 600),
                                       end: CMTime(seconds: to, preferredTimescale: 600))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? Failure.noCamera }

        let sequence = VNSequenceRequestHandler()
        var trackRequest = VNTrackObjectRequest(detectedObjectObservation: VNDetectedObjectObservation(boundingBox: bottomLeft(seed.box)))
        trackRequest.trackingLevel = .fast
        var tracker = FollowRules.Tracker(seed: seed, at: seedT, tuning: tuning)
        var found: [(t: Double, box: FollowBox?)] = []
        var nextSample = seedT, nextDetect = seedT
        var screenAt: (t: Double, sample: ScreenSample?) = (-1000, nil)
        let cameraAspect = source.h > 0 ? source.w / source.h : 16.0 / 9.0

        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            let t = CMSampleBufferGetPresentationTimeStamp(sample).seconds + camera.offset
            guard t >= nextSample - 1e-6, t <= end, let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            nextSample += 0.1
            let small = Small(buffer: buffer)

            // The object tracker's box for the followed person, between detections.
            var tracked: FollowDetection?
            if (try? sequence.perform([trackRequest], on: buffer)) != nil,
               let r = trackRequest.results?.first as? VNDetectedObjectObservation, r.confidence >= 0.3 {
                let box = topLeft(r.boundingBox)
                tracked = FollowDetection(box: box, appearance: small.map {
                    FollowRules.histogram(bgra: $0.bgra, width: $0.width, height: $0.height, box: box) } ?? [])
            }
            // A fresh detection about every half second.
            var detections: [FollowDetection]?
            var regions: [BrightRegion] = []
            var slide: ScreenSample?
            if t >= nextDetect {
                nextDetect = t + 0.5
                detections = detectPeople(VNImageRequestHandler(cvPixelBuffer: buffer), small)
                if let small, let region = FollowRules.brightRegion(luma: small.luma, width: small.width, height: small.height, tuning: tuning) {
                    regions = [region]
                }
                if let screen {
                    if t - screenAt.t > 2 { screenAt = (t, await screenSample(of: screen, at: t)) }
                    slide = screenAt.sample
                }
            }
            let chosen = tracker.step(t: t, detections: detections, tracked: tracked, regions: regions, screen: slide,
                                      cameraAspect: cameraAspect)
            found.append((t, chosen?.box))
            if let chosen {
                // The tracker follows who the rules chose, not whoever it drifted to.
                trackRequest = VNTrackObjectRequest(detectedObjectObservation: VNDetectedObjectObservation(boundingBox: bottomLeft(chosen.box)))
                trackRequest.trackingLevel = .fast
            } else if let r = trackRequest.results?.first as? VNDetectedObjectObservation {
                trackRequest.inputObservation = r
            }
            progress(min(1, (t - seedT) / max(end - seedT, 0.1)))
        }
        if reader.status == .failed { throw reader.error ?? Failure.noCamera }

        let frames = FollowRules.frames(found: found, tuning: tuning)
        var result = FollowTrack(seedT: seedT, seed: seed.box, sourceW: source.w, sourceH: source.h, aspect: aspect, outputWidth: outputWidth)
        result.keys = FollowRules.plan(frames: frames, start: seedT, source: source, aspect: aspect, outputWidth: outputWidth, tuning: tuning)
        result.lost = FollowRules.lostSpans(frames).map { [$0.start, $0.end] }
        result.done = true
        return result
    }
}
