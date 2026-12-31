//
//  PresenterPeer.swift
//  Greenroom
//
//  One WebRTC connection to one presenter page (docs/specs/stage-webrtc.md). The page offers, this answers; ICE is
//  trickled both ways through `onSignal`. The page opens three data channels: `control` (JSON, both ways), `upload`
//  (a PDF in chunks) and `slides` (PNG pictures out, in chunks); each is wired into the SAME handlers the local page
//  uses (`PresentationFeed.goTo/loadPDF/slidePNG`, `PresenterChannel` for the cards). The picture takes one of two roads
//  (S15, the page says which on `control`): steady H.264 on a fourth data channel `video` (chunks reassembled by
//  `PresenterVideoAssembler`, decoded by `WifiCamDecoder`, the phone camera's VideoToolbox decoder), or the video track
//  (`PresenterVideoRenderer`), the fallback. All state lives on `queue`; libwebrtc's callbacks hop onto it.
//
import CoreImage
import CoreVideo
import Foundation
import WebRTC

/// The live numbers of the presenter's picture for the Stage console's Presenter card. Its own small object, so only the
/// view that observes it redraws on a tick; the peer reads `watchers` (off the main thread) to poll fast only while the
/// console is on screen.
@MainActor
final class PresenterVideoMonitor: ObservableObject {
    static let shared = PresenterVideoMonitor()
    @Published private(set) var quality: StageConsoleRules.VideoQuality?
    private static let lock = NSLock()
    private nonisolated(unsafe) static var count = 0
    nonisolated static var watchers: Int { lock.lock(); defer { lock.unlock() }; return count }
    func watch(_ on: Bool) { Self.lock.lock(); Self.count = max(0, Self.count + (on ? 1 : -1)); Self.lock.unlock() }
    func set(_ q: StageConsoleRules.VideoQuality?) { if q != quality { quality = q } }
    /// S16: a sharp still is on the screen (the Presenter line adds "sharp still").
    @Published private(set) var sharp = false
    func setSharp(_ on: Bool) { if sharp != on { sharp = on } }
    /// S17: "Connection: great · 18 Mbps · same Wi-Fi" once the page has checked; nil until then and after the link closes.
    @Published private(set) var connection: String?
    /// The check's verdict, for the Presenter card's Connection fact (`PresenterCardRules.connection`).
    @Published private(set) var verdict: ConnectionCheckRules.Verdict?
    func setConnection(_ line: String?, verdict: ConnectionCheckRules.Verdict? = nil) {
        if connection != line { connection = line }
        if self.verdict != verdict { self.verdict = verdict }
    }
}

final class PresenterPeer: NSObject, @unchecked Sendable {
    enum Event {
        case connected, disconnected, failed, deckCountWanted
        /// Their screen's picture started arriving, or they stopped showing it (Greenroom Rooms puts it up by itself).
        case picture(Bool)
        /// Day 13: what their page can say about showing the audience screen itself.
        case big(StageBigReport)
        /// Day 29, a room: they hid their screen, or show it again.
        case hidden(Bool)
        /// Day 27: a word of the chat with the room. `.can(false)` too when the line to the page goes.
        case chat(StageChatWord)
        /// Day 28: a piece or a word on the chat's `files` channel.
        case file(StageFileEvent)
        /// Day 27: their computer sound started, stopped or ended (`PresenterSoundCore` has what was said).
        case sound
    }

    /// One factory for the process (it owns libwebrtc's threads).
    static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        return RTCPeerConnectionFactory()
    }()

    /// Day 27, a room: this laptop's computer sound is taken. Such a connection has a factory of its own, whose sound device
    /// is ours (nothing plays by itself); the video factories are the ones `factory` has.
    let takesSound: Bool
    private var soundDevice: PresenterSoundDevice?
    private var soundFactory: RTCPeerConnectionFactory?
    private var soundSaid = (has: false, on: false)   // queue: what the page said

    /// Which presenter slot this connection is (1 to 4, `HotSwitchRules`). With one presenter it is always 1.
    let slot: Int
    /// Hot switch (stage-webrtc S28): only the peer ON AIR feeds the screen slot, the cards, the host's slide and the console's numbers.
    /// A peer that stands by keeps its newest picture (`lastFrame`, for a thumbnail and an instant switch) and the words the page said
    /// that touch the feed (`pendingFeed`), and replays them the moment it goes on air. Set from outside at once, never queued.
    private let onAir = LockedBox<Bool>(true)
    private let lastFrame = LockedBox<CIImage?>(nil)
    /// The page said its screen is gone (`screen` `none`) and has not said it is back: frames that still arrive are not kept or shown.
    private let screenGone = LockedBox<Bool>(false)
    /// The page pressed Stop and has not said hello again.
    private let stoppedSharing = LockedBox<Bool>(false)
    private let pictured = LockedBox<Bool>(false)

    private func setPictured(_ on: Bool) {
        guard pictured.load() != on else { return }
        pictured.store(on)
        onEvent(.picture(on))
    }
    private let queue = DispatchQueue(label: "greenroom.stage.rtc", qos: .userInitiated)
    private let work = DispatchQueue(label: "greenroom.stage.rtc.work", qos: .userInitiated)
    private let onSignal: (StageSignal.Payload) -> Void
    private let onEvent: (Event) -> Void
    private let log: (String) -> Void

    private var pc: RTCPeerConnection?
    private var pendingCandidates: [RTCIceCandidate] = []
    private var hasRemoteDescription = false
    private var closed = false
    private var track: RTCVideoTrack?
    private var renderer: PresenterVideoRenderer?
    private var channels: [String: RTCDataChannel] = [:]
    private var handlers: [String: ChannelHandler] = [:]
    private var control: Outbox?
    private var slides: Outbox?
    private var videoOut: Outbox?
    /// Stage S15.10: what this connection's page has been told about the host's slide (a new peer starts afresh).
    private var hostLink = HostSlideRules.Link()
    private var stillParts = StillAssembler()
    /// Join to first picture, for the log (set when the presenter joined; `hello` starts each share's clock).
    private let firstPicture: LockedBox<FirstPictureClock>
    private var probe = ConnectionProbe()
    private var videoPath: PresenterVideoPath = .track
    private var assembler = PresenterVideoAssembler()
    private var decoder: WifiCamDecoder?
    private let dataStats = LockedBox(PresenterDataStats())
    private var lastKeyAsk = Date.distantPast
    private var pageStats: StagePageStats?
    private var statsTimer: DispatchSourceTimer?
    private var lastSample: (at: Date, sample: PresenterVideoSample)?
    private var lastLogged = Date.distantPast
    private var upload = StageUploadAssembler()
    private var uploadFile: FileHandle?
    private var uploadURL: URL?
    private var uploadBusy = false
    /// The PDF behind the deck on screen. It outlives a connection: the page that reconnects keeps its slides without
    /// sending the file again. Replaced by the next upload, deleted when Stage mode is left (`folder` is removed).
    private static let keptPDF = NSLock()
    private static var lastPDF: URL?
    /// What the page said last (`pdf` or `stream`); only logged and kept for the tests of the harness.
    private(set) var mode: String?

    static var folder: URL { AppIdentity.temporaryFolder("GreenroomPresenterRTC") }

    init(slot: Int = 1, onAir startsOnAir: Bool = true, takesSound: Bool = false, joinedAt: Double = ProcessInfo.processInfo.systemUptime, onSignal: @escaping (StageSignal.Payload) -> Void, onEvent: @escaping (Event) -> Void, log: @escaping (String) -> Void) {
        self.slot = slot; self.takesSound = takesSound; self.onSignal = onSignal; self.onEvent = onEvent; self.log = log
        self.firstPicture = LockedBox(FirstPictureClock(joinedAt: joinedAt))
        super.init()
        onAir.store(startsOnAir)
    }

    // MARK: Signalling in

    func handleOffer(sdp: String) {
        queue.async { [self] in
            guard !closed else { return }
            let connection = pc ?? makeConnection()
            guard let connection else { log("could not make a peer connection"); onEvent(.failed); return }
            pc = connection
            connection.setRemoteDescription(RTCSessionDescription(type: .offer, sdp: sdp)) { [weak self] error in
                self?.queue.async {
                    guard let self, !self.closed else { return }
                    if let error { self.log("offer refused: \(error.localizedDescription)"); self.onEvent(.failed); return }
                    self.hasRemoteDescription = true
                    self.receiveVideo(on: connection)
                    for c in self.pendingCandidates { connection.add(c) { _ in } }
                    self.pendingCandidates = []
                    let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
                    connection.answer(for: constraints) { [weak self] answer, error in
                        self?.queue.async {
                            guard let self, !self.closed else { return }
                            guard let answer, error == nil else { self.log("no answer: \(error?.localizedDescription ?? "?")"); self.onEvent(.failed); return }
                            // Stereo is decoded only where the answer asks for it.
                            let ours = self.takesSound ? RTCSessionDescription(type: .answer, sdp: PresenterSoundRules.stereo(sdp: answer.sdp)) : answer
                            connection.setLocalDescription(ours) { [weak self] error in
                                self?.queue.async {
                                    guard let self, !self.closed else { return }
                                    if let error { self.log("answer not set: \(error.localizedDescription)"); self.onEvent(.failed); return }
                                    self.onSignal(.answer(sdp: ours.sdp))
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    func addRemoteCandidate(candidate: String, sdpMid: String?, sdpMLineIndex: Int) {
        queue.async { [self] in
            guard !closed, !candidate.isEmpty else { return }
            let c = RTCIceCandidate(sdp: candidate, sdpMLineIndex: Int32(sdpMLineIndex), sdpMid: sdpMid)
            if hasRemoteDescription, let pc { pc.add(c) { _ in } } else { pendingCandidates.append(c) }
        }
    }

    private var lastVerdict: ConnectionCheckRules.Verdict?   // queue
    private var lastCaps: CapsSnapshot?                         // queue: what the last `caps` said (nil: none yet on this link)
    private var capsSeq = 0                                       // queue: numbers each caps on this link (S29)
    private var capsStandby: Bool?                                // queue: nil while one presenter is the rule
    private var bigWish: StageBigWish?                            // queue: nil outside a room
    private var bigReport: StageBigReport?                        // queue: nil until the page says (an older page never does)
    private var laptopPicture: RoomLaptopSend?                    // queue: only while this laptop has the audience screen
    private var laptopLinks = RoomLaptopLinks()
    private var sentSide: [StageSideLine] = []                    // queue: the chat the page holds
    private var sentCards: RoomOverlayRules.Show?                 // queue: the cards it holds (nil: told nothing)
    private var pageChats = false                                 // queue: the page said `chat-can`
    private var chatPage: String?                                 // queue: the id it said with it
    private let filesChannel = LockedBox<RTCDataChannel?>(nil)    // day 28: pictures and videos of the chat
    private var projectorObserver: NSObjectProtocol?              // queue

    func close() {
        queue.sync { [self] in
            guard !closed else { return }
            closed = true
            PresenterChannel.shared.attachRTC(owner: self, nil)
            hostSlideDetach()
            if let t = track, let r = renderer { t.remove(r) }
            track = nil; renderer = nil
            statsTimer?.cancel(); statsTimer = nil
            if onAir.load() {   // a peer that stood by never touched the console's numbers
                Task { @MainActor in
                    PresenterVideoMonitor.shared.set(nil); PresenterVideoMonitor.shared.setSharp(false); PresenterVideoMonitor.shared.setConnection(nil, verdict: nil)
                }
            }
            PresentationFeed.shared.setStillHook(owner: self, nil)
            if let projectorObserver { NotificationCenter.default.removeObserver(projectorObserver) }
            projectorObserver = nil
            for (_, ch) in channels { ch.delegate = nil; ch.close() }
            channels = [:]; handlers = [:]; control = nil; slides = nil; videoOut = nil
            filesChannel.store(nil)
            decoder?.reset(); decoder = nil
            stopPicture()
            pc?.delegate = nil
            pc?.close()
            pc = nil
            soundDevice?.want(false); soundDevice = nil; soundFactory = nil   // `PresenterRTC.dropPeer` ends its sound
            abandonUpload()
        }
    }

    // MARK: Hot switch (stage-webrtc S28)

    private enum FeedKey { case hello, stop, room, quiet, screen, share, crop }
    /// What the page said that changes the feed, the newest of each kind, in the order to replay it (queue). `hello` starts a fresh
    /// share and `stop` ends it, so each drops what came before.
    private var pendingFeed: [(key: FeedKey, run: () -> Void)] = []
    private var sharing = false          // queue: the page said hello and has not said stop since
    private var pageHidden = false   // queue: a room\u{2019}s page hid its screen
    private var pageShowsSlide = false   // queue: the page can show the host's slide
    private var stillOpen = false        // queue
    private var lastConnection: (line: String?, verdict: ConnectionCheckRules.Verdict?) = (nil, nil)   // queue: the console's Connection fact once this one is on air

    /// Runs a feed change now when this peer is on air; always remembers it for the moment it goes on air (again).
    private func feedEffect(_ key: FeedKey, _ run: @escaping () -> Void) {
        switch key {
        case .hello: pendingFeed = []; sharing = true
        case .stop: pendingFeed = []; sharing = false
        default: pendingFeed.removeAll { $0.key == key }
        }
        pendingFeed.append((key, run))
        if onAir.load() { work.async(execute: run) }
    }

    /// A decoded picture (either road): kept for the thumbnail and a switch, and handed to the feed only while on air.
    /// The page sends a small slow picture while it stands by, so what is kept is small too.
    fileprivate func deliver(_ frame: CIImage) {
        if screenGone.load() { return }   // a capture that froze when its display went away may still push its old picture
        lastFrame.store(frame)
        if !stoppedSharing.load() { setPictured(true) }
        if onAir.load() { PresentationFeed.shared.offerFrame(frame) }
    }

    /// The newest picture (for the console's tile), nil before the first.
    var latestFrame: CIImage? { lastFrame.load() }

    /// Goes on air or stands by. The flag flips at once (so no old frame reaches the feed after the host's press); the rest follows on
    /// the queue and `then` runs when it is done, so the host's pick can hand over in order (the one leaving first).
    func setOnAir(_ on: Bool, then: (() -> Void)? = nil) {
        onAir.store(on)
        queue.async { [self] in
            guard !closed else { then?(); return }
            if on {
                attachControlLinks()
                if stillOpen { attachStillHook() }
                for item in pendingFeed { work.async(execute: item.run) }
                if sharing, let frame = lastFrame.load() { work.async { PresentationFeed.shared.offerFrame(frame) } }
                onEvent(.deckCountWanted)
                let connection = lastConnection
                Task { @MainActor in   // the console's numbers are this presenter's now; its own stats fill in within a second
                    PresenterVideoMonitor.shared.set(nil); PresenterVideoMonitor.shared.setSharp(false)
                    PresenterVideoMonitor.shared.setConnection(connection.line, verdict: connection.verdict)
                }
                log("on air")
            } else {
                PresenterChannel.shared.attachRTC(owner: self, nil)
                hostSlideDetach()
                PresentationFeed.shared.setStillHook(owner: self, nil)
                log("standing by")
            }
            sendCaps()
            then?()
        }
    }

    /// The caps word for this page: nil (one presenter, the laptop is the room screen), or whether it stands by.
    func setStandby(_ standby: Bool?) { queue.async { [self] in capsStandby = standby; if !closed { sendCaps() } } }

    /// Day 13: what the room wants of this laptop's audience screen.
    func setBig(_ wish: StageBigWish?) {
        queue.async { [self] in
            guard !closed, bigWish != wish else { return }
            let roomChanged = (bigWish == nil) != (wish == nil)
            bigWish = wish; sendCaps(); sendSide(); followPicture()
            if roomChanged && pageChats { onEvent(.chat(.can(wish != nil, page: chatPage))) }
        }
    }

    /// Day 29: the audience screen\u{2019}s picture goes to this page only while it really has that screen. Queue only.
    private func followPicture() {
        let step = laptopLinks.follow(wanted: bigWish?.want == true, report: bigReport, now: ProcessInfo.processInfo.systemUptime)
        guard let box = control, step.up else {
            return stopPicture(bigWish?.want == true ? "the page is not on the audience screen" : "not their audience screen any more")
        }
        if step.waiting { queue.asyncAfter(deadline: .now() + RoomLaptopLinks.grace + 0.05) { [weak self] in self?.followPicture() } }
        if step.again { laptopPicture?.relink() }
        guard laptopPicture == nil else { return }
        let say: (String) -> Void = { box.send(text: $0) }
        let made = RoomLaptopSend(make: { RoomLaptopRTC(say: say) }, say: say, log: { [log] in log("laptop picture: " + $0) })
        laptopPicture = made
        made.start()
    }

    private func stopPicture(_ why: String = "the connection ended") {
        laptopPicture?.stop(why); laptopPicture = nil; laptopLinks = RoomLaptopLinks()
    }

    /// The reactions for this laptop\u{2019}s page to draw, on `control`.
    func sendLaptop(_ words: String) { queue.async { [self] in if bigWish?.want == true { control?.send(text: words) } } }

    /// A word of the chat with the room (`StageChatRules`), on `control`.
    func sendChat(_ words: String) { queue.async { [self] in control?.send(text: words) } }

    /// Day 28: the chat's `files` channel, written to by `RoomPresenterFiles`, which waits on what is buffered itself.
    var takesFiles: Bool { filesChannel.load()?.readyState == .open }
    var filesBuffered: Int { Int(filesChannel.load()?.bufferedAmount ?? 0) }
    func sendFile(_ data: Data, binary: Bool) -> Bool {
        guard let channel = filesChannel.load(), channel.readyState == .open else { return false }
        return channel.sendData(RTCDataBuffer(data: data, isBinary: binary))
    }

    /// Chat beside their slides, to a page that knows the message. Queue only.
    private func sendSide() {
        guard bigReport != nil, let box = control else { return }
        sendCards()
        let lines = bigWish?.want == true ? bigWish?.chat ?? [] : []
        guard lines != sentSide else { return }
        sentSide = lines
        box.send(text: StageControlWords.side(lines))
    }

    /// A room\u{2019}s join card and question, to a page that draws them. Nothing is said outside a room. Queue only.
    private func sendCards() {
        guard bigReport?.cards == true, let box = control, bigWish != nil || sentCards != nil else { return }
        let cards = bigWish?.want == true ? bigWish?.cards ?? .init() : .init()
        guard cards != sentCards else { return }
        sentCards = cards
        box.send(text: StageControlWords.cards(cards))
    }

    /// The cards, the host's slide and the page's other lines to the Mac's feed: only the one on air has them.
    private func attachControlLinks() {
        guard onAir.load(), let box = control else { return }
        PresenterChannel.shared.attachRTC(owner: self) { text in box.send(text: text) }
        HostSlideMirror.shared.setObserver(owner: self) { [weak self] id in self?.queue.async { self?.hostSlideChanged(id) } }
        if pageShowsSlide {
            PresentationFeed.shared.setPageShowsSlide(true)
            if let action = hostLink.pageCanShow(current: HostSlideMirror.shared.current) { sendHostSlide(action) }
        }
    }

    private func attachStillHook() {
        PresentationFeed.shared.setStillHook(owner: self) { [weak self] event in self?.queue.async { self?.stillEvent(event) } }
    }

    /// The deck's slide count changed (or the page asked): tells the page.
    func sendDeck(count: Int) { queue.async { [self] in control?.send(text: PresenterRules.deckMessage(count: count)) } }

    // MARK: The connection

    private func makeConnection() -> RTCPeerConnection? {
        let config = RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        config.iceServers = [RTCIceServer(urlStrings: StageSignalRules.iceServerURLs)]
        config.bundlePolicy = .maxBundle
        config.rtcpMuxPolicy = .require
        config.continualGatheringPolicy = .gatherContinually
        // mDNS (`xxxx.local`) host candidates from Chrome are resolved by libwebrtc through the system resolver
        // (getaddrinfo, which asks mDNSResponder); nothing to switch on. This Mac's own candidates stay plain addresses.
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard takesSound else { return Self.factory.peerConnection(with: config, constraints: constraints, delegate: self) }
        _ = Self.factory   // libwebrtc is set up there
        let slot = self.slot
        let device = PresenterSoundDevice { PresenterSoundCore.shared.take(slot: slot, $0, at: $1) }
        let made = RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(),
                                            decoderFactory: RTCDefaultVideoDecoderFactory(), audioDevice: device)
        soundDevice = device; soundFactory = made
        return made.peerConnection(with: config, constraints: constraints, delegate: self)
    }

    // MARK: Their computer sound (day 27, a room)

    /// The page's word on its sound, or that it is over. Queue only.
    private func soundHeard(has: Bool, on: Bool) {
        guard takesSound, soundSaid != (has, on) else { return }
        soundSaid = (has, on)
        log("presenter's computer sound: \(has ? (on ? "on" : "switched off") : "none")")
        followSound()
        PresenterSoundCore.shared.said(slot: slot, has: has, on: on)
        onEvent(.sound)
    }

    /// Pulled, and so decoded, only while this laptop has a sound line with something on it (switched off, it sends
    /// silence). On air or not: left unpulled, the sound piles up and is then played fast. Queue only.
    private func followSound() { soundDevice?.want(soundSaid.has) }

    // MARK: The channels

    private func adopt(_ channel: RTCDataChannel) {
        let label = channel.label
        let handler = ChannelHandler(label: label, owner: self)
        channel.delegate = handler
        channels[label] = channel
        handlers[label] = handler
        switch label {
        case "control":
            control = Outbox(channel: channel, queue: queue)
            // Cards that were up before the presenter joined go to the page now, and stay in sync after.
            attachControlLinks()
            lastCaps = nil; sentSide = []; sentCards = nil   // a new control channel hears everything again
            stopPicture()
            pageChats = false
            soundHeard(has: false, on: false)   // the page says it again, after `caps`
            sendCaps(); sendSide()   // the page may use the steady data path (S15), and 60 fps while the audience screen is open (S18)
            watchProjector()
            if onAir.load() { onEvent(.deckCountWanted) }
        case "slides": slides = Outbox(channel: channel, queue: queue)
        case "video": videoOut = Outbox(channel: channel, queue: queue)
        case "still":
            stillOpen = true
            if onAir.load() { attachStillHook() }
        case "probe": break
        case "upload": break
        case "files": filesChannel.store(channel)
        default: log("ignored an unknown channel: \(label)")
        }
    }

    fileprivate func channelMessage(_ label: String, buffer: RTCDataBuffer) {
        queue.async { [self] in
            guard !closed else { return }
            switch label {
            case "control" where !buffer.isBinary: controlText(String(decoding: buffer.data, as: UTF8.self))
            case "slides" where !buffer.isBinary: slideRequest(String(decoding: buffer.data, as: UTF8.self))
            case "video" where buffer.isBinary: videoChunk(buffer.data)
            case "video": videoText(String(decoding: buffer.data, as: UTF8.self))
            case "still" where buffer.isBinary: stillBytes(buffer.data)
            case "still": stillText(String(decoding: buffer.data, as: UTF8.self))
            case "probe" where buffer.isBinary: probe.received(bytes: buffer.data.count, now: ProcessInfo.processInfo.systemUptime)
            case "probe": probeText(String(decoding: buffer.data, as: UTF8.self))
            case "upload": uploadMessage(buffer)
            case "files": if bigWish != nil { onEvent(.file(.frame(buffer.data, binary: buffer.isBinary))) }   // a room only
            default: break
            }
        }
    }

    /// The control channel reports open (it may have been written to while still opening): say `caps` again, to be sure.
    fileprivate func controlOpened() {
        queue.async { [self] in if !closed { sendCaps(force: true, because: "control channel opened") } }
    }

    fileprivate func channelClosed(_ label: String) {
        queue.async { [self] in
            guard !closed else { return }
            if label == "upload" { abandonUpload() }
            if label == "files" { filesChannel.store(nil); onEvent(.file(.gone)) }
            if label == "control" {
                PresenterChannel.shared.attachRTC(owner: self, nil); hostSlideDetach(); stopPicture()
                if pageChats { pageChats = false; onEvent(.chat(.can(false))) }
                soundHeard(has: false, on: false)
            }
            if label == "video", videoPath == .data { dataVideoEnded() }
        }
    }

    // MARK: control

    private func controlText(_ text: String) {
        switch StageControlMessage.parse(text) {
        case .goTo(let n):
            if mode == "pdf" { setPictured(true) }   // their slides are up, sent now or before a reconnect
            if onAir.load() { work.async { PresentationFeed.shared.goTo(slide: n) } }
        case .hello(let said):
            mode = said; screenGone.store(false); stoppedSharing.store(false); log("presenter says hello (\(said))")
            firstPicture.withLock { $0.hello(now: ProcessInfo.processInfo.systemUptime) }
            feedEffect(.hello) { PresentationFeed.shared.presenterHello() }
        case .big(let report):
            bigReport = report; onEvent(.big(report)); sendCaps(); sendSide(); followPicture()
        case .audience(let word): laptopPicture?.heard(word)
        case .hidden(let on):
            guard bigWish != nil else { return }   // outside a room nothing is heard
            pageHidden = on; log("presenter \(on ? "hid" : "shows") their screen")
            // Nothing of the real screen is kept, and a capture called quiet before is not.
            if on { lastFrame.store(nil); feedEffect(.quiet) { PresentationFeed.shared.presenterQuiet(on: false) } }
            onEvent(.hidden(on))
        case .capsPlease: sendCaps(force: true)   // S29: the page asks on every (re)connect: always answered, nothing is de-duplicated
        case .stop:
            if pageHidden { pageHidden = false; onEvent(.hidden(false)) }   // the next share is a new choice
            log("presenter pressed Stop"); soundHeard(has: false, on: false); stoppedSharing.store(true); setPictured(false); feedEffect(.stop) { PresentationFeed.shared.presenterStopped() }
        case .room(let lost): log("room screen \(lost ? "lost the slides" : "has the slides")"); feedEffect(.room) { PresentationFeed.shared.presenterRoom(lost: lost) }
        case .quiet(let on) where on && pageHidden: break
        case .quiet(let on): log("presenter's capture is \(on ? "quiet" : "moving again")"); feedEffect(.quiet) { PresentationFeed.shared.presenterQuiet(on: on) }
        case .screen(let live) where !live && pageHidden: break
        case .screen(let live):
            log("presenter's screen is \(live ? "back" : "gone: nothing showing")")
            screenGone.store(!live)
            if !live { lastFrame.store(nil); setPictured(false) }   // no stand-in for the tile, and none to replay when this one goes on air
            feedEffect(.screen) { PresentationFeed.shared.presenterScreen(live: live) }
        case .share(let kind): feedEffect(.share) { PresentationFeed.shared.presenterShares(kind) }
        case .stats(let stats): pageStats = stats
        case .chat(let word):
            if case .can(let on, let page) = word { pageChats = on; chatPage = page }
            if bigWish != nil { onEvent(.chat(word)) }   // outside a room nothing is heard
        case .video(let path): setVideoPath(path)
        case .ping(let id): control?.send(text: ConnectionCheckRules.pong(id: id))
        case .check(let result): connectionChecked(result)
        case .timing(let timing): log(timing.logLine)
        case .crop(let rect): feedEffect(.crop) { PresentationFeed.shared.setPresenterCrop(rect) }
        case .unknown:
            if let said = PresenterSoundRules.parse(text) { soundHeard(has: said.has, on: said.on) } else { hostSlideText(text) }
        }
    }

    // MARK: the host's slide (S15.10)

    /// The page's words about the host's slide: it can show it (say what is on air), or it needs a picture.
    private func hostSlideText(_ text: String) {
        switch HostSlideRules.parse(text) {
        case .features:
            pageShowsSlide = true
            guard onAir.load() else { return }
            PresentationFeed.shared.setPageShowsSlide(true)
            if let action = hostLink.pageCanShow(current: HostSlideMirror.shared.current) { sendHostSlide(action) }
        case .need(let id):
            guard onAir.load(), hostLink.shouldSendPicture(for: id, current: HostSlideMirror.shared.current) else { return }
            work.async { [weak self] in
                guard let picture = HostSlideMirror.shared.picture(for: id) else { return }
                self?.queue.async {
                    guard let self, !self.closed, self.hostLink.shouldSendPicture(for: id, current: HostSlideMirror.shared.current) else { return }
                    let chunks = HostSlideRules.chunkRanges(count: picture.data.count).map { picture.data.subdata(in: $0) }
                    self.control?.sendNow(text: HostSlideRules.dataMessage(id: id, mime: picture.mime, size: picture.data.count), then: chunks, tag: Self.hostSlideTag)
                }
            }
        case .other: break
        }
    }

    private static let hostSlideTag = 1

    /// The slide on air changed (or went): a picture still being sent is dropped (the newest click wins), then the page is told.
    private func hostSlideChanged(_ id: String?) {
        guard !closed else { return }
        control?.dropQueued(tag: Self.hostSlideTag)
        if let action = hostLink.slideChanged(to: id) { sendHostSlide(action) }
    }

    private func sendHostSlide(_ action: HostSlideRules.Link.Action) {
        switch action {
        case .show(let id): control?.sendNow(text: HostSlideRules.showMessage(id: id))
        case .clear: control?.sendNow(text: HostSlideRules.showMessage(id: nil))
        }
    }

    /// The page's control line is gone (or the peer is): stop listening, and the Mac stops trusting the capture.
    private func hostSlideDetach() {
        hostLink = HostSlideRules.Link()
        if HostSlideMirror.shared.setObserver(owner: self, nil) { PresentationFeed.shared.setPageShowsSlide(false) }
    }

    // MARK: video stats

    /// Every 1.5 s while the console is open (else only every 5 s, for the log): the inbound video numbers, the
    /// selected path and what the page said it sends, as one "Presenter video:" line every 5 s.
    private func startStatsTimer() {
        guard statsTimer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1.5, repeating: 1.5)
        t.setEventHandler { [weak self] in self?.pollStats() }
        statsTimer = t; t.resume()
    }

    private func pollStats() {
        guard !closed else { return }
        let wantLog = Date().timeIntervalSince(lastLogged) >= 5
        guard wantLog || PresenterVideoMonitor.watchers > 0 else { return }
        if videoPath == .data { handleDataStats(wantLog: wantLog); return }
        guard let pc else { return }
        pc.statistics { [weak self] report in
            let entries = report.statistics.values.map { PresenterVideoStatsRules.Entry(id: $0.id, type: $0.type, values: $0.values) }
            self?.queue.async { self?.handleStats(entries, wantLog: wantLog) }
        }
    }

    private func handleStats(_ entries: [PresenterVideoStatsRules.Entry], wantLog: Bool) {
        guard !closed, videoPath == .track, let sample = PresenterVideoStatsRules.sample(from: entries) else { return }
        let now = Date()
        defer { lastSample = (now, sample) }
        guard let before = lastSample else { return }
        let seconds = now.timeIntervalSince(before.at)
        let kbps = PresenterVideoStatsRules.kbps(bytesBefore: before.sample.bytes, bytesNow: sample.bytes, seconds: seconds)
        let flowing = sample.bytes > before.sample.bytes && sample.width > 0
        let quality = flowing ? StageConsoleRules.videoQuality(width: sample.width, height: sample.height, fps: sample.fps, kbps: kbps, limit: pageStats?.limit, path: .track, small: pageStats?.small ?? false, surface: pageStats?.surface) : nil
        if onAir.load() { Task { @MainActor in PresenterVideoMonitor.shared.set(quality) } }
        if wantLog, flowing {
            lastLogged = now
            log(PresenterVideoStatsRules.logLine(sample, kbps: kbps, lostDelta: sample.packetsLost - before.sample.packetsLost, page: pageStats))
        }
    }

    private func handleDataStats(wantLog: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        let sample = dataStats.withLock { $0.take(now: now) }
        let quality = sample.map { StageConsoleRules.videoQuality(width: $0.width, height: $0.height, fps: $0.fps, kbps: $0.kbps, limit: pageStats?.limit, path: .data, small: pageStats?.small ?? false, surface: pageStats?.surface) }
        if onAir.load() { Task { @MainActor in PresenterVideoMonitor.shared.set(quality) } }
        if wantLog, let sample {
            lastLogged = Date()
            log(PresenterVideoWords.dataLogLine(sample, kbpsText: PresenterVideoStatsRules.rate(kbps: sample.kbps), page: pageStats))
        }
    }

    // MARK: steady video over the data link (S15)

    private func setVideoPath(_ path: PresenterVideoPath) {
        guard path != videoPath else { return }
        videoPath = path
        log(PresenterVideoWords.pathLine(path))
        lastSample = nil
        dataStats.withLock { $0.reset() }
        startStatsTimer()
        if path == .track { dataVideoEnded() }
        work.async { PresentationFeed.shared.stillMotion() }   // a new road: whatever still was up is out of date
    }

    private func makeDecoder() -> WifiCamDecoder {
        if let decoder { return decoder }
        let d = WifiCamDecoder(label: "Presenter video", steady: true)
        let size = FeedSize()
        let stats = dataStats, clock = firstPicture
        d.onPicture = { [log, weak self] buffer in
            if let line = clock.withLock({ $0.picture(now: ProcessInfo.processInfo.systemUptime) }) { log(line) }
            if let line = size.changed(CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))) { log(line) }
            stats.withLock { $0.pictureShown(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer)) }
            self?.deliver(CIImage(cvPixelBuffer: buffer))
        }
        d.onNeedKeyframe = { [weak self] in self?.queue.async { self?.askForKeyFrame(force: true) } }
        d.onDropped = { stats.withLock { $0.frameDropped() } }
        d.onUnusable = { [weak self] in self?.queue.async { self?.dataVideoUnusable() } }
        decoder = d
        return d
    }

    /// A chunk of a frame (the video channel's binary messages).
    private func videoChunk(_ data: Data) {
        guard videoPath == .data || decoder != nil, let chunk = PresenterVideoWire.parse(data) else { return }
        switch assembler.receive(chunk) {
        case .waiting: break
        case .dropped(let why):
            dataStats.withLock { $0.frameDropped() }
            log("Presenter video: dropped a frame (\(why.rawValue))")
            askForKeyFrame(force: false)
        case .frame(let frame):
            dataStats.withLock { $0.frameReceived(bytes: frame.data.count) }
            let header = WifiCamWire.FrameHeader(kind: frame.key ? .h264Key : .h264Delta, timestampMicros: frame.timestampMicros)
            makeDecoder().submit(header, frame.data)
        }
    }

    /// Text on the video channel: the page's `config` (codec, size, avcC) before every key frame.
    private func videoText(_ text: String) {
        guard case .config(let cfg) = WifiCamWire.parsePhoneMessage(text) else { return }
        if videoPath != .data { setVideoPath(.data) }
        let d = makeDecoder()
        if lastConfigSize != "\(cfg.width)x\(cfg.height)" {
            lastConfigSize = "\(cfg.width)x\(cfg.height)"; assembler.reset()
            if onAir.load() { work.async { PresentationFeed.shared.stillMotion() } }   // another picture size: the still belongs to the old one
        }
        d.configure(cfg)
    }
    private var lastConfigSize = ""

    private func askForKeyFrame(force: Bool) {
        let now = Date()
        guard force || now.timeIntervalSince(lastKeyAsk) > 1 else { return }
        lastKeyAsk = now
        dataStats.withLock { $0.keyRequested() }
        videoOut?.send(text: PresenterVideoWire.keyframeMessage)
    }

    /// The decoder cannot work with this stream: tell the page to use the track instead.
    private func dataVideoUnusable() {
        log("Presenter video: the data video cannot be decoded here; asking the page for the media track")
        videoOut?.send(text: PresenterVideoWire.unusableMessage)
    }

    /// The data path is over (the page went back to the track, or its channel closed): nothing of it is kept.
    private func dataVideoEnded() {
        decoder?.reset(); decoder = nil
        assembler.reset(); lastConfigSize = ""
        if videoPath == .data { videoPath = .track; log(PresenterVideoWords.pathLine(.track, detail: "the data channel closed")) }
    }

    // MARK: sharp stills (S16)

    /// The text before a picture: a new header drops a half-received one.
    private func stillText(_ text: String) {
        if StillRules.isMotion(text) {   // the page is the one judge of change: the still goes, the video shows
            stillParts.reset()
            if onAir.load() { work.async { PresentationFeed.shared.stillMotion() } }
            return
        }
        guard let header = StillHeader.parse(text) else { stillParts.reset(); return }
        stillParts.begin(header)
    }

    private func stillBytes(_ data: Data) {
        switch stillParts.receive(data) {
        case .waiting: break
        case .rejected: log("Presenter video: a sharp still was refused (more bytes than it said)")
        case .picture(let header, let bytes):
            work.async { [weak self] in
                guard let image = CIImage(data: bytes), Int(image.extent.width) == header.width, Int(image.extent.height) == header.height else {
                    self?.queue.async { self?.log("Presenter video: a sharp still could not be read (\(header.mime), \(bytes.count / 1024) KB)") }
                    return
                }
                self?.queue.async { self?.log("Presenter video: sharp still \(header.width)x\(header.height) \(header.mime == "image/png" ? "PNG" : "JPEG") \(bytes.count / 1024) KB") }
                if self?.onAir.load() == true { PresentationFeed.shared.offerStill(image) }
            }
        }
    }

    /// What happened to the still: it is on the screen (the console says so), or it went.
    private func stillEvent(_ event: PresentationFeed.StillEvent) {
        guard !closed else { return }
        switch event {
        case .shown: Task { @MainActor in PresenterVideoMonitor.shared.setSharp(true) }
        case .gone: Task { @MainActor in PresenterVideoMonitor.shared.setSharp(false) }
        }
    }

    // MARK: the connection check (S17)

    /// Text on the `probe` channel: filler begins, filler ends (then the Mac says what arrived).
    private func probeText(_ text: String) {
        switch ConnectionCheckRules.parseProbe(text) {
        case .begin(let id): probe.begin(id: id)
        case .end(let id):
            guard let got = probe.finish(id: id) else { return }
            control?.send(text: ConnectionCheckRules.probeResult(id: id, bytes: got.bytes, ms: got.ms))
        case nil: break
        }
    }

    /// S18: the Mac's frame rate ask, said in `caps`: 60 while the Projector is open on a great (or unjudged) connection.
    /// Said again whenever either changes; the page switches live. Queue only.
    /// S29: `force` (the page asked) bypasses the de-dup: an explicit ask is always answered. Every caps carries the mode and a number.
    private func sendCaps(force: Bool = false, because: String? = nil) {
        let open = PresentationFeed.shared.isProjectorOpen
        var facts = PresentationFeed.shared.capsFacts
        var mode = PresentationFeed.shared.capsMode
        mode = StageCapsRules.mode(mode, wish: bigWish, report: bigReport)
        if bigWish != nil && mode == .room { facts = (false, nil) }
        let fps = ProjectorPacing.targetFPS(projectorOpen: open, verdict: lastVerdict, room: RoomsSurface.isOn)
        let reason = facts.reason?.rawValue ?? ""
        let now = CapsSnapshot(fps: fps, open: open, projector: facts.projector, reason: reason, standby: capsStandby, mode: mode,
                               bigWant: bigWish?.want, bigAsk: bigWish?.ask ?? 0, room: bigWish?.room)
        guard StageCapsRules.shouldSend(last: lastCaps, now: now, force: force) else { return }
        guard let box = control else { return }
        let why = because ?? StageCapsRules.why(last: lastCaps, now: now, force: force)
        lastCaps = now; capsSeq += 1
        log("asked the page for \(fps) fps, projector \(facts.projector ? "on" : "off")\(reason.isEmpty ? "" : " (\(reason))")\(capsStandby.map { $0 ? ", standing by" : ", on air" } ?? ""); mode \(mode.rawValue) #\(capsSeq) (\(why)).")
        box.send(text: StageControlWords.capsAsking(fps: fps, projector: facts.projector, reason: facts.reason?.rawValue, standby: capsStandby, mode: mode.rawValue, seq: capsSeq, big: bigWish, sound: takesSound))
    }

    private func watchProjector() {
        guard projectorObserver == nil else { return }
        projectorObserver = NotificationCenter.default.addObserver(forName: .presentationProjectorChanged, object: nil, queue: nil) { [weak self] _ in
            self?.queue.async { guard let self, !self.closed else { return }; self.sendCaps() }
        }
    }

    private func connectionChecked(_ result: ConnectionCheckRules.Result) {
        log(ConnectionCheckRules.logLine(result))
        lastVerdict = result.verdict
        sendCaps()
        let line = ConnectionCheckRules.line(result)
        let verdict = result.verdict
        lastConnection = (line, verdict)
        if onAir.load() { Task { @MainActor in PresenterVideoMonitor.shared.setConnection(line, verdict: verdict) } }
    }

    // MARK: slides

    private func slideRequest(_ text: String) {
        guard let request = StageSlideRequest.parse(text) else { return }
        work.async { [weak self] in
            let png = PresentationFeed.shared.slidePNG(index: request.n, maxPixelWidth: request.width)
            self?.queue.async {
                guard let self, !self.closed, let out = self.slides else { return }
                // The page fails the request in flight from an `error` on `slides` (one on `control` would not reach it).
                guard let png, !png.isEmpty else { out.send(text: StageControlWords.error("There is no slide \(request.n + 1).")); return }
                out.send(text: StageControlWords.png(n: request.n, size: png.count), then: StageChunking.ranges(count: png.count).map { png.subdata(in: $0) })
            }
        }
    }

    // MARK: upload

    private func uploadMessage(_ buffer: RTCDataBuffer) {
        let step: StageUploadAssembler.Step
        if buffer.isBinary {
            step = upload.receive(binary: buffer.data.count)
            if step == .write { do { try uploadFile?.write(contentsOf: buffer.data) } catch { failUpload("This Mac could not save the file.") ; return } }
        } else {
            step = upload.receive(text: String(decoding: buffer.data, as: UTF8.self))
        }
        switch step {
        case .nothing, .write: break
        case .begin(_, let size):
            guard onAir.load() else { failUpload("The host has not put you on air yet. Share your screen instead."); return }
            if let no = PresenterRules.uploadRefusal(busy: uploadBusy, freeBytes: Self.freeBytes()) {
                failUpload(no.text, keepBusy: no.status == 409); return
            }
            let dir = Self.folder
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let file = dir.appendingPathComponent("deck-\(UUID().uuidString).pdf")
            guard FileManager.default.createFile(atPath: file.path, contents: nil), let handle = try? FileHandle(forWritingTo: file) else {
                failUpload("This Mac could not save the file."); return
            }
            uploadBusy = true; uploadURL = file; uploadFile = handle
            log("presenter upload starts (\(size / 1024) KB)")
        case .reject(let why): failUpload(why)
        case .finished:
            try? uploadFile?.close(); uploadFile = nil
            guard let file = uploadURL else { return }
            uploadURL = nil
            work.async { [weak self] in
                guard let self else { return }
                let head = (try? FileHandle(forReadingFrom: file)).flatMap { h -> Data? in defer { try? h.close() }; return try? h.read(upToCount: 1024) } ?? Data()
                let ok = PresenterRules.looksLikePDF(head) && PresentationFeed.shared.loadPDF(at: file)
                self.queue.async {
                    self.uploadBusy = false
                    if ok {
                        Self.keepPDF(file)
                        self.log("presenter upload done (pdf)")
                        self.setPictured(true)   // slides are something to show, like a screen
                        if !self.closed { self.control?.send(text: StageControlWords.loaded(count: PresentationFeed.shared.slideCount)) }
                    } else {
                        try? FileManager.default.removeItem(at: file)
                        if !self.closed { self.control?.send(text: StageControlWords.error("That is not a PDF this Mac can read. Export it again and try once more.")) }
                    }
                }
            }
        }
    }

    private static func keepPDF(_ file: URL) {
        keptPDF.lock(); defer { keptPDF.unlock() }
        if let previous = lastPDF, previous != file { try? FileManager.default.removeItem(at: previous) }
        lastPDF = file
    }

    private func failUpload(_ why: String, keepBusy: Bool = false) {
        let wasBusy = uploadBusy
        abandonUpload()
        if keepBusy { uploadBusy = wasBusy }
        log("presenter upload refused: \(why)")
        control?.send(text: StageControlWords.error(why))
    }

    private func abandonUpload() {
        try? uploadFile?.close(); uploadFile = nil
        if let uploadURL { try? FileManager.default.removeItem(at: uploadURL) }
        uploadURL = nil; uploadBusy = false
        upload.reset()
    }

    private static func freeBytes() -> Int64? {
        (try? folder.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
    }

    // MARK: Video

    /// The page's first offer already has a send-only video line with no picture on it (the shared tab is put on it
    /// later, without negotiating again). Answer it receive-only and take its track now, so the first frame of a later
    /// "Start presenting" lands without an offer in between. Runs after every offer (a renegotiation adds lines too).
    private func receiveVideo(on connection: RTCPeerConnection) {
        // A sound line: taken in a room, shut anywhere else (libwebrtc would play it on the speakers by itself).
        for transceiver in connection.transceivers where transceiver.mediaType == .audio {
            var error: NSError?
            let wanted: RTCRtpTransceiverDirection = takesSound ? .recvOnly : .inactive
            if transceiver.direction != wanted { transceiver.setDirection(wanted, error: &error) }
        }
        for transceiver in connection.transceivers where transceiver.mediaType == .video {
            var error: NSError?
            if transceiver.direction != .recvOnly { transceiver.setDirection(.recvOnly, error: &error) }
            if let video = transceiver.receiver.track as? RTCVideoTrack { attach(video: video) }
        }
    }

    fileprivate func attach(video newTrack: RTCVideoTrack) {
        queue.async { [self] in
            guard !closed, track !== newTrack else { return }
            if let old = track, let renderer { old.remove(renderer) }
            let size = FeedSize(), clock = firstPicture
            let r = PresenterVideoRenderer { [log, weak self] frame in
                if let line = clock.withLock({ $0.picture(now: ProcessInfo.processInfo.systemUptime) }) { log(line) }
                if let line = size.changed(frame.extent.size) { log(line) }
                self?.deliver(frame)
            }
            renderer = r; track = newTrack
            startStatsTimer()
            newTrack.add(r)
            log("presenter video track attached")
        }
    }
}

// MARK: - Delegates

extension PresenterPeer: RTCPeerConnectionDelegate {
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        queue.async { [self] in
            guard !closed, peerConnection === pc else { return }
            switch newState {
            case .connected, .completed: onEvent(.connected)
            case .disconnected: onEvent(.disconnected)
            case .failed: onEvent(.failed)
            default: break
            }
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        queue.async { [self] in
            guard !closed, peerConnection === pc else { return }
            onSignal(.ice(candidate: candidate.sdp, sdpMid: candidate.sdpMid, sdpMLineIndex: Int(candidate.sdpMLineIndex), usernameFragment: nil))
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {
        queue.async { [self] in if !closed, peerConnection === pc { adopt(dataChannel) } }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didStartReceivingOn transceiver: RTCRtpTransceiver) {
        if let video = transceiver.receiver.track as? RTCVideoTrack { attach(video: video) }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd rtpReceiver: RTCRtpReceiver, streams mediaStreams: [RTCMediaStream]) {
        if let video = rtpReceiver.track as? RTCVideoTrack { attach(video: video) }
    }
}

private final class ChannelHandler: NSObject, RTCDataChannelDelegate {
    let label: String
    private weak var owner: PresenterPeer?
    init(label: String, owner: PresenterPeer) { self.label = label; self.owner = owner }

    func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        if dataChannel.readyState == .closed { owner?.channelClosed(label) }
        if dataChannel.readyState == .open, label == "control" { owner?.controlOpened() }
    }
    func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        owner?.channelMessage(label, buffer: buffer)
    }
}

/// Everything sent on one data channel goes through here, in order, and waits while the channel's own buffer is full
/// (a slide picture is a hundred chunks; the buffer is not flooded and two pictures never interleave).
private final class Outbox {
    private enum Item { case text(String), binary(Data) }
    private struct Entry { var item: Item; var tag: Int? }
    private let channel: RTCDataChannel
    private let queue: DispatchQueue
    private var items: [Entry] = []
    private var pumping = false
    private var opening = 0
    private static let highWater: UInt64 = 1 << 20

    init(channel: RTCDataChannel, queue: DispatchQueue) { self.channel = channel; self.queue = queue }

    /// A text message then binary chunks, as one unit. Call on the peer's queue (or any; it hops).
    /// `tag` marks a unit that `dropQueued(tag:)` can take back while it still waits (a picture the page no longer wants).
    func send(text: String, then chunks: [Data] = [], tag: Int? = nil) {
        queue.async { [self] in sendNow(text: text, then: chunks, tag: tag) }
    }

    /// The same, when already on the peer's queue (so a drop that follows cannot overtake it).
    func sendNow(text: String, then chunks: [Data] = [], tag: Int? = nil) {
        items.append(Entry(item: .text(text), tag: tag))
        for c in chunks { items.append(Entry(item: .binary(c), tag: tag)) }
        pump()
    }

    /// Takes back everything with `tag` that has not gone out yet. On the peer's queue.
    func dropQueued(tag: Int) { items.removeAll { $0.tag == tag } }

    private func pump() {
        guard !pumping else { return }
        pumping = true
        step()
    }

    private func step() {
        while !items.isEmpty {
            guard channel.readyState == .open else {
                // A channel the page made may still be opening when the Mac first writes (S29): wait for it, up to 5 s, instead of
                // dropping what was written (that lost the first `caps` for good).
                if channel.readyState == .connecting, opening < 100 {
                    opening += 1
                    queue.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.step() }
                    return
                }
                items = []; pumping = false; return
            }
            opening = 0
            if channel.bufferedAmount > Self.highWater {
                queue.asyncAfter(deadline: .now() + 0.02) { [weak self] in self?.step() }
                return
            }
            switch items.removeFirst().item {
            case .text(let t): _ = channel.sendData(RTCDataBuffer(data: Data(t.utf8), isBinary: false))
            case .binary(let d): _ = channel.sendData(RTCDataBuffer(data: d, isBinary: true))
            }
        }
        pumping = false
    }
}

/// Says once per picture size what size the feed is being given (renderer thread).
private final class FeedSize: @unchecked Sendable {
    private let lock = NSLock()
    private var last = CGSize.zero
    func changed(_ size: CGSize) -> String? {
        lock.lock(); defer { lock.unlock() }
        guard size != last else { return nil }
        last = size
        return PresenterVideoStatsRules.feedLine(width: Int(size.width), height: Int(size.height))
    }
}
