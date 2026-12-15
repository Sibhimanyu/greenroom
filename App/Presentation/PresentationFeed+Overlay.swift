import Foundation

/// The hook for the questions feature: a card shown over the presenter page's slides (the projector's top layer).
/// Nothing in the Mac UI calls it yet. Any thread; a no-op while no presenter is connected (the card is shown when one joins).
extension PresentationFeed {
    func showOverlay(title: String, body: String) { PresenterChannel.shared.send(overlay: title, body: body) }
    func hideOverlay() { PresenterChannel.shared.clearOverlay() }
}
