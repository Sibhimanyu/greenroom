//
//  HelperCardRules.swift
//
//  The one card every tester-screen message uses (docs/specs/lab-ux.md "On the tester's screen"): pairing, the gaze
//  calibration's intro and done cards, and Identify. The pure parts live here: the metrics (32 pt radius, 32 pt padding,
//  480 pt at most, centred on the main display), the motion (200 ms fade in from 98 %, 150 ms fade out, Reduce Motion:
//  fades only), the colours of the card, and the model of what a card says. `HelperCardViews` draws it (SwiftUI),
//  `HelperCardPresenter` puts it on the overlay panel (Glass, AppKit), the controller decides which one is up.
//
//  The card is opaque white in the Lab app's look (Lab/App/Style, `HelperKit`), whatever the system appearance, so it
//  reads over any screen.
//
import CoreGraphics
import Foundation

enum CardRules {
    /// `LabRadius.panel`.
    static let cornerRadius: CGFloat = 32
    static let padding: CGFloat = 32
    static let maxWidth: CGFloat = 480
    /// The height of the Greenroom mark in the brand row.
    static let iconSize: CGFloat = 22
    static let brandName = "Greenroom Lab"
    /// Never closer than this to the display's edge.
    static let displayMargin: CGFloat = 24

    static func width(display: CGSize) -> CGFloat { min(maxWidth, max(display.width - displayMargin * 2, 200)) }

    /// Centred on the display, top-left origin.
    static func frame(display: CGSize, size: CGSize) -> CGRect {
        CGRect(x: ((display.width - size.width) / 2).rounded(), y: ((display.height - size.height) / 2).rounded(), width: size.width, height: size.height)
    }

    enum Motion {
        static let enterDuration = 0.2
        static let enterScale: CGFloat = 0.98
        static let leaveDuration = 0.15
        static let shakeDuration = 0.36
        /// Horizontal offsets of the one shake, in points: out, back, out, back, settle.
        static let shakeOffsets: [CGFloat] = [0, -10, 10, -6, 6, -3, 0]
    }

    /// The scale a card enters from: none under Reduce Motion (fades only).
    static func enterScale(reduceMotion: Bool) -> CGFloat { reduceMotion ? 1 : Motion.enterScale }
    /// The shake of a wrong code: none under Reduce Motion.
    static func shakeOffsets(reduceMotion: Bool) -> [CGFloat] { reduceMotion ? [] : Motion.shakeOffsets }

    /// Control characters out, trimmed, at most 60 characters: what the machine's own name or a label may show.
    static func clean(_ raw: String, limit: Int = 60) -> String {
        let kept = raw.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        return String(String.UnicodeScalarView(kept)).trimmingCharacters(in: .whitespaces).prefix(limit).description
    }
}

/// What is on the card. Cards of the same kind update in place; a card of another kind crossfades over the old one.
enum TesterCard: Equatable {
    case pairing(PairingCard)
    case identify(IdentifyCard)
    case calibrationIntro(CalibrationIntroCard)
    case calibrationDone

    enum Kind: Equatable { case pairing, identify, calibrationIntro, calibrationDone }
    var kind: Kind {
        switch self {
        case .pairing: .pairing
        case .identify: .identify
        case .calibrationIntro: .calibrationIntro
        case .calibrationDone: .calibrationDone
        }
    }
}

/// Identify: the device's name large, the tester's label under it.
struct IdentifyCard: Equatable {
    var deviceName: String
    var testerLabel: String
}

enum IdentifyRules {
    static let seconds: TimeInterval = 3
    static let nameFontSize: CGFloat = 44
    static let labelFontSize: CGFloat = 17
    static let note = "Your observer is finding this Mac."

    static func card(deviceName: String, testerLabel: String) -> IdentifyCard {
        let name = CardRules.clean(deviceName)
        return IdentifyCard(deviceName: name.isEmpty ? "This device" : name, testerLabel: CardRules.clean(testerLabel))
    }
}
