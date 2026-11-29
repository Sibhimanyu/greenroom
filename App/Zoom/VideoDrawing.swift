//
//  VideoDrawing.swift
//  Greenroom
//
//  Is an element drawing, and since when (docs/specs/video-subscriptions.md R6.2,
//  R6.5, R8.6). Pure: no SDK, no AppKit. The pixels come from a screenshot of our
//  own window where the element sits (ZoomMeetingSDKClient+VideoDraw.swift); the
//  SDK gives no first-frame event for custom UI elements (E1.5, E2.6), the data
//  type follows the camera (E3.5) and the layer tree grows before any frame
//  (E3.11), so none of those can say "drawing".
//
import Foundation

/// A small grid of luminance values (0...255) read from our own window where an element sits.
struct VideoPixels: Equatable {
    var lumas: [UInt8]

    var mean: Double {
        guard !lumas.isEmpty else { return 0 }
        return Double(lumas.reduce(0) { $0 + Int($1) }) / Double(lumas.count)
    }

    /// Standard deviation: how much texture there is.
    var spread: Double {
        guard !lumas.isEmpty else { return 0 }
        let m = mean
        let v = lumas.reduce(0.0) { $0 + pow(Double($1) - m, 2) } / Double(lumas.count)
        return v.squareRoot()
    }

    /// Mean absolute difference, cell by cell: how much the picture moved.
    func difference(to other: VideoPixels) -> Double {
        let n = min(lumas.count, other.lumas.count)
        guard n > 0 else { return 0 }
        var total = 0
        for i in 0..<n { total += abs(Int(lumas[i]) - Int(other.lumas[i])) }
        return Double(total) / Double(n)
    }
}

enum VideoDrawJudgement: String, Equatable {
    /// The picture changes between samples: frames are arriving.
    case drawing
    /// Texture, but no change: an avatar, a name card or a frozen frame.
    case still
    /// Flat and dark: nothing is drawn.
    case dark
    /// Fewer than two samples.
    case unknown
}

enum VideoDrawJudge {
    /// Below this mean and spread every sample counts as dark.
    static let darkMean = 24.0
    static let darkSpread = 6.0
    /// A mean change per cell above this between two samples counts as movement.
    static let moved = 1.5

    static func decide(_ samples: [VideoPixels]) -> VideoDrawJudgement {
        guard samples.count >= 2 else { return .unknown }
        if samples.allSatisfy({ $0.mean < darkMean && $0.spread < darkSpread }) { return .dark }
        let moves = zip(samples, samples.dropFirst()).map { $0.difference(to: $1) }
        return (moves.max() ?? 0) > moved ? .drawing : .still
    }
}

/// One element's road to its first drawn frame, and whether it draws now.
///
/// R6.2: sampled once a second while it is not known to draw, at most
/// `maxSamples` times per run (a run starts when the element is made or reused,
/// and again after a refusal: a drawing place is checked again after any event).
/// R6.3: when the pixels cannot be read, "presumed": the data type is Video and
/// nothing was asked or refused for `presumeAfter` seconds. Logged as presumed,
/// never as drawing. R8.6: the time from made (or reused) to the first drawing.
struct VideoDrawWatch: Equatable {
    static let sampleEvery: TimeInterval = 1
    static let maxSamples = 10
    static let presumeAfter: TimeInterval = 3
    /// Two samples a second apart decide; a third keeps one slow frame from
    /// reading as still.
    static let window = 3

    /// When the element was made, or taken back from the warm pool.
    let since: Date
    let reused: Bool
    private(set) var samples: [VideoPixels] = []
    private(set) var taken = 0
    private(set) var lastSampleAt: Date?
    private(set) var firstDrawingAt: Date?
    private(set) var presumedAt: Date?
    /// The latest verdict says drawing.
    private(set) var drawing = false
    private(set) var lastEventAt: Date
    private(set) var requests = 0
    private(set) var refusals = 0

    init(since: Date, reused: Bool = false) {
        self.since = since
        self.reused = reused
        lastEventAt = since
    }

    /// A request went to the SDK for this element.
    mutating func noteRequest(at now: Date) {
        requests += 1
        lastEventAt = now
    }

    /// Zoom refused a request: what was drawing is checked again from scratch.
    mutating func noteRefusal(at now: Date) {
        refusals += 1
        lastEventAt = now
        samples = []
        taken = 0
        drawing = false
    }

    /// Whether a sample is due: not known to draw, under the cap, a second since the last.
    func wantsSample(at now: Date) -> Bool {
        guard !drawing, taken < Self.maxSamples else { return false }
        guard let last = lastSampleAt else { return true }
        return now.timeIntervalSince(last) >= Self.sampleEvery - 0.1
    }

    /// The cap was reached with no drawing seen in this run.
    var samplingGaveUp: Bool { !drawing && taken >= Self.maxSamples }

    /// R12.5: taken back warm, and a whole run of samples never saw it draw.
    /// Moving an element into another window is not proven to keep it drawing,
    /// so such an element is replaced by a fresh one.
    var reusedButNotDrawing: Bool { reused && firstDrawingAt == nil && samplingGaveUp }

    /// Adds a sample. True when this one gives the element's FIRST drawing verdict.
    @discardableResult
    mutating func add(_ pixels: VideoPixels, at now: Date) -> Bool {
        samples.append(pixels)
        if samples.count > Self.window { samples.removeFirst(samples.count - Self.window) }
        taken += 1
        lastSampleAt = now
        // Movement between two pictures, not a dark place turning into one: an
        // avatar or a name card appearing is not video.
        let lit = samples.filter { !($0.mean < VideoDrawJudge.darkMean && $0.spread < VideoDrawJudge.darkSpread) }
        drawing = VideoDrawJudge.decide(lit) == .drawing
        guard drawing, firstDrawingAt == nil else { return false }
        firstDrawingAt = now
        return true
    }

    /// The fallback signal (R6.3). True the first time it holds.
    mutating func notePresumed(videoDataType: Bool, refusalPending: Bool, at now: Date) -> Bool {
        guard presumedAt == nil, videoDataType, !refusalPending,
              now.timeIntervalSince(lastEventAt) >= Self.presumeAfter else { return false }
        presumedAt = now
        return true
    }

    /// Seconds from made (or reused) to the first drawing, once seen.
    var timeToFirstDrawing: TimeInterval? { firstDrawingAt.map { $0.timeIntervalSince(since) } }
    var timeToPresumed: TimeInterval? { presumedAt.map { $0.timeIntervalSince(since) } }
}
