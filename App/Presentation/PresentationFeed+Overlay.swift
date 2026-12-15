import Foundation

/// The top layer of the presenter page and of the picture (docs/specs/stage-mode.md S7.2, S9).
/// Any thread; a no-op for the page while no presenter is connected (the cards are shown when one joins).
extension PresentationFeed {
    /// A generic card (title and body) on the presenter page only.
    func showOverlay(title: String, body: String) { PresenterChannel.shared.send(overlay: title, body: body) }
    func hideOverlay() { PresenterChannel.shared.clearOverlay() }

    /// S9: the question and join cards. ONE entry point for both places the room sees them (S9.9): `CardOwnerRules` says
    /// whether the presenter page (over the overlay channel) or the Mac (the picture, `latestPicture()`) draws them,
    /// and the Projector switching goes through `syncPage` the same way.
    func setCards(_ new: StageCards) {
        _ = swapCards(new)   // ends in `recompute`, which also tells the presenter page
    }
}
