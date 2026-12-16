import Foundation

/// Pure (layouts-builder R55): which workspace pieces a Record session places. One workspace serves both modes, but a
/// recording has no meeting, so the pieces that exist only inside one are skipped there, by this rule and nowhere else:
/// Get ready and Snap Back in Record both ask `isActive`, so they cannot disagree. Meetings place every piece.
enum LayoutPieceModeRules {
    /// The editor's caption for a piece that a recording never shows.
    static let meetingsOnlyCaption = "Meetings only"
    static let meetingsOnlyHelp = "Meetings only: this window does not open when you record."

    /// Whether `kind` is placed in this kind of session. `inRecord` is true for a plain Record session (never Stage:
    /// Stage places no workspace at all).
    static func isActive(kind: LayoutPiece.Kind, inRecord: Bool) -> Bool {
        guard inRecord else { return true }
        switch kind {
        case .app, .recordingPanel:
            return true
        case .view(let view, _):
            // The self view is Record's own camera window (TODO(self-view): placed once its window exists).
            return view == .selfView
        case .meeting, .chat, .roomScreen:
            // The Meeting window and chat are Zoom's. The Projector shows the meeting program to the room.
            return false
        }
    }

    /// The editor marks the pieces that do not work in Record.
    static func isMeetingsOnly(_ kind: LayoutPiece.Kind) -> Bool { !isActive(kind: kind, inRecord: true) }

    /// Whether the layout tools (Snap Windows Back) mean anything. Inside a session they follow whether that session
    /// arranges windows; outside any session they are always available.
    static func toolsAvailable(inSession: Bool, sessionArranges: Bool) -> Bool {
        sessionArranges || !inSession
    }

    /// What a Record session arranges: Stage never (it keeps no workspace), Record only a workspace that moves windows.
    static func recordArranges(isRecordMode: Bool, workspaceMovesWindows: Bool) -> Bool {
        isRecordMode && workspaceMovesWindows
    }
}
