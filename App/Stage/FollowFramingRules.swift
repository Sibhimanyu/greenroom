//
//  FollowFramingRules.swift
//  Greenroom
//
//  Follow me on stage (docs/specs/studio-recording.md, R59; began as R40's Follow the speaker): the pure framing maths that live-crops Camera 2
//  around the person on stage. Detection (Vision) lives in `CameraFollower`; this file only decides the crop.
//  Foundation only; the tests compile this file as it is.
//
//  Conventions. Every rectangle is NORMALIZED to the source frame (0...1) with a TOP-LEFT origin, y growing down.
//  Vision answers bottom-left; `Detection.fromVision` flips it. A crop always has exactly the output aspect
//  (default 16:9) in PIXELS: its normalized height is `width * sourceAspect / outputAspect`.
//
//  Flow: `ingest` takes each detection pass (about 9 a second), picks the subject, smooths it and works out the
//  ideal crop. `advance(to:)` is called for every drawn frame with the real clock and moves the crop toward the
//  ideal with a critically damped spring, so the motion is smooth at the camera's rate, not stepped at the
//  detection rate. Time is always passed in (`now`, seconds), never read, so the tests control it.
//

import CoreGraphics
import Foundation

struct FollowFraming {

    // MARK: Constants (R40.3)

    struct Config: Equatable {
        /// Width over height of the picture the crop is drawn into.
        var outputAspect: Double = 16.0 / 9.0
        /// Never tighter than the widest crop divided by this.
        var maxZoom: Double = 2.5
        /// Never fewer source pixels tall than this, so the picture stays sharp (lowers the zoom automatically).
        var minCropPixelHeight: Double = 720
        /// The person's full height is this share of the crop height when standing.
        var fill: Double = 0.70
        /// Space above the head, as a share of the crop height.
        var headroom: Double = 0.10
        /// A person is never wider than this share of the crop width (arms out, a second person).
        var widthShare: Double = 0.85
        /// Detections shorter than this share of the frame height, or less sure than this, are noise.
        var minHeight: Double = 0.03
        var minConfidence: Float = 0.3
        /// Detections are smoothed with an exponential average of this time constant (seconds).
        var smoothing: Double = 0.25
        /// Don't move while the ideal centre is within this share of the crop size, and its width within `sizeDeadZone`.
        var panDeadZone: Double = 0.08
        var sizeDeadZone: Double = 0.10
        /// The move ends once the crop is this close (shares of the crop size) and has slowed down.
        var settlePan: Double = 0.02
        var settleSize: Double = 0.03
        /// Smooth times (seconds, about how long a move takes), and speed limits (frame widths per second).
        var panTime: Double = 0.7
        var zoomTime: Double = 1.2
        var widenTime: Double = 1.5
        var maxPanSpeed: Double = 1.0
        var maxZoomSpeed: Double = 0.8
        /// A person lost for this long makes the crop ease out to the widest.
        var holdLost: Double = 2.0
        /// Another person must be this much bigger (area) than the subject, for this long, to take over.
        var challengeRatio: Double = 1.3
        var challengeTime: Double = 1.5
        /// Someone this close to the subject's last place (shares of the frame width) is still the subject.
        var matchDistance: Double = 0.25
        /// When a face is all that is seen, the body is estimated from it (heads: about one in seven of a body;
        /// the estimate is the head and chest, five heads tall).
        var faceBodyHeight: Double = 5
        var faceBodyWidth: Double = 3
    }

    /// One detected person: a normalized top-left rectangle and how sure the detector is.
    struct Detection: Equatable {
        var rect: CGRect
        var confidence: Float

        /// Vision's normalized bounding box (bottom-left origin) as ours (top-left origin).
        static func fromVision(_ box: CGRect, confidence: Float) -> Detection {
            Detection(rect: CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height), confidence: confidence)
        }

        /// A body-sized stand-in for a face (R40.2's fallback), clipped to the frame.
        func bodyFromFace(_ config: Config = Config()) -> Detection {
            let w = rect.width * config.faceBodyWidth, h = rect.height * config.faceBodyHeight
            let top = rect.minY - rect.height * 0.15
            let body = CGRect(x: rect.midX - w / 2, y: top, width: w, height: h).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            return Detection(rect: body.isNull ? rect : body, confidence: confidence)
        }
    }

    // MARK: State

    let config: Config
    let sourceWidth: Double
    let sourceHeight: Double

    /// The crop now: centre and width (normalized), with the spring's velocities.
    private var cx = 0.5, cy = 0.5, cw = 1.0
    private var vx = 0.0, vy = 0.0, vw = 0.0
    /// The ideal crop the spring is heading for, nil until somebody has been seen.
    private var ideal: (cx: Double, cy: Double, w: Double)?
    private var engaged = false
    private var lastAdvance: TimeInterval?
    private var lastSeen: TimeInterval?
    private var wasLost = true
    /// The subject, smoothed, and the one who might take over.
    private var subject: CGRect?
    private var smoothed: CGRect?
    private var smoothedAt: TimeInterval?
    private var challengerSince: TimeInterval?
    private(set) var subjectCount = 0

    init(sourceSize: CGSize, config: Config = Config()) {
        self.config = config
        sourceWidth = max(Double(sourceSize.width), 1)
        sourceHeight = max(Double(sourceSize.height), 1)
        cw = min(1, config.outputAspect / (sourceWidth / sourceHeight))
    }

    // MARK: Geometry

    private var sourceAspect: Double { sourceWidth / sourceHeight }

    /// A crop's normalized height from its normalized width.
    func height(forWidth w: Double) -> Double { w * sourceAspect / config.outputAspect }

    /// The widest crop (normalized width): the whole frame when the source is the output's shape or narrower.
    var widest: Double { min(1, config.outputAspect / sourceAspect) }

    /// The tightest crop: `maxZoom`, and never under `minCropPixelHeight` source pixels tall; never wider than the widest.
    var tightest: Double {
        let byZoom = widest / config.maxZoom
        let byPixels = (config.minCropPixelHeight / sourceHeight) * config.outputAspect / sourceAspect
        return min(widest, max(byZoom, byPixels))
    }

    /// The crop now, normalized, top-left origin, inside the frame, exactly the output aspect.
    var crop: CGRect { Self.rect(cx: cx, cy: cy, w: cw, config: config, sourceAspect: sourceAspect) }

    private static func rect(cx: Double, cy: Double, w: Double, config: Config, sourceAspect: Double) -> CGRect {
        let h = w * sourceAspect / config.outputAspect
        return CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h)
    }

    /// Shift (never shrink) so the crop lies inside the frame.
    private func clamped(cx: Double, cy: Double, w: Double) -> (Double, Double) {
        let h = height(forWidth: w)
        return (min(max(cx, w / 2), 1 - w / 2), min(max(cy, h / 2), 1 - h / 2))
    }

    // MARK: Detections

    /// R40.3: one detection pass at time `now`. An empty list means nobody was found (not that nothing ran).
    mutating func ingest(_ detections: [Detection], at now: TimeInterval) {
        let people = detections.filter {
            Double($0.rect.height) >= config.minHeight && $0.confidence >= config.minConfidence
                && $0.rect.width > 0 && $0.rect.height > 0
        }
        subjectCount = people.count
        guard !people.isEmpty else { return }
        lastSeen = now
        let target = chooseSubject(people.map(\.rect), at: now)
        let alpha: Double
        if let at = smoothedAt, smoothed != nil { alpha = 1 - exp(-max(now - at, 0) / config.smoothing) } else { alpha = 1 }
        smoothedAt = now
        if let s = smoothed {
            smoothed = CGRect(x: s.minX + (target.minX - s.minX) * alpha, y: s.minY + (target.minY - s.minY) * alpha,
                              width: s.width + (target.width - s.width) * alpha, height: s.height + (target.height - s.height) * alpha)
        } else {
            smoothed = target
        }
        ideal = idealCrop(for: smoothed!)
    }

    /// R59.6: ONE person is followed, never the union (a second person walking through must not pull the crop). The
    /// subject is the nearest to where they last were; with nobody to match (the first look, or they left), the
    /// largest, nudged toward the middle of the frame. Another takes over only when clearly bigger for `challengeTime`.
    private mutating func chooseSubject(_ rects: [CGRect], at now: TimeInterval) -> CGRect {
        func score(_ r: CGRect) -> Double { Double(r.width * r.height) * (1 - 0.5 * abs(Double(r.midX) - 0.5) * 2) }
        let best = rects.max { score($0) < score($1) }!
        if rects.count == 1 { subject = best; challengerSince = nil; return best }
        guard let current = subject else { subject = best; return best }
        // Who is the current subject now? The nearest person to where they were, if close enough.
        let near = rects.min { abs($0.midX - current.midX) < abs($1.midX - current.midX) }
        guard let near, abs(Double(near.midX - current.midX)) <= config.matchDistance else {
            subject = best; challengerSince = nil
            return best
        }
        let incumbent = near
        let biggest = rects.max { $0.width * $0.height < $1.width * $1.height }!
        if Double(biggest.width * biggest.height) > config.challengeRatio * Double(incumbent.width * incumbent.height),
           biggest != incumbent {
            if challengerSince == nil { challengerSince = now }
            if now - challengerSince! >= config.challengeTime {
                subject = biggest; challengerSince = nil
                return biggest
            }
        } else {
            challengerSince = nil
        }
        subject = incumbent
        return incumbent
    }

    /// The crop that frames `person` the way R40.3 describes, inside the frame.
    private func idealCrop(for person: CGRect) -> (cx: Double, cy: Double, w: Double) {
        let heightBased = (Double(person.height) / config.fill) * config.outputAspect / sourceAspect
        let widthBased = Double(person.width) / config.widthShare
        let w = min(max(max(heightBased, widthBased), tightest), widest)
        let h = height(forWidth: w)
        var top = Double(person.minY) - config.headroom * h
        // A person too big for the crop (zoom limit) is centred instead of pinned under the top edge.
        if Double(person.height) > 0.85 * h { top = Double(person.midY) - h / 2 }
        let (x, y) = clamped(cx: Double(person.midX), cy: top + h / 2, w: w)
        return (x, y, w)
    }

    // MARK: Release (R59.6)

    /// Turned off mid-take: forget the person and let the lost path ease the crop out to the whole frame.
    mutating func release() {
        lastSeen = nil; ideal = nil; subject = nil; smoothed = nil; smoothedAt = nil; challengerSince = nil
    }

    /// The crop is the whole frame and still: nothing left to ease.
    var isFullFrame: Bool { cw >= widest - 1e-9 && !engaged }

    // MARK: Motion

    /// R40.3: moves the crop to `now` (the real clock, every drawn frame) and returns it.
    @discardableResult
    mutating func advance(to now: TimeInterval) -> CGRect {
        defer { lastAdvance = now }
        guard let last = lastAdvance else { return crop }
        let dt = min(max(now - last, 0), 0.5)
        guard dt > 0 else { return crop }

        let lost = lastSeen.map { now - $0 > config.holdLost } ?? true
        let target: (cx: Double, cy: Double, w: Double)
        var panTime = config.panTime, zoomTime = config.zoomTime
        if lost {
            // Hold is over: ease out to the widest, forgetting who the subject was.
            target = (0.5, 0.5, widest)
            panTime = config.widenTime; zoomTime = config.widenTime
            engaged = true
            ideal = nil; subject = nil; smoothed = nil; smoothedAt = nil; challengerSince = nil
        } else if let ideal {
            target = ideal
            let h = height(forWidth: cw)
            let inside = abs(ideal.cx - cx) <= config.panDeadZone * cw
                && abs(ideal.cy - cy) <= config.panDeadZone * h
                && abs(ideal.w / cw - 1) <= config.sizeDeadZone
            // Found again after being lost: ease in, whatever the dead zone says.
            if wasLost || !inside { engaged = true }
        } else {
            return crop
        }
        wasLost = lost

        if !engaged { return crop }
        let (tx, ty) = clamped(cx: target.cx, cy: target.cy, w: target.w)
        let tw = min(max(target.w, lost ? widest : tightest), widest)
        cx = Self.smoothDamp(cx, tx, &vx, panTime, config.maxPanSpeed, dt)
        cy = Self.smoothDamp(cy, ty, &vy, panTime, config.maxPanSpeed, dt)
        cw = Self.smoothDamp(cw, tw, &vw, zoomTime, config.maxZoomSpeed, dt)
        cw = min(max(cw, tightest), widest)
        let (x, y) = clamped(cx: cx, cy: cy, w: cw)
        if x != cx { vx = 0 }
        if y != cy { vy = 0 }
        cx = x; cy = y

        // The move ends when the crop has arrived and slowed, so a tiny residual never keeps it creeping.
        let h = height(forWidth: cw)
        let arrived = abs(tx - cx) <= config.settlePan * cw && abs(ty - cy) <= config.settlePan * h
            && abs(tw / cw - 1) <= config.settleSize
        let slow = abs(vx) < 0.02 && abs(vy) < 0.02 && abs(vw) < 0.02
        if arrived && slow {
            engaged = false; vx = 0; vy = 0; vw = 0
            if lost { cx = tx; cy = ty; cw = tw }   // the whole frame exactly, not 98% of it
        }
        return crop
    }

    /// A critically damped spring that cannot overshoot and has a speed limit (the SmoothDamp form).
    static func smoothDamp(_ current: Double, _ target: Double, _ velocity: inout Double, _ smoothTime: Double,
                           _ maxSpeed: Double, _ dt: Double) -> Double {
        let time = max(smoothTime, 0.0001)
        let omega = 2 / time
        let x = omega * dt
        let decay = 1 / (1 + x + 0.48 * x * x + 0.235 * x * x * x)
        let maxChange = maxSpeed * time
        let change = min(max(current - target, -maxChange), maxChange)
        let base = current - change
        let temp = (velocity + omega * change) * dt
        velocity = (velocity - omega * temp) * decay
        var output = base + (change + temp) * decay
        if (target - current > 0) == (output > target) {
            output = target
            velocity = 0
        }
        return output
    }

    // MARK: Reading, for the debug line

    var debugDescription: String {
        let c = crop
        return String(format: "crop=(%.2f,%.2f %.2fx%.2f) zoom=%.2fx", c.minX, c.minY, c.width, c.height, widest / cw)
    }
}
