//
//  CardOwnerRules.swift
//  Greenroom
//
//  Stage S9.9: the question and join cards appear exactly once in the recording, once on the Projector and, when the
//  presenter's laptop drives the room, once on that laptop. ONE pure decision from three facts: is the Projector open,
//  what the screen slot holds, and (for the presenter's own video) how the presenter shares. Foundation only, so the
//  test target compiles this file as it is.
//
import Foundation

enum CardOwnerRules {
    /// How the presenter page shares, as it says on `control` (`{"type":"share","kind":...}`).
    enum ShareKind: Equatable, CaseIterable {
        /// The page's own "Share this tab": the deck sits in our page, so whatever the page draws is captured.
        case greenroomTab
        /// A private deck in a tab of its own: our page is not in the picture.
        case otherTab
        /// The whole screen: it may capture our page, so the page must never draw.
        case screen
        /// "Present on the room screen" (owner, 2026-12-15): the laptop plugs into the audience screen and the presenter page
        /// plays the capture full screen there, so the room watches the PAGE; the page's cards are on the other display
        /// and are never in the capture.
        case roomScreen
        /// The page did not say (an older cached page, or before it reports).
        case unknown

        /// `kind` of a `share` message; PDF and none are not video, so they are `.unknown` (never read for them).
        init(wire: String) {
            switch wire {
            case "greenroomTab": self = .greenroomTab
            case "otherTab": self = .otherTab
            case "screen": self = .screen
            case "roomScreen": self = .roomScreen
            default: self = .unknown
            }
        }
    }

    /// What the screen slot holds right now.
    enum Picture: Equatable {
        /// Nothing yet.
        case none
        /// "Presentation stopped" and its like.
        case statusCard
        /// A PDF slide the Mac drew.
        case macSlide
        /// One of the host's own slides.
        case ownSlide
        /// The presenter's shared tab, window or screen (decoded video).
        case presenterVideo(ShareKind)
    }

    /// Why a card may not reach someone; the console shows `text`.
    enum Note: Equatable {
        case roomWaitsForPresenter
        case ownSlideRoomShowsLaptop
        case roomMissesOtherTab
        case roomMissesScreen
        case roomMissesUnknown
        case notInThisShot

        var text: String {
            switch self {
            case .roomWaitsForPresenter: return "The card is in the recording. The room sees it when the presenter shares again."
            case .ownSlideRoomShowsLaptop: return "Your slide and its cards are in the recording; the audience screen shows the presenter\u{2019}s laptop."
            case .roomMissesOtherTab: return "Questions go into the recording, but the room won\u{2019}t see them: the presenter is sharing another tab."
            case .roomMissesScreen: return "Questions go into the recording, but the room won\u{2019}t see them: the presenter is sharing their whole screen."
            case .roomMissesUnknown: return "Questions go into the recording, but the room won\u{2019}t see them: the presenter\u{2019}s page didn\u{2019}t say how it shares."
            case .notInThisShot: return "On camera now: the card isn\u{2019}t in the recording."
            }
        }
    }

    struct Decision: Equatable {
        /// The Mac composites the cards over the screen-slot picture (the recording and the Projector).
        var macDraws: Bool
        /// The presenter page gets the card overlays.
        var pageDraws: Bool
        var note: Note?
    }

    /// Wait before the Mac starts drawing when the page just stopped: the page's card is still in video in flight.
    static let handoverDelay: TimeInterval = 0.5

    /// `cardsShown`: a question or the join card is up (only the notes use it). `screenInShot`: the program's current
    /// shot shows the screen slot (a camera-only scene leaves the card out of the recording).
    ///
    /// `pageShowsSlide`: the presenter page shows the host's own slide too (`HostSlideRules`). Then the room's copy of the cards
    /// is the page's (over the slide it shows), the recording's is the Mac's, and the page's capture is not used while the slide
    /// is on air (`HostSlideRules.ignoresPresenterVideo`), so each place has its card exactly once.
    static func decide(projectorOpen: Bool, picture: Picture, cardsShown: Bool = true, screenInShot: Bool = true, pageShowsSlide: Bool = false) -> Decision {
        var d: Decision
        switch picture {
        case .none, .statusCard:
            // Cards are on top of everything (owner, 2026-12-16): over "the presentation has stopped" and over nothing at all. The
            // presenter's page is back at its own choices then, so it draws none: the room sees it on the Projector.
            d = Decision(macDraws: true, pageDraws: false, note: cardsShown && !projectorOpen ? .roomWaitsForPresenter : nil)
        case .macSlide:
            d = Decision(macDraws: true, pageDraws: !projectorOpen, note: nil)
        case .ownSlide:
            d = pageShowsSlide
                ? Decision(macDraws: true, pageDraws: !projectorOpen, note: nil)
                : Decision(macDraws: true, pageDraws: false, note: !projectorOpen && cardsShown ? .ownSlideRoomShowsLaptop : nil)
        case .presenterVideo(.greenroomTab):
            d = Decision(macDraws: projectorOpen, pageDraws: !projectorOpen, note: nil)
        case .presenterVideo(.roomScreen):
            // The Mac draws into the recording and the page draws for the room; the page's cards sit on the other display.
            d = Decision(macDraws: true, pageDraws: true, note: nil)
        case .presenterVideo(let kind):
            let note: Note = kind == .otherTab ? .roomMissesOtherTab : kind == .screen ? .roomMissesScreen : .roomMissesUnknown
            d = Decision(macDraws: true, pageDraws: false, note: projectorOpen ? nil : note)
        }
        if cardsShown, !screenInShot, d.macDraws { d.note = .notInThisShot }
        return d
    }

    /// The recording holds the card exactly once for a presenter's video: the Mac drew it, or the page drew it and
    /// that is captured (only for the page's own tab; in room-screen mode the page's cards are on the other display).
    static func cardInVideoOnce(_ d: Decision, kind: ShareKind) -> Bool {
        d.macDraws != (d.pageDraws && kind == .greenroomTab)
    }
}
