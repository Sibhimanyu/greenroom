//
//  RoomsAssets.swift
//  Greenroom Rooms
//
//  The font (Mona Sans, licence beside it) and the five photos, from App/UI/Rooms/Resources. In the app and
//  Rooms Sample they are in the bundle; a render reads them from the repo it runs in.
//

import AppKit
import CoreText
import ImageIO
import SwiftUI

enum RoomsResource {
    static func url(_ name: String, _ type: String, in folder: String = "App/UI/Rooms/Resources") -> URL? {
        if let url = Bundle.main.url(forResource: name, withExtension: type) { return url }
        let url = URL(fileURLWithPath: "\(folder)/\(name).\(type)")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

enum RoomsFont {
    private static let lock = NSLock()
    private static var fonts: [String: NSFont] = [:]
    /// The variable font, registered for this process the first time it is asked for.
    private static let descriptor: CTFontDescriptor? = {
        guard let url = RoomsResource.url("mona-sans", "woff2") else { return nil }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        return (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor])?.first
    }()
    /// The variation axis "wght".
    private static let weightAxis = 0x77676874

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
            assertionFailure("mona-sans.woff2 is missing from the bundle")
            font = .systemFont(ofSize: size)
        }
        fonts[key] = font
        return font
    }
}

/// The five photos. A room keeps one, picked from its id, so nothing new is stored.
enum RoomsPhoto {
    /// The hall with a speaker: the opening's photo.
    static let hero = 1
    private static var images: [String: NSImage] = [:]

    /// `side` is the longest edge in pixels.
    @MainActor static func image(_ index: Int, side: Int) -> NSImage? {
        let key = "\(index)-\(side)"
        if let image = images[key] { return image }
        guard let url = RoomsResource.url("rooms-p\(index)", "jpg"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: side,
              ] as CFDictionary) else { return nil }
        let image = NSImage(cgImage: small, size: NSSize(width: small.width, height: small.height))
        images[key] = image
        return image
    }
}

/// A photo filling whatever it is given, cut to it.
struct RoomsPhotoFill: View {
    let index: Int
    var side = 1920

    var body: some View {
        Brand.stageDark
            .overlay {
                if let image = RoomsPhoto.image(index, side: side) {
                    RoomsFilledPicture(Image(nsImage: image).interpolation(.high))
                }
            }
            .accessibilityHidden(true)
    }
}
