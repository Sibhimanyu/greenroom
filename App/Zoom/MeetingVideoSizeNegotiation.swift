//
//  MeetingVideoSizeNegotiation.swift
//  Greenroom
//
//  The one place that decides what size Greenroom sends to Zoom as its camera
//  (Foundation only; Tests/MeetingVideoSizeNegotiationTests.swift and
//  Tests/MeetingVideoSizeReplayTests.swift; docs/specs/meeting-video-size.md).
//
//  Zoom offers sizes at setup (usually 320x180 to 1920x1080, suggesting
//  1920x1080) and normally lowers the offer a moment after sending starts
//  ("320x180, 640x480; suggested 640x480"). When the meeting started with the
//  host's video off and Greenroom turned it on, Zoom never lowered it
//  (2026-11-29 12:08 and 12:28): 1920x1080 went out and Zoom showed only the
//  centre 640x360, to everyone. This machine takes every event the SDK (or
//  Greenroom) produces and answers with the size to send and a plain-words
//  reason. `ZoomVideoSender` only feeds it events and applies the answer.
//
//  It has no clock: every call is told the time (seconds, any origin), and it
//  exposes `quietDeadline` for the caller to schedule `.quietTimeout`.
//
import Foundation

extension StageVideoSizing.Choice {
    var area: Int { width * height }
    var words: String { "\(width)x\(height)" }
}

struct MeetingVideoSizeNegotiation {
    typealias Size = StageVideoSizing.Choice

    /// What Zoom offers: the sizes, and the one it suggests (nil: none given).
    struct Offer: Equatable {
        var sizes: [Size]
        var suggested: Size?

        /// "320x180@25,640x480@25;640x480@25" (the part after `;` is empty when
        /// there is no suggestion). Stored, so a lowered offer survives a relaunch (R5).
        var encoded: String {
            let list = sizes.map { "\($0.width)x\($0.height)@\($0.fps)" }.joined(separator: ",")
            let sug = suggested.map { "\($0.width)x\($0.height)@\($0.fps)" } ?? ""
            return list + ";" + sug
        }

        init(sizes: [Size], suggested: Size?) { self.sizes = sizes; self.suggested = suggested }

        init?(encoded: String) {
            let parts = encoded.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { return nil }
            func size(_ s: Substring) -> Size? {
                let a = s.split(separator: "@"), d = a.first?.split(separator: "x")
                guard a.count == 2, let d, d.count == 2, let w = Int(d[0]), let h = Int(d[1]), let f = Int(a[1]),
                      w > 0, h > 0, f > 0 else { return nil }
                return Size(width: w, height: h, fps: f)
            }
            let list = parts[0].split(separator: ",").compactMap(size)
            guard list.count == parts[0].split(separator: ",").count else { return nil }
            if parts[1].isEmpty { self.init(sizes: list, suggested: nil); return }
            guard let sug = size(parts[1]) else { return nil }
            self.init(sizes: list, suggested: sug)
        }
    }

    enum Event: Equatable {
        /// The SDK installed our source (`onInitialize`).
        case setup(Offer)
        /// The SDK changed its offer (`onPropertyChange`).
        case propertyChange(Offer)
        case startSend
        case stopSend
        /// The SDK let go of our source; the next setup starts afresh.
        case uninitialize
        /// `quietDeadline` passed.
        case quietTimeout
        /// Greenroom turned the host's video on (the meeting started with it off).
        case videoTurnedOnByGreenroom
        /// A look at the health check; any event also makes one.
        case healthTick
    }

    struct Step: Equatable {
        /// The size to send now (also when it did not change).
        var send: Size
        var changed: Bool
        /// Plain words for the log; empty when there is nothing to say.
        var reason: String
        /// Zoom's offer to keep for the next meeting (R1, R5), when this event gave one.
        var remember: Offer?
        /// The health check's one warning (R7).
        var warning: String?
    }

    /// R2: seconds after sending starts with no size change before Greenroom stops waiting.
    static let quietWait: TimeInterval = 2
    /// R7: seconds over the limit, while sending, before the warning.
    static let healthWait: TimeInterval = 3
    /// The usual size Zoom lowers us to; Zoom shows the centre crop of a larger frame it was never told about.
    static let usualLimit = Size(width: 640, height: 480, fps: 25)

    // MARK: State

    /// Zoom's lowered offer from an earlier meeting (R1), persisted by the caller (R5).
    private(set) var remembered: Offer?
    /// The size being sent.
    private(set) var current = Size(width: 640, height: 360, fps: 30)
    /// The offer `current` came from (Zoom's, the remembered one, or the quiet fallback's).
    private(set) var adopted: Offer?
    /// Zoom's own latest offer this meeting (setup or change).
    private(set) var zoomOffer: Offer?
    private(set) var sending = false
    /// Zoom changed its offer since setup.
    private(set) var heardChange = false
    /// When to feed `.quietTimeout`; nil when none is pending.
    private(set) var quietDeadline: TimeInterval?
    private var oversizedSince: TimeInterval?
    private var warned = false

    init(remembered: Offer? = nil) { self.remembered = remembered }

    // MARK: Events

    mutating func handle(_ event: Event, at now: TimeInterval) -> Step {
        var reason = "", remember: Offer?
        let before = current
        switch event {
        case .setup(let offer):
            sending = false; heardChange = false; quietDeadline = nil; oversizedSince = nil; warned = false
            zoomOffer = offer
            if let r = Self.lowerRemembered(setup: offer, remembered: remembered) {
                reason = adopt(r, why: "first setup; Zoom lowered an earlier meeting to this, so it is used until Zoom says otherwise (R1)")
            } else {
                reason = adopt(offer, why: "first setup")
            }
        case .propertyChange(let offer):
            guard offer.suggested != nil else { reason = "Zoom changed its offer without a suggestion; kept \(current.words)."; break }
            heardChange = true; quietDeadline = nil
            zoomOffer = offer; remembered = offer; remember = offer
            reason = adopt(offer, why: "Zoom changed its suggestion")
        case .startSend:
            sending = true
            if !heardChange { quietDeadline = now + Self.quietWait }
        case .stopSend:
            sending = false; quietDeadline = nil; oversizedSince = nil
        case .uninitialize:
            sending = false; quietDeadline = nil; oversizedSince = nil; adopted = nil; zoomOffer = nil
        case .videoTurnedOnByGreenroom:
            // Zoom's later offer wins, so this only makes sure the wait for one is running.
            if sending, !heardChange, quietDeadline == nil { quietDeadline = now + Self.quietWait }
        case .quietTimeout:
            guard sending, !heardChange, quietDeadline != nil else { break }
            quietDeadline = nil
            if let offer = Self.offerAfterQuiet(current: current, offered: adopted?.sizes ?? [], remembered: remembered) {
                reason = adopt(offer, why: "Zoom sent no size change \(Int(Self.quietWait)) s after sending started, and it would show only the centre of a larger picture (R2)")
            } else {
                reason = "Zoom sent no size change \(Int(Self.quietWait)) s after sending started; \(current.words) is small enough, kept (R2)."
            }
        case .healthTick:
            break
        }
        return Step(send: current, changed: current != before, reason: reason, remember: remember, warning: health(at: now))
    }

    // MARK: Pieces

    private mutating func adopt(_ offer: Offer, why: String) -> String {
        adopted = offer
        let pick = StageVideoSizing.choose(supported: offer.sizes, suggested: offer.suggested)
        current = pick.choice
        return "size \(pick.choice.words) at \(pick.choice.fps) fps (\(why)): \(pick.reason)."
    }

    /// R1: the remembered offer, when it is smaller than this setup's.
    static func lowerRemembered(setup: Offer, remembered: Offer?) -> Offer? {
        guard let remembered, let r = remembered.suggested, let s = setup.suggested, r.area < s.area else { return nil }
        return remembered
    }

    /// R2: the offer to switch to when Zoom said nothing: the remembered lower
    /// offer, else the offered sizes up to 640x480 with 640x480 suggested; nil
    /// when already at or under that.
    static func offerAfterQuiet(current: Size, offered: [Size], remembered: Offer?) -> Offer? {
        if let remembered, let r = remembered.suggested, r.area < current.area { return remembered }
        guard current.area > usualLimit.area else { return nil }
        var small = offered.filter { $0.area <= usualLimit.area }
        let limit = Size(width: usualLimit.width, height: usualLimit.height, fps: current.fps)
        if !small.contains(where: { $0.width == limit.width && $0.height == limit.height }) { small.append(limit) }
        return Offer(sizes: small, suggested: small.first { $0.width == limit.width && $0.height == limit.height } ?? limit)
    }

    /// R7: sending something Zoom did not offer, or over 640x480 when Zoom never
    /// lowered its offer, for longer than `healthWait`: one warning.
    private mutating func health(at now: TimeInterval) -> String? {
        let limit = zoomOffer.map { StageVideoSizing.choose(supported: $0.sizes, suggested: $0.suggested).choice.area }
        let beyondOffer = limit.map { current.area > $0 } ?? false
        let beyondUsual = !heardChange && current.area > Self.usualLimit.area
        guard sending, beyondOffer || beyondUsual else { oversizedSince = nil; return nil }
        let since = oversizedSince ?? now
        oversizedSince = since
        guard !warned, now - since > Self.healthWait else { return nil }
        warned = true
        let why = beyondOffer ? "larger than the size Zoom last offered" : "over 640x480 while Zoom has sent no size change"
        return "WARNING: still sending \(current.words) \(Int(now - since)) s after sending started, \(why). Zoom may show only the centre of the picture (meeting-video-size R7)."
    }
}
