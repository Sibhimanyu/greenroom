//
//  RoomsIslandRules.swift
//
//  What the island would say, as the words the black rooms island draws (`RoomsIslandView`). Pure, so it is tested.
//

import AppKit

struct RoomsIslandWords: Equatable {
    enum Press: Equatable {
        case cancelStart, retry, close, cancelCountdown
        case upload(UUID), notNow(UUID), promptCancel(UUID), promptAlso(UUID), open(UUID)
        case room(IslandCardPress)
    }
    struct Choice: Equatable {
        var label: String
        var press: Press
        var destructive = false
        var chosen = false
        var busy = false
        var spoken: String? = nil
    }
    enum Style: Equatable {
        case message
        /// The count down to a recording, with the seconds left.
        case countdown(Int)
        /// It reached zero.
        case go
    }

    var title: String
    var detail: String?
    var symbol: String
    /// A display's number, drawn instead of the symbol.
    var number: Int? = nil
    var tone = IslandTone.plain
    /// The first is the main button.
    var choices: [Choice] = []
    var style = Style.message
    var still: IslandStill? = nil
    var note: String? = nil
    var owed: String? = nil
    var waiting = false
    /// `IslandCard.stacked`.
    var stacked = false
    /// Choices of one kind: they wrap under the words.
    var grid = false
    /// The round x; nil: the card has none.
    var close: Press? = nil

    /// What VoiceOver says of the number.
    var markSpoken: String? { number.map { RoomDisplaysRules.mark($0, name: detail) } }

    /// Nil: nothing to draw.
    static func from(_ content: IslandContent) -> RoomsIslandWords? {
        switch content {
        case .none, .status(.hidden), .status(.live):
            return nil
        case .status(.working(let progress)):
            return RoomsIslandWords(title: progress.text, detail: progress.detail, symbol: "hourglass",
                                    choices: progress.cancellable ? [Choice(label: "Cancel", press: .cancelStart)] : [])
        case .status(.failed(let failure)):
            return RoomsIslandWords(title: failure.headline, detail: failure.openedText.isEmpty ? nil : failure.openedText,
                                    symbol: "exclamationmark.triangle.fill", tone: .problem,
                                    choices: [Choice(label: failure.actionTitle, press: .retry),
                                              Choice(label: "Close", press: .close)])
        case .countdown(.tick(let seconds)):
            return RoomsIslandWords(title: "Recording in", symbol: "record.circle", tone: .record,
                                    choices: [Choice(label: "Cancel", press: .cancelCountdown)],
                                    style: .countdown(seconds))
        case .countdown(.go):
            return RoomsIslandWords(title: "Recording", symbol: "record.circle", tone: .record, style: .go)
        case .toast(let toast):
            return RoomsIslandWords(title: toast.title, detail: toast.detail, symbol: toast.kind.symbol,
                                    tone: toast.kind == .failure ? .problem : .plain,
                                    choices: toast.hasAction ? [Choice(label: "Open", press: .open(toast.id))] : [])
        case .prompt(let prompt):
            var choices = [Choice(label: prompt.uploadTitle, press: .upload(prompt.id), destructive: prompt.style == .confirm)]
            if let also = prompt.alsoTitle { choices.append(Choice(label: also, press: .promptAlso(prompt.id))) }
            choices.append(Choice(label: prompt.dismissTitle, press: .notNow(prompt.id)))
            if let cancel = prompt.cancelTitle { choices.append(Choice(label: cancel, press: .promptCancel(prompt.id))) }
            return RoomsIslandWords(title: prompt.title, detail: prompt.detail.isEmpty ? prompt.help : prompt.detail,
                                    symbol: prompt.style == .hand ? "hand.raised.fill" : "questionmark.circle",
                                    tone: .attention, choices: choices)
        case .room(let card):
            return RoomsIslandWords(title: card.title, detail: card.detail, symbol: card.symbol, number: card.number,
                                    tone: card.tone,
                                    choices: card.buttons.map {
                                        Choice(label: $0.label, press: .room($0.press), destructive: $0.destructive,
                                               chosen: $0.chosen, busy: $0.busy, spoken: $0.spoken)
                                    },
                                    still: card.still, note: card.note, owed: card.owed,
                                    waiting: card.waiting, stacked: card.stacked, grid: card.grid,
                                    close: card.close == nil ? nil : .room(.close))
        }
    }
}
