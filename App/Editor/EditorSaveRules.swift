import Foundation

/// The decisions behind "a save keeps running when you leave the editor" (editor-redesign R91 to R136).
/// Pure: `EditorViewModel` and the views apply them.
// Spec: editor-redesign R91
enum EditorSaveRules {

    /// What Back does in the editor.
    enum Back: Equatable {
        /// Nothing: the saved card is up and answers first.
        case ignore
        /// No video is open: leave the page.
        case leavePage
        /// A video with edits nobody has kept: ask first.
        case askAboutEdits
        /// Close the video and go (its edits are kept in the take's edit file, or are being saved).
        case closeVideo
    }

    /// Leaving is never blocked by a save: when this take is the one being saved its edits are already in the
    /// save's recipe, so there is nothing to ask about.
    static func back(hasVideo: Bool, hasUnsavedEdits: Bool, savedCardUp: Bool, savingThisTake: Bool) -> Back {
        if savedCardUp { return .ignore }
        if !hasVideo { return .leavePage }
        if savingThisTake { return .closeVideo }
        return hasUnsavedEdits ? .askAboutEdits : .closeVideo
    }

    /// Starting a save while another runs is the only thing refused.
    static func canStart(saveRunning: Bool) -> Bool { !saveRunning }

    static let alreadyRunning = "A save is already running."

    /// What a save that finished does to the editor.
    enum Finish: Equatable {
        /// Nothing is open: show the saved card.
        case showCard
        /// The saved take is still open: close it and show the card (the editor's start page).
        case closeAndShowCard
        /// Another video is open now: leave it alone and say so in a toast.
        case toastOnly
    }

    static func finish(openSource: URL?, savedFrom: URL) -> Finish {
        guard let openSource else { return .showCard }
        return openSource == savedFrom ? .closeAndShowCard : .toastOnly
    }

    /// A banner is for someone who is not looking at the save finish: the app is behind another one, or the
    /// editor no longer shows this take.
    static func shouldNotify(viewerOnThisTake: Bool, appActive: Bool) -> Bool {
        !viewerOnThisTake || !appActive
    }

    /// The save's own progress is drawn in the editor only while it shows the take being saved.
    static func showsProgressHere(saving: Bool, savingSource: URL?, openSource: URL?) -> Bool {
        saving && savingSource != nil && savingSource == openSource
    }

    /// The small indicator elsewhere in the app: while a save runs and the editor is not showing it.
    static func showsIndicator(saving: Bool, progressShownHere: Bool) -> Bool {
        saving && !progressShownHere
    }

    static func percent(_ fraction: Double) -> Int {
        Int((min(max(fraction, 0), 1) * 100).rounded(.down))
    }

    static func indicatorText(name: String, fraction: Double) -> String {
        "Saving \(name)\u{2026} \(percent(fraction))%"
    }

    static func savedTitle(_ name: String) -> String { "Saved \(name)" }
    static let savedBody = "It's in your Recordings, ready to share."
    static func failedTitle(_ name: String) -> String { "Could not save \(name)" }

    /// Quit while a save runs.
    static let quitTitle = "A save is still running."
    static let quitMessage = "Quit and stop it? The video being saved will not be made."
}
