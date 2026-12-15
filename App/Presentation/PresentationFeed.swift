import CoreImage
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
    /// The address the presenter opens (set by the server once it listens).
    @Published var presenterPageURL: URL?
    /// "New link" in the panel (S8): set once by the server's owner; call on the main thread.
    var onNewLink: (() -> Void)?

    private let lock = NSLock()
    private var image: CIImage?
    private var seq: UInt64 = 0
    /// S9: what the room sees over the slides. Who draws them is `CardOwnerRules` (S9.9): the Mac over the pictures it
    /// draws itself, and over the presenter's video too while the Projector is open; the page otherwise.
    private var cards = StageCards()
    private var slideDrawn = false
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

    /// The finished card layer for `cards` at some slide size, made on `overlayQueue` and swapped in under the lock.
    private var layer: StageCardDrawing.Layer?
    private var layerGeneration = 0
    private let overlayQueue = DispatchQueue(label: "greenroom.stage.cards", qos: .userInitiated)

    /// The picture for the screen slot and its sequence number, read together under ONE lock so the number always
    /// belongs to the picture (a layer recorder uses it to tell a repeated tick from a new picture). The picture is nil
    /// before anything arrived; after Stop or a lost presenter it is a card saying so (S13.5), with a new sequence number.
    func latestPicture() -> (image: CIImage?, seq: UInt64) {
        lock.lock(); defer { lock.unlock() }
        if let ownSlide { return (ownSlide, seq) }
        if let statusCard { return (statusCard, seq) }
        guard let base = image else { return (nil, seq) }
        guard macDrawsCards(), let layer, layer.cards == cards else { return (base, seq) }
        return (StageCardDrawing.compose(base, layer: layer), seq)
    }

    /// Under the lock: the Mac composites the cards over the picture `latestPicture()` would return (S9.9).
    private func macDrawsCards() -> Bool {
        guard !cards.isEmpty else { return false }
        let kind: CardOwnerRules.Picture = ownSlide != nil ? .ownSlide : statusCard != nil ? .statusCard
            : slideDrawn ? .macSlide : .presenterVideo
        return CardOwnerRules.macDraws(projectorOpen: projectorOpen, picture: kind)
    }

    /// Under the lock: the picture the cards would sit on.
    private var cardBase: CIImage? { ownSlide ?? (statusCard == nil ? image : nil) }

    /// S15: puts the host's own slide (already decoded, never per frame) in the screen slot, or takes it off (nil).
    func setOwnSlide(_ slide: CIImage?) {
        lock.lock(); ownSlide = slide; seq &+= 1; lock.unlock()
        prepareLayer()
    }

    /// Stores the cards; the picture is new when they change (so a recorder redraws). Returns the old ones.
    func swapCards(_ new: StageCards) -> StageCards {
        lock.lock()
        let old = cards
        guard old != new else { lock.unlock(); return old }
        let drewBefore = macDrawsCards()
        cards = new
        if new.isEmpty { layer = nil }
        if drewBefore || macDrawsCards() { seq &+= 1 }
        lock.unlock()
        prepareLayer()
        return old
    }

    /// Draws the cards at the slide's size on a background queue, only when the cards or the slide size changed since
    /// the layer was made, then swaps the result in (and bumps the sequence so the recorder picks it up).
    private func prepareLayer() {
        lock.lock()
        guard macDrawsCards(), let base = cardBase, let size = StageCardDrawing.drawSize(of: base) else { lock.unlock(); return }
        if let layer, layer.cards == cards, layer.size == size { lock.unlock(); return }
        layerGeneration += 1
        let generation = layerGeneration, wanted = cards
        lock.unlock()
        overlayQueue.async { [weak self] in
            let made = StageCardDrawing.makeLayer(wanted, size: size)
            guard let self else { return }
            self.lock.lock()
            if self.layerGeneration == generation, let made {
                self.layer = made
                self.seq &+= 1
            }
            self.lock.unlock()
        }
    }

    /// S9.9: the Projector opened or closed. Under the lock the Mac's drawing flips (a new sequence number so the recorder
    /// redraws); the page's overlays are then resent or cleared by `CardOwnerRules`, through the same path `setCards` uses.
    func setProjectorOpen(_ open: Bool) {
        lock.lock()
        guard projectorOpen != open else { lock.unlock(); return }
        projectorOpen = open
        seq &+= 1
        lock.unlock()
        prepareLayer()
        syncPage()
    }

    /// Tells the presenter page the cards it should show now (all of them, or none while the Mac draws them), and only
    /// what differs from what it was last told.
    func syncPage() {
        lock.lock()
        let want = CardOwnerRules.pageDraws(projectorOpen: projectorOpen) ? cards : StageCards()
        let old = sentToPage
        sentToPage = want
        lock.unlock()
        if old.question != want.question {
            PresenterChannel.shared.set(kind: "question", card: want.question.map(PresenterRules.questionCard))
        }
        if old.join != want.join {
            PresenterChannel.shared.set(kind: "join", card: want.join.map(PresenterRules.joinCard))
        }
    }

    /// A decoded frame from the link stream (S3.2). Any thread.
    func offerFrame(_ frame: CIImage) {
        lock.lock()
        // After a Stop or a lost presenter, frames still in flight must not bring the old picture back over the card
        // (owner, 2026-12-15: "I still see the presentation" after Stop). Only a new `hello` lets video through again.
        if videoHeld { lock.unlock(); return }
        image = frame; slideDrawn = false; clearCard(); seq &+= 1; lock.unlock()
        prepareLayer()
        publish(.streaming)
    }

    /// Set by Stop or a lost presenter, cleared by the presenter's next `hello`: video frames are ignored meanwhile.
    private var videoHeld = false

    /// The presenter's connection closed (bye, link lost): the screen slot shows the disconnected card.
    func presenterDisconnected() { holdVideo(); showCard(.disconnected) }

    /// The presenter pressed Stop (`{"type":"stop"}` on `control`): the screen slot shows the stopped card.
    func presenterStopped() { holdVideo(); showCard(.stopped) }

    private func holdVideo() { lock.lock(); videoHeld = true; lock.unlock() }

    /// A `hello` from the presenter (they started again) changes nothing here: the card stays until a NEW slide or
    /// video frame arrives (the page sends `goto` after `hello` for a PDF), so a stale frame never comes back (S13.5).
    func presenterHello() { lock.lock(); videoHeld = false; lock.unlock() }

    private func showCard(_ kind: PresentationRules.StatusCard) {
        lock.lock()
        guard image != nil, statusCardKind != kind else { lock.unlock(); return }
        lock.unlock()
        guard let card = StageCardDrawing.statusCard(kind) else { return }
        lock.lock()
        statusCard = card; statusCardKind = kind; seq &+= 1
        lock.unlock()
        publish(kind == .stopped ? .stopped : .disconnected)
    }

    /// Under the lock.
    private func clearCard() { statusCard = nil; statusCardKind = nil }

    /// Back to the empty state (new session, or Stage mode left).
    func reset() {
        lock.lock(); image = nil; ownSlide = nil; slideDrawn = false; clearCard(); videoHeld = false; layer = nil; layerGeneration += 1; seq &+= 1; lock.unlock()
        publish(.waiting)
    }

    // MARK: PDF slides (S3.1) — implemented in PresentationFeed+PDF.swift

    /// Set by the PDF extension; the page count of the loaded deck.
    func setSlideImage(_ slide: CIImage, current: Int, count: Int) {
        lock.lock(); image = slide; slideDrawn = true; clearCard(); seq &+= 1; lock.unlock()
        prepareLayer()
        publish(.slides(current: current, count: count))
    }

    /// The newest status asked for, so a steady stream of frames (30 a second) does not hop to the main thread each time.
    private var lastPublished: Status = .waiting

    private func publish(_ next: Status) {
        lock.lock(); let same = lastPublished == next; lastPublished = next; lock.unlock()
        if same { return }
        if Thread.isMainThread {
            if status != next { status = next }
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.status != next else { return }
                self.status = next
            }
        }
    }
}
