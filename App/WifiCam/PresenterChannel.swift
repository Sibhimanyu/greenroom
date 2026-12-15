import Foundation

/// The Mac's line to the live presenter page (the projector's top layer). The server plugs its socket in while a
/// presenter is connected; anything the Mac wants on that display goes through here. The current card is kept and sent
/// again when a presenter joins or rejoins. Any thread.
final class PresenterChannel: @unchecked Sendable {
    static let shared = PresenterChannel()
    private let lock = NSLock()
    private var sender: ((String) -> Void)?
    private var card: (title: String, body: String)?

    /// Server only: a presenter socket is live (a closure that sends text to it) or gone (nil).
    func attach(_ send: ((String) -> Void)?) {
        lock.lock(); sender = send; let c = card; lock.unlock()
        if let send, let c { send(PresenterRules.overlayMessage(title: c.title, body: c.body)) }
    }

    func send(overlay title: String, body: String) {
        lock.lock(); card = (title, body); let s = sender; lock.unlock()
        s?(PresenterRules.overlayMessage(title: title, body: body))
    }

    func clearOverlay() {
        lock.lock(); card = nil; let s = sender; lock.unlock()
        s?(PresenterRules.overlayMessage(title: nil, body: nil))
    }
}
