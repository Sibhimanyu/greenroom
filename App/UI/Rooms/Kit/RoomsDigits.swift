//
//  RoomsDigits.swift
//  Greenroom Rooms
//
//  A running clock that doesn't wobble. The font's own fixed-width figures have a slashed zero, so each digit of
//  the ordinary ones is given the widest digit's room instead.
//

import AppKit
import CoreText
import SwiftUI

enum RoomsDigits {
    static func steady(_ words: String, _ size: RoomsTextSize, weight: CGFloat = 450) -> AttributedString {
        let font = RoomsFont.named(size.rawValue, weight: weight) as CTFont
        var characters = Array("0123456789".utf16)
        var glyphs = [CGGlyph](repeating: 0, count: characters.count)
        CTFontGetGlyphsForCharacters(font, &characters, &glyphs, characters.count)
        var advances = [CGSize](repeating: .zero, count: glyphs.count)
        CTFontGetAdvancesForGlyphs(font, .horizontal, &glyphs, &advances, glyphs.count)
        let cell = advances.map(\.width).max() ?? 0
        // Half of a digit's spare room before it and half after, so it sits in the middle of its place.
        var pieces: [AttributedString] = []
        var spare: [CGFloat] = []
        for character in words {
            pieces.append(AttributedString(String(character)))
            spare.append(character.wholeNumberValue.flatMap { $0 < advances.count ? cell - advances[$0].width : nil } ?? 0)
        }
        var result = AttributedString()
        for index in pieces.indices {
            var piece = pieces[index]
            piece.kern = spare[index] / 2 + (index + 1 < spare.count ? spare[index + 1] / 2 : 0)
            result += piece
        }
        result.font = Font(font)
        return result
    }
}
