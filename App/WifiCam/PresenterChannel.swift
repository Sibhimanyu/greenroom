import Foundation

/// The Mac's line to the live presenter page (the projector's top layer). The server plugs its socket in while a
/// presenter is connected; anything the Mac wants on that display goes through here. The current card of each kind
/// (generic card, audience question, join card) is kept and sent again when a presenter joins or rejoins. Any thread.
final class PresenterChannel: @unchecked Sendable {
    static let shared = PresenterChannel()
    private let lock = NSLock()
    private var sender: ((String) -> Void)?
    /// The WebRTC `control` channel (docs/specs/stage-webrtc.md); both paths get every card while both are live.
    private var rtcSender: ((String) -> Void)?
    private weak var rtcOwner: AnyObject?
    private var current: [String: String] = [:]   // kind -> the message that shows it

    /// Server only: a presenter socket is live (a closure that sends text to it) or gone (nil).
    func attach(_ send: ((String) -> Void)?) {
        lock.lock(); sender = send; let all = current.sorted { $0.key < $1.key }.map(\.value); lock.unlock()
        if let send { for message in all { send(message) } }
    }

    /// The presenter over WebRTC: a closure that sends text on its `control` channel, or nil when it is gone.
    /// With several presenters in (stage-webrtc S28) only the one on air has the line; `owner` is the peer, so one that stood by
    /// and closes never cuts the line of the one that took over.
    func attachRTC(owner: AnyObject, _ send: ((String) -> Void)?) {
        lock.lock()
        if send == nil, rtcOwner !== owner { lock.unlock(); return }
        rtcSender = send; rtcOwner = send == nil ? nil : owner
        let all = current.sorted { $0.key < $1.key }.map(\.value); lock.unlock()
        if let send { for message in all { send(message) } }
    }

    /// Puts a card of `kind` up (or takes it down with nil).
    func set(kind: String, card: [String: String]?) {
        let message = PresenterRules.cardMessage(kind: kind, card: card)
        lock.lock(); current[kind] = card == nil ? nil : message; let s = sender, r = rtcSender; lock.unlock()
        s?(message); r?(message)
    }

    func send(overlay title: String, body: String) { set(kind: "card", card: ["title": title, "body": body]) }
    func clearOverlay() { set(kind: "card", card: nil) }
}
