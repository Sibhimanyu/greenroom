//
//  ShareDeliveryRules.swift
//  Greenroom
//
//  R69 (docs/specs/studio-recording.md): how the owner's screen reaches the meeting. `asShare` is the default and
//  today's model (R29): the plain camera is the video channel and the screen is a Zoom share. `inMyVideo` sends the
//  program picture (the one renderer, R62: screen, cameras, shape, Cutout and arrangement as laid out) as the video
//  channel and starts no Zoom share. Pure and Foundation only; the coordinator applies the answers.
//
import Foundation

/// The saved choice (`shareDelivery`).
enum ShareDelivery: String, CaseIterable, Identifiable, Codable {
    case asShare, inMyVideo

    var id: String { rawValue }

    /// The tile's title.
    var title: String {
        switch self {
        case .asShare: return "As a share"
        case .inMyVideo: return "In my video"
        }
    }

    /// The tile's help and the line under the row (R69.2).
    var detail: String {
        switch self {
        case .asShare: return "Sharp, full size. Zoom shows it as a share."
        case .inMyVideo: return "Your screen and you in one picture, as you lay it out. Softer text."
        }
    }

    var symbol: String {
        switch self {
        case .asShare: return "arrow.up.forward.app"
        case .inMyVideo: return "person.crop.rectangle"
        }
    }
}

enum ShareDeliveryRules {

    // MARK: The state the answers are made from

    struct State: Equatable {
        var delivery: ShareDelivery = .asShare
        /// Record mode has no meeting (R69.2): the choice does not apply.
        var session: SessionMode = .meeting
        var sharesNothing = true
        var cameraOff = false
        /// The meeting is up (joined).
        var inMeeting = false
    }

    /// What the choice means right now: Record mode is always as-a-share (nothing goes to a meeting).
    static func effective(_ s: State) -> ShareDelivery { s.session == .record ? .asShare : s.delivery }

    // MARK: The video channel (R69.4, R69.6)

    enum ChannelPicture: Equatable {
        /// The plain camera picture (`ChannelCompositor.cameraOnly`, R29.1).
        case plainCamera
        /// The program output: the same frames the recording draws.
        case program
    }

    /// What the video channel carries. In my video: the program; except with the camera off and nothing shared, where video
    /// is off as today (the plain camera path, whose card says so). Until the program's first frame has arrived the plain
    /// camera stays on, so no frame is ever black (R69.6).
    static func channelPicture(_ s: State, programHasFrame: Bool) -> ChannelPicture {
        guard effective(s) == .inMyVideo else { return .plainCamera }
        if s.cameraOff && s.sharesNothing { return .plainCamera }
        return programHasFrame ? .program : .plainCamera
    }

    /// The program is wanted by the meeting channel (a viewer, R62.2) while In my video would send it.
    static func wantsProgram(_ s: State) -> Bool {
        s.inMeeting && effective(s) == .inMyVideo && !(s.cameraOff && s.sharesNothing)
    }

    // MARK: The Zoom share (R69.1, R69.4)

    /// Whether Zoom's own share runs: something is shared and it goes as a share. In my video starts none.
    static func startsZoomShare(_ s: State) -> Bool {
        !s.sharesNothing && effective(s) == .asShare
    }

    // MARK: The owner's shared sound (R69.5)

    enum SoundDestination: Equatable {
        /// Zoom's share audio source (the share channel carries it).
        case shareChannel
        /// Mixed into the microphone sent to Zoom, once.
        case microphone
        /// Not sent to Zoom (no meeting, or no share channel to carry it). The recording keeps it either way.
        case none
    }

    /// Where the owner's shared sound goes in the meeting. Never both. `shareChannelRunning`: Zoom's share is up.
    static func soundDestination(_ s: State, shareChannelRunning: Bool) -> SoundDestination {
        switch effective(s) {
        case .inMyVideo: return s.inMeeting && !s.sharesNothing ? .microphone : .none
        case .asShare: return shareChannelRunning ? .shareChannel : .none
        }
    }

    // MARK: Words (R69.2, R69.3, R69.4)

    static let rowTitle = "How everyone sees it"
    static let previewLabel = "Everyone and the recording see this"
    static let chipValue = "In my video"
    static let onAirLabel = "On air to everyone"
    static let cameraCaption = "The meeting sees your scene, with your screen in it."

    /// The row shows only while something is chosen to share and only in Meeting mode (Share off: hidden, the setting kept).
    static func showsRow(sharesNothing: Bool, session: SessionMode) -> Bool { !sharesNothing && session == .meeting }

    /// The label replacing Home's Meeting / Recording switch: the meeting and the recording are the same picture.
    static func previewLabel(_ s: State) -> String? {
        guard s.session == .meeting, effective(s) == .inMyVideo, !(s.cameraOff && s.sharesNothing) else { return nil }
        return previewLabel
    }

    /// Home's Share chip: "In my video" when it is what everyone gets; otherwise the usual value.
    static func shareChipValue(_ s: State, usual: String) -> String {
        guard !s.sharesNothing, s.session == .meeting, effective(s) == .inMyVideo else { return usual }
        return chipValue
    }

    /// The Camera pop-out's caption: with In my video and a share, the meeting sees the scene with the screen in it.
    static func cameraCaption(_ s: State, usual: String) -> String {
        guard !s.sharesNothing, s.session == .meeting, effective(s) == .inMyVideo, !s.cameraOff else { return usual }
        return cameraCaption
    }

    /// The Recording panel's line: its cuts are live for everyone while a meeting carries the program.
    static func onAirLabel(_ s: State) -> String? {
        guard s.inMeeting, s.session == .meeting, effective(s) == .inMyVideo else { return nil }
        return onAirLabel
    }

    // MARK: The picture's size (R69.4)

    /// One line in the log, once per start of In my video: what Zoom takes for the video channel.
    static func sizeLine(width: Int, height: Int) -> String {
        let name = height >= 1080 ? "1080p" : height >= 720 ? "720p" : "\(height)p"
        let note = height >= 1080 ? "" : height >= 720 ? " Zoom did not offer 1080p for this account or meeting." : " Zoom offered less than 720p, so shared text will be soft."
        return "In my video: the meeting gets \(width)x\(height) (\(name)).\(note)"
    }

    // MARK: Mixing sound into the microphone (R69.5)

    /// Adds `share` (interleaved stereo Float) into `mic` (the same shape) sample by sample and clips at full scale. `share`
    /// may be shorter (the rest of `mic` is unchanged) or longer (the extra is ignored, the caller keeps it).
    static func mix(mic: [Float], share: [Float]) -> [Float] {
        var out = mic
        let n = min(mic.count, share.count)
        var i = 0
        while i < n { out[i] = clipped(mic[i] + share[i]); i += 1 }
        for j in n..<mic.count { out[j] = clipped(mic[j]) }
        return out
    }

    /// Full-scale clip. A NaN (a bad device block) is silence: `min`/`max` would turn it into full scale, a loud click (R105.2).
    private static func clipped(_ v: Float) -> Float { v.isNaN ? 0 : max(-1, min(1, v)) }
}

/// R69.5: the shared sound waiting to be mixed into the microphone. The shared sound and the microphone arrive in blocks of
/// their own sizes on their own queues; the mic's block asks for as many samples as it needs. Interleaved stereo Float. Holds
/// at most `limit` samples (0.3 s at 48 kHz stereo): older sound is dropped, never queued without end. Not thread-safe; the owner locks.
struct ShareSoundRing {
    static let limit = 48_000 * 2 * 3 / 10
    private var samples: [Float] = []

    var count: Int { samples.count }

    mutating func push(_ block: [Float]) {
        samples.append(contentsOf: block)
        if samples.count > Self.limit { samples.removeFirst(samples.count - Self.limit) }
    }

    /// Up to `n` samples from the front (fewer when less is waiting).
    mutating func pop(_ n: Int) -> [Float] {
        let k = min(max(0, n), samples.count)
        let out = Array(samples.prefix(k))
        samples.removeFirst(k)
        return out
    }

    mutating func clear() { samples.removeAll(keepingCapacity: true) }
}
