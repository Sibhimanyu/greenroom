//
//  RoomsIslandRules.swift
//
//  What the island would say, as the words of a rooms notice card. Pure, so it is tested.
//

import Foundation

struct RoomsIslandWords: Equatable {
    enum Press: Equatable {
        case cancelStart, retry, close, cancelCountdown
        case upload(UUID), notNow(UUID), promptCancel(UUID), promptAlso(UUID), open(UUID)
    }
    struct Choice: Equatable {
        var label: String
        var press: Press
    }

    var title: String
    var detail: String?
    var symbol: String
    var warns = false
    /// The first is the main button.
    var choices: [Choice] = []

    /// Nil: the room already says it (live, recording), so nothing is drawn.
    static func from(_ content: IslandContent) -> RoomsIslandWords? {
        switch content {
        case .none, .status(.hidden), .status(.live), .countdown(.go):
            return nil
        case .status(.working(let progress)):
            return RoomsIslandWords(title: progress.text, detail: progress.detail, symbol: "hourglass",
                                    choices: progress.cancellable ? [Choice(label: "Cancel", press: .cancelStart)] : [])
        case .status(.failed(let failure)):
            return RoomsIslandWords(title: failure.headline, detail: failure.openedText.isEmpty ? nil : failure.openedText,
                                    symbol: "exclamationmark.triangle.fill", warns: true,
                                    choices: [Choice(label: failure.actionTitle, press: .retry),
                                              Choice(label: "Close", press: .close)])
        case .countdown(.tick(let seconds)):
            return RoomsIslandWords(title: "Recording in \(seconds)", symbol: "record.circle",
                                    choices: [Choice(label: "Cancel", press: .cancelCountdown)])
        case .toast(let toast):
            return RoomsIslandWords(title: toast.title, detail: toast.detail, symbol: toast.kind.symbol,
                                    warns: toast.kind == .failure,
                                    choices: toast.hasAction ? [Choice(label: "Open", press: .open(toast.id))] : [])
        case .prompt(let prompt):
            var choices = [Choice(label: prompt.uploadTitle, press: .upload(prompt.id))]
            if let also = prompt.alsoTitle { choices.append(Choice(label: also, press: .promptAlso(prompt.id))) }
            choices.append(Choice(label: prompt.dismissTitle, press: .notNow(prompt.id)))
            if let cancel = prompt.cancelTitle { choices.append(Choice(label: cancel, press: .promptCancel(prompt.id))) }
            return RoomsIslandWords(title: prompt.title, detail: prompt.detail.isEmpty ? prompt.help : prompt.detail,
                                    symbol: prompt.style == .hand ? "hand.raised.fill" : "questionmark.circle", choices: choices)
        }
    }
}

/// The rooms menu bar menu: what the room itself can't be reached for while it is behind other apps.
enum RoomsStatusRules {
    enum Row: Equatable {
        case open, share(String), pause, resume, stop, settings, updates, quit

        var title: String {
            switch self {
            case .open: return "Open Rooms"
            case .share(let words): return words
            case .pause: return "Pause recording"
            case .resume: return "Resume recording"
            case .stop: return "Stop recording"
            case .settings: return "Settings"
            case .updates: return "Check for Updates\u{2026}"
            case .quit: return "Quit"
            }
        }
        var icon: String {
            switch self {
            case .open: return "macwindow"
            case .share: return "rectangle.on.rectangle"
            case .pause: return "pause"
            case .resume: return "record.circle"
            case .stop: return "stop.circle"
            case .settings: return "gearshape"
            case .updates: return "arrow.down.circle"
            case .quit: return "power"
            }
        }
    }

    /// `share`: a room waits for "Share your screen?" to be answered.
    static func rows(recording: RecordingPhase, updates: Bool, share: String? = nil) -> [Row] {
        var rows: [Row] = [.open]
        if let share { rows.append(.share(share)) }
        if recording == .recording { rows += [.pause, .stop] }
        if recording == .paused { rows += [.resume, .stop] }
        rows.append(.settings)
        if updates { rows.append(.updates) }
        rows.append(.quit)
        return rows
    }
}
