import CoreImage
import AppKit
import Foundation

/// The Presentation source of Stage mode (docs/specs/stage-mode.md S2-S5).
///
/// One owner for "what the slides look like right now". Two writers feed it:
/// - the presenter page's PDF upload (`loadPDF`, `goTo`), drawn on the Mac;
/// - the presenter page's link stream (`offerFrame`), decoded video frames.
/// One reader takes from it: the compositor's screen slot (`latestPicture`), and
/// the presenter page asks it for slide pictures (`slidePNG`).
///
/// Thread-safe: frames arrive on the server's queue, the compositor reads on its
/// own; UI observes `status` on the main actor.
final class PresentationFeed: ObservableObject, @unchecked Sendable {
    static let shared = PresentationFeed()

    enum Status: Equatable {
        case waiting
        case slides(current: Int, count: Int)
        case streaming
        /// S13: Stop pressed. The screen slot shows a card.
        case stopped
        /// S13: bye or link lost. The screen slot shows a card.
        case disconnected
    }

    /// Read on the main actor by the UI.
    @Published private(set) var status: Status = .waiting
    /// Something was shown (slides, video or a stop) since the last `reset()`; `PresenterRules` reads it.
    @Published private(set) var everShown = false
    /// The address the presenter opens (set by the server once it listens).
    @Published var presenterPageURL: URL?
    /// "New link" in the panel (S8): set once by the server's owner; call on the main thread.
    var onNewLink: (() -> Void)?

    private let lock = NSLock()
    private var image: CIImage?
    private var seq: UInt64 = 0 {
        // The Projector draws on arrival (S18): every change of the screen slot's picture tells it, under the lock, so
        // the observer only flags and hops to its own queue.
        didSet { arrivalObserver?() }
    }
    private var arrivalObserver: (() -> Void)?
    /// S9: what the room sees over the slides. Who draws them is `CardOwnerRules` (S9.9): the Mac over the pictures it
    /// draws itself, and over the presenter's video too while the Projector is open; the page otherwise.
    private var cards = StageCards()
    private var slideDrawn = false
    /// How the presenter page says it shares (`share` on `control`); `.unknown` until it says, and again after a new
    /// `hello` or a lost presenter.
    private var shareKind: CardOwnerRules.ShareKind = .unknown
    /// The presenter's tab lost the big screen (`room` `lost`); false again on `ok`, a new `hello`, a stop or a lost presenter.
    private var roomLost = false
    /// What `CardOwnerRules` decided last, and whether the Mac is drawing now (it lags the decision by the handover).
    private var decision = CardOwnerRules.Decision(macDraws: false, pageDraws: false, note: nil)
    private var macOn = false
    private var macNotBefore = Date.distantPast
    /// The Projector window is open: the room watches this Mac (S9.9). Set through `setProjectorOpen`.
    private var projectorOpen = false
    /// The cards the presenter page has been told to show (so a switch sends only what changed).
    private var sentToPage = StageCards()
    /// S13.5: while set, the screen slot is this card and not `image` (which is kept so a new `hello` can bring it back).
    private var statusCard: CIImage?
    private var statusCardKind: PresentationRules.StatusCard?
    /// S15: a slide of the host's own, put on air from the console. While set it IS the screen slot's picture (the
    /// presenter's slides, their cards and status are kept underneath and come back when it is taken off air).
    private var ownSlide: CIImage?
    /// Stage S15.10: the presenter page shows the host's slide too (it said so on `control`), and when the slide last came off
    /// air. Together they say when the presenter's video may hold the slide (`HostSlideRules.ignoresPresenterVideo`).
    private var pageShowsSlide = false
    private var ownSlideOffAirAt: TimeInterval?
    /// S16: the page's full-resolution still of the picture that stopped moving. While set it is the presenter-video picture
    /// (the latest video frame is kept underneath), until the page says `motion` (the ONE judge of change: it sees the raw
    /// frames; the Mac never compares video with a still), a new still, a slide, a hello or a stop.
    private var still: CIImage?
    /// What happened to the still, for the console. Set through `setStillHook`; called off the lock, any thread.
    enum StillEvent { case shown, gone }
    private var stillHook: ((StillEvent) -> Void)?
    private weak var stillOwner: AnyObject?

    /// The finished card pictures for the cards up (and those on their way in or out) at some slide size, made on
    /// `overlayQueue` and swapped in under the lock.
    private var layer: StageCardDrawing.Layer?
    /// S9.10: the motion of the cards, one pure value (`CardsTimeline`, the Mac's copy of the presenter page's motion). The
    /// Mac's drawing reads it at its own clock.
    private var timeline = CardsTimeline()
    /// The motion's last painted frame (made by the clock's tick, off the lock) and the cards at rest as they were last drawn,
    /// which is what a reader sees in the moment between a change and the first painted frame.
    private var dynamicOverlay: StageCardDrawing.Overlay?
    private var restOverlay: StageCardDrawing.Overlay?
    private var painter: StageCardPainter?
    /// Ticks the picture's sequence while a card moves, so the Projector and the recorder draw each frame of it.
    private var motionClock: DispatchSourceTimer?
    private let motionQueue = DispatchQueue(label: "greenroom.stage.cards.clock", qos: .userInteractive)
    private static func now() -> TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var layerGeneration = 0
    private let overlayQueue = DispatchQueue(label: "greenroom.stage.cards", qos: .userInitiated)

    /// The picture for the screen slot and its sequence number, read together under ONE lock so the number always
    /// belongs to the picture (a layer recorder uses it to tell a repeated tick from a new picture). The picture is nil
    /// before anything arrived; after Stop or a lost presenter it is a card saying so (S13.5), with a new sequence number.
    func latestPicture() -> (image: CIImage?, seq: UInt64) {
        lock.lock(); defer { lock.unlock() }
        if PresentationRules.slotShowsNoPresenterCard(ownSlide: ownSlide != nil, statusCard: statusCard != nil, still: still != nil,
                                                      image: image != nil) {
            // Nothing in the slot yet. With cards up they sit on the plain backdrop as before; otherwise the waiting card.
            return (pictureWithCardsLocked() ?? Self.noPresenterCard, seq)
        }
        return (pictureWithCardsLocked(), seq)
    }

    /// The presenter's own picture (their video, or a still of it), without the host's slide on air or any cards drawn over it,
    /// for the small live thumbnail in the Screen row. Nil when there is none: nothing arrived yet, or a Stop / lost link card
    /// is up. `seq` is the same counter `latestPicture` uses, so a caller can tell whether anything moved.
    func presenterPicture() -> (image: CIImage?, seq: UInt64) {
        lock.lock(); defer { lock.unlock() }
        if statusCard != nil { return (nil, seq) }
        return (still ?? image, seq)
    }

    /// The slot's picture while no presenter has shared yet (stage-mode S2.6), made once.
    /// Owner 2026-12-20: a quiet capture is black on the room screen, not a calm card (nor the held picture).
    private static let quietCard: CIImage? = blackSlot
    /// What the slot looks like under every status card (`PresentationRules.slotLook`): plain black at the slot's size.
    private static let blackSlot: CIImage? = CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: PresentationRules.statusCardSize))
    private static let noPresenterCard: CIImage? = StageCardDrawing.noPresenterCard()

    /// Under the lock. The question and join cards are on top of WHATEVER the slot holds (owner, 2026-12-16: "those are
    /// master"): a slide of the host's, the presenter's picture, a status card, or nothing yet (then a plain backdrop).
    private func pictureWithCardsLocked() -> CIImage? {
        guard let overlay = cardOverlayLocked(), let layer else { return slotPicture }
        return StageCardDrawing.compose(slotPicture ?? Self.backdrop, layerSize: layer.size, overlay: overlay)
    }

    /// Under the lock: the cards as they are now, nil when the Mac draws none.
    private func cardOverlayLocked() -> StageCardDrawing.Overlay? {
        guard macOn, let layer else { return nil }
        let now = Self.now()
        let overlay: StageCardDrawing.Overlay
        if timeline.isAnimating(at: now) {
            // In motion: the clock's last painted frame (until its first one, the cards as they were at rest).
            guard let o = dynamicOverlay ?? restOverlay else { return nil }
            overlay = o
        } else {
            overlay = StageCardDrawing.restOverlay(timeline.frame(at: now), layer: layer)
            restOverlay = overlay
        }
        guard !overlay.images.isEmpty || overlay.scrim > 0.001 || overlay.slide != .full else { return nil }
        return overlay
    }

    // MARK: A room of Greenroom Rooms

    /// THE one gate. A room draws its cards itself, on every finished picture (`RoomOverlay`): while this is on the feed
    /// draws no card on any picture and tells the presenter\u{2019}s page of none (`recompute`).
    private var roomOwnsCards = false

    func setRoomOwnsCards(_ on: Bool) {
        lock.lock()
        let changed = roomOwnsCards != on
        roomOwnsCards = on
        if changed { seq &+= 1 }
        lock.unlock()
        if changed { recompute() }
    }

    /// Under the lock: the one picture in the slot, without cards.
    private var slotPicture: CIImage? { ownSlide ?? statusCard ?? still ?? image }

    private static let backdrop = CIImage(color: CIColor(red: StageFrame.ink.red, green: StageFrame.ink.green, blue: StageFrame.ink.blue))
        .cropped(to: CGRect(origin: .zero, size: StageFrame.output))

    /// What the Projector must show whatever the recording's layout does: the host's slide on air, or the slot
    /// with the cards up when the layout has no screen of its own. Nil when neither.
    func projectorPicture(layoutShowsScreen: Bool) -> CIImage? {
        lock.lock(); defer { lock.unlock() }
        // S27 (E9): a presenter whose capture has been quiet for 3 s is a calm card on the room screen, never a frozen frame.
        // Only the Projector asks here: the recording and the console keep what they had.
        if ownSlide == nil, image != nil, statusCard == nil,
           ProjectorStateRules.freshness(quietFor: quietSince.map { Self.now() - $0 }) == .waitingCard,
           let card = Self.quietCard { return card }
        guard ownSlide != nil || (!layoutShowsScreen && macDrawsCards()) else { return nil }
        return pictureWithCardsLocked()
    }

    /// The console's Presenter line while the presenter's laptop plays the picture on the room screen.
    var roomScreenLine: String? {
        lock.lock(); defer { lock.unlock() }
        if case .presenterVideo(.roomScreen) = pictureKind() { return PresenterCardRules.roomStatus(lost: roomLost) }
        return nil
    }

    /// The presenter's page says its tab lost (or got back) the big screen (`{"type":"room","state":...}` on `control`).
    func presenterRoom(lost: Bool) { lock.lock(); roomLost = lost; lock.unlock() }

    /// Under the lock: the Mac composites the cards over the picture `latestPicture()` would return (S9.9). A card
    /// that is going out is still drawn until its motion ends.
    private func macDrawsCards() -> Bool { macOn && timeline.isVisible(at: Self.now()) }

    /// Under the lock: what the layer must hold. Every card on the picture now (parts, for the motion) and every card the motion
    /// ends on (its finished picture, for the rest).
    private func wantedCards(at now: TimeInterval) -> [StageCardDrawing.Want] {
        var out: [StageCardDrawing.Want] = []
        func add(_ item: StageCardItem, _ w: Double, rest: Bool) {
            if let i = out.firstIndex(where: { $0.item == item && abs($0.w - w) < 1e-6 }) { out[i].rest = out[i].rest || rest }
            else { out.append(.init(item: item, w: w, rest: rest)) }
        }
        let current = timeline.frame(at: now), settled = timeline.frame(at: now + 3600)
        for (frame, rest) in [(current, !current.moving), (settled, true)] {
            for j in frame.joins { add(.join(j.card), j.w, rest: rest) }
            for q in frame.questions {
                add(.question(q.card), q.w, rest: rest)
                if let from = q.heightFrom { add(.question(from), q.w, rest: false) }
                for t in q.texts { add(.question(t.card), q.w, rest: false) }
            }
        }
        return out
    }

    /// Under the lock: what the screen slot holds, for `CardOwnerRules`.
    private func pictureKind() -> CardOwnerRules.Picture {
        if ownSlide != nil { return .ownSlide }
        if statusCard != nil { return .statusCard }
        if image == nil { return .none }
        return slideDrawn ? .macSlide : .presenterVideo(shareKind)
    }

    /// The console's line about the cards, nil when nothing needs saying.
    func cardNote(screenInShot: Bool) -> String? {
        lock.lock(); defer { lock.unlock() }
        return CardOwnerRules.decide(projectorOpen: projectorOpen, picture: pictureKind(), cardsShown: !cards.isEmpty,
                                     screenInShot: screenInShot, pageShowsSlide: pageShowsSlide).note?.text
    }

    /// Under the lock: the picture the cards would sit on.
    private var cardBase: CIImage { slotPicture ?? Self.backdrop }

    private static func onCanvas(_ slide: CIImage) -> CIImage {
        let e = slide.extent
        guard let size = OwnSlideRules.canvas(for: e.size) else { return slide }
        return slide.transformed(by: CGAffineTransform(translationX: (size.width - e.width) / 2 - e.minX, y: -e.minY))
            .composited(over: CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: CGRect(origin: .zero, size: size)))
    }

    /// S15: puts the host's own slide (already decoded, never per frame) in the screen slot, or takes it off (nil).
    func setOwnSlide(_ slide: CIImage?) {
        lock.lock()
        if slide == nil, ownSlide != nil { ownSlideOffAirAt = Self.now() } else if slide != nil { ownSlideOffAirAt = nil }
        ownSlide = slide.map(Self.onCanvas); seq &+= 1
        lock.unlock()
        recompute()
    }

    /// S15.10: the presenter page can show the host's slide (or its connection is gone: false).
    func setPageShowsSlide(_ shows: Bool) {
        lock.lock()
        guard pageShowsSlide != shows else { lock.unlock(); return }
        pageShowsSlide = shows; seq &+= 1
        lock.unlock()
        recompute()
    }

    /// Under the lock: the presenter's capture may hold the host's slide now, so its frames and stills are not kept.
    private func ignoresPresenterVideoLocked() -> Bool {
        HostSlideRules.ignoresPresenterVideo(ownSlideOnAir: ownSlide != nil, pageShowsSlide: pageShowsSlide,
                                             clearedAgo: ownSlideOffAirAt.map { Self.now() - $0 })
    }

    /// Stores the cards; the picture is new when they change (so a recorder redraws). Returns the old ones.
    func swapCards(_ new: StageCards) -> StageCards {
        lock.lock()
        let old = cards
        guard old != new else { lock.unlock(); return old }
        cards = new
        let now = Self.now()
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let width = StageCardDrawing.drawSize(of: cardBase)?.width ?? StageFrame.output.width
        let lines: (StageCards.Question) -> Int = { StageCardDrawing.lineCount($0, width: width) }
        // A question going away goes first; otherwise the join card goes first, so the question can wait for it to settle (the page's order too).
        if new.question == nil {
            timeline.setQuestion(nil, at: now, reduced: reduce, lineCount: lines)
            timeline.setJoin(new.join, at: now, reduced: reduce)
        } else {
            timeline.setJoin(new.join, at: now, reduced: reduce)
            timeline.setQuestion(new.question, at: now, reduced: reduce, lineCount: lines)
        }
        seq &+= 1
        startMotionClockLocked()
        lock.unlock()
        recompute()
        return old
    }

    /// The ONE place S9.9 is applied. Every input that can change who draws the cards (Projector, share kind, the
    /// picture's kind, the cards) ends here: it asks `CardOwnerRules`, tells the presenter page only what changed
    /// (clearing it FIRST when the Mac takes over presenter video, and holding the Mac back `handoverDelay` so the page's
    /// card still in flight is gone: a brief gap is fine, a double is not), switches the Mac, and bumps the sequence so
    /// the recorder redraws. Any thread.
    func recompute() {
        lock.lock()
        var d = CardOwnerRules.decide(projectorOpen: projectorOpen, picture: pictureKind(), cardsShown: !cards.isEmpty, pageShowsSlide: pageShowsSlide)
        if roomOwnsCards { d = .init(macDraws: false, pageDraws: false, note: nil) }
        decision = d
        let wantPage = d.pageDraws ? cards : StageCards()
        let old = sentToPage
        sentToPage = wantPage
        var mac = d.macDraws
        var retryIn: TimeInterval?
        if mac, !macOn {
            if case .presenterVideo = pictureKind(), old != StageCards(), wantPage == StageCards() {   // the page was drawing and is told to stop just now
                macNotBefore = Date().addingTimeInterval(CardOwnerRules.handoverDelay)
            }
            let wait = macNotBefore.timeIntervalSinceNow
            if wait > 0 { mac = false; retryIn = wait }
        }
        let flipped = mac != macOn
        macOn = mac
        if flipped {
            // The Mac starts (or stops) drawing cards the room already has: they are simply there, no entrance (S9.10).
            timeline.snap(question: cards.question, join: cards.join)
            dynamicOverlay = nil; restOverlay = nil
            seq &+= 1
        }
        lock.unlock()
        if old.question != wantPage.question {
            PresenterChannel.shared.set(kind: "question", card: wantPage.question.map(PresenterRules.questionCard))
        }
        if old.join != wantPage.join {
            PresenterChannel.shared.set(kind: "join", card: wantPage.join.map(PresenterRules.joinCard))
        }
        if let retryIn {
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + retryIn + 0.02) { [weak self] in self?.recompute() }
        }
        prepareLayer()
    }

    /// Draws the cards at the slide's size on a background queue, only for cards not yet drawn at that size (the ones
    /// up, and the ones still moving out), then swaps the result in (and bumps the sequence so the recorder picks it up).
    private func prepareLayer() {
        lock.lock()
        let now = Self.now()
        let wants = wantedCards(at: now)
        guard macOn, !wants.isEmpty, let size = StageCardDrawing.drawSize(of: cardBase) else { lock.unlock(); return }
        if let layer, layer.size == size, wants.allSatisfy({ layer.holds($0) }) { lock.unlock(); return }
        layerGeneration += 1
        let generation = layerGeneration, previous = layer
        lock.unlock()
        overlayQueue.async { [weak self] in
            let made = StageCardDrawing.makeLayer(wants, size: size, reusing: previous)
            guard let self else { return }
            self.lock.lock()
            if self.layerGeneration == generation {
                self.layer = made
                self.seq &+= 1
            }
            self.lock.unlock()
        }
    }

    /// Under the lock: while a card moves, a 60 Hz tick advances `seq` (and so wakes the Projector and the recorder to
    /// draw the next frame of the motion); when the motion ends it ticks once more for the picture at rest, frees the
    /// pictures nothing needs, and stops.
    private func startMotionClockLocked() {
        guard macOn, motionClock == nil, timeline.isAnimating(at: Self.now()) else { return }
        let timer = DispatchSource.makeTimerSource(queue: motionQueue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(16), leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in self?.motionTick() }
        motionClock = timer
        timer.resume()
    }

    /// One tick of the clock, on `motionQueue`: paints the frame of the motion for `now` (off the lock: this is where the cost
    /// is), then publishes it. Readers only ever pick up the finished picture.
    private func motionTick() {
        lock.lock()
        let now = Self.now()
        let frame = macOn && timeline.isAnimating(at: now) ? timeline.frame(at: now) : nil
        let layer = self.layer
        var painter = self.painter
        lock.unlock()
        var overlay: StageCardDrawing.Overlay?
        if let frame, let layer {
            if painter?.size != layer.size { painter = StageCardPainter(size: layer.size) }
            overlay = painter?.overlay(for: frame, layer: layer)
        }
        lock.lock()
        self.painter = painter
        let after = Self.now()
        if macOn && timeline.isAnimating(at: after) {
            if let overlay { dynamicOverlay = overlay }
        } else {
            // The motion is over: the cards are at rest (their finished pictures), the motion's memory is freed, one last tick.
            motionClock?.cancel(); motionClock = nil
            dynamicOverlay = nil
            self.painter = nil
            if let kept = self.layer {
                let wants = wantedCards(at: after)
                self.layer = wants.isEmpty ? nil : StageCardDrawing.Layer(
                    size: kept.size,
                    pieces: kept.pieces.filter { p in wants.contains { $0.rest && $0.item == p.item && abs($0.w - p.w) < 1e-6 } },
                    questions: kept.questions.filter { p in wants.contains { $0.item == .question(p.question) } },
                    joins: kept.joins.filter { p in wants.contains { $0.item == .join(p.join) } })
            }
        }
        seq &+= 1
        lock.unlock()
    }

    /// S9.9: the Projector opened or closed. Also read by `PresenterPeer` (S18: it asks the page for 60 fps while open).
    var isProjectorOpen: Bool { lock.lock(); defer { lock.unlock() }; return projectorOpen }

    /// S27 (E2): the Projector's display is gone and it waits for one (or it is back). Read by `PresenterPeer` for `caps`.
    var isProjectorWaitingForDisplay: Bool { lock.lock(); defer { lock.unlock() }; return projectorWaiting }

    func setProjectorWaitingForDisplay(_ waiting: Bool) {
        lock.lock()
        guard projectorWaiting != waiting else { lock.unlock(); return }
        projectorWaiting = waiting
        lock.unlock()
        NotificationCenter.default.post(name: .presentationProjectorChanged, object: nil)
    }
    private var projectorWaiting = false

    /// The Room screen choice and the second display (set by the coordinator); `caps` and the console's line follow them.
    func setRoomScreen(place: HopRules.Place, display: RoomScreenChoice.DisplayState) {
        lock.lock()
        guard roomPlace != place || roomDisplay != display else { lock.unlock(); return }
        roomPlace = place; roomDisplay = display
        seq &+= 1
        lock.unlock()
        recompute()
        NotificationCenter.default.post(name: .presentationProjectorChanged, object: nil)
    }
    private var roomPlace = HopRules.Place.presenterLaptop
    private var roomDisplay = RoomScreenChoice.DisplayState.none

    /// What `caps` tells the presenter page (read by `PresenterPeer`).
    var capsFacts: (projector: Bool, reason: ProjectorStateRules.Reason?) {
        lock.lock(); defer { lock.unlock() }
        return RoomScreenChoice.capsFacts(place: roomPlace, open: projectorOpen, display: roomDisplay, waiting: projectorWaiting)
    }
    /// S29: the flow the presenter page guides, from the Room screen choice alone.
    var capsMode: RoomScreenChoice.Mode {
        lock.lock(); defer { lock.unlock() }
        return RoomScreenChoice.mode(place: roomPlace)
    }
    /// S27 (E9): since when the presenter's page says its capture is quiet (uptime), nil when it is not.
    private var quietSince: TimeInterval?

    func presenterQuiet(on: Bool) {
        lock.lock()
        let was = quietSince != nil
        quietSince = on ? (quietSince ?? Self.now()) : nil
        if was != on { seq &+= 1 }
        lock.unlock()
    }

    /// The console's / crew's note under the Presenter card (nil: nothing to say).
    var projectorLine: String? {
        let sharing: Bool
        switch status { case .streaming, .slides: sharing = true; default: sharing = false }
        lock.lock(); let open = projectorOpen; lock.unlock()
        let facts = capsFacts
        return ProjectorStateRules.projectorLine(reason: facts.reason, projector: facts.projector, open: open, presenterSharing: sharing)
    }
    var quietNote: String? {
        lock.lock(); defer { lock.unlock() }
        if statusCardKind == .blank { return PresentationRules.noScreenLine }
        return ProjectorStateRules.quietNote(quietFor: quietSince.map { Self.now() - $0 })
    }

    func setProjectorOpen(_ open: Bool) {
        lock.lock()
        guard projectorOpen != open else { lock.unlock(); return }
        projectorOpen = open
        seq &+= 1
        lock.unlock()
        recompute()
        NotificationCenter.default.post(name: .presentationProjectorChanged, object: nil)
    }

    /// S18: told whenever the picture in the screen slot may have changed (any thread, under the lock: return at once).
    /// One observer (the Projector's renderer); nil stops it.
    func setArrivalObserver(_ observer: (() -> Void)?) { lock.lock(); arrivalObserver = observer; lock.unlock() }

    /// The presenter page said how it shares (`{"type":"share","kind":...}`).
    func presenterShares(_ kind: CardOwnerRules.ShareKind) {
        lock.lock()
        guard shareKind != kind else { lock.unlock(); return }
        shareKind = kind; roomLost = false; seq &+= 1
        lock.unlock()
        recompute()
    }

    /// A decoded frame from the link stream (S3.2). Any thread. While a sharp still shows (S16) the frame is only kept underneath:
    /// the page says `motion` when the picture really changes (`stillMotion`).
    func offerFrame(_ original: CIImage) {
        lock.lock()
        let frame = croppedLocked(original)
        // After a Stop or a lost presenter, frames still in flight must not bring the old picture back over the card
        // (owner, 2026-12-15: "I still see the presentation" after Stop). Only a new `hello` lets video through again.
        if videoHeld || ignoresPresenterVideoLocked() { lock.unlock(); return }
        let before = pictureKind()
        image = frame
        if still != nil { lock.unlock(); return }   // the still stays until the page says motion
        slideDrawn = false; clearCard(); seq &+= 1
        let changed = pictureKind() != before
        lock.unlock()
        if changed { recompute() } else { prepareLayer() }
        publish(.streaming)
    }

    /// The rectangle of the presenter's capture that is the picture (black bars trimmed by the page, `StageCropRules`); the whole
    /// frame until the page says otherwise. Cleared by a new `hello`, a stop and a lost presenter.
    private var presenterCrop = StageCropRules.full

    /// The page found (or lost) the picture's rectangle inside the shared screen. Frames from now on are cropped to it.
    /// Greenroom Rooms keeps the whole frame whatever a page says (one left open in a tab may still say): `edgeRemovalEnabled`.
    func setPresenterCrop(_ rect: CGRect) {
        guard AppIdentity.edgeRemovalEnabled else { return }
        lock.lock(); presenterCrop = rect; lock.unlock()
    }

    /// Under the lock: a frame or still cropped to the presenter's crop, moved back to the origin so it fits like any picture.
    private func croppedLocked(_ picture: CIImage) -> CIImage {
        guard let r = StageCropRules.pixelRect(for: presenterCrop, in: picture.extent) else { return picture }
        return picture.cropped(to: r).transformed(by: CGAffineTransform(translationX: -r.minX, y: -r.minY))
    }

    /// Under the lock: the still goes. True when there was one.
    private func dropStillLocked() -> Bool {
        guard still != nil else { return false }
        still = nil
        return true
    }

    /// The page saw the picture change (`{"type":"motion"}` on the still channel): the video shows again.
    func stillMotion() {
        lock.lock()
        let had = dropStillLocked()
        if had { seq &+= 1 }
        lock.unlock()
        guard had else { return }
        prepareLayer()
        fireStill(.gone)
    }

    /// S16: a sharp still arrived (already decoded). It shows at once, over the latest video frame, until the page says `motion`.
    /// With no video behind it the still is the picture itself (`StillRules.placement`), so a presenter whose browser sends
    /// no video is still seen, and the cards have a picture to sit on.
    func offerStill(_ original: CIImage) {
        lock.lock()
        let picture = croppedLocked(original)
        let place = StillRules.placement(videoHeld: videoHeld, hostSlideUp: ignoresPresenterVideoLocked(), cardUp: statusCard != nil,
                                         macSlideUp: slideDrawn, hasVideo: image != nil)
        if place == .drop { lock.unlock(); return }
        if place == .alone { image = picture; slideDrawn = false; clearCard() }
        still = picture; seq &+= 1
        lock.unlock()
        if place == .alone { recompute(); publish(.streaming) } else { prepareLayer() }
        fireStill(.shown)
    }

    private func fireStill(_ event: StillEvent) {
        lock.lock(); let hook = stillHook; lock.unlock()
        hook?(event)
    }

    /// Whether a sharp still is on the screen now (the console reads it).
    var isShowingStill: Bool { lock.lock(); defer { lock.unlock() }; return still != nil }

    /// The peer that owns the page's connection listens for what happens to the still; only that owner can clear it.
    func setStillHook(owner: AnyObject, _ hook: ((StillEvent) -> Void)?) {
        lock.lock()
        if hook != nil { stillOwner = owner; stillHook = hook } else if stillOwner === owner { stillOwner = nil; stillHook = nil }
        lock.unlock()
    }

    /// Set by Stop or a lost presenter, cleared by the presenter's next `hello`: video frames are ignored meanwhile.
    private var videoHeld = false

    /// A PDF page the Mac drew is in the slot, with no card over it.
    var isShowingDeckSlide: Bool { lock.lock(); defer { lock.unlock() }; return slideDrawn && image != nil && statusCard == nil }

    /// The presenter's connection closed (bye, link lost): the screen slot shows the disconnected card.
    func presenterDisconnected() { presenterQuiet(on: false); setPresenterCrop(StageCropRules.full); holdVideo(); resetShareKind(); showCard(.disconnected) }

    /// The server's `joined` (the page connected, or came back by reload, channel close or an ICE drop): hold the video and
    /// leave the state as it is. A stop stays "stopped"; a lost picture or an old "disconnected" card gives way to "waiting"
    /// (the page says `hello` if it is sharing). Never "disconnected": the presenter just arrived.
    func presenterRejoined() {
        holdVideo(); resetShareKind()
        lock.lock(); let keep = PresentationRules.keepsStateOnRejoin(card: statusCardKind, slideDrawn: slideDrawn); lock.unlock()
        if !keep { showCard(.waiting) }
    }

    /// The presenter pressed Stop (`{"type":"stop"}` on `control`): the screen slot shows the stopped card.
    func presenterStopped() { presenterQuiet(on: false); setPresenterCrop(StageCropRules.full); holdVideo(); showCard(.stopped) }

    private func holdVideo() { lock.lock(); videoHeld = true; let had = dropStillLocked(); let hook = stillHook; lock.unlock(); if had { hook?(.gone) } }

    /// A `hello` from the presenter (they started again) changes nothing here: the card stays until a NEW slide or
    /// video frame arrives (the page sends `goto` after `hello` for a PDF), so a stale frame never comes back (S13.5).
    func presenterHello() { lock.lock(); quietSince = nil; videoHeld = false; presenterCrop = StageCropRules.full; let had = dropStillLocked(); let hook = stillHook; seq &+= had ? 1 : 0; lock.unlock(); if had { hook?(.gone) }; resetShareKind() }

    /// A new `hello` or a lost presenter: the old share kind is no longer known (the page says it again after `hello`).
    private func resetShareKind() { presenterShares(.unknown) }

    private func showCard(_ kind: PresentationRules.StatusCard) {
        lock.lock()
        guard image != nil || kind == .blank, statusCardKind != kind else { lock.unlock(); return }
        lock.unlock()
        guard let card = Self.blackSlot else { return }   // `PresentationRules.slotLook(for:)` is black for every card; the words go to the console
        lock.lock()
        statusCard = card; statusCardKind = kind; seq &+= 1
        lock.unlock()
        recompute()
        switch kind {
        case .reconnecting: break   // the status stays as it was: the link state says "reconnecting"
        case .stopped: publish(.stopped)
        case .waiting: publish(.waiting)
        case .disconnected: publish(.disconnected)
        case .blank: break   // the status stays; the console's line says nothing is showing (`nothingShowing`)
        }
    }

    /// B (stage-webrtc S29.9): the page says the shared display went away (`none`) or is back (`live`). `none`: black at once (a status
    /// card of black over the old picture, the still and the quiet clock gone, frames held back, so a frozen capture cannot bring the
    /// slide back). `live`: frames flow again; the black stays until the first new frame is drawn. A slide the Mac drew is not the capture.
    func presenterScreen(live: Bool) {
        if live { lock.lock(); videoHeld = false; lock.unlock(); return }
        lock.lock(); let drawn = slideDrawn; lock.unlock()
        guard !drawn else { return }
        presenterQuiet(on: false); holdVideo(); showCard(.blank)
    }

    /// The console's line while the presenter's screen is not showing (nil otherwise).
    var nothingShowing: Bool { lock.lock(); defer { lock.unlock() }; return statusCardKind == .blank }

    /// ICE dropped for a moment while a picture was up: the slot shows the "reconnecting" card instead of holding the last frame
    /// (S18.5). Video is not held: if frames still arrive, the next one takes the card away.
    func presenterReconnecting() {
        lock.lock(); let hasCard = statusCardKind != nil; lock.unlock()
        if !hasCard { showCard(.reconnecting) }   // a stopped or disconnected card already says more
    }

    /// ICE is back: the reconnecting card (only that one) goes, and the picture under it shows again.
    func presenterReconnected() {
        lock.lock()
        guard statusCardKind == .reconnecting else { lock.unlock(); return }
        clearCard(); seq &+= 1
        lock.unlock()
        recompute()
    }

    /// Under the lock.
    private func clearCard() { statusCard = nil; statusCardKind = nil }

    /// The session is over or a new one begins: nothing of the last presenter stays (picture, still, slides, status card), and the
    /// state is "nobody yet", not "disconnected". The host's own slide and the cards are theirs, so they stay. Frames still in
    /// flight are ignored until the next presenter's `hello`.
    func presenterCleared() {
        forgetDeck()
        lock.lock()
        quietSince = nil; image = nil; presenterCrop = StageCropRules.full; slideDrawn = false; clearCard(); videoHeld = true; shareKind = .unknown; roomLost = false; seq &+= 1
        let had = dropStillLocked(); let hook = stillHook
        lock.unlock()
        if had { hook?(.gone) }
        recompute()
        publish(.waiting, resetShown: true)
    }

    /// Back to the empty state (new session, or Stage mode left).
    func reset() {
        lock.lock(); image = nil; ownSlide = nil; ownSlideOffAirAt = nil; slideDrawn = false; clearCard(); videoHeld = false; layer = nil; layerGeneration += 1; timeline.snap(question: cards.question, join: cards.join); dynamicOverlay = nil; restOverlay = nil; shareKind = .unknown; seq &+= 1
        let had = dropStillLocked(); let hook = stillHook
        lock.unlock()
        if had { hook?(.gone) }
        recompute()
        publish(.waiting, resetShown: true)
    }

    // MARK: PDF slides (S3.1) — implemented in PresentationFeed+PDF.swift

    /// Set by the PDF extension; the page count of the loaded deck.
    func setSlideImage(_ slide: CIImage, current: Int, count: Int) {
        lock.lock(); image = slide; slideDrawn = true; clearCard(); seq &+= 1
        let had = dropStillLocked(); let hook = stillHook
        lock.unlock()
        if had { hook?(.gone) }
        recompute()
        publish(.slides(current: current, count: count))
    }

    /// The newest status asked for, so a steady stream of frames (30 a second) does not hop to the main thread each time.
    private var lastPublished: Status = .waiting

    private func publish(_ next: Status, resetShown: Bool = false) {
        lock.lock(); let same = lastPublished == next; lastPublished = next; lock.unlock()
        var shown: Bool? = resetShown ? false : nil
        switch next { case .slides, .streaming, .stopped: shown = true; default: break }
        if same && shown == nil { return }
        if Thread.isMainThread {
            if let shown, everShown != shown { everShown = shown }
            if status != next { status = next }
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if let shown, self.everShown != shown { self.everShown = shown }
                guard self.status != next else { return }
                self.status = next
            }
        }
    }
}

extension Notification.Name {
    /// The Projector opened or closed (`PresentationFeed.setProjectorOpen`): the presenter's frame rate ask follows (S18).
    static let presentationProjectorChanged = Notification.Name("greenroom.presentation.projectorChanged")
}
