//
//  ProgramCompositor.swift
//  Greenroom
//
//  The program: the picture the recording takes (docs/specs/studio-recording.md,
//  R12). It is a `StageFrameSink` on the Stage and a `StageFrameSource` for its
//  own sinks (the recorder, and the meeting's `ZoomVideoSender` when "Send to
//  the meeting too" is on), always 1920x1080 BGRA so a sink never sees a size
//  change.
//
//  Every shot, Me included (R54), is drawn on this class's own serial queue with
//  Core Image (`ShotDrawing`): `stageDidRender` only keeps the newest Stage frame
//  (it is the clock) and signals, so the Stage's render queue is never blocked
//  (R12.3). Me is the owner's camera picture, with the shared screen behind it
//  while they share; the Stage no longer draws a camera over the screen for it.
//
//  Sources:
//   - people and the share: the newest `PeopleFrame` (P2, planar I420), offered
//     from SDK threads. A frame older than `staleAfter` counts as no picture.
//   - the owner's camera and screen: the Stage's own layer feed
//     (`StageLayerFrame`: the raw camera buffer and the screen CIImage, references
//     only), attached whenever the program has a sink. The camera is the picture with
//     its look's background (Blur or an Image, R49.1); Only me / Off leave it out, and
//     then it is a name card (R13.2).
//
//  Layers (docs/specs/recording-layers.md) still come from the Stage's own layer feed,
//  but the recorder takes them from here: this class is a `StageLayerSource` and
//  relays each `StageLayerFrame` to its own layer sinks. It is queued behind the
//  program frame of the same tick on the program queue, so a layer never reaches the
//  writer before its own MP4 frame. The layer keeps the
//  Stage's stamp, and the program frame carries the same time.
//
//  The program attaches to the Stage only while it has a sink of its own, so a
//  Stage with nothing to feed keeps its early return.
//
//  One configuration (R62.3): every setting arrives as a `ProgramConfiguration` through `apply`, which
//  is idempotent (it does only what changed). Frames, people frames, chat and reactions are data and
//  have their own entries. Home's Recording preview (R62.1) is a preview sink (`addPreviewSink`): while
//  only previews watch, the program draws at the preview's rate, not the Stage's.
//

import AppKit
import Combine
import CoreImage
import CoreMedia
import CoreVideo
import Foundation

/// Where your own screen is in the room window\u{2019}s picture, frame by frame, for the whiteboard drawn over it.
final class RoomScreenBox: ObservableObject {
    static let shared = RoomScreenBox()
    /// A share of the picture, origin top-left; nil: your screen has no place in it. Main thread.
    @Published private(set) var box: CGRect?
    /// The render queue\u{2019}s.
    private var said: CGRect?
    /// The tile of what participants get in that picture, while your view has one (`RoomPictureTile`). Main thread.
    @Published private(set) var tile: CGRect?
    private var saidTile: CGRect?

    func putTile(_ rect: CGRect?) {
        guard rect != saidTile else { return }
        saidTile = rect
        DispatchQueue.main.async { self.tile = rect }
    }
    /// Where each person’s tile is in that picture, the same way; `SpeakerDwell.owner` is you (day 28). Main thread.
    @Published private(set) var people: [UInt32: CGRect] = [:]
    private var saidPeople: [UInt32: CGRect] = [:]

    static func people(in shot: ResolvedShot) -> [UInt32: CGRect] {
        let size = DirectorRules.programSize
        var out: [UInt32: CGRect] = [:]
        for box in shot.boxes where !box.role.isOverlay {
            let cells = box.role == .everyoneGrid
                ? DirectorRules.gridCells(of: box.sources, in: box.rect).map { ($0.source, $0.rect) }
                : box.sources.prefix(1).map { ($0, box.rect) }
            for (source, rect) in cells {
                let id: UInt32
                switch source {
                case .person(let who): id = who
                case .ownerCamera: id = SpeakerDwell.owner
                default: continue
                }
                out[id] = CGRect(x: rect.minX / size.width, y: rect.minY / size.height,
                                 width: rect.width / size.width, height: rect.height / size.height)
            }
        }
        return out
    }

    func putPeople(_ places: [UInt32: CGRect]) {
        guard places != saidPeople else { return }
        saidPeople = places
        DispatchQueue.main.async { self.people = places }
    }

    static func place(in shot: ResolvedShot) -> CGRect? {
        guard let rect = shot.boxes.first(where: { $0.sources.first == .ownerScreen })?.rect else { return nil }
        let size = DirectorRules.programSize
        return CGRect(x: rect.minX / size.width, y: rect.minY / size.height,
                      width: rect.width / size.width, height: rect.height / size.height)
    }

    func put(_ rect: CGRect?) {
        guard rect != said else { return }
        said = rect
        DispatchQueue.main.async { self.box = rect }
    }
}

final class ProgramCompositor: StageFrameSource, StageClockSink, StageLayerSource, StageLayerSink, StageDropCounting {
    typealias Upstream = StageFrameSource & StageLayerSource & StageScreenFeed

    let outputSize = DirectorRules.programSize
    let frameRate: Int
    /// A person or share frame older than this is no picture (the camera went off, they left).
    static let staleAfter: TimeInterval = 1.5

    /// A cut happened on the program: the shot now live and, for Active speaker, who is shown
    /// (`SpeakerDwell.owner` for the owner). Any thread; must return quickly.
    var onCut: ((Shot, UInt32?) -> Void)?

    /// R63.6: the layout and overlay style as the program draws them changed (and once at the first frame). Render queue; must
    /// return quickly. Nil: nobody wants it, so nothing is worked out.
    var onLayout: ((ProgramLayoutSnapshot) -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return layoutObserver }
        set { lock.lock(); layoutObserver = newValue; lastLayout = nil; lock.unlock() }   // a new observer is told the layout in force
    }
    private var layoutObserver: ((ProgramLayoutSnapshot) -> Void)?
    /// Under `lock`.
    private var lastLayout: ProgramLayoutSnapshot?

    private weak var upstream: Upstream?
    private let sinks = StageSinkList()
    /// R63.6: sinks that get the picture without chat and reactions (the recorder).
    private let cleanSinks = StageSinkList()
    /// R62.1: Home's preview (a small, slow feed). Counted for attachment, but a program that only they watch draws slowly.
    private let previewSinks = StageSinkList()
    /// R106.2: previews of what the meeting gets In my video: the picture without chat and reactions.
    private let cleanPreviewSinks = StageSinkList()
    /// A room\u{2019}s own view on this Mac (`RoomViews`) and the helpers\u{2019} preview: the program\u{2019}s picture, or yours while the
    /// recording is separate. Never recorded or put on the audience screen.
    private let myViewSinks = StageSinkList()
    /// The room window itself: as `myViewSinks`, but in the count down it shows what will be recorded (day 22).
    private let windowSinks = StageSinkList()
    /// Guests (`StageViewerSink`): as `cleanSinks`, but yours while the recording is separate.
    private let viewerSinks = StageSinkList()
    /// Who gets One picture (`StagePictureSink`); viewers while it is off.
    private let pictureSinks = StageSinkList()
    /// Under `lock`: One picture as it is now (nil: off), and who is in it when it has a layout of its own.
    private var onePicture: RoomOnePictureChoice?
    private var onePicturePeople: RoomShowing?
    /// Render queue only.
    private var pictureDraw = RoomPictureDraw()
    /// How many pictures were composed for One picture alone (the tests\u{2019}).
    var pictureDrawn: Int { lock.lock(); defer { lock.unlock() }; return pictureMade }
    private var pictureMade = 0
    private let layerSinks = StageLayerSinkList()
    /// A room\u{2019}s layout editor: the draft drawn over what is here now. Never recorded or shown to anyone else.
    private let draftSinks = StageSinkList()
    /// The layout in the Recording panel\u{2019}s Next (day 28): small and slow, never recorded or shown to anyone else.
    private let nextSinks = StageSinkList()
    static let nextSize = CGSize(width: 640, height: 360)
    static let nextFramesPerSecond = 10.0
    /// Render queue only: Next\u{2019}s own Auto, drawing and buffers, so none of the recording\u{2019}s is moved.
    private var nextAuto: (mode: RoomRecordingMode, auto: RoomAuto)?
    private let nextDrawing = ShotDrawing()
    private var nextPool: StageBufferPool?
    private var lastNextDraw: TimeInterval = 0
    private let nextPanels = RoomPanelFeed()
    /// Under `lock`: who is in that picture, and how many were drawn (the tests\u{2019}).
    private var nextPicture: RoomShowing?
    private var nextMade = 0
    var nextDrawn: Int { lock.lock(); defer { lock.unlock() }; return nextMade }
    /// The same for the audience screen\u{2019}s Next, where it is a layout of the room\u{2019}s own.
    let audienceNext = RoomAudienceNextDraw()
    /// The render queue\u{2019}s own: who the draft\u{2019}s "talking" parts hold.
    private var draftAuto = RoomAuto()
    private let queue = DispatchQueue(label: "greenroom.stage.program", qos: .userInteractive)
    private let context: CIContext
    private let pool: StageBufferPool?
    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    // All of this under `lock`.
    private let lock = NSLock()
    private var attachedToStage = false
    private var layersAttached = false
    private var shot: Shot = .myStage
    private var fadesOn = true
    /// R62.3: what `apply` last took; the next one does only what differs.
    private var applied: ProgramConfiguration?
    private var demoOverlays = false
    private var demoStartedAt: TimeInterval = 0
    private var lastPreviewDraw: TimeInterval = 0
    private var fadeFrom: (shot: Shot, sources: DirectorSources, cutAt: TimeInterval, duration: TimeInterval)?
    private var dwell = SpeakerDwell()
    /// R140: the one holder of the Everyone order (under `lock`); the previews and the take's layout read its pictures.
    private var seats = EveryoneSeats()
    /// R142: the scenes each preview renderer draws, so their people are asked for (under `lock`).
    private var previewShots: [ObjectIdentifier: [Shot]] = [:]
    private var latestSpeaker: UInt32?
    private var recentSpeakers: [UInt32] = []
    private var latestStage: (frame: CVPixelBuffer, time: CMTime)?
    private var layerFrame: StageLayerFrame?
    private var people: [UInt32: PeopleFrame] = [:]
    private var peopleSeen: [UInt32: TimeInterval] = [:]
    private var share: PeopleFrame?
    private var shareSeen: TimeInterval = 0
    /// The call\u{2019}s share picture while a direct guest\u{2019}s is up (`takesShareFrame`).
    private var passedShare: PeopleFrame?
    /// S18: the Projector's arrival call, while it is open (under `lock`).
    private var projectorArrival: (() -> Void)?
    /// R34: Camera 2's newest frame (BGRA from its own capture session) and when it came; stale like a person's.
    private var camera2: CVPixelBuffer?
    /// Under `lock`: it came while the second camera rested, so nobody looked for the person in it.
    private var camera2Resting = false
    private var camera2Seen: TimeInterval = 0
    /// R49.1: how two cameras sit in the camera picture (nil: the picture is one camera). Under `lock`.
    private var arrangement: CameraArrangement?
    /// R78: two cameras are to be drawn (the recorder's first frame waits for the second).
    var drawsTwoCameras: Bool { lock.lock(); defer { lock.unlock() }; return arrangement != nil || secondTile }
    /// Greenroom Rooms: the second camera has a tile of its own. Under `lock`.
    private var secondTile = false
    /// R60: how my camera is drawn over something, and the second camera's person mask (for a Cutout of Two). Under `lock`.
    private var cameraShape: RecordingCameraShape = .rounded
    private var camera2Mask: CVPixelBuffer?
    /// R123: the one Room, as the last configuration had it (who is here, who shares, my camera setting).
    private var room = Room()
    private var names: [UInt32: String] = [:]
    private var ownerName = "You"
    private var camera2Name: String?
    private var backlog = RenderBacklog()
    /// R21: the choices and the newest chat messages and reactions (arrival host times).
    private var overlaySettings = OverlaySettings()
    private var overlayMessages: [OverlayMessage] = []
    private var overlayReactions: [OverlayReaction] = []
    /// Greenroom Rooms: the reactions rising in the recording (under `lock`). Empty outside a room, and in one
    /// with its Recording switch off.
    private var roomFloats = RoomFloats()
    private var roomFloatsOn = false
    /// Which of them the room lets show, kept in the layout with the switch; nil outside a room.
    private var roomShown: RoomShownReactions?
    private let floatDrawing = OverlayDrawing()
    /// What your own view holds while the recording is another picture (under `lock`).
    private var myViewParts: RoomFloatParts?
    /// The newest Stage tick was drawn here (not passed through): its layer waits behind the picture.
    private var tickWasDrawn = false
    /// A room\u{2019}s question and join cards, laid last on each finished picture. Empty outside a room.
    var cards = RoomOverlay.pictures
    /// Under `lock`: whether the recording\u{2019}s picture, and your view\u{2019}s, has a part of its own for the question.
    private var placed = (recording: false, room: false)
    var questionParts: (recording: Bool, room: Bool) { lock.lock(); defer { lock.unlock() }; return placed }

    /// A room\u{2019}s chat and question cards for its own layouts; drawn on its own queue, and only when one is asked for.
    let roomPanels = RoomPanelFeed()
    /// The audience screen\u{2019}s cards: the same, with the lines it may show and the code to ask.
    private let audiencePanels: RoomPanelFeed = { let feed = RoomPanelFeed(faces: true); feed.arrives = true; return feed }()
    /// Under `lock`: the own layout the audience screen shows, the chat it may show (nil: the recording\u{2019}s), whether
    /// what was handed to the panels last, and who is in that picture.
    private var audienceLayout: RoomOwnLayout?
    private var audienceChat: [RoomChatLine]?
    private var audienceJoin: StageCards.Join?
    private var panelWords: (chat: [RoomChatLine], question: RoomPanelQuestion?, colours: RoomPersonColours) = ([], nil, .init())
    private var panelPeople: [RoomPanelPerson] = []
    private var audiencePicture: RoomShowing?
    /// Under `lock`. Day 29: takes each own-layout picture for the presenter\u{2019}s laptop that has the audience screen.
    private var laptopTake: RoomLaptopTaker?
    /// Render queue only.
    private var audienceView = RoomAudienceView(keepsPlaces: true)
    /// Render queue: the last shared screen the audience layout drew, kept while its place is held through a drop.
    private var audienceScreen: (share: PeopleFrame?, own: CIImage?) = (nil, nil)
    /// Under `lock`: the room\u{2019}s name, for the layout\u{2019}s empty screen.
    private var audienceName = ""
    private var audiencePool: (size: CGSize, pool: StageBufferPool?)?
    private var draftPool: (size: CGSize, pool: StageBufferPool?)?
    /// Render queue: what the last composed audience picture was made of, the picture, and when.
    private var audienceStill: RoomAudienceStill?
    private var audienceOffered: CVPixelBuffer?
    private var audienceDrawnAt: TimeInterval = 0
    /// How many pictures were composed for the audience screen alone (the tests\u{2019}).
    var audienceDrawn: Int { lock.lock(); defer { lock.unlock() }; return audienceMade }
    private var audienceMade = 0
    /// How many pictures of the recording were drawn (the tests\u{2019}).
    var recordingDrawn: Int { lock.lock(); defer { lock.unlock() }; return recordingMade }
    private var recordingMade = 0
    /// Example cards for the layout editor\u{2019}s empty parts; filled only while its picture is drawn.
    private let exampleCards = RoomPanelFeed()

    // Render queue only.
    private let drawing = ShotDrawing()
    /// The render queue's own.
    private var roomMotion = RoomStageLook.Motion()
    /// A room\u{2019}s two pictures and their Auto (`RoomViews`): the render queue\u{2019}s; the rest is under `lock`.
    private var roomViews = RoomViews()
    /// Your view\u{2019}s picture while the recording has its own.
    private var myPicture: RoomShowing?
    private var roomView: RoomViewChoice?
    private var talk = RoomTalking()
    private var hostMic: (() -> (dB: Double?, muted: Bool)?)?
    private var roomPicture: RoomShowing?
    private var roomReport: RoomViewReport?
    /// What the room\u{2019}s picture shows and why; told when it changes. Render queue.
    private var roomReported: ((RoomViewReport) -> Void)?

    init?(upstream: Upstream) {
        self.upstream = upstream
        frameRate = upstream.frameRate
        guard let pool = StageBufferPool(size: DirectorRules.programSize) else { return nil }
        self.pool = pool
        let options: [CIContextOption: Any] = [
            .cacheIntermediates: false,
            .workingColorSpace: sRGB,
            .outputColorSpace: sRGB,
        ]
        if let device = MTLCreateSystemDefaultDevice() {
            context = CIContext(mtlDevice: device, options: options)
        } else {
            context = CIContext(options: options)
        }
    }

    // MARK: The audience screen\u{2019}s own layout (any thread)

    /// The chat, the question put up and who is here, for own layouts\u{2019} parts.
    func setRoomPanels(chat: [RoomChatLine], question: RoomPanelQuestion?, colours: RoomPersonColours, people: [RoomPanelPerson] = []) {
        lock.lock(); defer { lock.unlock() }
        panelWords = (chat, question, colours)
        panelPeople = people
        roomPanels.set(chat: chat, question: question, colours: colours)
        roomPanels.set(people: people)
        nextPanels.set(chat: chat, question: question, colours: colours)
        nextPanels.set(people: people)
        feedAudiencePanels()
    }

    /// The room closed: no card and no words of it are kept for the next.
    func clearRoomPanels() {
        lock.lock(); defer { lock.unlock() }
        panelWords = ([], nil, .init())
        panelPeople = []
        roomPanels.clear()
        audiencePanels.clear()
        nextPanels.clear()
        audienceNext.set(nil)
        I420Conversion.letBuffersGo()
    }

    /// The own layout the audience screen shows; nil: nothing is made for it. `chat`: the lines that may be on that
    /// screen (nil: those the recording\u{2019}s parts have). `join`: the code to ask, nil while questions are off. It is
    /// composed only while the page in `RoomAudienceFeed` has an `.own` place.
    func setRoomAudience(_ layout: RoomOwnLayout?, chat: [RoomChatLine]?, join: StageCards.Join?, roomName: String = "") {
        lock.lock()
        audienceName = roomName
        // Another layout: what is in its chat is there already and does not arrive.
        if layout?.id != audienceLayout?.id { audiencePanels.clear() }
        let was = audienceLayout != nil
        audienceLayout = layout
        audienceChat = layout == nil ? nil : chat
        audienceJoin = layout == nil ? nil : join
        if layout != nil { feedAudiencePanels() } else if was { audiencePicture = nil; audiencePanels.clear() }
        lock.unlock()
        if layout == nil { RoomAudienceFeed.shared.dropOwn() }
        if was != (layout != nil) { syncAttachment() }
    }

    typealias RoomLaptopTaker = (ResolvedShot?, CGSize, CIImage, (ResolvedShot) -> CIImage) -> Void
    func setRoomLaptopTake(_ take: RoomLaptopTaker?) { lock.lock(); laptopTake = take; lock.unlock() }

    /// The code in use, so its picture is made once.
    var roomAudienceJoin: StageCards.Join? { lock.lock(); defer { lock.unlock() }; return audienceJoin }

    /// Under `lock`.
    private func feedAudiencePanels() {
        guard audienceLayout != nil else { return }
        let chat = audienceChat ?? panelWords.chat
        audiencePanels.set(chat: chat, question: panelWords.question, colours: panelWords.colours, join: audienceJoin)
        audiencePanels.set(people: panelPeople)
    }

    // MARK: StageFrameSource

    func addSink(_ sink: StageFrameSink) {
        if sink is StagePictureSink { pictureSinks.add(sink) }
        else if sink is StageViewerSink { viewerSinks.add(sink) }
        else if sink is StageOverlayFreeSink { cleanSinks.add(sink) }
        else { sinks.add(sink) }
        syncAttachment()
    }
    func removeSink(_ sink: StageFrameSink) {
        sinks.remove(sink); cleanSinks.remove(sink); viewerSinks.remove(sink); pictureSinks.remove(sink)
        syncAttachment()
    }

    /// "Participants see" One picture, or nil while it is a share or nothing of yours is shared. Any thread.
    func setOnePicture(_ choice: RoomOnePictureChoice?) {
        lock.lock(); defer { lock.unlock() }
        guard choice != onePicture else { return }
        onePicture = choice
        if choice == nil { onePicturePeople = nil }
    }

    /// R62.1: a sink that only previews the picture (Home). Hands it the same frames; the Stage is wanted while it is there.
    /// `chatAndReactions` false: the clean picture, the one the recorder and the meeting's video get (R106.2).
    func addPreviewSink(_ sink: StageFrameSink, chatAndReactions: Bool = true) {
        if chatAndReactions { previewSinks.add(sink) } else { cleanPreviewSinks.add(sink) }
        syncAttachment()
    }
    func removePreviewSink(_ sink: StageFrameSink) { previewSinks.remove(sink); cleanPreviewSinks.remove(sink); syncAttachment() }

    /// Draw rate while only previews watch (the preview sink takes about this many a second).
    static let previewOnlyFramesPerSecond = 15.0

    func addMyViewSink(_ sink: StageFrameSink) { myViewSinks.add(sink); syncAttachment() }
    func addRoomWindowSink(_ sink: StageFrameSink) { windowSinks.add(sink); syncAttachment() }
    func addRoomDraftSink(_ sink: StageFrameSink) { draftSinks.add(sink); syncAttachment() }
    func addRoomNextSink(_ sink: StageFrameSink) { nextSinks.add(sink); syncAttachment() }
    func removeRoomNextSink(_ sink: StageFrameSink) { nextSinks.remove(sink); syncAttachment() }
    func addAudienceNextSink(_ sink: StageFrameSink) { audienceNext.sinks.add(sink); syncAttachment() }
    func removeAudienceNextSink(_ sink: StageFrameSink) { audienceNext.sinks.remove(sink); syncAttachment() }
    func removeRoomDraftSink(_ sink: StageFrameSink) {
        draftSinks.remove(sink)
        if draftSinks.isEmpty { exampleCards.clear() }
        syncAttachment()
    }
    func removeMyViewSink(_ sink: StageFrameSink) { myViewSinks.remove(sink); windowSinks.remove(sink); syncAttachment() }

    // MARK: StageLayerSource (handed to the Stage)

    /// A room\u{2019}s choice of what to show; nil leaves the shot\u{2019}s own people and places. Any thread.
    func setRoomView(_ view: RoomViewChoice?, report: @escaping (RoomViewReport) -> Void) {
        lock.lock(); defer { lock.unlock() }
        roomReported = report
        guard view != roomView else { return }
        roomView = view
        if view == nil { roomPicture = nil; myPicture = nil; roomReport = nil; audiencePicture = nil; exampleCards.clear() }
    }

    /// A call room: how to read your own microphone (any thread); nil otherwise.
    func setHostMic(_ read: (() -> (dB: Double?, muted: Bool)?)?) {
        lock.lock(); hostMic = read; lock.unlock()
    }

    func addLayerSink(_ sink: StageLayerSink) { layerSinks.add(sink); syncAttachment() }
    func removeLayerSink(_ sink: StageLayerSink) { layerSinks.remove(sink); syncAttachment() }

    /// Frames the program never drew because a newer Stage frame replaced them while it was busy
    /// (R12.3). Always 0 on My stage, which forwards every frame. Any thread.
    var framesMerged: Int { lock.lock(); defer { lock.unlock() }; return backlog.merged }

    // MARK: Controls (any thread)

    /// R62.3: the one way every setting reaches the program. Idempotent: a configuration equal to the last one does nothing,
    /// otherwise only what differs is taken. `shotFade` is how a changed `shot` arrives: nil is a hard cut (the very next frame
    /// is the new shot); a number is a cross-fade of that length (R35.4: 0.5 s for the Fade button, `DirectorRules.fadeSeconds`
    /// for the rest, R13.4). Either way every frame is a whole picture: the fade mixes two complete pictures, never a half-drawn
    /// one. Any thread.
    func apply(_ config: ProgramConfiguration, shotFade: TimeInterval? = DirectorRules.fadeSeconds) {
        lock.lock()
        guard config != applied else { lock.unlock(); return }
        applied = config
        fadesOn = config.speakerFades
        cameraShape = config.cameraShape
        arrangement = config.arrangement
        overlaySettings = config.overlays
        if config.demoOverlays, !demoOverlays { demoStartedAt = ProcessInfo.processInfo.systemUptime }
        demoOverlays = config.demoOverlays
        room = config.room
        names = config.names
        ownerName = config.ownerName
        camera2Name = config.camera2Name
        secondTile = config.secondTile
        // R123 (P1): the last share picture is held while the Room has someone's share; the share ending drops it.
        if let held = share, !ProgramFreshnessRules.takesShareFrame(room: room, source: held.userID) { passedShare = held }
        if !ProgramFreshnessRules.keepsShareFrame(room: room, frameSource: share?.userID) { share = nil; shareSeen = 0 }
        // A still screen sends little: the call\u{2019}s last picture comes back with the call\u{2019}s share.
        if let kept = passedShare, ProgramFreshnessRules.takesShareFrame(room: room, source: kept.userID) {
            if share == nil, ProgramFreshnessRules.keepsShareFrame(room: room, frameSource: kept.userID) { share = kept }
            passedShare = nil
        }
        lock.unlock()
        cut(to: config.shot, fadeSeconds: shotFade)
    }

    /// The configuration last applied (nil before the first). Any thread.
    var appliedConfiguration: ProgramConfiguration? { lock.lock(); defer { lock.unlock() }; return applied }

    private func cut(to next: Shot, fadeSeconds: TimeInterval?) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        guard next != shot else { lock.unlock(); return }
        let before = currentSources(now: now)
        if let fadeSeconds, fadeSeconds > 0 { fadeFrom = (shot, before, now, fadeSeconds) } else { fadeFrom = nil }
        shot = next
        let shown = dwell.shown
        lock.unlock()
        syncAttachment()
        if DirectorRules.notesShotEvent(.shotChanged, shot: next) { onCut?(next, shown) }
    }

    /// What the previews draw from: the newest frames, the same ones the program uses (never mutates
    /// the program's state; any thread). Nil before the Stage has made a frame.
    func previewInputs() -> ShotDrawing.Inputs? {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock(); defer { lock.unlock() }
        guard latestStage != nil else { return nil }
        let fresh = people.filter { now - (peopleSeen[$0.key] ?? 0) < Self.staleAfter }
        let shareFrame = ProgramFreshnessRules.drawsShareFrame(room: room, hasFrame: share != nil, frameSource: share?.userID) ? share : nil
        return ShotDrawing.Inputs(sources: currentSources(now: now), people: fresh,
                                  share: shareFrame, camera2: freshCamera2(now: now), arrangement: arrangement, layers: layerFrame, cameraShape: cameraShape, camera2Mask: camera2Mask, now: now, names: drawnNames, ownerName: ownerName, camera2Name: camera2Name,
                                  overlay: overlayFrame(now: now))
    }

    // MARK: Overlays (R21)

    /// The chat messages that qualified (`OverlayRules.admit`), each stamped with its arrival. Replaces the list. Any thread.
    func setChat(_ messages: [OverlayMessage]) {
        lock.lock()
        overlayMessages = Array(messages.suffix(40))
        lock.unlock()
    }

    /// A meeting ended or a new one starts: no chat message and no reaction of the old one stays.
    func clearOverlays() {
        lock.lock(); overlayMessages = []; overlayReactions = []; lock.unlock()
    }

    /// A room\u{2019}s rising reactions, drawn into the previews of the recording and into no file (a take draws them
    /// from its own data). `recording`: the room\u{2019}s recording switch, kept in the take\u{2019}s layout timeline. Any thread.
    func setRoomFloats(_ floats: RoomFloats, recording: Bool, shown: RoomShownReactions? = nil) {
        lock.lock(); roomFloats = floats; roomFloatsOn = recording; roomShown = shown; lock.unlock()
    }

    /// What is in the recorded picture, or in your own view, for reactions rising over it on the audience screen.
    func roomPictureParts(mine: Bool) -> RoomFloatParts? {
        lock.lock(); defer { lock.unlock() }
        return mine ? myViewParts ?? lastLayout?.floatParts : lastLayout?.floatParts
    }

    private static func floatParts(_ shot: ResolvedShot) -> RoomFloatParts {
        var parts = RoomFloatParts()
        for box in shot.boxes where box.role != .reactions {
            if box.role == .chat || box.picture?.hasPrefix("panel:") == true { parts.words.append(box.rect) }
            else if box.sources.contains(where: { $0 == .share || $0 == .ownerScreen || $0 == .stage }) { parts.content.append(box.rect) }
            else if !box.sources.isEmpty { parts.cameras.append(box.rect) }
            else if box.picture != nil { parts.content.append(box.rect) }
        }
        return parts
    }

    /// The preview of the recording with them rising in it, as a take shows them, with or without one running.
    /// Nil with none up.
    private func risingPreview(over image: CIImage, _ snap: Snapshot) -> CIImage? {
        lock.lock(); let floats = roomFloats; let on = roomFloatsOn; let parts = lastLayout?.floatParts; lock.unlock()
        guard !floats.risen.isEmpty, !previewSinks.isEmpty else { return nil }
        let began = cleanSinks.live().lazy.compactMap({ ($0 as? StageTakeSink)?.takeBegan }).first
        let canvas = DirectorRules.programSize
        let risen = RoomFloatRules.shown(floats.preview(began: began, on: on), at: snap.now, canvas: canvas, parts: parts ?? RoomFloatParts())
        guard !risen.isEmpty else { return nil }
        return floatDrawing.floats(risen, canvas: canvas, scale: image.extent.width / canvas.width, over: image)
    }

    private func deliverPreview(_ buffer: CVPixelBuffer, of image: CIImage, _ snap: Snapshot, pool: StageBufferPool,
                                inRoom: Bool) {
        guard let up = risingPreview(over: image, snap), let own = pool.make() else {
            return previewSinks.deliver(buffer, at: snap.stageTime)
        }
        context.render(up, to: own, bounds: CGRect(origin: .zero, size: outputSize), colorSpace: sRGB)
        PictureKit.saysItsColours(own, inRoom)
        previewSinks.deliver(own, at: snap.stageTime)
    }

    func noteReaction(_ reaction: OverlayReaction) {
        lock.lock()
        overlayReactions.append(reaction)
        let keep = RisingReactionRules.history
        if overlayReactions.count > keep { overlayReactions.removeFirst(overlayReactions.count - keep) }
        lock.unlock()
    }

    /// R25.6: the overlay as the recording would draw it right now, for Home's Recording preview. Nil without a meeting
    /// chat (Record, Stage). Any thread.
    func overlayPreviewFrame() -> OverlayFrame? {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock(); defer { lock.unlock() }
        guard overlaySettings.available else { return nil }
        if demoOverlays { return OverlayDemoRules.frame(settings: overlaySettings, secondsSinceStart: now - demoStartedAt) }
        return OverlayFrame(settings: overlaySettings, messages: overlayMessages, reactions: overlayReactions, now: now)
    }

    /// The overlays as they are at `now` (under `lock`), nil without a meeting chat. Not yet cut to a scene: each scene
    /// drawn from it applies `OverlaySettings.effective` itself (R133, `ShotDrawing.applyOverlays`).
    private func overlayFrame(now: TimeInterval) -> OverlayFrame? {
        guard overlaySettings.available else { return nil }
        // R62.4: before a meeting the program draws the looping sample itself (preview only: the flag is false for a take).
        let frame = demoOverlays
            ? OverlayDemoRules.frame(settings: overlaySettings, secondsSinceStart: now - demoStartedAt)
            : OverlayFrame(settings: overlaySettings, messages: overlayMessages, reactions: overlayReactions, now: now)
        return frame
    }

    /// Who spoke most recently, newest first (the ids Zoom gave; the owner is `SpeakerDwell.owner`).
    var recentSpeakerIDs: [UInt32] { lock.lock(); defer { lock.unlock() }; return recentSpeakers }

    var currentShot: Shot { lock.lock(); defer { lock.unlock() }; return shot }

    /// Who Active speaker is showing right now (after the dwell); nil before anyone spoke. Any thread.
    var shownSpeaker: UInt32? { lock.lock(); defer { lock.unlock() }; return dwell.shown }

    /// R142: the scenes a preview renderer draws now (none: it stopped).
    func setPreviewShots(_ shots: [Shot], for key: ObjectIdentifier) {
        lock.lock(); previewShots[key] = shots.isEmpty ? nil : shots; lock.unlock()
    }

    /// R142: who the pictures draw right now, for the people feed's plan: the scene on air, `next` (lined up), the
    /// speakers and the previews, resolved against the same sources the drawing uses. Any thread.
    func peopleDemand(next: Shot?) -> PeopleFeedRules.Demand {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock(); defer { lock.unlock() }
        let sources = currentSources(now: now)
        var demand = PeopleFeedRules.demand(onAir: shot, next: next, previews: previewShots.values.flatMap { $0 },
                                            sources: sources, pending: latestSpeaker,
                                            onCamera: room.others.filter(\.cameraOn).map(\.id), present: Set(room.others.map(\.id)))
        if var drawn = roomDrawn(sources, roomPicture) {
            // Whoever is in either picture: the recording\u{2019}s, and yours while somebody looks at it.
            if !myViewSinks.isEmpty || !windowSinks.isEmpty || !viewerSinks.isEmpty || !pictureSinks.isEmpty,
               let yours = roomDrawn(sources, myPicture) {
                for one in yours {
                    if let at = drawn.firstIndex(where: { $0.id == one.id }) {
                        if one.height > drawn[at].height { drawn[at] = one }
                    } else {
                        drawn.append(one)
                    }
                }
            }
            // And the audience screen\u{2019}s own layout.
            // The audience screen\u{2019}s own layout, and One picture\u{2019}s.
            for one in (roomDrawn(sources, audiencePicture) ?? []) + (roomDrawn(sources, onePicturePeople) ?? []) {
                if let at = drawn.firstIndex(where: { $0.id == one.id }) {
                    if one.height > drawn[at].height { drawn[at] = one }
                } else {
                    drawn.append(one)
                }
            }
            demand.onAir = drawn
        }
        demand.onAir.removeAll { $0.id == RoomSecondTile.id }
        // Next\u{2019}s people, last in line: nobody on air is asked for smaller for them.
        if !nextSinks.isEmpty, roomView?.next != nil {
            let third = Self.nextSize.height / outputSize.height
            demand = PeopleFeedRules.adding((roomDrawn(sources, nextPicture) ?? []).filter { $0.id != RoomSecondTile.id }
                .map { .init(id: $0.id, height: $0.height * third) }, to: demand)
        }
        if !audienceNext.sinks.isEmpty, let want = audienceNext.wanted {
            let scale = RoomAudienceNextDraw.size(of: want.page).height / want.page.height
            demand = PeopleFeedRules.adding((roomDrawn(sources, audienceNext.picture) ?? []).filter { $0.id != RoomSecondTile.id }
                .map { .init(id: $0.id, height: $0.height * scale) }, to: demand)
        }
        return demand
    }

    /// A person's or the share's newest frame (the P2 feed's `onFrame`, SDK threads).
    /// Who the program has a live picture of. Any thread.
    func peopleWithPictures() -> Set<UInt32> {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock(); defer { lock.unlock() }
        return Set(people.keys.filter { now - (peopleSeen[$0] ?? 0) < Self.staleAfter })
    }

    func offer(_ frame: PeopleFrame) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        if !frame.isShare { people[frame.userID] = frame; peopleSeen[frame.userID] = now }
        else if ProgramFreshnessRules.takesShareFrame(room: room, source: frame.userID) { share = frame; shareSeen = now }
        else { passedShare = frame }
        let arrival = frame.isShare ? projectorArrival : nil
        lock.unlock()
        arrival?()   // S18: a screen someone else shares reaches the audience screen on arrival too
    }

    /// Each person's newest picture, for a second place that draws them (the rooms people screen). Any thread.
    func newestPeopleFrames() -> [UInt32: PeopleFrame] {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock(); defer { lock.unlock() }
        return people.filter { now - (peopleSeen[$0.key] ?? 0) < Self.staleAfter }
    }

    // MARK: The Projector's own feed (S18, R54.8)

    /// The Projector opened its window on this program: `arrival` is called (any thread, return at once) whenever a new
    /// screen picture may have come (the owner's capture frame, a change of the presenter's picture or cards, a shared
    /// frame), and the owner's own screen is captured at up to 60 fps while it is on. The program and the recording are
    /// not touched: they read on the Stage's tick at 30.
    func startProjectorFeed(arrival: @escaping () -> Void) {
        lock.lock(); projectorArrival = arrival; lock.unlock()
        upstream?.setScreenArrival(arrival)
        upstream?.setScreenFastCapture(true)
        PresentationFeed.shared.setArrivalObserver(arrival)
    }

    func stopProjectorFeed() {
        lock.lock(); projectorArrival = nil; lock.unlock()
        upstream?.setScreenArrival(nil)
        upstream?.setScreenFastCapture(false)
        PresentationFeed.shared.setArrivalObserver(nil)
    }

    /// The screen slot's newest picture straight from the Stage (not the last tick's). Any thread.
    func projectorScreen() -> CIImage? { upstream?.currentScreen()?.image }

    /// R34.4: Camera 2's newest frame (its own capture queue). A frame older than `staleAfter` counts as no picture.
    func offerCamera2(_ buffer: CVPixelBuffer, mask: CVPixelBuffer? = nil, resting: Bool = false) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock(); defer { lock.unlock() }
        // One that was on its way as the program started to look again: a cutout would show the whole picture.
        if resting && attachedToStage { return }
        camera2 = buffer; camera2Mask = mask; camera2Seen = now; camera2Resting = resting
    }

    /// Whether anybody takes the cameras\u{2019} pictures now, as the Stage judges it for the first one. Any thread.
    var camerasAreSeen: Bool { (upstream as? StageCompositor)?.camerasAreSeen() ?? true }

    /// Camera 2 closed: its last frame is let go.
    func clearCamera2() {
        lock.lock(); camera2 = nil; camera2Mask = nil; camera2Seen = 0; lock.unlock()
    }

    /// Under `lock`.
    private func freshCamera2(now: TimeInterval) -> CVPixelBuffer? {
        // R83.1: the one rule for a usable picture (black frames never get here: `SecondCamera` drops them).
        CameraPictureRules.hasUsablePicture(age: camera2 == nil ? nil : now - camera2Seen, looksBlack: false) ? camera2 : nil
    }

    /// The people feed stopped: nothing it gave is held any longer.
    func clearPeople() {
        lock.lock()
        people = [:]; peopleSeen = [:]; passedShare = nil; share = nil; shareSeen = 0
        lock.unlock()
    }

    /// Zoom's active-audio ids (the owner as `SpeakerDwell.owner`). Silence keeps the last speaker.
    /// `judged`: from the app\u{2019}s own listening to the direct guests\u{2019} sound. True when a room should log an empty list.
    @discardableResult
    func noteActiveSpeakers(_ ids: [UInt32], judged: Bool = false) -> Bool {
        var logs = false
        lock.lock()
        if judged { talk.heardFromSound(ids) } else { logs = talk.listed(ids, at: ProcessInfo.processInfo.systemUptime) }
        lock.unlock()
        follow(ids)
        return logs
    }

    /// The meeting\u{2019}s own lists so far, and how many were empty.
    /// Whose sound is on right now, as the room's picture hears it.
    func roomSounding() -> Set<UInt32> {
        lock.lock(); defer { lock.unlock() }
        return talk.talking(at: ProcessInfo.processInfo.systemUptime)
    }
    var talkingLists: (all: Int, empty: Int) { lock.lock(); defer { lock.unlock() }; return (talk.lists, talk.emptyLists) }

    /// One block of one person\u{2019}s sound from the meeting. Any thread.
    func noteVoiceSound(_ id: UInt32, _ samples: [Float]) {
        let loud = RoomTalking.isLoud(samples)
        lock.lock(); talk.voice(id, loud: loud, at: ProcessInfo.processInfo.systemUptime); lock.unlock()
    }

    /// One block of the meeting\u{2019}s sound together. Any thread.
    func noteMixedSound(_ samples: [Float]) {
        let loud = RoomTalking.isLoud(samples)
        lock.lock(); talk.mixed(loud: loud, at: ProcessInfo.processInfo.systemUptime); lock.unlock()
    }

    private func follow(_ ids: [UInt32]) {
        guard let first = ids.first else { return }
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        latestSpeaker = first
        for id in ids.reversed() { recentSpeakers.removeAll { $0 == id }; recentSpeakers.insert(id, at: 0) }
        if recentSpeakers.count > 12 { recentSpeakers.removeLast(recentSpeakers.count - 12) }
        let cut = feedDwell(now: now)
        let shotNow = shot
        lock.unlock()
        if let cut, DirectorRules.notesShotEvent(.speakerChanged, shot: shotNow) { onCut?(shotNow, cut) }
    }

    /// Detach from the Stage and drop everything held.
    func stop() {
        lock.lock()
        latestStage = nil; layerFrame = nil
        people = [:]; peopleSeen = [:]; passedShare = nil; share = nil
        camera2 = nil; camera2Seen = 0
        talk = RoomTalking(); roomPicture = nil; myPicture = nil; roomReport = nil; audiencePicture = nil
        seats = EveryoneSeats()
        lock.unlock()
        detachFromStage()
    }

    // MARK: Attachment

    private func syncAttachment() {
        lock.lock()
        let wantsStage = !sinks.isEmpty || !cleanSinks.isEmpty || !viewerSinks.isEmpty || !pictureSinks.isEmpty || !previewSinks.isEmpty
            || !cleanPreviewSinks.isEmpty || !myViewSinks.isEmpty || !windowSinks.isEmpty || !draftSinks.isEmpty
            || !nextSinks.isEmpty || !audienceNext.sinks.isEmpty
            || audienceLayout != nil
        // The Stage's layer feed is wanted whenever a drawn shot (or a fade out of one) may use the owner's
        // camera and screen, and whenever a layer sink of ours (the recorder) needs it relayed; My stage
        // with no such sink never asks the Stage for it.
        // R54: Me is drawn here from the owner's camera and screen, so the feed is wanted whenever there is a sink.
        let wantsLayers = wantsStage
        let attachStage = wantsStage && !attachedToStage
        let detachStage = !wantsStage && attachedToStage
        let attachLayers = wantsLayers && !layersAttached
        let detachLayers = !wantsLayers && layersAttached
        attachedToStage = wantsStage
        layersAttached = wantsLayers
        if detachLayers { layerFrame = nil }
        // Looking again: a rested second camera\u{2019}s picture is not drawn; its next one, with its mask, is moments away.
        if attachStage, camera2Resting { camera2 = nil; camera2Mask = nil; camera2Seen = 0; camera2Resting = false }
        lock.unlock()
        if attachStage { upstream?.addSink(self) }
        if attachLayers { upstream?.addLayerSink(self) }
        if detachLayers { upstream?.removeLayerSink(self) }
        if detachStage { upstream?.removeSink(self); lock.lock(); latestStage = nil; lock.unlock() }
    }

    private func detachFromStage() {
        lock.lock()
        let hadStage = attachedToStage, hadLayers = layersAttached
        attachedToStage = false; layersAttached = false
        lock.unlock()
        if hadLayers { upstream?.removeLayerSink(self) }
        if hadStage { upstream?.removeSink(self) }
    }

    // MARK: StageFrameSink (the Stage's render queue)
    // A `StageClockSink`: only the time is read here. Reading the Stage\u{2019}s pixels needs that mark taken off.

    func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) {
        lock.lock()
        // Only previews watch: draw at their rate, not the Stage's (R62.2, the preview costs little).
        if sinks.isEmpty, cleanSinks.isEmpty, viewerSinks.isEmpty, pictureSinks.isEmpty, audienceLayout == nil {
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastPreviewDraw < 1 / Self.previewOnlyFramesPerSecond { lock.unlock(); return }
            lastPreviewDraw = now
        }
        latestStage = (frame, time)
        tickWasDrawn = true
        let arrival = backlog.arrive()
        lock.unlock()
        if arrival == .render { queue.async { [self] in renderLoop() } }
    }

    // MARK: StageLayerSink (the Stage's render queue)

    func stageDidCompose(_ frame: StageLayerFrame) {
        lock.lock()
        layerFrame = frame
        let drawn = tickWasDrawn
        // R64.1: Camera 2 raw with its mask, only while the camera is in the picture and two cameras are drawn. A room\u{2019}s
        // second camera has a tile of its own: it needs your camera on, not a picture from the first.
        var frame = frame
        let twoDrawn = secondTile ? room.owner.cameraOn : frame.camera != nil && arrangement != nil
        if twoDrawn, let two = freshCamera2(now: ProcessInfo.processInfo.systemUptime) {
            frame.camera2 = two
            frame.camera2Mask = camera2Mask
        }
        // R148: only for someone who reads the layers, and only in a meeting.
        if room.rosterKnown, !layerSinks.isEmpty { frame.meeting = meetingPictures(now: ProcessInfo.processInfo.systemUptime) }
        lock.unlock()
        switch DirectorRules.layerRelay(tickWasDrawn: drawn) {
        case .now:
            layerSinks.deliver(frame)
        case .afterProgramFrame:
            // The program queue is serial: this block runs after the render pass its own tick started
            // (or the pass already running that takes this tick's frame as the newest), so the layer
            // follows the picture, or follows its drop.
            queue.async { [self] in layerSinks.deliver(frame) }
        }
    }

    /// R148 (under `lock`): the pictures the drawing would use now, by the same freshness rules, and who is on air.
    /// Reads only what the feed already holds: nothing more is asked of Zoom.
    private func meetingPictures(now: TimeInterval) -> MeetingLayerPictures {
        var out = MeetingLayerPictures()
        out.people = people.filter { $0.key != SpeakerDwell.owner && now - (peopleSeen[$0.key] ?? 0) < Self.staleAfter }
            .map(\.value)
        out.share = ProgramFreshnessRules.drawsShareFrame(room: room, hasFrame: share != nil, frameSource: share?.userID) ? share : nil
        var known = names
        for person in room.others { known[person.id] = person.name }
        known[SpeakerDwell.owner] = nil
        out.names = known
        out.ownerName = ownerName
        let sources = currentSources(now: now)
        out.onAir = Set((roomDrawn(sources, roomPicture) ?? PeopleFeedRules.drawn(shot, sources)).map(\.id))
        return out
    }

    /// Under `lock`: whose pictures a room\u{2019}s `picture` draws, and how tall.
    private func roomDrawn(_ sources: DirectorSources, _ picture: RoomShowing?) -> [PeopleFeedRules.Drawn]? {
        guard sources.look != nil, let picture else { return nil }
        let empty = ResolvedShot(background: ShotStandard.background, boxes: [], fellBackToStage: false)
        return RoomStageLook.place(picture, sources, over: empty).boxes.compactMap { box in
            guard case .person(let id)? = box.sources.first else { return nil }
            return PeopleFeedRules.Drawn(id: id, height: box.rect.height)
        }
    }

    /// What a room\u{2019}s pictures are chosen from (render queue). Nil: not a room\u{2019}s choice, the shot decides.
    private func roomInputs(_ sources: DirectorSources, now: TimeInterval) -> (RoomAuto.Inputs, separate: Bool)? {
        lock.lock(); let readMic = hostMic; lock.unlock()
        let mic = readMic?()
        lock.lock()
        if let mic { talk.host(dB: mic.dB, muted: mic.muted, at: now) }
        guard sources.look != nil, let view = roomView else {
            roomPicture = nil
            myPicture = nil
            lock.unlock()
            return nil
        }
        var inputs = RoomAuto.Inputs()
        inputs.others = room.others.map(\.id).filter { !room.hidden.contains($0) }
        if sources.people.contains(RoomSecondTile.id) { inputs.others.append(RoomSecondTile.id) }
        inputs.sounding = talk.talking(at: now, muted: room.muted)
        inputs.cameraOff = Set(room.others.filter { !$0.cameraOn }.map(\.id))
        inputs.screen = sources.shareOn || sources.ownerScreenOn
        inputs.sharer = sources.shareOn ? sources.sharer : (sources.ownerScreenOn ? SpeakerDwell.owner : nil)
        if let laptop = view.laptop, !sources.shareOn, sources.ownerScreenOn {
            inputs.laptop = laptop
            inputs.sharer = nil
        }
        inputs.mode = view.mode
        inputs.own = view.own
        inputs.alwaysIncludeMe = view.alwaysIncludeMe
        inputs.names = drawnNames.merging(room.others.map { ($0.id, $0.name) }) { _, new in new }
        lock.unlock()
        return (inputs, view.separate)
    }

    /// Keeps who each picture shows, and tells the panel about the recording\u{2019}s. Render queue.
    private func keep(recording result: RoomAuto.Result, mine: RoomShowing?) {
        var report = RoomViewReport(sentence: result.sentence, shown: result.picture.shown, backToAuto: result.backToAuto,
                                    differs: mine != nil && mine != result.picture)
        report.cutouts = result.picture.layout?.cutouts(placed: result.picture.placed) ?? RoomCutouts()
        lock.lock(); let ofOnePicture = onePicture?.layout?.cutouts() ?? RoomCutouts(); lock.unlock()
        report.cutouts = report.cutouts.or(ofOnePicture)
        let now = ProcessInfo.processInfo.systemUptime
        roomPanels.heard(result.talking, at: now)
        audiencePanels.heard(result.talking, at: now)
        nextPanels.heard(result.talking, at: now)
        lock.lock()
        roomPicture = result.picture
        myPicture = mine
        if let audienceLayout { report.cutouts = report.cutouts.or(audienceLayout.cutouts(placed: audiencePicture?.placed)) }
        // What the editor\u{2019}s draft cuts out, only while somebody looks at it.
        if !draftSinks.isEmpty, let draft = roomView?.draft { report.cutouts = report.cutouts.or(draft.cutouts()) }
        if result.backToAuto { roomView?.mode = .auto }
        let changed = report != roomReport
        roomReport = report
        let tell = roomReported
        lock.unlock()
        if changed { tell?(report) }
    }

    // MARK: Render (own queue)

    private func renderLoop() {
        while true {
            renderOnce()
            lock.lock()
            let again = backlog.finished()
            lock.unlock()
            if !again { return }
        }
    }

    private struct Snapshot {
        var stageTime: CMTime
        var shot: Shot
        var fade: (shot: Shot, sources: DirectorSources, cutAt: TimeInterval, duration: TimeInterval)?
        var inputs: ShotDrawing.Inputs
        var now: TimeInterval
        var fadesOn: Bool
        var settings: OverlaySettings
        var wantsLayout: Bool
    }

    private func snapshot() -> (Snapshot?, speakerCut: UInt32?) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock(); defer { lock.unlock() }
        guard let stage = latestStage else { return (nil, nil) }
        let cutFrom = dwell.shown
        let cut = feedDwell(now: now)
        // A speaker change on Active speaker fades like any cut.
        var fade = fadeFrom
        if cut != nil, shot.followsSpeaker, fadesOn {
            var old = currentSources(now: now)
            old.speaker = cutFrom
            fade = (shot, old, now, DirectorRules.fadeSeconds)
            fadeFrom = fade
        }
        if let f = fade, ShotFade.mix(cutAt: f.cutAt, now: now, fadesOn: true, duration: f.duration) >= 1 { fade = nil; fadeFrom = nil }
        let fresh = people.filter { now - (peopleSeen[$0.key] ?? 0) < Self.staleAfter }
        let shareFrame = ProgramFreshnessRules.drawsShareFrame(room: room, hasFrame: share != nil, frameSource: share?.userID) ? share : nil
        let inputs = ShotDrawing.Inputs(sources: currentSources(now: now), people: fresh,
                                        share: shareFrame, camera2: freshCamera2(now: now), arrangement: arrangement, layers: layerFrame, cameraShape: cameraShape, camera2Mask: camera2Mask, now: now, names: drawnNames, ownerName: ownerName, camera2Name: camera2Name,
                                        overlay: overlayFrame(now: now))
        let snap = Snapshot(stageTime: stage.time, shot: shot, fade: fade, inputs: inputs, now: now, fadesOn: fadesOn,
                            settings: overlaySettings, wantsLayout: layoutObserver != nil)
        return (snap, cut != nil && shot.followsSpeaker ? cut : nil)
    }

    private func renderOnce() {
        let (taken, speakerCut) = snapshot()
        if let speakerCut { onCut?(taken?.shot ?? .activeSpeaker, speakerCut) }
        guard var snap = taken, let pool, let buffer = pool.make() else { return }
        snap.inputs.panels = { [roomPanels] in roomPanels.image($0, size: $1, host: $2) }
        // A laptop shown over a guest\u{2019}s share: the screen in the picture is the laptop\u{2019}s.
        lock.lock()
        let laptopInFront = roomView?.laptopOverGuest == true && snap.inputs.sources.ownerScreenOn
        lock.unlock()
        if laptopInFront { snap.inputs.sources.shareOn = false }
        let inRoom = snap.inputs.sources.look != nil
        // What the room\u{2019}s window shows: the whiteboard there is drawn over your screen\u{2019}s place in it.
        var inWindow: ResolvedShot?
        // While your view has the tile of what participants get: your window\u{2019}s picture, and the one in the tile.
        var tiled: (window: ResolvedShot, sent: ResolvedShot)?
        defer {
            let tile = tiled.flatMap { RoomPictureTile.place(in: $0.window) }
            RoomScreenBox.shared.putTile(tile)
            RoomScreenBox.shared.put(tile.map { RoomPictureTile.screen(of: tiled?.sent, in: $0) }
                ?? inWindow.flatMap(RoomScreenBox.place))
            RoomScreenBox.shared.putPeople(inWindow.map(RoomScreenBox.people) ?? [:])
        }
        // A room's tiles move to their new places; everywhere else a change of shot cross-fades.
        var image: CIImage
        var chosen: RoomShowing?
        // What the room\u{2019}s pictures were chosen from, for the editor\u{2019}s draft too.
        var live: RoomAuto.Inputs?
        // A picture with the question in a part of its own does not also have it as a card on top.
        var placedQuestion = (recording: false, mine: false, peeked: false)
        func hasQuestion(_ shot: ResolvedShot) -> Bool {
            shot.boxes.contains { $0.picture == RoomPanelKind.question.key } && roomPanels.isShowing(.question)
        }
        // Your view, only when it is not the recording\u{2019}s picture.
        var mine: CIImage?
        // The room window, only while it shows something else than your view (the count down, and the way back).
        var peeked: CIImage?
        // Only while the audience screen shows an own layout is anything below made for it.
        lock.lock()
        let audienceWanted = audienceLayout
        if audienceWanted == nil || !inRoom { audiencePicture = nil }
        lock.unlock()
        let audiencePage = audienceWanted == nil || !inRoom ? nil : RoomAudienceFeed.shared.ownPage
        if audiencePage == nil { audienceView = RoomAudienceView(keepsPlaces: true); audiencePool = nil; audienceScreen = (nil, nil) }
        lock.lock(); let one = inRoom ? onePicture : nil; lock.unlock()
        // A layout of its own is a third picture, made only while somebody takes it.
        var third: (picture: RoomShowing, shot: ResolvedShot)?
        // My view without the room\u{2019}s cards, when it is not the recording\u{2019}s: an own layout that waits shows it.
        var roomPlain: CIImage?
        if inRoom {
            let sources = snap.inputs.sources
            var target = ShotDesignRules.resolve(snap.shot, sources)
            if let (inputs, separate) = roomInputs(sources, now: snap.now) {
                let base = target
                live = inputs
                third = one.flatMap { pictureSinks.isEmpty ? nil : pictureDraw.step($0, inputs, snap.inputs.sources, now: snap.now) }
                // The picture participants get, while it goes to anybody, is a tile of your own view. Not over a
                // screen somebody else shares.
                var tile: ((RoomShowing) -> (showing: RoomShowing, shot: ResolvedShot))?
                if one != nil, !pictureSinks.isEmpty, !windowSinks.isEmpty, !sources.shareOn {
                    let inIt = Set((third?.picture ?? roomPicture)?.shown ?? []).intersection([RoomSecondTile.id])
                    tile = { mine in
                        let showing = RoomPictureTile.showing(mine, others: inputs.others, inIt: inIt)
                        return (showing, RoomPictureTile.shot(RoomStageLook.place(showing, sources, over: base)))
                    }
                }
                let both = roomViews.step(inputs, separate: separate, now: snap.now, tile: tile) {
                    RoomStageLook.place($0, sources, over: base)
                }
                chosen = both.recording.result.picture
                inWindow = roomViews.window?.shot ?? both.mine.shot
                if tile != nil, let window = roomViews.window?.shot { tiled = (window, third?.shot ?? both.recording.shot) }
                keep(recording: both.recording.result, mine: separate ? both.mine.result.picture : nil)
                image = drawing.picture(of: both.recording.shot, snap.inputs)
                if audiencePage != nil, both.mine.shot != both.recording.shot {
                    roomPlain = drawing.picture(of: both.mine.shot, snap.inputs)
                }
                placedQuestion.recording = hasQuestion(both.recording.shot)
                // A second composition only while somebody takes it and it differs.
                if tile == nil, !windowSinks.isEmpty, let window = roomViews.window, window.shot != both.mine.shot {
                    placedQuestion.peeked = hasQuestion(window.shot)
                    peeked = drawing.picture(of: window.shot, snap.inputs)
                }
                let own = both.mine.shot == both.recording.shot ? nil : Self.floatParts(both.mine.shot)
                lock.lock(); myViewParts = own; lock.unlock()
                if !myViewSinks.isEmpty || !windowSinks.isEmpty || !viewerSinks.isEmpty || !pictureSinks.isEmpty,
                   both.mine.shot != both.recording.shot {
                    placedQuestion.mine = hasQuestion(both.mine.shot)
                    mine = drawing.picture(of: both.mine.shot, snap.inputs)
                }
            } else {
                let moved = roomMotion.step(target, now: snap.now)
                inWindow = moved
                image = drawing.picture(of: moved, snap.inputs)
            }
        } else {
            roomMotion = RoomStageLook.Motion()
            roomViews.still()
            image = drawing.picture(for: snap.shot, snap.inputs)
        }
        if !inRoom, let fade = snap.fade {
            let mix = ShotFade.mix(cutAt: fade.cutAt, now: snap.now, fadesOn: true, duration: fade.duration)
            if mix < 1 {
                var oldSnap = snap
                oldSnap.inputs.sources = fade.sources
                let old = drawing.picture(for: fade.shot, oldSnap.inputs)
                let faded = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(mix))])
                image = faded.composited(over: old)
            }
        }
        // A room\u{2019}s cards go last on each finished picture, at one moment, and on none that is put inside another.
        let shownAt = ProcessInfo.processInfo.systemUptime
        func carded(_ picture: CIImage, question: Bool, join: Bool = true) -> CIImage {
            guard inRoom else { return picture }
            return cards.over(picture.cropped(to: CGRect(origin: .zero, size: outputSize)),
                              at: shownAt, question: question, join: join) ?? picture
        }
        lock.lock(); placed = (placedQuestion.recording, placedQuestion.mine); lock.unlock()
        if snap.wantsLayout {
            // R148: how two cameras sit in the camera picture, so a take composes "My camera" with both.
            var twoCameras: String?
            if case .both(let arrangement) = CameraPictureRules.pane(arrangement: snap.inputs.arrangement,
                                                                     firstHasPicture: snap.inputs.layers?.camera != nil,
                                                                     secondHasPicture: snap.inputs.camera2 != nil) {
                twoCameras = arrangement.rawValue
            }
            var layout = ProgramLayoutSnapshot.make(shot: snap.shot, sources: snap.inputs.sources, settings: snap.settings,
                                                    cameraShape: snap.inputs.cameraShape,
                                                    look: snap.inputs.layers?.scene.background,
                                                    lookImage: snap.inputs.layers?.scene.backgroundImage,
                                                    cameraArrangement: twoCameras,
                                                    drawn: chosen.map {
                                                        RoomStageLook.place($0, snap.inputs.sources, over: ShotDesignRules.resolve(snap.shot, snap.inputs.sources))
                                                    })
            if snap.inputs.sources.people.contains(RoomSecondTile.id) { layout.secondName = snap.inputs.names[RoomSecondTile.id] }
            lock.lock()
            layout.floats = roomFloatsOn ? true : nil
            layout.reactionsShown = roomShown
            let changed = layout != lastLayout
            if changed { lastLayout = layout }
            let observer = layoutObserver
            lock.unlock()
            if changed { observer?(layout) }
        }
        // R63.6: the recorder gets the picture without chat and reactions. With nothing to draw the one render serves everyone;
        // otherwise a second render adds the overlays for the viewers (the meeting's sender, the previews).
        // R133: whether the scene on air has anything to draw, with its own boxes; if not, one render serves everyone.
        let overlaid = snap.inputs.overlay.map {
            OverlayRules.hasContent($0.effective(regions: ShotDrawing.overlayRegions(snap.shot, snap.inputs.sources)))
        } ?? false
        // The window has a picture of its own: the count down\u{2019}s, or the one with the tile.
        let ownWindow = peeked != nil || tiled != nil
        /// `made`, with its cards, to all who show it as it is. `inner` is the same without them: for one who puts it
        /// inside another picture, and, where the rules say so, the recording\u{2019}s without the join card.
        func hand(_ list: StageSinkList, _ made: CVPixelBuffer, inner: CIImage, carries: Bool, question: Bool) {
            guard carries else { return list.deliver(made, at: snap.stageTime) }
            var bare: CVPixelBuffer?, unjoined: CVPixelBuffer?
            func drawn(_ picture: CIImage) -> CVPixelBuffer? {
                guard let own = pool.make() else { return nil }
                context.render(picture, to: own, bounds: CGRect(origin: .zero, size: outputSize), colorSpace: sRGB)
                PictureKit.saysItsColours(own, inRoom)
                return own
            }
            for sink in list.live() {
                var out = made
                if sink is StageInnerSink {
                    bare = bare ?? drawn(inner)
                    out = bare ?? made
                } else if sink is StageTakeSink, !RoomOverlayRules.joinCardInRecording {
                    unjoined = unjoined ?? drawn(carded(inner, question: question, join: false))
                    out = unjoined ?? made
                }
                sink.stageDidRender(out, at: snap.stageTime)
            }
        }
        let wantsViewers = !sinks.isEmpty || !previewSinks.isEmpty || (mine == nil && (!myViewSinks.isEmpty || (!ownWindow && !windowSinks.isEmpty)))
        let cleanRect = CGRect(origin: .zero, size: outputSize)
        func toMyView(_ picture: CVPixelBuffer, inner: CIImage, carries: Bool, question: Bool) {
            hand(myViewSinks, picture, inner: inner, carries: carries, question: question)
            if !ownWindow { windowSinks.deliver(picture, at: snap.stageTime) }
        }
        if let live, !draftSinks.isEmpty { drawDraft(live, snap, pool: pool) }
        // After the recording and every viewer\u{2019}s picture is handed on.
        defer { if let live, !nextSinks.isEmpty { drawNext(live, snap) } }
        defer {
            if let live, !audienceNext.sinks.isEmpty {
                lock.lock()
                let words = (panelWords.chat, panelWords.question, panelWords.colours, panelPeople)
                lock.unlock()
                audienceNext.draw(live, sources: snap.inputs.sources, inputs: snap.inputs, now: snap.now, time: snap.stageTime,
                                  words: words, context: context, colorSpace: sRGB)
            }
        }
        // A room whose recording has its own layout: until something takes it (the recorder, the audience screen), it
        // is composed for its places but not drawn. Without that layout `mine` is nil and it is always drawn.
        if one?.layout == nil { pictureDraw = RoomPictureDraw() }
        lock.lock(); onePicturePeople = third?.picture; lock.unlock()
        // One picture that is the recording\u{2019}s.
        let sendsRecording = one != nil && third == nil && !pictureSinks.isEmpty
        // With the tile up, your window is not one of those who read the recording\u{2019}s buffer.
        let drawsRecording = (mine == nil && (tiled == nil || !viewerSinks.isEmpty || !myViewSinks.isEmpty)) || !sinks.isEmpty || !cleanSinks.isEmpty || !previewSinks.isEmpty || !cleanPreviewSinks.isEmpty
            || audiencePage != nil || sendsRecording
        // The picture participants are sent, without its cards: for the tile.
        var sent: CIImage?
        if drawsRecording {
            let question = !placedQuestion.recording
            let top = carded(image, question: question)
            let carries = top !== image
            context.render(top, to: buffer, bounds: cleanRect, colorSpace: sRGB)
            PictureKit.saysItsColours(buffer, inRoom)
            lock.lock(); recordingMade += 1; lock.unlock()
            if let live, let audiencePage, let audienceWanted {
                drawAudience(audienceWanted, on: audiencePage, live, snap, recording: chosen, buffer: buffer,
                             bare: !carries, plain: image, room: roomPlain)
            }
            hand(cleanSinks, buffer, inner: image, carries: carries, question: question)
            if mine == nil { viewerSinks.deliver(buffer, at: snap.stageTime) }
            if sendsRecording || (one == nil && mine == nil) { pictureSinks.deliver(buffer, at: snap.stageTime) }
            if sendsRecording { sent = image }
            cleanPreviewSinks.deliver(buffer, at: snap.stageTime)
            if overlaid, wantsViewers, let second = pool.make() {
                let drawn = drawing.applyOverlays(to: image, snap.inputs.overlay, shot: snap.shot, sources: snap.inputs.sources)
                let shown = carded(drawn, question: question)
                context.render(shown, to: second, bounds: cleanRect, colorSpace: sRGB)
                PictureKit.saysItsColours(second, inRoom)
                sinks.deliver(second, at: snap.stageTime)
                deliverPreview(second, of: shown, snap, pool: pool, inRoom: inRoom)
                if mine == nil { toMyView(second, inner: drawn, carries: shown !== drawn, question: question) }
            } else {
                sinks.deliver(buffer, at: snap.stageTime)
                deliverPreview(buffer, of: top, snap, pool: pool, inRoom: inRoom)
                if mine == nil { toMyView(buffer, inner: image, carries: carries, question: question) }
            }
        }
        if let third, let out = pool.make() {
            let picture = drawing.picture(of: third.shot, snap.inputs)
            // A part of its own for the question: not on top as well.
            context.render(carded(picture, question: !hasQuestion(third.shot)), to: out, bounds: cleanRect, colorSpace: sRGB)
            PictureKit.saysItsColours(out, inRoom)
            lock.lock(); pictureMade += 1; lock.unlock()
            pictureSinks.deliver(out, at: snap.stageTime)
            sent = picture
        }
        // Made only as often as your window takes it: it is a picture more than without the tile.
        if let tiled, let sent, windowSinks.live().contains(where: { ($0 as? StagePreviewSink)?.isDue ?? true }),
           let own = pool.make() {
            var inputs = snap.inputs
            inputs.pictures[.share] = sent
            var picture = drawing.picture(of: tiled.window, inputs)
            if overlaid { picture = drawing.applyOverlays(to: picture, inputs.overlay, shot: snap.shot, sources: inputs.sources) }
            let held = third.map { hasQuestion($0.shot) } ?? placedQuestion.recording
            context.render(carded(picture, question: !held && !hasQuestion(tiled.window)), to: own, bounds: cleanRect, colorSpace: sRGB)
            PictureKit.saysItsColours(own, inRoom)
            windowSinks.deliver(own, at: snap.stageTime)
        }
        if let peeked, let own = pool.make() {
            let drawn = overlaid ? drawing.applyOverlays(to: peeked, snap.inputs.overlay, shot: snap.shot, sources: snap.inputs.sources)
                : peeked
            context.render(carded(drawn, question: !placedQuestion.peeked), to: own, bounds: cleanRect, colorSpace: sRGB)
            PictureKit.saysItsColours(own, inRoom)
            windowSinks.deliver(own, at: snap.stageTime)
        }
        guard let mine else { return }
        func rendered(_ picture: CIImage) -> CVPixelBuffer? {
            guard let own = pool.make() else { return nil }
            context.render(picture, to: own, bounds: cleanRect, colorSpace: sRGB)
            PictureKit.saysItsColours(own, inRoom)
            return own
        }
        let question = !placedQuestion.mine
        var clean: CVPixelBuffer?
        if !viewerSinks.isEmpty || (one == nil && !pictureSinks.isEmpty), let made = rendered(carded(mine, question: question)) {
            clean = made
            viewerSinks.deliver(made, at: snap.stageTime)
            if one == nil { pictureSinks.deliver(made, at: snap.stageTime) }
        }
        guard !myViewSinks.isEmpty || (!ownWindow && !windowSinks.isEmpty) else { return }
        // With nothing to draw over it, the guests\u{2019} render serves this Mac too.
        let drawn = overlaid ? drawing.applyOverlays(to: mine, snap.inputs.overlay, shot: snap.shot, sources: snap.inputs.sources)
            : mine
        let shown = carded(drawn, question: question)
        if let own = overlaid ? rendered(shown) : clean ?? rendered(shown) {
            toMyView(own, inner: drawn, carries: shown !== drawn, question: question)
        }
    }

    /// The audience screen\u{2019}s own layout, handed to `RoomAudienceFeed`. `recording` and `buffer`: the recorder\u{2019}s
    /// picture, which serves as it is when it shows the same parts, at the same shape, with nothing extra on it
    /// (`bare`). No chat and reactions and no room cards are ever laid over this one.
    private func drawAudience(_ layout: RoomOwnLayout, on page: CGSize, _ live: RoomAuto.Inputs, _ snap: Snapshot,
                              recording: RoomShowing?, buffer: CVPixelBuffer, bare: Bool, plain: CIImage, room: CIImage?) {
        lock.lock()
        let take = laptopTake, name = audienceName
        var filled: Set<RoomLayoutRole> = []
        var colours = RoomPersonColours()
        if !RoomPanelFeed.open(audienceChat ?? panelWords.chat, host: "", colours: &colours).isEmpty { filled.insert(.chat) }
        if panelWords.question?.text.isEmpty == false { filled.insert(.question) }
        if audienceJoin != nil { filled.insert(.code) }
        if !panelPeople.isEmpty { filled.insert(.list) }
        lock.unlock()
        audiencePanels.set(onSand: RoomGround(word: layout.ground) == .sand)
        // The recording\u{2019}s picture serves only with nothing of the layout empty: it has no placeholders.
        if take == nil, bare, page == outputSize, recording?.kind == .own, !layout.audienceOnly, RoomAudienceView.same(recording?.layout, layout),
           RoomPlaceholder.nothingEmpty(layout, placed: recording?.placed ?? [:], filled: filled),
           // The audience\u{2019}s chat is bubbles: with any, the two part.
           !layout.parts.contains(where: { $0.known == .chat && audiencePanels.chatParts(
               size: RoomStageLook.pixels($0.rect, on: page).size, host: snap.inputs.sources.look?.owner ?? "") }) {
            lock.lock(); audiencePicture = recording; lock.unlock()
            audienceView = RoomAudienceView(keepsPlaces: true)
            RoomAudienceFeed.shared.offerOwn(buffer)
            return
        }
        let sources = snap.inputs.sources
        let made = audienceView.step(layout, live, sources, on: page, background: ShotStandard.background, now: snap.now,
                                     filled: filled)
        lock.lock(); audiencePicture = made?.picture; lock.unlock()
        // It waits for a screen: my view, as the recording would be.
        if made == nil, room == nil, bare {
            take?(nil, page, CIImage(cvPixelBuffer: buffer), { _ in CIImage(cvPixelBuffer: buffer) })
            RoomAudienceFeed.shared.offerOwn(buffer)
            return
        }
        let size = made == nil ? outputSize : page
        var inputs = snap.inputs
        if let made {
            inputs.canvas = page
            inputs.roomName = name
            inputs.panels = { [audiencePanels] in audiencePanels.image($0, size: $1, host: $2) }
            if live.screen {
                audienceScreen = (snap.inputs.share, snap.inputs.layers?.screen)
            } else if made.shot.boxes.contains(where: { $0.sources.first.map(RoomStageLook.isScreen) == true }) {
                inputs.share = audienceScreen.share
                inputs.pictures[.ownerScreen] = audienceScreen.own
            } else {
                audienceScreen = (nil, nil)
            }
        }
        // Nothing of it has changed and the screen still has it: nothing is composed, so the screen is not drawn. A
        // laptop that is sent the picture is sent every one.
        let still = take != nil ? nil : made.flatMap {
            RoomAudienceStill($0.shot, inputs, page: page, panels: audiencePanels)
        }
        if let still, still == audienceStill, snap.now - audienceDrawnAt < RoomAudienceStill.longest,
           RoomAudienceFeed.shared.newestOwn === audienceOffered { return }
        if size != outputSize, audiencePool?.size != size { audiencePool = (size, StageBufferPool(size: size)) }
        guard let own = (size == outputSize ? pool : audiencePool?.pool)?.make() else { return }
        audienceStill = still
        audienceOffered = own
        audienceDrawnAt = snap.now
        let picture: CIImage
        if let made {
            picture = drawing.picture(of: made.shot, inputs)
            take?(made.shot, page, picture, { [drawing] in drawing.picture(of: $0, inputs) })
        } else {
            picture = room ?? plain
            take?(nil, size, picture, { _ in picture })
        }
        context.render(picture, to: own, bounds: CGRect(origin: .zero, size: size), colorSpace: sRGB)
        PictureKit.saysItsColours(own, true)
        lock.lock(); audienceMade += 1; lock.unlock()
        RoomAudienceFeed.shared.offerOwn(own)
    }

    /// The editor\u{2019}s canvas: the draft as the recording would draw it now, with a named tile for what is not here.
    private func drawDraft(_ live: RoomAuto.Inputs, _ snap: Snapshot, pool: StageBufferPool) {
        let sources = snap.inputs.sources
        lock.lock(); let draft = roomView?.draft; lock.unlock()
        guard let draft else { return }
        // An audience layout\u{2019}s draft is drawn at its screen\u{2019}s shape; a recording\u{2019}s is the program\u{2019}s.
        let page = draft.canvasShape.map(RoomStageLook.page(shape:)) ?? outputSize
        if page != outputSize, draftPool?.size != page { draftPool = (page, StageBufferPool(size: page)) }
        if page == outputSize { draftPool = nil }
        guard let own = (page == outputSize ? pool : draftPool?.pool)?.make() else { return }
        var inputs = live
        inputs.mode = draft.mode
        inputs.own = draft
        inputs.editing = true
        let picture = draftAuto.step(inputs, now: snap.now).picture
        var shot = RoomStageLook.place(picture, sources, over: ShotDesignRules.resolve(snap.shot, sources))
        if draft.canvasShape != nil {
            shot = ResolvedShot(background: shot.background,
                                boxes: RoomStageLook.ownBoxes(draft, picture, sources, on: page, audience: true),
                                fellBackToStage: false, ground: RoomGround.colour(draft.ground))
        }
        // Examples are for this picture alone: no other one is given them.
        RoomExamples.fill(exampleCards)
        var drawn = snap.inputs
        drawn.examples = { [exampleCards] in exampleCards.image($0, size: $1, host: "") }
        drawn.canvas = page
        context.render(drawing.picture(of: shot, drawn), to: own, bounds: CGRect(origin: .zero, size: page), colorSpace: sRGB)
        PictureKit.saysItsColours(own, true)
        draftSinks.deliver(own, at: snap.stageTime)
    }

    /// What the recording would show if Next were switched to now.
    private func drawNext(_ live: RoomAuto.Inputs, _ snap: Snapshot) {
        lock.lock(); let view = roomView; lock.unlock()
        guard let view, let mode = view.next else {
            nextAuto = nil
            lock.lock(); nextPicture = nil; lock.unlock()
            return
        }
        // A little under the interval: a tick that is a hair early is not skipped.
        guard snap.now - lastNextDraw >= 0.95 / Self.nextFramesPerSecond else { return }
        lastNextDraw = snap.now
        if nextPool == nil { nextPool = StageBufferPool(size: Self.nextSize) }
        guard let own = nextPool?.make() else { return }
        // It starts from what has been heard, as a switch would.
        var auto = nextAuto.flatMap { $0.mode == mode ? $0.auto : nil } ?? roomViews.heard
        var inputs = live
        inputs.mode = mode
        inputs.own = nil
        if case .own(let id) = mode { inputs.own = view.layouts.first { $0.id == id } }
        inputs.alwaysIncludeMe = view.alwaysIncludeMe
        let result = auto.step(inputs, now: snap.now)
        nextAuto = (mode, auto)
        // What it shows dropped for a moment (the panel waits 2 s): the last picture stands.
        // A layout still waiting for a screen is drawn as what would be recorded.
        if result.backToAuto { return }
        let picture = result.picture
        let sources = snap.inputs.sources
        let shot = RoomStageLook.place(picture, sources, over: ShotDesignRules.resolve(snap.shot, sources))
        lock.lock(); nextPicture = picture; lock.unlock()
        // A cutout is drawn with the masks the recording already has (`snap.inputs`); none is asked for on Next\u{2019}s account.
        var drawn = snap.inputs
        drawn.panels = { [nextPanels] in nextPanels.image($0, size: $1, host: $2) }
        let scale = Self.nextSize.width / outputSize.width
        let image = nextDrawing.picture(of: shot, drawn).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        context.render(image, to: own, bounds: CGRect(origin: .zero, size: Self.nextSize), colorSpace: sRGB)
        PictureKit.saysItsColours(own, true)
        lock.lock(); nextMade += 1; lock.unlock()
        nextSinks.deliver(own, at: snap.stageTime)
    }

    // MARK: Sources (under `lock`)

    /// The dwelled speaker, fed with the newest one. Returns the newly shown speaker when it changed.
    private func feedDwell(now: TimeInterval) -> UInt32? {
        let before = dwell.shown
        dwell.feed(speaker: latestSpeaker, at: now)
        return dwell.shown != before ? dwell.shown : nil
    }

    /// R84: the shot on air with what the drawing resolves it against right now: the sources, the camera's shape and how many
    /// pictures the camera draws. Read from the program itself, so the preview's arranger outlines come from the very values
    /// the drawing uses (`ShotOutlineRules.outlines`). Any thread.
    struct OnAir {
        var shot: Shot
        var sources: DirectorSources
        var cameraShape: RecordingCameraShape
        var cameraCount: Int
    }

    func onAirNow(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> OnAir {
        lock.lock(); defer { lock.unlock() }
        let pane = CameraPictureRules.pane(arrangement: arrangement, firstHasPicture: layerFrame?.camera != nil,
                                           secondHasPicture: freshCamera2(now: now) != nil)
        var count = 1
        if case .both = pane { count = 2 }
        return OnAir(shot: shot, sources: currentSources(now: now), cameraShape: cameraShape, cameraCount: count)
    }

    private func currentSources(now: TimeInterval) -> DirectorSources {
        // R123: one rule (`ProgramFreshnessRules`) for what exists (the Room) and what has a picture (held here).
        var sources = ProgramFreshnessRules.sources(room: room, live: .init(
            sharePictureHeld: share != nil, ownerScreenOn: layerFrame?.screen != nil, camera2On: freshCamera2(now: now) != nil,
            speaker: dwell.shown, recent: recentSpeakers,
            chatOn: overlaySettings.available, reactionsOn: overlaySettings.available), seats: &seats)
        if hasSecondTile(sources, now: now) {
            sources.people.append(RoomSecondTile.id)
            sources.everyone?.append(RoomSecondTile.id)
        }
        return sources
    }

    /// In a room only, with your camera on and a picture from the second one: no black box, no tile without one.
    private func hasSecondTile(_ sources: DirectorSources, now: TimeInterval) -> Bool {
        secondTile && sources.look != nil && room.owner.cameraOn && freshCamera2(now: now) != nil
    }

    private var drawnNames: [UInt32: String] {
        guard secondTile else { return names }
        var out = names
        out[RoomSecondTile.id] = CameraPictureRules.secondCardName(camera2Name)
        return out
    }

    /// The second camera's newest fresh picture, for a room's windows and audience screen. Any thread.
    func newestSecondCamera() -> CVPixelBuffer? {
        lock.lock(); defer { lock.unlock() }
        return secondTile && room.owner.cameraOn ? freshCamera2(now: ProcessInfo.processInfo.systemUptime) : nil
    }

    /// R123 (P1): a picture of someone else's share has arrived (and the share has not ended since).
    var sharePictureArrived: Bool { lock.lock(); defer { lock.unlock() }; return share.map { ProgramFreshnessRules.frameIsOfTheShare(room: room, frameSource: $0.userID) } ?? false }
}
