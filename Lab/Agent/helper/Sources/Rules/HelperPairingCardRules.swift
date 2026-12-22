//
//  HelperPairingCardRules.swift
//
//  The pairing card: what the tester sees when the control room asks to pair (PROTOCOL.md sections 5 and 9). The service
//  sends `pairing.show {code, host_name, expires_at}`; the overlay draws a centred card with the code in large type and a
//  countdown. These are the pure parts: the words, how the code is grouped, the countdown, and where the card sits and
//  how big it is. `HelperOverlay` paints them; `SyntheticOverlay` only reports them.
//
//  Colours are DESIGN.md tokens, the same as the room-screen cards ("stay white"): surface #FFFFFF, ink #101828, body
//  #475467, faint #98A2B3, line #EAECF0, radius `lg` 14. No green: green text would be `--brand-green`, which the helper
//  (a separate target, without the app's `Brand`) does not have, so the card stays neutral instead of hardcoding one.
//
import CoreGraphics
import Foundation

struct PairingCard: Equatable {
    var code: String
    var hostName: String
    var expiresAt: Date
}

enum PairingCardRules {
    /// DESIGN.md neutrals as 0xRRGGBB.
    enum Palette {
        static let surface = 0xFFFFFF, ink = 0x101828, body = 0x475467, faint = 0x98A2B3, line = 0xEAECF0
    }
    static let cornerRadius: CGFloat = 14
    static let maxHostNameLength = 60

    /// The host's name as shown: control characters out, trimmed, at most 60 characters.
    static func cleanHostName(_ raw: String) -> String {
        let kept = raw.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        return String(String.UnicodeScalarView(kept)).trimmingCharacters(in: .whitespaces).prefix(maxHostNameLength).description
    }

    static func title(hostName: String) -> String {
        let name = cleanHostName(hostName)
        return name.isEmpty ? "Pairing with the control room" : "Pairing with \(name)"
    }

    static let hint = "Type this code into Greenroom Lab on the control-room Mac."
    static let eyebrow = "GREENROOM LAB"

    /// Six digits read better as "123 456"; anything else is shown as it is.
    static func groupedCode(_ code: String) -> String {
        guard code.count == 6, code.allSatisfy(\.isASCII), code.allSatisfy(\.isNumber) else { return code }
        return "\(code.prefix(3)) \(code.suffix(3))"
    }

    static func secondsLeft(expiresAt: Date, now: Date) -> Int {
        max(0, Int(expiresAt.timeIntervalSince(now).rounded(.up)))
    }

    /// "4:59".
    static func countdown(secondsLeft: Int) -> String {
        let s = max(0, secondsLeft)
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    static func countdownLine(secondsLeft: Int) -> String { "Expires in \(countdown(secondsLeft: secondsLeft))" }

    static func isExpired(_ card: PairingCard, now: Date) -> Bool { secondsLeft(expiresAt: card.expiresAt, now: now) == 0 }

    /// The card is 30 % of the display's width, never narrower than 420 pt or wider than 640 pt (and never wider than the
    /// display minus a 24 pt margin), with a fixed 3:1.1 shape that holds the title, the code, the hint and the countdown.
    static func cardSize(display: CGSize) -> CGSize {
        let width = min(min(max(display.width * 0.3, 420), 640), max(display.width - 48, 200))
        return CGSize(width: width, height: (width * 0.55).rounded())
    }

    /// Centred on the display, in a top-left-origin space.
    static func cardFrame(display: CGSize) -> CGRect {
        let size = cardSize(display: display)
        return CGRect(x: ((display.width - size.width) / 2).rounded(), y: ((display.height - size.height) / 2).rounded(), width: size.width, height: size.height)
    }

    /// Type sizes scale with the card so the code stays the largest thing on it.
    static func codeFontSize(cardWidth: CGFloat) -> CGFloat { (cardWidth * 0.15).rounded() }
    static func titleFontSize(cardWidth: CGFloat) -> CGFloat { max(15, (cardWidth * 0.045).rounded()) }
    static func smallFontSize(cardWidth: CGFloat) -> CGFloat { max(11, (cardWidth * 0.03).rounded()) }
}
