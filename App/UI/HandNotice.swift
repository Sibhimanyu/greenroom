//
//  HandNotice.swift
//  Greenroom
//
//  Somebody raises a hand: the island says so, with Lower hand for a host or co-host
//  (Zoom lets nobody else lower one). The count on the People button stays until the
//  hands are down; this message goes after a few seconds. When to speak and the words
//  are HandNoticeRules.
//
import Foundation

@MainActor
final class HandNotice {

    private let lower: (UInt32) -> Bool
    private let log: (String) -> Void
    private var state = HandNoticeState()
    private var shownPrompt: UUID?
    private var shownToast: UUID?

    init(lower: @escaping (UInt32) -> Bool, log: @escaping (String) -> Void) {
        self.lower = lower
        self.log = log
    }

    func sync(raised: [RaisedHand], canLower: Bool) {
        // An open room says a raised hand itself (`RoomIslandRules.events`).
        if RoomQuiet.roomIsOpen { return hide() }
        switch state.update(raised: raised) {
        case .none: break
        case .hide: takeAway()
        case .show(let hands): show(hands, canLower: canLower)
        }
    }

    func hide() {
        takeAway()
        state = HandNoticeState()
    }

    private func show(_ hands: [RaisedHand], canLower: Bool) {
        let island = NotchStatusController.shared
        guard canLower else {
            takeAway()
            let toast = IslandToast(title: HandNoticeWords.title(hands), detail: HandNoticeWords.detail, kind: .info, duration: 6)
            island.showToast(toast)
            shownToast = toast.id
            return
        }
        if let id = shownToast { island.removeToast(id); shownToast = nil }
        let prompt = IslandPrompt(
            title: HandNoticeWords.title(hands),
            detail: HandNoticeWords.detail,
            help: "Lowering a hand tells Zoom you have seen it. The People button keeps the count until then.",
            uploadTitle: HandNoticeWords.lower(count: hands.count),
            timeout: 10,
            style: .hand,
            dismissTitle: "Dismiss")
        island.replacePrompt(
            shownPrompt, with: prompt,
            onUpload: { [weak self] in self?.lowerAll(hands) },
            onDismiss: { [weak self] in self?.forget() })
        shownPrompt = prompt.id
    }

    private func lowerAll(_ hands: [RaisedHand]) {
        forget()
        let refused = hands.filter { !lower($0.id) }
        log(refused.isEmpty ? (hands.count == 1 ? "Lowered a raised hand." : "Lowered \(hands.count) raised hands.")
                            : "Zoom refused to lower \(refused.count) of \(hands.count) raised hands.")
        if !refused.isEmpty {
            ToastController.show(refused.count == 1 ? "Zoom didn\u{2019}t lower the hand" : "Zoom didn\u{2019}t lower \(refused.count) hands",
                                 kind: .failure)
        }
    }

    private func takeAway() {
        if let id = shownPrompt { NotchStatusController.shared.removePrompt(id) }
        if let id = shownToast { NotchStatusController.shared.removeToast(id) }
        shownPrompt = nil
        shownToast = nil
    }

    private func forget() { shownPrompt = nil; state.closed() }
}
