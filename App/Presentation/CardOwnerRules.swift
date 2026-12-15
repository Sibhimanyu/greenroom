//
//  CardOwnerRules.swift
//  Greenroom
//
//  Stage S9.9: who draws the question and join cards follows which device the room watches. The Projector button is the
//  switch: open, the room watches this Mac and the Mac draws the cards over everything it shows; closed, the room watches
//  the presenter's laptop and the presenter page draws them, the Mac drawing them only over pictures it made itself (PDF
//  slides, own slides). Foundation only, so the test target compiles this file as it is.
//
import Foundation

enum CardOwnerRules {
    /// What the screen slot holds right now.
    enum Picture: Equatable {
        /// The presenter's shared tab, window or screen (decoded video).
        case presenterVideo
        /// A PDF slide the Mac drew.
        case macSlide
        /// One of the host's own slides.
        case ownSlide
        /// "Presentation stopped" and its like: never carries a card.
        case statusCard
    }

    /// Whether the Mac composites the cards over `picture`.
    static func macDraws(projectorOpen: Bool, picture: Picture) -> Bool {
        switch picture {
        case .statusCard: return false
        case .presenterVideo: return projectorOpen
        case .macSlide, .ownSlide: return true
        }
    }

    /// Whether the presenter page draws the cards (open: it must not, or they would be captured into the video twice).
    static func pageDraws(projectorOpen: Bool) -> Bool { !projectorOpen }
}
