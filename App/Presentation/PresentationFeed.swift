import CoreImage
import Foundation

/// The Presentation source of Stage mode (docs/specs/stage-mode.md S2-S5).
///
/// One owner for "what the slides look like right now". Two writers feed it:
/// - the presenter page's PDF upload (`loadPDF`, `goTo`), drawn on the Mac;
/// - the presenter page's link stream (`offerFrame`), decoded video frames.
/// One reader takes from it: the compositor's screen slot (`latestImage`), and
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
        case presenterLeft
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

    /// Changes whenever a new picture arrives, so a layer recorder can tell a repeated tick from a new picture.
    var pictureSeq: UInt64 { lock.lock(); defer { lock.unlock() }; return seq }

    /// The picture for the screen slot, or nil before anything arrived.
    /// After the presenter leaves, the last picture stays (S5: never black).
    func latestImage() -> CIImage? {
        lock.lock(); defer { lock.unlock() }
        return image
    }

    /// A decoded frame from the link stream (S3.2). Any thread.
    func offerFrame(_ frame: CIImage) {
        lock.lock(); image = frame; seq &+= 1; lock.unlock()
        publish(.streaming)
    }

    /// The presenter's connection closed. Keeps the last picture.
    func presenterDisconnected() {
        publish(.presenterLeft)
    }

    /// Back to the empty state (new session, or Stage mode left).
    func reset() {
        lock.lock(); image = nil; seq &+= 1; lock.unlock()
        publish(.waiting)
    }

    // MARK: PDF slides (S3.1) — implemented in PresentationFeed+PDF.swift

    /// Set by the PDF extension; the page count of the loaded deck.
    func setSlideImage(_ slide: CIImage, current: Int, count: Int) {
        lock.lock(); image = slide; seq &+= 1; lock.unlock()
        publish(.slides(current: current, count: count))
    }

    private func publish(_ next: Status) {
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
