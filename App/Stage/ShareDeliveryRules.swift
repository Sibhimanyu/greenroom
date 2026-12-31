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
        case .inMyVideo: return "My scene"   // R136: was "In my video"
        }
    }

    /// The tile's help and the line under the row (R69.2).
    var detail: String {
        switch self {
        case .asShare: return "Sharp, full size. Zoom shows it as a share."
        case .inMyVideo: return "Everyone gets the same picture as the recording. Softer text."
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
        /// The camera is not in everyone's picture (`CoordinatorController.cameraIsOff`: Off or Only me).
        var cameraOff = false
        /// The meeting phase is up (the Start sequence reached the meeting). Whether Zoom has joined is a separate fact.
        var inMeeting = false
        /// A room is showing a question with nothing shared: the video carries the picture with the card until it comes
        /// down. It changes only what the video carries, never the delivery, the share or the sound.
        var showsScene = false
        /// Greenroom Rooms: a share's sound rides in the microphone, never beside the share's picture. Suspected, not
        /// proven: the call's client plays a sound sent beside the picture out loud on this Mac, so you hear it twice.
        var soundInMicrophone = false
    }

    /// What the choice means right now: Record mode is always as-a-share (nothing goes to a meeting).
    static func effective(_ s: State) -> ShareDelivery { s.session.takesTheRecordPath ? .asShare : s.delivery }

    // MARK: This meeting's answer (R147)

    /// What a meeting that starts now does with a screen. Sharing already when it starts: the saved choice, made with that
    /// share in front of you (nil: nothing of its own). Not sharing: a share started during the meeting is a normal Zoom
    /// share, whatever was chosen for an earlier one, until it is changed in the Share menu.
    static func forNewMeeting(sharesNothing: Bool) -> ShareDelivery? { sharesNothing ? .asShare : nil }

    /// The Share menu offers the choice for the whole of a meeting, so it can be made BEFORE sharing too.
    static func menuOffers(_ s: State) -> Bool { showsRow(s) || (s.session == .meeting && s.inMeeting) }

    // MARK: What the meeting's video carries (R114.4, R69.4, R69.6)

    /// The one answer to "what does the meeting's video carry". Every label, caption, the Home row, the video sender and the
    /// Zoom video on/off request read this and nothing else.
    enum MeetingVideo: Equatable {
        /// The plain camera picture (`ChannelCompositor.cameraOnly`, R29.1).
        case plainCamera
        /// Your scene: the program's own picture (the one renderer, R62), with the screen in it when one is shared.
        case yourScene
        /// No video: Zoom's own video is stopped and everyone sees your name.
        case off
    }

    static func meetingVideo(_ s: State) -> MeetingVideo {
        if s.showsScene { return .yourScene }
        // My scene is a way of SHARING (R138): with nothing shared the meeting gets the plain camera, whatever the choice says.
        // While a screen is shared it sends the scene, also with the camera off (R69.6): the screen is in the picture.
        if effective(s) == .inMyVideo, !s.sharesNothing { return .yourScene }
        return s.cameraOff ? .off : .plainCamera
    }

    /// Zoom's own video should be running (R114.2): anything but `.off`. The video sender, Stop video, the join and the
    /// import read this, so camera Off cannot take down a screen that is on air in the video.
    static func zoomVideoShouldBeOn(_ s: State) -> Bool { meetingVideo(s) != .off }

    enum ChannelPicture: Equatable {
        /// The plain camera picture (`ChannelCompositor.cameraOnly`, R29.1).
        case plainCamera
        /// The program output: the same frames the recording draws.
        case program
    }

    /// What the video channel carries: the scene's program once its first frame has arrived; until then (and for the plain
    /// camera or video off) the plain camera path, so no frame is ever black (R69.6).
    static func channelPicture(_ s: State, programHasFrame: Bool) -> ChannelPicture {
        meetingVideo(s) == .yourScene && programHasFrame ? .program : .plainCamera
    }

    /// The program is wanted by the meeting channel (a viewer, R62.2) while the meeting gets your scene.
    static func wantsProgram(_ s: State) -> Bool { s.inMeeting && meetingVideo(s) == .yourScene }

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
        case .asShare:
            guard shareChannelRunning else { return .none }
            return s.soundInMicrophone ? .microphone : .shareChannel
        }
    }

    /// Turning from One picture back to a share where the sound rides in the microphone either way: the microphone
    /// stays ours for the moment before the share is up, rather than being given back and taken again.
    static func keepsSoundRoute(_ s: State, wanted: SoundDestination, channelIdle: Bool, microphoneIsOurs: Bool) -> Bool {
        wanted == .none && s.inMeeting && s.soundInMicrophone && channelIdle && microphoneIsOurs && startsZoomShare(s)
    }

    // MARK: Words (R69.2, R69.3, R69.4)

    static let rowTitle = "How everyone sees it"
    static let chipValue = ShareDelivery.inMyVideo.title
    static let onAirLabel = "On air to everyone"
    static let cameraCaption = "The meeting sees your scene, with your screen in it."

    /// The row shows in Meeting mode while something is chosen to share. Share off: hidden, the choice kept for the next
    /// share; the meeting gets the plain camera meanwhile (R138).
    static func showsRow(_ s: State) -> Bool { s.session == .meeting && !s.sharesNothing }

    /// R106.1: the meeting's video is the program picture (without chat and reactions), so Home's Meeting tab shows that.
    static func meetingSeesProgram(_ s: State) -> Bool { s.session == .meeting && meetingVideo(s) == .yourScene }

    /// Home's Share chip: "In my video" when it is what everyone gets; otherwise the usual value.
    static func shareChipValue(_ s: State, usual: String) -> String {
        guard !s.sharesNothing, meetingSeesProgram(s) else { return usual }
        return chipValue
    }

    /// The Camera pop-out's caption: with In my video and a share, the meeting sees the scene with the screen in it.
    static func cameraCaption(_ s: State, usual: String) -> String {
        guard !s.sharesNothing, !s.cameraOff, meetingSeesProgram(s) else { return usual }
        return cameraCaption
    }

    /// The Recording panel's line: its cuts are live for everyone while a meeting carries your scene and Zoom's video is
    /// running (`videoStopped`: Zoom's own flag, which a stop by the owner, a co-host or Zoom sets).
    static func onAirLabel(_ s: State, videoStopped: Bool = false) -> String? {
        guard s.inMeeting, !videoStopped, meetingSeesProgram(s) else { return nil }
        return onAirLabel
    }

    // MARK: The picture's size (R69.4)

    /// One line in the log, once per start of In my video: what Zoom takes for the video channel.
    static func sizeLine(width: Int, height: Int) -> String {
        let name = height >= 1080 ? "1080p" : height >= 720 ? "720p" : "\(height)p"
        let note = height >= 1080 ? "" : height >= 720 ? " Zoom did not offer 1080p for this account or meeting." : " Zoom offered less than 720p, so shared text will be soft."
        return "My scene: the meeting gets \(width)x\(height) (\(name)).\(note)"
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
