//
//  LabType.swift
//
//  Mona Sans (Resources/, with its licence) and Lab's type sizes. Words are 13 pt and up; `tiny` is only for the
//  mark on a picture or a lane's ticks.
//

import AppKit
import CoreText
import SwiftUI

enum LabTextSize: CGFloat {
    case page = 30       // a page's heading
    case sheet = 24      // a dialog's heading
    case section = 18    // a section's heading
    case title = 17      // the name in the top bar
    case heading = 16    // names, headings in a panel
    case body = 15.5     // rows and buttons
    case small = 14      // second lines and small buttons
    case caption = 13    // the smallest words
    case tiny = 11       // a mark on a picture
}

enum LabFont {
    private static let lock = NSLock()
    private static var fonts: [String: NSFont] = [:]
    /// The variable font, registered for this process the first time it is asked for.
    private static let descriptor: CTFontDescriptor? = {
        let bundled = Bundle.main.url(forResource: "mona-sans", withExtension: "woff2")
        // A render has no bundle of Lab's: it reads the font from the repo it runs in.
        let url = bundled ?? URL(fileURLWithPath: "Lab/App/Style/Resources/mona-sans.woff2")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        return (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor])?.first
    }()
    /// The variation axis "wght".
    private static let weightAxis = 0x77676874

    static var isAvailable: Bool { descriptor != nil }

    /// A weight on the font's own scale, 200 to 900.
    static func named(_ size: CGFloat, weight: CGFloat) -> NSFont {
        lock.lock()
        defer { lock.unlock() }
        let key = "\(size)-\(weight)"
        if let font = fonts[key] { return font }
        let font: NSFont
        if let descriptor {
            let varied = CTFontDescriptorCreateCopyWithAttributes(
                descriptor, [kCTFontVariationAttribute: [weightAxis: weight]] as CFDictionary)
            font = CTFontCreateWithFontDescriptor(varied, size, nil) as NSFont
        } else {
            font = .systemFont(ofSize: size)
        }
        fonts[key] = font
        return font
    }

    static func value(_ weight: Font.Weight) -> CGFloat {
        switch weight {
        case .medium: return 520
        case .semibold: return 600
        case .bold: return 680
        case .heavy, .black: return 750
        default: return 450
        }
    }
}

extension Font {
    static func lab(_ size: LabTextSize, _ weight: Font.Weight = .regular) -> Font {
        lab(size: size.rawValue, weight)
    }
    static func lab(size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        Font(LabFont.named(size, weight: LabFont.value(weight)) as CTFont)
    }
}

extension View {
    /// The type and ink every Lab window starts from. Light, whatever macOS is.
    func labBase() -> some View {
        font(.lab(.body)).foregroundStyle(LabColor.ink).tint(LabColor.act).environment(\.colorScheme, .light)
    }
    /// A large heading: tight, and a little heavier than words.
    func labHeading(_ size: LabTextSize) -> some View {
        font(.lab(size, .semibold)).tracking(-size.rawValue * 0.03)
    }
    /// An SF Symbol at a size of its own.
    func labIcon(_ size: CGFloat, _ weight: Font.Weight = .medium) -> some View {
        font(.system(size: size, weight: weight))
    }
}

extension View {
    /// Words that go somewhere: the act colour over a fine rule. (`.underline()` draws far too heavy in Mona Sans.)
    func labLink(_ size: LabTextSize = .small) -> some View {
        font(.lab(size, .semibold)).foregroundStyle(LabColor.act)
            .overlay(alignment: .bottom) { Rectangle().fill(LabColor.act).frame(height: 1).offset(y: 1) }
    }
}
