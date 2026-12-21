//
//  Brand.swift (shim)
//
//  Greenroom defines `Brand` inside App/GreenroomApp.swift, which is the
//  Greenroom app entry and cannot be compiled into Lab. The shared drawing
//  code (ScreenAnnotationController, AnnotationToolbar) only reads
//  `Brand.green`, so Lab declares the same token here, backed by Lab's own
//  AccentColor.colorset (a copy of Greenroom's value). Brand colour comes from
//  this asset only, never a hardcoded green (DESIGN.md).
//
import SwiftUI
import AppKit

enum Brand {
    static let green = Color("AccentColor")

    /// Green that is allowed to be TEXT: `--brand-green` #2F6118 on light (7.38),
    /// the logo lime on dark, where it passes. Same rule as Greenroom's
    /// `Brand.text` (DESIGN.md: lime fails as text on white).
    static let text = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0x78 / 255, green: 0xC0 / 255, blue: 0x00 / 255, alpha: 1)
            : NSColor(srgbRed: 0x2F / 255, green: 0x61 / 255, blue: 0x18 / 255, alpha: 1)
    })

    /// Green for LINKS and small green words: `--brand-green` on light, the app accent #5FA83C on dark
    /// (Greenroom's `Brand.link`).
    static let link = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0x5F / 255, green: 0xA8 / 255, blue: 0x3C / 255, alpha: 1)
            : NSColor(srgbRed: 0x2F / 255, green: 0x61 / 255, blue: 0x18 / 255, alpha: 1)
    })

    /// The accent darkened to #4E8C30 for fills that carry a WHITE label (prominent buttons): white on
    /// `green` measures about 2.9, on this about 4.1. Same value as Greenroom's `Brand.buttonFill`.
    static let buttonFill = Color(nsColor: NSColor(srgbRed: 0x4E / 255, green: 0x8C / 255,
                                                   blue: 0x30 / 255, alpha: 1))

    /// The deep green as a FILL under a WHITE label (white on it measures 7.38).
    static let labelFill = Color(nsColor: NSColor(srgbRed: 0x2F / 255, green: 0x61 / 255, blue: 0x18 / 255, alpha: 1))
}
