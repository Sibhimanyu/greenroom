//
//  PresenterCardRules.swift
//  Greenroom
//
//  The Stage console's Presenter card, as words (owner, 2026-12-16): while a picture streams the card shows three labelled
//  facts, Picture, Speed and Connection, instead of four cramped lines. This file is the pure mapping from the stream's numbers
//  to those words; the view only draws them. Foundation only; the tests compile it as it is.
//
//  Spec: stage-mode.md S10.27.
//
import Foundation

enum PresenterCardRules {

    enum Word: String, Equatable { case steady = "Steady", adapting = "Adapting", weak = "Weak" }

    /// Weak when the check judged the link weak. Otherwise the road the picture is on: steady H.264 over the data link, or
    /// the browser's adaptive track. With no word yet from either, the card says Steady (nothing is wrong).
    static func connection(path: PresenterVideoPath?, verdict: ConnectionCheckRules.Verdict?) -> Word {
        if verdict == .weak { return .weak }
        return path == .track ? .adapting : .steady
    }

    struct Facts: Equatable {
        var picture: String        // "640 \u{00D7} 412"
        var speed: String          // "19 fps"
        var connection: Word
        /// A sharp still is on the screen: "Sharp" sits beside the Picture label, in a light way (no fourth word).
        var sharp: Bool
        /// The technical detail, for the tooltips.
        var pictureHelp: String
        var speedHelp: String
        var connectionHelp: String
    }

    static func pictureText(width: Int, height: Int) -> String { "\(width) \u{00D7} \(height)" }
    static func speedText(fps: Double) -> String { "\(Int(fps.rounded())) fps" }

    /// `connectionLine` is the check's own line ("Connection: great \u{00B7} 18 Mbps \u{00B7} same Wi-Fi"), kept for the tooltip.
    static func facts(_ q: StageConsoleRules.VideoQuality, verdict: ConnectionCheckRules.Verdict?, sharp: Bool,
                      connectionLine: String?) -> Facts {
        let connection = Self.connection(path: q.path, verdict: verdict)
        let rate = PresenterVideoStatsRules.rate(kbps: q.kbps)
        var road = "Sent as \(q.path?.word ?? "steady") video, \(rate)."
        if let connectionLine { road += " " + connectionLine + "." }
        return Facts(picture: pictureText(width: q.width, height: q.height), speed: speedText(fps: q.fps),
                     connection: connection, sharp: sharp,
                     pictureHelp: "The size of the picture that arrives: \(q.width)\u{00D7}\(q.height) pixels." + (sharp ? " A sharp still is on the screen." : ""),
                     speedHelp: "\(speedText(fps: q.fps)), at \(rate).",
                     connectionHelp: road)
    }

    /// The facts row is only for a picture that is flowing; every other state has none.
    static func showsFacts(_ phase: PresentationRules.Phase) -> Bool {
        if case .streaming = phase { return true }
        return false
    }

    /// The co-host page's one line of the same facts.
    static func line(_ f: Facts) -> String {
        "Picture \(f.picture) \u{00B7} Speed \(f.speed) \u{00B7} Connection \(f.connection.rawValue)"
    }

    static let roomLine = "Showing on the presenter\u{2019}s laptop"
    /// The presenter's tab lost the big screen (it was hidden, or left full screen); the page says so on `control` (`room` `lost`).
    static let roomLostLine = "The audience screen lost the slides"
    /// The one line under the Presenter card while the laptop plays the picture on the room screen: the loss wins over the plain line.
    static func roomStatus(lost: Bool) -> String { lost ? roomLostLine : roomLine }
    static let sharpWord = "Sharp"
}
