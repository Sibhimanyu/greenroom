import Foundation

/// The top layer of the presenter page and of the picture (docs/specs/stage-mode.md S7.2, S9).
/// Any thread; a no-op for the page while no presenter is connected (the cards are shown when one joins).
extension PresentationFeed {
    /// A generic card (title and body) on the presenter page only.
    func showOverlay(title: String, body: String) { PresenterChannel.shared.send(overlay: title, body: body) }
    func hideOverlay() { PresenterChannel.shared.clearOverlay() }

    /// S9: the question and join cards. ONE entry point for both places the room sees them: the presenter page
    /// (over the overlay channel) and, for slides the Mac draws, the picture itself (`latestPicture()`, S9.6).
    func setCards(_ new: StageCards) {
        let old = swapCards(new)
        if old.question != new.question {
            PresenterChannel.shared.set(kind: "question", card: new.question.map(PresenterRules.questionCard))
        }
        if old.join != new.join {
            PresenterChannel.shared.set(kind: "join", card: new.join.map(PresenterRules.joinCard))
        }
    }
}
