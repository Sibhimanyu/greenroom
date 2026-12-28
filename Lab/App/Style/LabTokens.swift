//
//  LabTokens.swift
//
//  Every colour, corner and step of space Lab draws with: the Greenroom Rooms tokens (DESIGN.md, "Greenroom Rooms"),
//  for Lab alone. Light only; the two dark places are the stage round a tester's screen and full screen. No screen
//  names a hex of its own. `live` (the lime) is a fill and never text.
//

import AppKit
import SwiftUI

enum LabColor {
    static let surface = fixed(0xFFFFFF)
    /// The sand behind tabs, cards and quiet buttons.
    static let quiet = fixed(0xF5F2EC, increased: 0xEBE6DB)
    static let quietDeep = fixed(0xE8E1D5, increased: 0xD6CDBC)
    static let line = fixed(0xE8E1D5, increased: 0x857C6B)
    /// The edge of an off switch, an empty box and an outlined field.
    static let controlLine = fixed(0x747D75, increased: 0x4A544C)
    static let ink = fixed(0x0E2416)
    static let ink2 = fixed(0x2B3A2F)
    static let muted = fixed(0x5A6A5E)
    static let placeholder = fixed(0x66706A, increased: 0x525C55)
    /// The one main action and the chosen thing. `onAct` sits on it.
    static let act = fixed(0x00401C)
    static let onAct = fixed(0xFFFFFF)
    /// Fills only: live or on. Never text.
    static let live = fixed(0x78C000)
    static let liveSoft = fixed(0xEEF6DC)
    static let liveText = fixed(0x2F6118)
    /// Stop, and anything that destroys.
    static let red = fixed(0xB42318)
    static let redSoft = fixed(0xFEF3F2)
    static let amber = fixed(0x96600A)
    static let amberSoft = fixed(0xFEF6E7)
    /// The one inviting card (a machine asking to pair).
    static let honey = fixed(0xEBC183)
    static let sage = fixed(0xCFDAAE)
    static let terracotta = fixed(0xE9A98B)
    static let oat = fixed(0xDCC9A7)
    static let wheat = fixed(0xF1DBAB)
    /// The dot beside the time of a recording.
    static let timeDot = fixed(0xD92D20)
    static let shadow = fixed(0x5C3616, alpha: 0.28)
    /// Behind and round a tester's screen.
    static let stageDark = fixed(0x1B2A20)
    static let night = fixed(0x0E2416)
    static let black = fixed(0x000000)
    static let tagScrim = fixed(0x0A180F, alpha: 0.78)
    static let sheetScrim = fixed(0x0A140D, alpha: 0.42)
    /// Two kinds of moment on the timeline that the tokens above have no colour for.
    static let trackControl = fixed(0x2F5D8A)
    static let trackTalk = fixed(0x6A4E86)

    private static func rgb(_ hex: Int, _ alpha: Double) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: CGFloat(alpha))
    }

    private static func fixed(_ hex: Int, increased: Int? = nil, alpha: Double = 1) -> Color {
        guard let increased else { return Color(nsColor: rgb(hex, alpha)) }
        return Color(nsColor: NSColor(name: nil) { _ in
            rgb(NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? increased : hex, alpha)
        })
    }
}

enum LabRadius {
    static let tag: CGFloat = 10
    static let thumb: CGFloat = 12
    static let note: CGFloat = 14
    static let field: CGFloat = 18
    static let card: CGFloat = 24
    static let panel: CGFloat = 32
}

enum LabSpace {
    /// The margin of the Machines and Sessions pages.
    static let page: CGFloat = 24
    static let gap: CGFloat = 18
    static let topBar: CGFloat = 68
}
